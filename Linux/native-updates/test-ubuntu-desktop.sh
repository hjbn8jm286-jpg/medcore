#!/bin/bash
set -euo pipefail
base="$(realpath "${1:?provide an existing Linux ARM64 B220 native archive}")"
source="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
scratch=$(mktemp -d "$HOME/.medcore-update-gui.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
echo "isolated=$scratch"
cp "$source"/{bootstrap.py,update.py,launch,make-kit.py,test_updates.py} "$scratch"
cd "$scratch"
openssl genpkey -algorithm ED25519 -out private-fixture.pem
openssl pkey -in private-fixture.pem -pubout -out public-fixture.pem
mkdir source-publish
tar -xzf "$base" -C source-publish
python3 make-kit.py --publish source-publish/MedCore --version 1.0.0 --build 220 --arch arm64 --key public-fixture.pem --output baseline
rm -rf -- source-publish
base="$scratch/baseline/MedCore-1.0.0-220-linux-arm64.tar.gz"
python3 bootstrap.py --archive "$base" --build 220 --sha256 "$(sha256sum "$base" | cut -d' ' -f1)" --key public-fixture.pem --key-fingerprint "$(sha256sum public-fixture.pem | cut -d' ' -f1)" --prefix "$scratch/install" --no-menu
archive=MedCore-1.0.0-221-linux-arm64.tar.gz
python3 make-kit.py --publish install/versions/220 --version 1.0.0 --build 221 --arch arm64 --key public-fixture.pem --output kit
mv kit/"$archive" .
# TEST COPY only: substitute path-to-fixture transport. All production signature,
# validation and activation code remains identical, and the launcher is unchanged.
python3 - "$scratch" "$archive" <<'PY'
import hashlib,json,sys
from pathlib import Path
from test_updates import sign
p=Path(sys.argv[1]); art=p / sys.argv[2]
meta={'schema':1,'channel':'linux-native','architectures':{'arm64':{'build':221,'bytes':art.stat().st_size,'sha256':hashlib.sha256(art.read_bytes()).hexdigest(),'path':'/downloads/'+art.name}}}
(p/'feed').write_bytes(sign(meta,p/'private-fixture.pem',p))
f=p/'install/update.py'
s=f.read_text().replace('    return urllib.request.build_opener(\n        NoRedirect(), urllib.request.HTTPSHandler(context=ssl.create_default_context())\n    ).open(ORIGIN + path, timeout=6)', f'    return (Path({str(p)!r}) / ("feed" if path == FEED else Path(path).name)).open("rb")')
assert '    return (Path(' in s
f.write_text(s)
PY
export DISPLAY=:0 XDG_RUNTIME_DIR=/run/user/$(id -u) DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u)/bus
export XAUTHORITY="$(ps -eo args | awk '$1 == "/usr/bin/Xwayland" && $2 == ":0" {for (i=1; i<=NF; i++) if ($i=="-auth") print $(i+1)}' | head -1)"
export HOME="$scratch/home" XDG_CONFIG_HOME="$scratch/config" XDG_DATA_HOME="$scratch/data" XDG_CACHE_HOME="$scratch/cache" XDG_STATE_HOME="$scratch/state"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME"
stop_fixture() {
  local p bin
  for p in $(pgrep -u "$(id -u)" -x MedCore || true); do
    bin=$(readlink /proc/"$p"/exe 2>/dev/null || true)
    case "$bin" in "$scratch/install/versions/"*) kill -TERM "$p" 2>/dev/null || true ;; esac
  done
  rm -rf -- "$scratch"
}
trap stop_fixture EXIT
echo preserved > "$XDG_DATA_HOME/qa-study-record"
cat > fixture.desktop <<EOF
[Desktop Entry]
Type=Application
Name=MedCore isolated update test
Exec=$scratch/install/launch
Terminal=false
Categories=Education;
EOF
desktop-file-validate fixture.desktop
wait_pid() {
  local build=$1
  for n in $(seq 1 30); do
    for pid in $(pgrep -x MedCore || true); do
      if [ "$(readlink /proc/"$pid"/exe 2>/dev/null || true)" = "$scratch/install/versions/$build/MedCore" ]; then
        for x in $(xwininfo -root -tree | awk '/"登录 · MedCore"/{print $1}'); do
          if xprop -id "$x" _NET_WM_PID | grep -q "= $pid$"; then echo "$pid"; return; fi
        done
      fi
    done
    sleep 1
  done
  return 1
}
gio launch "$scratch/fixture.desktop"
pid=$(wait_pid 220); echo "baseline actual GUI PID=$pid"
for n in $(seq 1 50); do
  [ "$(readlink install/current)" != "versions/221" ] || break
  sleep 1
done
cat install/last-result
[ "$(readlink install/current)" = "versions/221" ]
[ -f install/versions/220/MedCore ]
kill -TERM "$pid"
gio launch "$scratch/fixture.desktop"
pid=$(wait_pid 221); echo "updated actual GUI PID=$pid"
grep -qx preserved "$XDG_DATA_HOME/qa-study-record"
kill -TERM "$pid"
