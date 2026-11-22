"""Read only packages referenced by the Mac installation, including native display corrections."""
import hashlib
import json
from pathlib import Path
import sqlite3


def opened(path):
    db = sqlite3.connect(path.as_uri() + '?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    db.execute('begin')
    return db


def export(store, root):
    corrections = (root / 'Resources/ReviewedPublicCorrections.json').read_bytes()
    digest = hashlib.sha256(corrections).hexdigest()
    if f'approvedSHA256 = "{digest}"' not in (root / 'Sources/MedCoreCore/PublicSameIDCorrection.swift').read_text():
        raise ValueError('勘误文件与 Mac 版不匹配')
    fixes = {(c['identity']['namespace'], c['identity']['localID']): c for c in json.loads(corrections)}
    fields = {'indices': 'answerIndices', 'text': 'answerText'}
    questions, points = [], []
    count = 0
    catalog = opened(store / 'private-v2.sqlite')
    for package in catalog.execute('select * from installed_packages order by package_id'):
        file = store / package['filename']
        if file.resolve().parent != store.resolve():
            raise ValueError('题包路径无效')
        db = opened(file)
        manifest = json.loads(package['manifest'])
        namespace = package['package_id']
        rows = db.execute('select * from questions order by id').fetchall()
        if len(rows) != manifest['questionCount']:
            raise ValueError(f'{namespace} 题数不一致')
        for row in rows:
            q = json.loads(row['payload'])
            for key in ('prompt','answer','kind','explanation','chapter','knowledge','difficulty'):
                q[key] = row[key]
            q.update(options=json.loads(row['options']), textbook=package['title'], id=f"{namespace}:{row['id']}")
            identity = dict(namespace=namespace, localID=row['id'], textbook=q['textbook'], kind=q['kind'],
                            chapter=q['chapter'], knowledge=q['knowledge'],
                            developmentOnly=bool(manifest.get('originDevelopmentOnly',manifest.get('developmentOnly'))))
            if q.get('catalogEditionID'):
                identity['edition'] = q['catalogEditionID']
            fix = fixes.get((namespace,row['id']))
            keys = ('prompt','options','answer','indices','text','explanation','scoringPoints','sourceReference')
            if fix and identity == fix['identity'] and all(q.get(fields.get(k,k)) == fix['before'].get(k) for k in keys):
                for k in keys:
                    q[fields.get(k,k)] = fix['after'].get(k)
                q.pop('translations',None)
                count += 1
            q['answerIndices'] = sorted(q.get('answerIndices') or ([q['answer']] if q['answer'] >= 0 else []))
            questions.append(q)
        if db.execute("select 1 from sqlite_master where name='knowledge_points'").fetchone():
            for k in db.execute('select title,chapter,body from knowledge_points order by id'):
                points.append(dict(k, textbook=package['title']))
        db.close()
    catalog.close()
    if not questions:
        raise ValueError('Mac 资料库没有已安装的公共题目')
    print(f'{len(questions)} 道题，{len(points)} 个知识点，{count} 条显示勘误')
    return questions, points
