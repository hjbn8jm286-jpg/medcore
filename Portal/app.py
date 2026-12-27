"""MedCore public website. Run separately from the existing identity service."""

import base64
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import time
from contextlib import contextmanager
from datetime import date, datetime, timezone
from pathlib import Path
from urllib.parse import urlencode, urlsplit

import httpx
from cryptography.fernet import Fernet, InvalidToken
from flask import (
    Flask,
    abort,
    flash,
    g,
    redirect,
    render_template,
    request,
    send_from_directory,
    session,
)
from werkzeug.exceptions import HTTPException

from content import INTRO, PAGES, SECTIONS

HERE = Path(__file__).resolve().parent
DEPLOY = HERE.parent / "Server/deploy"
SCHEMA = """
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS requests(id INTEGER PRIMARY KEY, owner TEXT NOT NULL, kind TEXT NOT NULL,
 body TEXT NOT NULL,state TEXT NOT NULL DEFAULT 'new',created INTEGER NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS pending_deletion ON requests(owner) WHERE kind='deletion' AND state!='closed';
CREATE TABLE IF NOT EXISTS releases(build INTEGER PRIMARY KEY,visible INTEGER NOT NULL,zh TEXT NOT NULL,en TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS audit(id INTEGER PRIMARY KEY,actor TEXT NOT NULL,action TEXT NOT NULL,
 target TEXT NOT NULL,created INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS errors(id INTEGER PRIMARY KEY,source TEXT NOT NULL,status INTEGER NOT NULL,last INTEGER NOT NULL,
 count INTEGER NOT NULL,UNIQUE(source,status));
CREATE TABLE IF NOT EXISTS flows(state TEXT PRIMARY KEY,browser TEXT NOT NULL,nonce TEXT NOT NULL,lang TEXT NOT NULL,expires INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS labels(owner TEXT NOT NULL,id TEXT NOT NULL,label TEXT NOT NULL,PRIMARY KEY(owner,id));
"""


def checked_size(directory, name, row):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9.\-]+", name):
        raise ValueError("Invalid archive name")
    file = directory / name
    if not file.is_file() or file.is_symlink():
        raise ValueError("Missing verified archive: " + name)
    size = file.stat().st_size
    if "bytes" in row and size != row["bytes"]:
        raise ValueError("Archive size mismatch: " + name)
    with file.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != row["sha256"]:
            raise ValueError("Archive checksum mismatch: " + name)
    return size


def read_platforms(path, directory):
    platforms = json.loads(path.read_text())
    names = set()
    for key, platform in platforms.items():
        if key not in ("windows", "linux") or not platform["packages"]:
            raise ValueError("Unsupported platform release")
        for package in platform["packages"]:
            name = package["name"]
            if name in names or package["arch"] not in ("x64", "arm64"):
                raise ValueError("Invalid platform package")
            names.add(name)
            checked_size(directory, name, package)
    return platforms


def read_catalog(path, directory):
    rows = json.loads(path.read_text())
    catalog = {}
    for r in rows:
        v, b, arch, fmt = (
            r[k] for k in ("version", "build", "architectures", "format")
        )
        if (
            not re.fullmatch(r"\d+(\.\d+){1,3}", v)
            or type(b) is not int
            or b < 1
            or b in catalog
        ):
            raise ValueError("Invalid release identity")
        if arch not in ("universal", "arm64") or fmt not in ("zip", "tar.xz"):
            raise ValueError("Unsupported archive")
        if type(r.get("public", True)) is not bool:
            raise ValueError("Invalid release visibility")
        date.fromisoformat(r["published"])
        storage_name = f"MedCore-{v}-{b}-{arch}.{fmt}"
        name = storage_name
        if "url" in r:
            official = f"MedCore-{v}-{b}.{fmt}"
            allowed = {
                f"{prefix}/{n}": n
                for prefix in ("https://getmedcore.com/downloads", "https://dl.getmedcore.com")
                for n in (official, storage_name)
            }
            if r["url"] not in allowed:
                raise ValueError("Unexpected public download URL")
            name = allowed[r["url"]]
        # Older staging checkouts stored ZIPs with an architecture suffix.
        file_name = name if (directory / name).exists() else storage_name
        catalog[b] = dict(
            r,
            name=name,
            alias=storage_name,
            file_name=file_name,
            size=checked_size(directory, file_name, r),
            zh=r["notes"],
            en=r["notes_en"],
            visible=bool(r.get("public", True)),
        )
    return catalog


