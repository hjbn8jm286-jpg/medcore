"""Build the public bilingual site from the application templates and verified release catalog."""
import argparse
import hashlib
import json
import os
import re
import secrets
import sys
import tempfile
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlsplit

PORTAL = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(PORTAL))
ORIGIN = "https://getmedcore.com"
PAGES = ("", "features", "textbooks", "practice", "ai", "download", "changelog", "roadmap", "help", "privacy", "terms")
ROUTES = {f"/{lang}/{page}" for lang in ("zh", "en") for page in PAGES}


ALLOWED_EXTERNAL_LINK_HOSTS = {"api.getmedcore.com", "creem.io", "dl.getmedcore.com"}


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = set()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "form":
            raise ValueError("Private form in the public site")
        for key in ("src", "href"):
            if attrs.get(key):
                self.links.add((tag, key, attrs[key]))


def main(output):
    from app import create_app  # Use the same templates and release validation as the preview.

    if output.exists():
        raise ValueError("Choose a new output directory")
    html = {}
    assets = set()
    with tempfile.TemporaryDirectory() as tmp:
        os.environ.update(PORTAL_SECRET=secrets.token_urlsafe(48), PORTAL_ORIGIN=ORIGIN,
                          PORTAL_API="http://127.0.0.1:1", PORTAL_DB=str(Path(tmp) / "site.sqlite"))
        os.environ.pop("PORTAL_SECRET_FILE", None)
        app = create_app()
        app.jinja_env.globals["public_portal_only"] = True
        with app.test_client() as client:
            for route in sorted(ROUTES):
                res = client.get(route, base_url=ORIGIN)
                if res.status_code != 200:
                    raise ValueError(route)
                page = res.get_data(as_text=True)
                links = Links()
                links.feed(page)
                for tag, attr_name, ref in links.links:
                    path = urlsplit(ref)
                    if path.netloc and path.netloc != "getmedcore.com":
                        if tag == "a" and attr_name == "href" and path.scheme == "https" and path.netloc in ALLOWED_EXTERNAL_LINK_HOSTS:
                            continue
                        raise ValueError(f"Unexpected off-site reference: {ref}")
                    if path.path.startswith("/assets/"):
                        assets.add(path.path.removeprefix("/assets/"))
                    elif path.scheme != "mailto" and path.path and path.path not in ROUTES and not path.path.startswith("/downloads/"):
                        raise ValueError(f"Unexpected public reference: {ref}")
                if 'name="robots" content="noindex' in page or '127.0.0.1:' in page:
                    raise ValueError(f"Preview metadata in {route}")
                html[route] = page
            metadata = {name: client.get("/"+name, base_url=ORIGIN).data for name in ("robots.txt","sitemap.xml",".well-known/security.txt")}
    # Include font files referenced by the stylesheets. Only the referenced assets are shipped.
    for name in tuple(assets):
        if name.endswith(".css"):
            css = (PORTAL / "assets" / name).read_text()
            for url in re.findall(r"""url\(\s*['"]?([^'")\s]+)""", css):
                if url.startswith("/assets/"):
                    assets.add(url.removeprefix("/assets/"))
                elif ":" not in url and not url.startswith("/"):
                    assets.add(str(Path(name).parent / url))
                else:
                    raise ValueError("Unexpected external style resource")
    font_dir = PORTAL / "assets" / "fonts"
    if any(name.endswith((".woff", ".woff2")) for name in assets) and font_dir.is_dir():
        for license_path in font_dir.rglob("*.txt"):
            if re.search(r"(?:^|[-_.])(ofl|license|copyright)(?:[-_.]|$)", license_path.name, re.IGNORECASE):
                assets.add(license_path.relative_to(PORTAL / "assets").as_posix())
    validated = {}
    for name in sorted(assets):
        path = PORTAL / "assets" / name
        if not re.fullmatch(r"(?:[\w-]+/)*[\w.-]+\.(?:css|js|svg|webp|jpg|png|woff2?|txt)", name) or not path.is_file() or path.is_symlink():
            raise ValueError(f"Invalid public asset: {name}")
        validated[name] = path.read_bytes()
    digest = hashlib.sha256()
    for name, data in validated.items():
        digest.update(name.encode()+b"\0"+hashlib.sha256(data).digest())
    asset_set = "portal-"+digest.hexdigest()[:16]
    dest = output / "assets" / asset_set
    for name, data in validated.items():
        f = dest / name
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_bytes(data.replace(b"/assets/", f"/assets/{asset_set}/".encode()) if name.endswith(".css") else data)
    for route, page in html.items():
        p = output / "pages" / ((route.lstrip("/")+"index.html") if route.endswith("/") else (route.lstrip("/")+".html"))
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(page.replace("/assets/", f"/assets/{asset_set}/"), encoding="utf-8")
    for name,data in metadata.items():
        target = output / "pages" / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    verify_files = {p.relative_to(output).as_posix():hashlib.sha256(p.read_bytes()).hexdigest()
                    for p in sorted(output.rglob("*")) if p.is_file()}
    (output/"manifest.json").write_text(json.dumps(dict(assets=asset_set,files=verify_files),indent=2)+"\n")
    print(f"{len(html)} public pages, {len(validated)} assets in {asset_set}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    main(parser.parse_args().output)
