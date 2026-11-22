#!/bin/sh
set -eu
cd "$(dirname "$0")"
SWIFT_FRONTEND=${SWIFT_FRONTEND:-swift-frontend}
SQLITE_LIBRARY_DIR=${SQLITE_LIBRARY_DIR:-/usr/lib/x86_64-linux-gnu}
python3 prepare_harness.py
python3 prepare_paper_harness.py
python3 prepare_transport_harness.py
for harness in Harness PaperHarness TransportHarness; do
    "$SWIFT_FRONTEND" -interpret -swift-version 6 -I . -L "$SQLITE_LIBRARY_DIR" -l sqlite3 "$harness.swift"
done
