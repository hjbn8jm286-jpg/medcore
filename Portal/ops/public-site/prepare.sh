#!/usr/bin/env bash
# Run on the website host with a verified export tar on stdin. Only the candidate listens on loopback.
set -euo pipefail
umask 077
site=/srv/medcore-public
hold=$(mktemp -d /var/tmp/medcore-public-portal.XXXXXXXX)
echo "CANDIDATE=$hold"
cd "$hold"
cat > candidate.tar
[[ "$1" =~ ^[0-9a-f]{64}$ ]]
echo "$1  candidate.tar" | sha256sum -c -
mkdir payload root
tar --no-same-owner --no-same-permissions -xf candidate.tar -C payload
python3 - <<'PY'
import json,hashlib
from pathlib import Path
pack=Path('payload')
rows=json.loads((pack/'manifest.json').read_text())
assert set(rows['files'])=={f.relative_to(pack).as_posix() for d in ('pages','assets') for f in (pack/d).rglob('*') if f.is_file()}
assert not any(f.is_symlink() for f in pack.rglob('*'))
for name,want in rows['files'].items():
 p=pack/name
 assert p.resolve().is_relative_to(pack.resolve()) and p.is_file() and hashlib.sha256(p.read_bytes()).hexdigest()==want, name
PY
c=medcore-caddy-1
config=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/etc/caddy/Caddyfile"}}{{.Source}}{{end}}{{end}}' "$c")
[[ -f "$config" && ! -L "$config" ]]
echo "$config" > config.path
cp -p "$config" original.Caddyfile
sha256sum "$site/index.html" "$site/downloads.caddy" "$site/releases/macos/appcast.xml" "$site/releases/macos-legacy/latest.json" "$site/trust/privacy.html" "$site/en/trust/privacy.html" > stable.sha256
docker inspect -f '{{.Id}} {{.Image}} {{.State.Health.Status}}' medcore-api-1 > api.identity
grep -q ' healthy$' api.identity
cp -r payload/assets root/assets
cp -r payload/pages root/portal-current
mkdir -p root/downloads root/releases root/en
cp -r "$site/trust" root/
cp -r "$site/en/trust" root/en/
cp "$site/downloads.caddy" root/downloads.caddy
cp payload/routes.caddy root/portal-routes.caddy
python3 - <<'PY'
from pathlib import Path
import re
s=Path('original.Caddyfile').read_text()
# Match the apex host at line start so www.getmedcore.com is not treated as the website block.
apex=re.search(r'(?m)^getmedcore\.com \{\n', s)
assert apex, 'missing getmedcore.com site block'
start=apex.start()
prefix,website=s[:start],s[start:]
old="""    @homepage {
        method GET HEAD
        path /
    }
    handle @homepage {
        rewrite * /index.html
        file_server
    }"""
inc="    import /srv/medcore-public/portal-routes.caddy"
if old in website:
 assert website.count(old)==1
 website=website.replace(old,inc)
else: assert website.count(inc)==1
Path('candidate.Caddyfile').write_text(prefix+website)
# Exercise exactly this site's actual handlers, access list and assets in an isolated Caddy.
preview=re.sub(r'(?m)^getmedcore\.com \{\n','https://getmedcore.com:8443 {\n    tls /preview/cert.pem /preview/key.pem\n',website,count=1)
assert preview!=website
# Isolated preview only binds the apex host; drop the www redirect so Caddy does not request a public certificate.
preview=re.sub(r'(?m)^www\.getmedcore\.com \{\n(?:[ \t].*\n)*\}\n?','',preview)
assert 'www.getmedcore.com' not in preview
Path('preview.Caddyfile').write_text('{\n    admin off\n    auto_https disable_redirects\n}\n'+preview)
PY
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=getmedcore.com -addext 'subjectAltName=DNS:getmedcore.com' -keyout key.pem -out cert.pem >/dev/null 2>&1
img=$(docker inspect -f '{{.Image}}' "$c")
testbox=$(docker run --pull never --rm -d -p 127.0.0.1::8443  -v "$hold/root:/srv/medcore-public:ro" -v "$site/downloads:/srv/medcore-public/downloads:ro" -v "$site/releases:/srv/medcore-public/releases:ro"  -v "$hold/preview.Caddyfile:/preview/Caddyfile:ro" -v "$hold/key.pem:/preview/key.pem:ro" -v "$hold/cert.pem:/preview/cert.pem:ro" "$img" caddy run --config /preview/Caddyfile --adapter caddyfile)
stoppreview(){ docker rm -f "$testbox" >/dev/null 2>&1 || true; }
trap stoppreview EXIT
port=$(docker port "$testbox" 8443/tcp | sed -n 's/^127\.0\.0\.1://p')
[[ "$port" =~ ^[0-9]+$ ]]
for _ in {1..15}; do
 if curl -qfsS --noproxy '*' --resolve "getmedcore.com:$port:127.0.0.1" --cacert cert.pem "https://getmedcore.com:$port/" -o /dev/null 2>/dev/null; then break; fi
 sleep 1
done
python3 payload/verify.py payload/manifest.json --local-port "$port" --cacert cert.pem
touch preview-passed
echo "HTTPS_PREVIEW_PASSED=$hold"
