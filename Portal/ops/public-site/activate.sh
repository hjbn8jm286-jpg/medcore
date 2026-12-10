#!/usr/bin/env bash
# First activation and later refreshes share the existing website release lock.
set -eEuo pipefail
umask 077
[[ "$1" =~ ^/var/tmp/medcore-public-portal\.[[:alnum:]]+$ ]]
cd "$1"
hold=$PWD
[[ -f preview-passed && ! -f active ]]
exec 9>/var/lock/medcore-web-release.lock
flock -n 9
c=medcore-caddy-1
site=/srv/medcore-public
cfg=$(cat config.path)
cfg_in_use=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/etc/caddy/Caddyfile"}}{{.Source}}{{end}}{{end}}' "$c")
[[ "$cfg" == "$cfg_in_use" && ! -L "$cfg" ]]
cmp -s "$cfg" original.Caddyfile
sha256sum --quiet -c stable.sha256
if [[ -e "$site/portal-current" || -L "$site/portal-current" ]]; then
    [[ -L "$site/portal-current" ]]
    readlink "$site/portal-current" > old.pointer
    if [[ -n "${PORTAL_EXPECT_CURRENT:-}" ]]; then [[ "$(cat old.pointer)" == "$PORTAL_EXPECT_CURRENT" ]]; fi
    grep -Eq '^\.portal-versions/[a-f0-9]{24}$' old.pointer
fi
if [[ -e "$site/portal-routes.caddy" ]]; then
    [[ -f "$site/portal-routes.caddy" && ! -L "$site/portal-routes.caddy" ]]
    cp -p "$site/portal-routes.caddy" old.routes
fi
digest=$(sha256sum payload/manifest.json | cut -c1-24)
version=".portal-versions/$digest"
asset=$(python3 -c "import json; print(json.load(open('payload/manifest.json'))['assets'])")
[[ "$asset" =~ ^portal-[0-9a-f]{16}$ ]]
mkdir -p -m755 "$site/.portal-versions"
[[ ! -L "$site/.portal-versions" && ! -L "$site/assets" ]]
immutable(){
 local source=$1 dest=$2 tmp
 if [[ -e "$dest" ]]; then
    [[ ! -L "$dest" ]] && diff -qr "$source" "$dest" >/dev/null
    return
 fi
 tmp=$(mktemp -d "$(dirname "$dest")/.public-stage.XXXXXXXX")
 cp -R "$source"/. "$tmp"/
 find "$tmp" -type d -exec chmod 755 {} +
 find "$tmp" -type f -exec chmod 644 {} +
 mv -T "$tmp" "$dest"
}
immutable payload/pages "$site/$version"
immutable "payload/assets/$asset" "$site/assets/$asset"
switch_link(){
 local tmp
 tmp=$(mktemp -d "$site/.pointer.XXXXXXXX")
 ln -s "$1" "$tmp/new"
 mv -Tf "$tmp/new" "$site/portal-current"
 rmdir "$tmp"
}
routefile(){
 local f
 f=$(mktemp "$site/.route.XXXXXXXX"); install -m644 "$1" "$f"; mv -Tf "$f" "$site/portal-routes.caddy"
}
# The container bind-mounts this individual file. Preserve the inode for future reloads.
persist(){
 python3 - "$cfg" "$1" <<'PY'
from pathlib import Path
import os,sys
with open(sys.argv[1], 'r+b',buffering=0) as f:
 data=Path(sys.argv[2]).read_bytes()
 if f.read()==data: sys.exit(0)
 f.seek(0); f.write(data); f.truncate(); os.fsync(f.fileno())
PY
}
refresh(){
 # The installed production Caddy has no admin listener; use its existing restart workflow.
 docker restart --time 12 "$c" >/dev/null || return 1
 for _ in {1..25}; do
   if curl -qfsS --noproxy '*' --max-time 4 --resolve getmedcore.com:443:127.0.0.1 https://getmedcore.com/ -o /dev/null 2>/dev/null &&
      curl -qfsS --noproxy '*' --max-time 4 --resolve api.getmedcore.com:443:127.0.0.1 https://api.getmedcore.com/healthz | grep -Eq '"status"[[:space:]]*:[[:space:]]*"ok"'; then return 0; fi
   sleep 1
 done
 return 1
}
static_only=0
if [[ -f old.pointer && -f old.routes ]] && cmp -s old.routes payload/routes.caddy && cmp -s original.Caddyfile candidate.Caddyfile; then
  static_only=1
fi
if [[ "${PORTAL_STATIC_ONLY:-0}" == 1 && "$static_only" != 1 ]]; then echo "Route configuration differs"; exit 1; fi
changed=0
rollback(){
 local rc=$?; trap - EXIT; set +e
 if ((rc!=0 && changed)); then
   rb=0
   if [[ -f old.pointer ]]; then switch_link "$(cat old.pointer)" || rb=1; else [[ ! -L "$site/portal-current" ]] || unlink "$site/portal-current" || rb=1; fi
   if (( ! static_only )); then
     if [[ -f old.routes ]]; then routefile old.routes || rb=1; else [[ ! -f "$site/portal-routes.caddy" ]] || unlink "$site/portal-routes.caddy" || rb=1; fi
     persist original.Caddyfile || rb=1
     refresh >rollback.log 2>&1 || rb=1
   fi
   echo "ROLLED_BACK=$rb"
 fi
 exit "$rc"
}
trap rollback EXIT
trap 'exit 130' HUP INT TERM
changed=1
if (( static_only )); then
 switch_link "$version"
 echo "STATIC_ONLY_SWITCH"
else
 routefile payload/routes.caddy
 switch_link "$version"
 container_candidate="/tmp/medcore-public-candidate-$digest.Caddyfile"
 docker cp candidate.Caddyfile "$c:$container_candidate" >/dev/null
 docker exec "$c" caddy validate --config "$container_candidate" --adapter caddyfile > validation.log 2>&1
 persist candidate.Caddyfile
 refresh > reload.log 2>&1
fi
python3 payload/verify.py payload/manifest.json --local-port 443
sha256sum --quiet -c stable.sha256
[[ "$(docker inspect -f '{{.Id}} {{.Image}} {{.State.Health.Status}}' medcore-api-1)" == "$(cat api.identity)" ]]
curl -q -fsS --noproxy '*' --resolve api.getmedcore.com:443:127.0.0.1 'https://api.getmedcore.com/healthz' | grep -Eq '"status"[[:space:]]*:[[:space:]]*"ok"'
touch active
trap - EXIT
echo "LIVE_PORTAL=$version"
echo "ROLLBACK_RECORD=$hold"
