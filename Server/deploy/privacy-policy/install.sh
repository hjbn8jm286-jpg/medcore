#!/usr/bin/env bash
# Deploy confirmed pages only. Run as the website operator on the origin.
set -Eeuo pipefail
umask 077
stage=$1
site=/srv/medcore-public
ctr=medcore-caddy-1
exec 9>/var/lock/medcore-web-release.lock
flock -n 9
conf=$(docker inspect "$ctr" --format '{{range .Mounts}}{{if eq .Destination "/etc/caddy/Caddyfile"}}{{println .Source}}{{end}}{{end}}')
[[ "$conf" == /opt/medcore/releases/*/Server/deploy/Caddyfile && -f "$conf" && ! -L "$conf" ]]
hold=$(mktemp -d /var/tmp/medcore-privacy-rollback.XXXXXXXX)
cp -p "$conf" "$hold/Caddyfile"
cp -p "$site/index.html" "$hold/index.html"
paths=(trust/privacy.html en/trust/privacy.html)
for rel in "${paths[@]}"; do
  [[ -s "$stage/$rel" && ! -e "$site/$rel" && ! -L "$site/$rel" ]]
done
stamp(){ sha256sum "$@"; }
mapfile -t feeds < <(printf '%s\n' "$site/releases/macos/appcast.xml" "$site/downloads/linux-native-update.json" "$site/downloads.caddy")
stamp "${feeds[@]}" >"$hold/feeds.sha256"
origin(){ curl --noproxy '*' --resolve getmedcore.com:443:127.0.0.1 -fsS --connect-timeout 5 --max-time 12 "$@"; }
health(){ curl --noproxy '*' --resolve api.getmedcore.com:443:127.0.0.1 -fsS --max-time 10 https://api.getmedcore.com/healthz | grep -Eq '"status"[[:space:]]*:[[:space:]]*"ok"'; }
health
api_before=$(docker inspect medcore-api-1 --format '{{.State.StartedAt}}')
python3 - "$hold" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
config = (p/'Caddyfile').read_text()
needle = '    @installer {\n'
assert config.count(needle) == 1 and '@privacy' not in config
policy = '''    @privacy {
        method GET HEAD
        path /trust/privacy.html /en/trust/privacy.html
    }
    handle @privacy {
        header Referrer-Policy no-referrer
        header Cache-Control "public, max-age=300"
        file_server
    }
'''
(p/'Caddyfile.next').write_text(config.replace(needle, policy+needle))
home = (p/'index.html').read_text()
needle = '<a href="#help">帮助</a>'
assert home.count('<footer>') == home.count('</footer>') == 1
before, footer = home.split('<footer>', 1)
footer, after = footer.split('</footer>', 1)
assert footer.count(needle) == 1 and '/trust/privacy.html' not in footer
footer = footer.replace(needle, needle+'\n        <a href="/trust/privacy.html">隐私政策</a>')
(p/'index.next').write_text(before+'<footer>'+footer+'</footer>'+after)
PY
# The config is bind-mounted as a file. Keep its inode so a restart reads the update.
docker exec -i "$ctr" sh -ec 'f=$(mktemp /tmp/privacy-caddy.XXXXXX); trap "rm -f $f" EXIT; cat >"$f"; caddy validate --config "$f" --adapter caddyfile' <"$hold/Caddyfile.next"
added=(); config_changed=0; index_changed=0
rollback(){
  rc=$?
  trap - EXIT
  if ((rc)); then
    set +e
    if ((index_changed)); then install -m 644 "$hold/index.html" "$site/index.html"; fi
    if ((config_changed)); then
      cat "$hold/Caddyfile" >"$conf"
      docker restart --time 12 "$ctr" >/dev/null
    fi
    for rel in "${added[@]}"; do rm -f -- "$site/$rel"; done
    echo "PRIVACY_DEPLOY_FAILED; restored from $hold" >&2
  fi
  exit "$rc"
}
trap rollback EXIT
for rel in "${paths[@]}"; do
  added+=("$rel")
  install -D -m 644 "$stage/$rel" "$site/$rel"
done
cmp -s "$conf" "$hold/Caddyfile"
config_changed=1
cat "$hold/Caddyfile.next" >"$conf"
docker restart --time 12 "$ctr" >/dev/null
for _ in {1..12}; do
  if origin -I https://getmedcore.com/ >/dev/null 2>&1 && health; then break; fi
  sleep 1
done
for rel in "${paths[@]}"; do
  origin "https://getmedcore.com/$rel" >"$hold/${rel//\//-}"
  cmp "$stage/$rel" "$hold/${rel//\//-}"
done
cmp -s "$site/index.html" "$hold/index.html"
index_changed=1
install -m 644 "$hold/index.next" "$site/.privacy-index.next"
mv -fT "$site/.privacy-index.next" "$site/index.html"
origin https://getmedcore.com/ >"$hold/home-origin.html"
cmp "$hold/index.next" "$hold/home-origin.html"
for rel in "${paths[@]}"; do
  curl --noproxy '*' -fsS --retry 2 --connect-timeout 8 --max-time 15 "https://getmedcore.com/$rel" >"$hold/public-${rel//\//-}"
  cmp "$stage/$rel" "$hold/public-${rel//\//-}"
done
sha256sum -c "$hold/feeds.sha256"
health
[[ "$(docker inspect medcore-api-1 --format '{{.State.StartedAt}}')" == "$api_before" ]]
echo "PRIVACY_LIVE $hold"
