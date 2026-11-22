"""Authenticated submissions and operator-reviewed, signed chapter releases."""
import base64
import hashlib
import json
import os
from pathlib import Path
import secrets
import shutil
import sqlite3
import tempfile
import time
import unicodedata
import uuid

import click
import automatic_review
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from flask import abort, jsonify, request, send_from_directory

SCHEMA = """
CREATE TABLE IF NOT EXISTS submissions(id TEXT PRIMARY KEY,owner TEXT NOT NULL,kind TEXT NOT NULL,
 fingerprint TEXT NOT NULL,content TEXT NOT NULL,source TEXT NOT NULL,state TEXT NOT NULL,reviewer TEXT,reason TEXT);
CREATE INDEX IF NOT EXISTS submissions_owner ON submissions(owner);
CREATE UNIQUE INDEX IF NOT EXISTS live_submission ON submissions(kind,fingerprint) WHERE state!='rejected';
CREATE TABLE IF NOT EXISTS submission_reviews(
 id INTEGER PRIMARY KEY, submission TEXT NOT NULL REFERENCES submissions(id) ON DELETE CASCADE,
 revision INTEGER NOT NULL, decision TEXT NOT NULL, reviewer TEXT NOT NULL, reason TEXT NOT NULL,
 content TEXT NOT NULL, source TEXT NOT NULL, reviewed REAL NOT NULL, UNIQUE(submission,revision));
CREATE TABLE IF NOT EXISTS releases(subject TEXT, textbook TEXT, chapter TEXT, manifest TEXT, file TEXT,
 PRIMARY KEY(subject,chapter));
CREATE TABLE IF NOT EXISTS corpus(kind TEXT,fingerprint TEXT,PRIMARY KEY(kind,fingerprint));
"""


def norm(s):
    return ' '.join(unicodedata.normalize('NFKC', s).split())


def fingerprint(kind, content):
    fields = ([norm(content['prompt'])] + sorted(map(norm, content['options']))
              if kind == 'question' else [norm(content['body'])])
    return hashlib.sha256(json.dumps(fields, ensure_ascii=False).encode()).hexdigest()


def validate(kind, c):
    def text(key):
        return isinstance(c.get(key), str) and bool(c[key].strip())
    if not isinstance(c, dict) or not text('textbook') or not text('chapter'):
        return False
    if kind == 'knowledge':
        return set(c) == {'textbook','chapter','title','body'} and text('title') and text('body')
    if kind != 'question' or not set(c) <= set('textbook chapter catalogEditionID prompt options answer explanation kind answerIndices scoringPoints answerText knowledge difficulty'.split()):
        return False
    if not text('prompt') or not text('explanation') or type(c.get('answer')) != int:
        return False
    if 'catalogEditionID' in c and (not text('catalogEditionID') or len(c['catalogEditionID']) > 128):
        return False
    opts = c.get('options')
    if not isinstance(opts,list) or not all(isinstance(i,str) and i.strip() for i in opts):
        return False
    if type(c.get('difficulty',3)) != int or not 1 <= c.get('difficulty',3) <= 5:
        return False
    if any(k in c and not isinstance(c[k],str) for k in ('knowledge','answerText')):
        return False
    if any(k in c and (not isinstance(c[k],list) or not all(type(i)==t for i in c[k])) for k,t in [('scoringPoints',str),('answerIndices',int)]):
        return False
    kind = c.get('kind','单选')
    if kind in ('单选','判断','多选'):
        ans = c.get('answerIndices',[c['answer']])
        return 2 <= len(opts) <= 26 and bool(ans) and len(set(ans))==len(ans) and all(0<=i<len(opts) for i in ans) and (kind=='多选' or len(ans)==1) and (kind!='单选' or ans==[c['answer']])
    return kind in ('名词解释','简答','论述','配伍','填空') and text('answerText')


