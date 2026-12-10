#!/bin/sh
# Build and check the running loopback staging site. Use PYTHON to select the server virtual environment.
set -eu
repo=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$repo"
python_bin=${PYTHON:-python3}
tsc=Portal/qa/node_modules/typescript/bin/tsc
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
node "$tsc" -p Portal/tsconfig.json --noEmit
node "$tsc" -p Portal/tsconfig.json --outDir "$tmp/js"
cmp Portal/assets/site.js "$tmp/js/site.js"
"$python_bin" -B Portal/qa/test_portal.py
"$python_bin" -B Portal/qa/integration.py
(cd Server && "$python_bin" -B -m unittest discover)
set -- http://127.0.0.1:51840 --direct
if [ "$(uname -s)" = Darwin ]; then
    set -- "$@" --mac-signature
fi
"$python_bin" -B Portal/ops/check_download.py "$@"
node Portal/qa/browser.cjs http://127.0.0.1:51840
node Portal/qa/authenticated.cjs