class ServiceError(Exception):
    def __init__(self, status):
        self.status = status


def create_app():
    app = Flask(__name__, static_folder="assets", static_url_path="/assets")
    key_file = os.getenv("PORTAL_SECRET_FILE")
    key = (
        Path(key_file).read_text().strip() if key_file else os.environ["PORTAL_SECRET"]
    )
    if len(key) < 40:
        raise RuntimeError(
            "Set a stable, random PORTAL_SECRET of at least 40 characters"
        )
    origin = os.environ["PORTAL_ORIGIN"].rstrip("/")
    api_base = os.environ["PORTAL_API"].rstrip("/")
    u = urlsplit(origin)
    if u.scheme != "https" and not (
        u.scheme == "http" and u.hostname in {"localhost", "127.0.0.1", "::1"}
    ):
        raise ValueError("A public portal requires HTTPS")
    app.config.update(
        SECRET_KEY=key,
        MAX_CONTENT_LENGTH=16384,
        SESSION_COOKIE_NAME="medcore_site",
        SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_SECURE=u.scheme == "https",
        SESSION_COOKIE_SAMESITE="Lax",
        PERMANENT_SESSION_LIFETIME=28800,
    )
    cipher = Fernet(
        base64.urlsafe_b64encode(
            hashlib.sha256(("portal-token:" + key).encode()).digest()
        )
    )
    path = Path(os.environ["PORTAL_DB"])
    path.parent.mkdir(parents=True, exist_ok=True)
    apple_client = os.getenv("MEDCORE_APPLE_WEB_CLIENT", "app.medcore.web")
    apple_callback = os.getenv(
        "MEDCORE_APPLE_WEB_CALLBACK",
        "https://api.getmedcore.com/v1/auth/apple/web/callback",
    )
    if urlsplit(apple_callback).scheme != "https":
        raise ValueError("Apple callback requires HTTPS")
    directory = Path(
        os.environ.get("PORTAL_DOWNLOADS", DEPLOY / "public-mac/downloads")
    ).resolve()
    manifest = Path(os.environ.get("PORTAL_RELEASES", HERE / "ops/stage-releases.json"))
    catalog = read_catalog(manifest, directory)
    platform_path = manifest.with_name("platform-releases.json")
    platforms = read_platforms(platform_path, directory) if platform_path.exists() else {}
    platform_files = {p["name"]: p for platform in platforms.values() for p in platform["packages"]}
    for release in catalog.values():
        if {release["name"], release["alias"]} & platform_files.keys():
            raise ValueError("A platform package conflicts with a Mac release")

    admins = set(os.environ.get("PORTAL_ADMIN_IDS", "").split(",")) - {""}
    with sqlite3.connect(path) as con:
        con.executescript(SCHEMA)
    path.chmod(0o600)

    def db():
        if "portal_db" not in g:
            g.portal_db = sqlite3.connect(path, timeout=8)
            g.portal_db.row_factory = sqlite3.Row
        return g.portal_db

    @app.teardown_appcontext
    def close(_):
        if "portal_db" in g:
            g.portal_db.close()

    @contextmanager
    def write():
        con = db()
        with con:
            con.execute("BEGIN IMMEDIATE")
            yield con

    def event(con, actor, action, target):
        con.execute(
            "INSERT INTO audit(actor,action,target,created) VALUES(?,?,?,?)",
            (actor, action, str(target), int(time.time())),
        )

    def failstat(source, status):
        with write() as con:
            con.execute(
                """INSERT INTO errors(source,status,count,last) VALUES(?,?,1,?)
                        ON CONFLICT(source,status) DO UPDATE SET count=count+1,last=excluded.last""",
                (source, status, int(time.time())),
            )

    def api(route, body=None, auth=False):
        headers = {}
        if auth:
            if not session.get("token"):
                raise ServiceError(401)
            try:
                headers["Authorization"] = (
                    "Bearer " + cipher.decrypt(session["token"].encode()).decode()
                )
            except InvalidToken:
                raise ServiceError(401)
        try:
            with httpx.Client(base_url=api_base, timeout=12, trust_env=False) as client:
                resp = client.request(
                    "POST" if body is not None else "GET",
                    route,
                    json=body,
                    headers=headers,
                )
        except httpx.RequestError:
            failstat("account-service", 503)
            raise ServiceError(503)
        if resp.status_code >= 400:
            if resp.status_code >= 500:
                failstat("account-service", resp.status_code)
            raise ServiceError(resp.status_code)
        return resp.json() if resp.content else {}

    def tr(zh, en):
        return en if g.lang == "en" else zh

    def stamp(ts):
        return datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%d %H:%M UTC")

    def csrf():
        if "csrf" not in session:
            session["csrf"] = secrets.token_urlsafe(32)
        return session["csrf"]

    def guard():
        expected = session.get("csrf", "")
        if not expected or not hmac.compare_digest(
            expected.encode(), request.form.get("csrf", "").encode()
        ):
            abort(403)
        if request.headers.get("Origin") and request.headers["Origin"] != origin:
            abort(403)

    def profile():
        return api("/v1/auth/methods", auth=True)

    def require_admin():
        who = profile()
        if who["userID"] not in admins:
            abort(403)
        return who["userID"]

    def release_list(published=True):
        changes = {r["build"]: r for r in db().execute("SELECT * FROM releases")}
        result = []
        for build in sorted(catalog, reverse=True):
            row = catalog[build].copy()
            if build in changes:
                row.update(dict(changes[build]))
            if not published or row["visible"]:
                result.append(row)
        return result

    def login_user(info):
        session.clear()
        session.permanent = True
        session["token"] = cipher.encrypt(info["accessToken"].encode()).decode()
        csrf()
        try:
            overview = api("/v1/account/overview", auth=True)
        except ServiceError:
            return
        current = next((i for i in overview["sessions"] if i["current"]), None)
        if current:
            ua = request.user_agent.string
            device = next(
                (
                    n
                    for pattern, n in [
                        ("iPad", "iPad"),
                        ("iPhone", "iPhone"),
                        ("Android", "Android"),
                        ("Macintosh", "Mac"),
                        ("Windows", "Windows"),
                        ("Linux", "Linux"),
                    ]
                    if pattern in ua
                ),
                "Web",
            )
            with write() as con:
                con.execute(
                    "INSERT OR REPLACE INTO labels VALUES(?,?,?)",
                    (info["userID"], current["id"], device),
                )

    def url(page="home", lang=None):
        return f"/{lang or g.lang}/" + ("" if page == "home" else page)

    @app.before_request
    def setup():
        segment = request.path.strip("/").split("/")[0]
        g.lang = segment if segment in ("zh", "en") else "zh"

    @app.after_request
    def protect(r):
        r.headers["X-Content-Type-Options"] = "nosniff"
        r.headers["X-Frame-Options"] = "DENY"
        r.headers["Permissions-Policy"] = "camera=(), microphone=(), geolocation=()"
        r.headers["Referrer-Policy"] = (
            "no-referrer" if request.path == "/auth/apple/finish" else "same-origin"
        )
        r.headers["Content-Security-Policy"] = (
            "default-src 'self'; img-src 'self'; style-src 'self'; script-src 'self'; frame-ancestors 'none'; form-action 'self' https://appleid.apple.com; base-uri 'none'; object-src 'none'"
        )
        r.headers["Cross-Origin-Opener-Policy"] = "same-origin"
        r.headers["Cross-Origin-Resource-Policy"] = "same-origin"
        if request.path.startswith("/auth/") or request.path.endswith(("/admin", "/account")):
            r.headers["X-Robots-Tag"] = "noindex, nofollow"
        if not request.path.startswith(("/assets/", "/downloads/")):
            r.headers["Cache-Control"] = "private, no-store"
        if u.scheme == "https":
            r.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains; preload"
        return r

    download_origin = os.getenv("PORTAL_DOWNLOAD_ORIGIN", "").rstrip("/")
    if download_origin:
        du = urlsplit(download_origin)
        if du.scheme != "https" or du.netloc not in {"getmedcore.com", "dl.getmedcore.com"}:
            raise ValueError("Unsupported PORTAL_DOWNLOAD_ORIGIN")

    def download_url(name):
        return f"{download_origin}/{name}" if download_origin else f"/downloads/{name}"

    local_review = os.getenv("PORTAL_LOCAL_REVIEW") == "1"
    app.jinja_env.globals.update(
        local_review=local_review,
        t=tr,
        url=url,
        download_url=download_url,
        csrf=csrf,
        stamp=stamp,
        P=PAGES,
        states={
            "new": ("已收到", "Received"),
            "reviewing": ("审核中", "In review"),
            "closed": ("已关闭", "Closed"),
        },
    )

    def view(page, status=200, **kw):
        g.page = page
        return render_template(
            "page.html",
            page=page,
            lang=g.lang,
            intro=INTRO[page],
            sections=SECTIONS.get(page, []),
            origin=origin,
            **kw,
        ), status

    @app.get("/")
    def root():
        selected = request.accept_languages.best_match(["zh", "en"]) or "zh"
        return redirect(url(lang=selected), 302)

    @app.get("/healthz")
    def health():
        db().execute("SELECT 1").fetchone()
        return {"status": "ok"}

    @app.get("/robots.txt")
    def robots():
        from flask import Response

        return Response(
            "User-agent: *\nAllow: /\nSitemap: "
            + origin
            + "/sitemap.xml\n",
            mimetype="text/plain",
        )

    @app.get("/.well-known/security.txt")
    def security_txt():
        from flask import Response

        return Response(
            "Contact: mailto:jueshiqinyin@qq.com\n"
            "Expires: 2027-12-31T23:59:59.000Z\n"
            "Preferred-Languages: zh, en\n"
            f"Policy: {origin}/zh/privacy\n"
            f"Canonical: {origin}/.well-known/security.txt\n",
            mimetype="text/plain; charset=utf-8",
        )

    @app.get("/sitemap.xml")
    def sitemap():
        from flask import Response
        from xml.sax.saxutils import escape

        urls = (
            origin + url(p, locale)
            for locale in ("zh", "en")
            for p in PAGES
            if p not in ("account", "admin")
        )
        return Response(
            '<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
            + "".join("<url><loc>" + escape(v) + "</loc></url>" for v in urls)
            + "</urlset>",
            mimetype="application/xml",
        )

    @app.get("/downloads/<name>")
    def download(name):
        row = next((r for r in release_list() if name in (r["name"], r["alias"])), None)
        if row is None:
            row = platform_files.get(name)
        if row is None:
            abort(404)
        return send_from_directory(
            directory,
            row.get("file_name", name),
            download_name=name,
            as_attachment=True,
            conditional=True,
            etag=row["sha256"],
            max_age=0,
        )

    @app.get("/<lang>/", defaults={"page": "home"})
    @app.get("/<lang>/<page>")
    def page_view(lang, page):
        if lang not in ("zh", "en") or page not in PAGES:
            abort(404)
        kw = {}
        if page in ("home", "download", "changelog"):
            kw["releases"] = release_list()
            kw["platforms"] = platforms
        if page == "account" and session.get("token"):
            try:
                kw["who"] = profile()
                try:
                    kw["overview"] = api("/v1/account/overview", auth=True)
                except ServiceError as err:
                    if err.status == 401:
                        raise
                    kw["overview_missing"] = True
                uid = kw["who"]["userID"]
                kw["labels"] = {
                    r[0]: r[1]
                    for r in db().execute(
                        "SELECT id,label FROM labels WHERE owner=?", (uid,)
                    )
                }
                kw["requests"] = (
                    db()
                    .execute(
                        "SELECT * FROM requests WHERE owner=? ORDER BY id DESC LIMIT 50",
                        (uid,),
                    )
                    .fetchall()
                )
                kw["is_admin"] = uid in admins
            except ServiceError as err:
                if err.status != 401:
                    raise
                session.clear()
                flash(
                    tr(
                        "登录已过期，请重新登录。",
                        "Your session expired. Please sign in again.",
                    )
                )
                kw = {}
        if page == "admin":
            if not session.get("token"):
                return redirect(url("account"))
            require_admin()
            try:
                kw["api_ok"] = api("/healthz").get("status") == "ok"
            except ServiceError:
                kw["api_ok"] = False
            kw.update(
                releases=release_list(False),
                requests=db()
                .execute("SELECT * FROM requests ORDER BY id DESC LIMIT 100")
                .fetchall(),
                audits=db()
                .execute("SELECT * FROM audit ORDER BY id DESC LIMIT 100")
                .fetchall(),
                errors=db()
                .execute("SELECT * FROM errors ORDER BY last DESC LIMIT 30")
                .fetchall(),
            )
        return view(page, **kw)

    @app.post("/<lang>/action/<action>")
    def action_view(lang, action):
        if lang not in ("zh", "en"):
            abort(404)
        guard()
        if local_review and action in ("apple", "send-code", "login-code"):
            abort(503)
        f = request.form
        home = "account"
        if action in ("login", "login-code", "send-code"):
            endpoint = {
                "login": "password",
                "login-code": "code",
                "send-code": "code/request",
            }[action]
            data = {"email": f.get("email", "")}
            if action == "login":
                data["password"] = f.get("password", "")
            if action == "login-code":
                data["code"] = f.get("code", "")
            result = api("/v1/auth/email/" + endpoint, data)
            if action == "send-code":
                flash(
                    tr(
                        "请查看邮箱中的验证码。",
                        "Check your inbox for the verification code.",
                    )
                )
            else:
                login_user(result)
        elif action == "apple":
            state = "site." + secrets.token_urlsafe(32)
            nonce = secrets.token_urlsafe(32)
            with write() as con:
                con.execute("DELETE FROM flows WHERE expires<=?", (time.time(),))
                con.execute(
                    "INSERT INTO flows VALUES(?,?,?,?,?)",
                    (state, csrf(), nonce, lang, int(time.time()) + 600),
                )
            query = urlencode(
                dict(
                    client_id=apple_client,
                    redirect_uri=apple_callback,
                    response_type="code",
                    response_mode="form_post",
                    state=state,
                    nonce=hashlib.sha256(nonce.encode()).hexdigest(),
                )
            )
            return redirect("https://appleid.apple.com/auth/authorize?" + query, 303)
        elif action == "logout":
            try:
                api("/v1/auth/logout", {}, auth=True)
            except ServiceError as err:
                if err.status != 401:
                    raise
            session.clear()
        elif action == "revoke":
            api("/v1/account/sessions/revoke", {"id": f.get("id", "")}, auth=True)
            flash(tr("所选登录会话已结束。", "The selected session has ended."))
        elif action == "export":
            uid = profile()["userID"]
            result = api(
                "/v1/account/export",
                dict(userID=uid, cursor=f.get("cursor", ""), limit=100),
                auth=True,
            )
            # Stream the server's bounded pages as NDJSON. An interrupted stream has no end marker.
            from flask import Response, stream_with_context

            def chunks():
                batch = result
                yield (
                    json.dumps(
                        {
                            "type": "profile",
                            "profile": batch["profile"],
                            "userID": uid,
                            "files": {
                                k: v
                                for k, v in batch.items()
                                if k
                                not in {
                                    "profile",
                                    "userID",
                                    "records",
                                    "hasMore",
                                    "cursor",
                                }
                            },
                        },
                        ensure_ascii=False,
                    )
                    + "\n"
                )
                while True:
                    for record in batch["records"]:
                        yield (
                            json.dumps(
                                {"type": "record", "record": record}, ensure_ascii=False
                            )
                            + "\n"
                        )
                    if not batch["hasMore"]:
                        break
                    batch = api(
                        "/v1/account/export",
                        dict(userID=uid, cursor=batch["cursor"], limit=100),
                        auth=True,
                    )
                yield '{"type":"end"}\n'

            return Response(
                stream_with_context(chunks()),
                mimetype="application/x-ndjson",
                headers={
                    "Content-Disposition": "attachment; filename=MedCore-export.ndjson"
                },
            )
        elif action in ("feedback", "deletion"):
            uid = profile()["userID"]
            msg = f.get("message", "").strip()
            if action == "feedback" and not 1 <= len(msg) <= 2000:
                abort(400)
            with write() as con:
                if (
                    action == "feedback"
                    and con.execute(
                        "SELECT count(*) FROM requests WHERE owner=? AND created>?",
                        (uid, time.time() - 3600),
                    ).fetchone()[0]
                    >= 12
                ):
                    abort(429)
                cur = con.execute(
                    "INSERT OR IGNORE INTO requests(owner,kind,body,created) VALUES(?,?,?,?)",
                    (uid, action, msg[:2000], int(time.time())),
                )
                if cur.rowcount:
                    event(con, uid, action, cur.lastrowid)
            flash(
                tr(
                    "请求已保存，可在账户中心查看进度。",
                    "Request saved. Track it in your account.",
                )
            )
        elif action in ("release", "review"):
            uid = require_admin()
            home = "admin"
            with write() as con:
                if action == "release":
                    b = f.get("build", type=int)
                    zh = f.get("notes_zh", "").strip()
                    en = f.get("notes_en", "").strip()
                    if (
                        b not in catalog
                        or f.get("visible") not in ("0", "1")
                        or not all(0 < len(x) <= 2000 for x in (zh, en))
                    ):
                        abort(400)
                    con.execute(
                        "INSERT OR REPLACE INTO releases VALUES(?,?,?,?)",
                        (b, int(f["visible"]), zh, en),
                    )
                    event(con, uid, "publish" if f["visible"] == "1" else "withdraw", b)
                else:
                    rid = f.get("id", type=int)
                    state = f.get("status", "")
                    if state not in ("new", "reviewing", "closed"):
                        abort(400)
                    if not con.execute(
                        "UPDATE requests SET state=? WHERE id=?", (state, rid)
                    ).rowcount:
                        abort(404)
                    event(con, uid, "request." + state, rid)
            flash(tr("更改已保存。", "Changes saved."))
        else:
            abort(404)
        return redirect(url(home), 303)

    @app.get("/auth/apple/finish")
    def finish():
        state = request.args.get("state", "")
        with write() as con:
            flow = con.execute(
                "SELECT * FROM flows WHERE state=? AND expires>?", (state, time.time())
            ).fetchone()
            if not flow or not hmac.compare_digest(
                flow["browser"], session.get("csrf", "")
            ):
                abort(400)
            con.execute("DELETE FROM flows WHERE state=?", (state,))
        g.lang = flow["lang"]
        if request.args.get("error"):
            flash(tr("Apple 授权已取消。", "Apple authorization was canceled."))
        else:
            code = request.args.get("code", "")
            if not 0 < len(code) <= 2048:
                abort(400)
            login_user(
                api(
                    "/v1/auth/apple",
                    dict(flow="web", authorizationCode=code, nonce=flow["nonce"]),
                )
            )
        return redirect(url("account"), 303)

    @app.errorhandler(ServiceError)
    def upstream(err):
        message = {
            401: tr(
                "凭据无效或验证已过期。请重新登录。",
                "Credentials were rejected or expired. Please sign in again.",
            ),
            429: tr(
                "请求过于频繁，请稍后重试。", "Too many attempts. Try again later."
            ),
        }.get(
            err.status,
            tr(
                "账号服务暂时无法完成这项操作。",
                "The account service could not complete this operation.",
            ),
        )
        status = err.status if err.status in (400, 401, 403, 409, 429) else 503
        return view("account", status, error=message)

    @app.errorhandler(HTTPException)
    def http_error(err):
        return render_template(
            "error.html", lang=g.lang, page="help", origin=origin, status=err.code
        ), err.code

    @app.errorhandler(500)
    def internal(err):
        failstat("portal", 500)
        return render_template(
            "error.html", lang=g.lang, page="help", origin=origin, status=500
        ), 500

    return app


if __name__ == "__main__":
    import logging

    logging.getLogger(
        "werkzeug"
    ).disabled = True  # Callback URLs can contain a one-time authorization code.
    create_app().run(
        host="127.0.0.1", port=int(os.getenv("PORTAL_PORT", "51840")), debug=False
    )
