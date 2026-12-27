"""Verify the packaged public routes against an HTTPS origin, optionally through loopback."""
import argparse
import hashlib
import json
import subprocess
from html.parser import HTMLParser
from pathlib import Path


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.hrefs = []
        self.forms = 0
        self.lang = None

    def handle_starttag(self, tag, attrs):
        attr = dict(attrs)
        if tag == "a": self.hrefs.append(attr.get("href", ""))
        if tag == "html": self.lang = attr.get("lang")
        if tag == "form": self.forms += 1


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("manifest", type=Path)
    p.add_argument("--local-port", type=int)
    p.add_argument("--cacert")
    args = p.parse_args()
    base = "https://getmedcore.com"
    flags = ["curl","-q","--retry","2","--connect-timeout","8","--max-time","35","-sS"]
    if args.local_port:
        base += f":{args.local_port}"
        flags += ["--noproxy","*","--resolve",f"getmedcore.com:{args.local_port}:127.0.0.1"]
    if args.cacert:
        flags += ["--cacert",args.cacert]

    def get(path):
        return subprocess.check_output(flags + ["-f",base+path])
    def status(path,method="HEAD",follow=False):
        opt = ["-I"] if method == "HEAD" else ["-X",method]
        if follow:
            opt = ["-L"] + opt
        return subprocess.check_output(flags + opt + ["-o","/dev/null","-w","%{http_code}",base+path],text=True)

    manifest = json.loads(args.manifest.read_text())
    for name, digest in manifest["files"].items():
        if name.startswith("pages/"):
            rel = name.removeprefix("pages/")
            path = "/" + (rel.removesuffix("index.html") if rel.endswith("/index.html") else rel.removesuffix(".html"))
        else:
            path = "/"+name
        data = get(path)
        assert hashlib.sha256(data).hexdigest()==digest, path
        if name.startswith("pages/") and name.endswith(".html"):
            dom = Page(); dom.feed(data.decode())
            lang = path.split("/")[1]
            assert f"/{lang}/privacy" in dom.hrefs, path
            assert dom.lang == ("zh-CN" if lang == "zh" else "en") and dom.forms == 0, path
            if path.endswith("/privacy"):
                assert "mailto:jueshiqinyin@qq.com" in dom.hrefs and "2026-12-27" in data.decode(), path
        if name.endswith(".woff2"):
            headers = subprocess.check_output(flags + ["-fI",base+path],text=True).lower()
            assert "content-type: font/woff2" in headers, path
    assert hashlib.sha256(get("/")).hexdigest() == manifest["files"]["pages/zh/index.html"]
    home_headers = subprocess.check_output(flags + ["-fI", base + "/"], text=True).lower()
    assert "strict-transport-security:" in home_headers, "missing HSTS"
    assert "x-content-type-options: nosniff" in home_headers, "missing nosniff"
    assert "referrer-policy:" in home_headers, "missing Referrer-Policy"
    assert "permissions-policy:" in home_headers, "missing Permissions-Policy"
    assert "x-frame-options: deny" in home_headers, "missing X-Frame-Options"
    assert "content-security-policy:" in home_headers, "missing CSP"
    assert "\nserver:" not in home_headers and not home_headers.startswith("server:"), "Server header exposed"
    robots_text = get("/robots.txt").decode()
    assert "/admin" not in robots_text and "/auth/" not in robots_text, "robots.txt exposes private paths"
    security_text = get("/.well-known/security.txt").decode()
    assert "Contact:" in security_text and "Expires:" in security_text, "invalid security.txt"
    for loc in ("/trust/privacy.html","/en/trust/privacy.html"):
        assert b"jueshiqinyin@qq.com" in get(loc)
    for loc in ("/zh/account","/en/admin","/v1/account/overview","/portal-current/zh/index.html","/index.html.bak-101413","/downloads/","/downloads.caddy"):
        assert status(loc) in {"401","403","404"}, loc
    for loc in ("/","/zh/privacy","/en/privacy","/downloads/MedCore-1.0.4-235.zip"):
        assert status(loc,"POST") in {"403","404","405"}, loc
    assert status("/privacy") in {"301","302","307","308"}
    for loc in ("/downloads/MedCore-1.0.4-235.zip","/downloads/MedCore-1.0.4-234.zip","/downloads/linux-native-update.json","/releases/macos/appcast.xml"):
        assert status(loc, follow=True) == "200", loc
    print(f"Verified HTTPS public page, asset and metadata digests ({len(manifest['files'])} files), privacy links, legacy policies, read-only methods, update channels and restricted paths.")


if __name__ == "__main__":
    main()