def register(app, db, transaction, digest, limit):
    with app.app_context():
        db().executescript(SCHEMA + automatic_review.SCHEMA)
    automatic_review.register(app, db, transaction)

    def root():
        return Path(os.environ['MEDCORE_RELEASE_DIR']).resolve()

    @app.before_request
    def contribution_size_limit():
        if request.path == '/v1/contributions' or request.path.startswith('/v1/contributions/'):
            request.max_content_length = 768 * 1024

    def current_user():
        auth = request.headers.get('Authorization','')
        actor = db().execute('SELECT account FROM sessions WHERE hashed=? AND expires>?',(digest(auth[7:]),time.time())).fetchone() if auth.startswith('Bearer ') else None
        if not actor:
            abort(401)
        return actor[0]

    def revision(row):
        # A reviewed revision is sealed. A returned or decided item still shows
        # the revision the reviewer saw until its author submits a replacement.
        last = db().execute("SELECT MAX(revision) FROM submission_reviews WHERE submission=?", (row['id'],)).fetchone()[0]
        return (last or 0) + 1 if row['state'] == 'pending' else (last or 1)

    def review_consent(body, kind):
        requested = body.get("deepseekReview", False)
        if type(requested) is not bool or (requested and kind != "question"):
            abort(400)
        return requested

    @app.get('/v1/contributions/ai-review-capability')
    def ai_review_capability():
        current_user()
        return jsonify(enabled=automatic_review.config() is not None)

    @app.route('/v1/contributions/<item>/revision', methods=['GET','POST'])
    def revise(item):
        owner = current_user()
        if request.method == 'POST':
            limit('revise:'+owner,60,3600)
        with transaction():
            row = db().execute('SELECT * FROM submissions WHERE id=? AND owner=?',(item,current_user())).fetchone()
            if not row:
                abort(404)
            content = json.loads(row['content'])
            version = revision(row)
            if request.method == 'GET':
                return jsonify(state=row['state'],revision=version,source=row['source'],content=content,reason=row['reason'],
                               **automatic_review.visible(db(), item, version))
            body = request.get_json(silent=True)
            if not isinstance(body,dict) or body.get('rights') is not True or type(body.get('revision')) is not int:
                abort(400)
            if row['state'] != 'changes_requested' or body['revision'] != version:
                abort(409)
            requested = review_consent(body, row['kind'])
            source, explanation = body.get('source'), body.get('explanation')
            if not isinstance(source,str) or not 1 <= len(source.strip()) <= 4000 or not isinstance(explanation,str):
                abort(400)
            content['explanation'] = explanation.strip()
            if not validate(row['kind'],content):
                abort(400)
            if source.strip() == row['source'].strip() and content == json.loads(row['content']):
                abort(400)
            db().execute("UPDATE submissions SET source=?,content=?,state='pending',reason=NULL,reviewer=NULL WHERE id=?",
                         (source.strip(),json.dumps(content,ensure_ascii=False),item))
            if requested:
                automatic_review.enqueue(db(), item, version+1)
            return jsonify(id=item,state='pending',revision=version+1, **automatic_review.visible(db(), item, version+1))

    @app.get('/v1/contributions/mine')
    def mine():
        rows = db().execute("SELECT * FROM submissions WHERE owner=? ORDER BY rowid DESC LIMIT 100",(current_user(),))
        return jsonify([dict(id=r['id'],state=r['state'],reason=r['reason'],title=json.loads(r['content'])['prompt' if r['kind']=='question' else 'title'],
                             **automatic_review.visible(db(), r['id'], revision(r))) for r in rows])

    @app.post('/v1/contributions')
    def submit():
        owner = current_user()
        limit('submit:'+owner,60,3600)
        body = request.get_json(silent=True)
        if not isinstance(body,dict) or body.get('rights') is not True:
            abort(400)
        kind,c,source = (body.get(k) for k in ('kind','content','source'))
        if not isinstance(source,str) or not 1<=len(source.strip())<=4000 or not validate(kind,c):
            abort(400)
        requested = review_consent(body, kind)
        fp = fingerprint(kind,c)
        with transaction():
            current_user()
            existing = db().execute("SELECT * FROM submissions WHERE kind=? AND fingerprint=? AND state!='rejected'",(kind,fp)).fetchone()
            if existing and existing['owner']==owner and json.loads(existing['content'])==c:
                return jsonify(id=existing['id'],state=existing['state'],
                               **automatic_review.visible(db(), existing['id'], revision(existing)))
            if existing or db().execute('SELECT 1 FROM corpus WHERE kind=? AND fingerprint=?',(kind,fp)).fetchone():
                abort(409)
            key = secrets.token_hex(12)
            db().execute("INSERT INTO submissions VALUES(?,?,?,?,?,?,'pending',NULL,NULL)",(key,owner,kind,fp,json.dumps(c,ensure_ascii=False),source))
            if requested:
                automatic_review.enqueue(db(), key, 1)
            return jsonify(id=key,state='pending', **automatic_review.visible(db(), key, 1)),201

    @app.cli.command('review-queue')
    def queue():
        for r in db().execute("SELECT id,state,kind,source,content FROM submissions WHERE state='pending' ORDER BY rowid"):
            history = [dict(event) for event in db().execute(
                "SELECT revision,decision,reason,source,content FROM submission_reviews WHERE submission=? ORDER BY revision",(r['id'],))]
            click.echo(json.dumps(dict(dict(r),revision=revision(r),prior_reviews=history,
                                             **automatic_review.visible(db(), r['id'], revision(r))),ensure_ascii=False))

    @app.cli.command('index-public')
    @click.argument('database',type=click.Path(exists=True))
    def index_public(database):
        """Index an existing official chapter before opening submissions."""
        with sqlite3.connect(Path(database).resolve().as_uri()+'?mode=ro',uri=True) as bank, transaction():
            for prompt, options in bank.execute('SELECT prompt,options FROM questions'):
                db().execute('INSERT OR IGNORE INTO corpus VALUES(?,?)',('question',fingerprint('question',dict(prompt=prompt,options=json.loads(options)))))
            if bank.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='knowledge_points'").fetchone():
                for body, in bank.execute('SELECT body FROM knowledge_points'):
                    db().execute('INSERT OR IGNORE INTO corpus VALUES(?,?)',('knowledge',fingerprint('knowledge',dict(body=body))))

    @app.cli.command('review-submission')
    @click.argument('submission')
    @click.argument('decision',type=click.Choice(['approve','reject','request-changes']))
    @click.option('--reviewer',required=True)
    @click.option('--reason',required=True)
    @click.option('--subject',help='Verified MedCore subject ID')
    @click.option('--textbook-id',type=click.UUID,help='Verified public textbook edition UUID')
    @click.option('--revision', 'expected_revision', type=click.IntRange(min=1), default=1, show_default=True)
    def review(submission,decision,reviewer,reason,subject,textbook_id,expected_revision):
        with transaction():
            row = db().execute("SELECT * FROM submissions WHERE id=? AND state='pending'",(submission,)).fetchone()
            if not row or not reviewer.strip() or not reason.strip():
                raise click.ClickException('A pending submission and review record are required.')
            if revision(row) != expected_revision:
                raise click.ClickException('Revision changed. Read the current review queue first.')
            if decision == 'request-changes' and row['kind'] != 'question':
                raise click.ClickException('Supplement requests apply to question sources and explanations.')
            if decision=='approve':
                if not validate(row['kind'],json.loads(row['content'])):
                    raise click.ClickException('Invalid content or inconsistent answer key.')
                if not subject or not textbook_id:
                    raise click.ClickException('Choose a subject and a verified textbook edition.')
                if db().execute('SELECT 1 FROM corpus WHERE kind=? AND fingerprint=?',(row['kind'],row['fingerprint'])).fetchone():
                    raise click.ClickException('Duplicate in public corpus.')
                publish(row,subject,str(textbook_id))
                db().execute('INSERT INTO corpus VALUES(?,?)',(row['kind'],row['fingerprint']))
            automatic_review.close_pending(db(), submission, expected_revision)
            state = {'approve':'published','reject':'rejected','request-changes':'changes_requested'}[decision]
            db().execute('INSERT INTO submission_reviews(submission,revision,decision,reviewer,reason,content,source,reviewed) VALUES(?,?,?,?,?,?,?,?)',
                         (submission,expected_revision,decision,reviewer.strip(),reason.strip(),row['content'],row['source'],time.time()))
            db().execute('UPDATE submissions SET state=?,reviewer=?,reason=? WHERE id=?',(state,reviewer.strip(),reason.strip(),submission))

    def publish(row,subject,edition):
        c=json.loads(row['content'])
        # The production catalog protocol currently supports one edition per subject.
        other=db().execute('SELECT textbook,manifest FROM releases WHERE subject=? LIMIT 1',(subject,)).fetchone()
        if other and (other['textbook']!=edition or json.loads(other['manifest'])['title']!=c['textbook']):
            raise click.ClickException('Edition or subject title mismatch.')
        title='社区精选 · '+c['chapter']
        prev=db().execute('SELECT * FROM releases WHERE subject=? AND chapter=?',(subject,title)).fetchone()
        key=Ed25519PrivateKey.from_private_bytes(base64.b64decode(Path(os.environ['MEDCORE_PUBLISHER_KEY_FILE']).read_text().strip(),validate=True))
        root().mkdir(parents=True,exist_ok=True)
        with tempfile.TemporaryDirectory(dir=root()) as stage:
            path=Path(stage)/'chapter.sqlite'
            if prev:
                shutil.copyfile(root()/prev['file']/'chapter.sqlite',path)
            bank=sqlite3.connect(path)
            try:
                bank.executescript("""PRAGMA user_version=2;
                CREATE TABLE IF NOT EXISTS questions(id INTEGER PRIMARY KEY,textbook TEXT,prompt TEXT,options TEXT,answer INTEGER,explanation TEXT,chapter TEXT,knowledge TEXT,kind TEXT,difficulty INTEGER,stem_hash TEXT UNIQUE,payload TEXT);
                CREATE INDEX IF NOT EXISTS scope_page ON questions(chapter,kind,difficulty,id);
                CREATE TABLE IF NOT EXISTS knowledge_points(id TEXT PRIMARY KEY,title TEXT,body TEXT,chapter TEXT,question_ids TEXT);""")
                if row['kind']=='knowledge':
                    bank.execute("INSERT INTO knowledge_points VALUES(?,?,?,?,'[]')",(row['id'],c['title'],c['body'],c['chapter']))
                else:
                    normalize=lambda s:unicodedata.normalize('NFKC',s).strip()
                    parts=[c.get('kind','单选'),normalize(c['prompt'])]+sorted(map(normalize,c['options']))
                    stem=hashlib.sha256(''.join(str(len(p.encode()))+':'+p for p in parts).encode()).hexdigest()
                    bank.execute('INSERT INTO questions VALUES(NULL,?,?,?,?,?,?,?,?,?,?,?)',(c['textbook'],c['prompt'],json.dumps(c['options']),c['answer'],c['explanation'],c['chapter'],c.get('knowledge') or c['chapter'],parts[0],c.get('difficulty',3),stem,row['content']))
                bank.commit()
                nq=bank.execute('SELECT COUNT(*) FROM questions').fetchone()[0]
                nk=bank.execute('SELECT COUNT(*) FROM knowledge_points').fetchone()[0]
            finally:
                bank.close()
            chapter=uuid.uuid5(uuid.UUID(edition),title)
            file_hash=hashlib.sha256()
            with path.open('rb') as f:
                for chunk in iter(lambda:f.read(1048576),b''):
                    file_hash.update(chunk)
            m=dict(schemaVersion=2,title=c['textbook'],textbookID=edition,chapterID=str(chapter),chapterTitle=title,packageID=str(uuid.uuid5(chapter,'package')),contentVersion=json.loads(prev['manifest'])['contentVersion']+1 if prev else 1,questionCount=nq,knowledgeCount=nk,sha256=file_hash.hexdigest())
            encoded=json.dumps(m,ensure_ascii=False).encode()
            (path.parent/'manifest.json').write_bytes(encoded)
            (path.parent/'signature').write_bytes(key.sign(encoded))
            release=uuid.uuid4().hex
            path.parent.rename(root()/release)
            db().execute('INSERT OR REPLACE INTO releases VALUES(?,?,?,?,?)',(subject,edition,title,encoded.decode(),release))

    @app.get('/v1/textbooks/<subject>/catalog')
    def catalog(subject):
        rows=db().execute('SELECT * FROM releases WHERE subject=? ORDER BY chapter',(subject,)).fetchall()
        if not rows:
            abort(404)
        chapters=[]
        for row in rows:
            m=json.loads(row['manifest'])
            base=os.environ['MEDCORE_PUBLIC_BASE_URL'].rstrip('/')+'/v1/public/'+row['file']+'/'
            size=(root()/row['file']/'chapter.sqlite').stat().st_size
            chapters.append(dict(title=row['chapter'],chapterID=m['chapterID'],packageID=m['packageID'],questionCount=m['questionCount'],downloadBytes=size,installedBytes=size,manifestURL=base+'manifest.json',signatureURL=base+'signature',databaseURL=base+'chapter.sqlite'))
        return jsonify(textbookID=m['textbookID'],title=m['title'],catalogVersion=sum(json.loads(r['manifest'])['contentVersion'] for r in rows),chapters=chapters)

    @app.get('/v1/public/<release>/<name>')
    def resource(release,name):
        if len(release)!=32 or any(ch not in '0123456789abcdef' for ch in release) or name not in ('chapter.sqlite','manifest.json','signature'):
            abort(404)
        return send_from_directory(root()/release,name)
