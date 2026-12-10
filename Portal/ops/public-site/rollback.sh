#!/usr/bin/env bash
# Restore the preceding public pages during a separately requested rollback.
set -euo pipefail
umask 077
[[ "$1" =~ ^/var/tmp/medcore-public-portal\.[[:alnum:]]+$ ]]
cd "$1"
[[ -f active && ! -f rolled-back ]]
exec 9>/var/lock/medcore-web-release.lock
flock -n 9
site=/srv/medcore-public
digest=$(sha256sum payload/manifest.json | cut -c1-24)
[[ "$(readlink "$site/portal-current")" == ".portal-versions/$digest" ]]
cmp -s payload/routes.caddy "$site/portal-routes.caddy"
config=$(cat config.path)
[[ "$config" == "$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/etc/caddy/Caddyfile"}}{{.Source}}{{end}}{{end}}' medcore-caddy-1)" ]]
cmp -s "$config" candidate.Caddyfile
# A newer client release must not be discarded when reverting to a previous home page.
sha256sum --quiet -c stable.sha256
if [[ -f old.pointer ]]; then
  prev=$(cat old.pointer)
  [[ "$prev" =~ ^\.portal-versions/[0-9a-f]{24}$ && -d "$site/$prev" ]]
  tmp=$(mktemp -d "$site/.rollback.XXXXXXXX")
  ln -s "$prev" "$tmp/current"
  mv -Tf "$tmp/current" "$site/portal-current"
  rmdir "$tmp"
fi
if [[ -f old.routes ]]; then
  tmp=$(mktemp "$site/.route.XXXXXXXX")
  install -m644 old.routes "$tmp"
  mv -Tf "$tmp" "$site/portal-routes.caddy"
fi
python3 - "$config" <<'PY'
from pathlib import Path
import os,sys
with open(sys.argv[1],'r+b',buffering=0) as f:
 data=Path('original.Caddyfile').read_bytes()
 if f.read()!=data:
  f.seek(0); f.write(data); f.truncate(); os.fsync(f.fileno())
PY
docker exec medcore-caddy-1 caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
docker restart --time 12 medcore-caddy-1 >/dev/null
if [[ ! -f old.pointer ]]; then unlink "$site/portal-current"; fi
if [[ ! -f old.routes ]]; then unlink "$site/portal-routes.caddy"; fi
curl -qfsS --retry 8 --retry-connrefused --noproxy '*' --resolve getmedcore.com:443:127.0.0.1 'https://getmedcore.com/' >/dev/null
touch rolled-back
echo "PREVIOUS_PUBLIC_SITE_RESTORED"
