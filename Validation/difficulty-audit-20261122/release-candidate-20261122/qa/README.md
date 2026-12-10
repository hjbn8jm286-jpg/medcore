# Isolated native difficulty acceptance harness

This directory contains a Swift Store acceptance harness, a fixture builder and runner. The fixture builder reads only the explicit installed_packages columns from a read-only connection; it copies separately hash-pinned public package files. It does not copy the source database. Store creates a fresh scratch schema and the runner inserts the public manifests into it. The test uses B114 public effective inventory authenticated against the local snapshot manifest, plus the final decision IDs/fingerprints (which serve as dedup provenance, not as full exact answer validation). Only the expected label changes; equality of **all other** Question fields includes ordered choices, keys and explanations after the same B114 source correction overlay.

Run from a fresh terminal, substituting the explicit source and Swift object output paths:

```zsh
AUDIT="$HOME/Documents/ChatGPT/MedCore/Validation/difficulty-audit-20261122"
QA="$AUDIT/release-candidate-20261122/qa"
B114="$HOME/Documents/ChatGPT/MedCore-Work/localization-install-v-20261122/clean-release-source"
STAGE="$AUDIT/release-candidate-20261122/native-stage"
PUBLIC="$HOME/Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCore/private-v2.sqlite"
APP="$HOME/Applications/MedCore.app"  # only Info.plist and exact correction resource are read
"$QA/run.sh" "$B114" "$B114/.build/arm64-apple-macosx/release" "$PUBLIC" "$APP" baseline
for mode in overlay corrupt version filehash; do
  "$QA/run.sh" "$STAGE" "$(cat "$STAGE/isolated-build.path")/arm64-apple-macosx/debug" "$PUBLIC" "$APP" "$mode"
done
```

- Baseline: all legacy grades and all nonlevel fields.
- Overlay: all confirmed grades, unchanged held and exact all other fields; all packages including zero rows; effective grade 0–5 count/page, selected chapter and topic controls, ranked search post-filter equality, and native paper draws.
- Corrupt: append newline to staged bundle copy only so checksum rejects it; require full legacy-fallback equality.
- Version: change one scratch registry version while preserving package bytes and record content, require old effective levels only in that namespace.
- Filehash: change scratch package SQLite user_version without changing question/registry fields; verify the original approved grades for that namespace are not applied.
- All modes run in unique scratch dirs printed to stderr and emit acceptance.json. Only baseline and candidate system outputs actually run can be claimed tested.

This harness checks existing Store.paper sampling membership, uniqueness, complete key and displayed effective levels, not a difficulty-constrained exam policy (the inherited Store.paper API is not difficulty-targeted). It does **not** check SwiftUI rendering, edition-catalog UI or ExamPool commands, archive/history behavior, sorted-by-difficulty UI, direct Store same-ID wrong-hash end-to-end controls, private questions or account behavior. Static reasoning about these is not a runtime pass. No live app/DB writes, build/sign/install, Internet, or private history access.

## Executed evidence

- `b114-baseline-acceptance.json`: exact old B114 verify.
- `stage-*-acceptance.json`: provisional QA linked to pre-resource-layout staged objects.
- `final-*-acceptance.json` and `final-objects-sha256.txt`: clean-build objects, production-shaped Resources location; all four modes exit 0.
- `IndexControls.swift` / `final-index-unit.json`: 12 positive exact public fixtures; actual index/ordered hash with integration-equivalent identity/hash predicate rejects a missing/other namespace, changed local ID, reordered options, altered key, or altered explanation. Separate unit level, not an end-to-end Store test that bypasses the approval pin.
