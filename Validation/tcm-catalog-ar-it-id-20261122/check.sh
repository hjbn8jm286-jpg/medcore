#!/bin/zsh
set -euo pipefail
o="${0:A:h}"
a="${o:h}"
src="$a/difficulty-audit-20261122/release-candidate-20261122/catalog-difficulty-stage/Sources/MedCore/CatalogLabel.swift"
r="$HOME/Applications/MedCore.app/Contents/Resources"
lab=$(mktemp -d /tmp/medcore-catalog-ar-it-id.XXXXXXXX)
app="$lab/CatalogQA.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>CatalogQA</string><key>CFBundleIdentifier</key><string>app.medcore.catalogtest</string><key>CFBundleDevelopmentRegion</key><string>en</string><key>LSBackgroundOnly</key><true/></dict></plist>
PLIST
python3 - "$src" "$o/CatalogCheck.swift" <<'PY'
import pathlib,sys
src,out=map(pathlib.Path,sys.argv[1:])
s=src.read_text(); s=s[s.index('enum LocalAssets'):s.index('struct CatalogLabel')]
test="""import Foundation
enum StudyLanguage { static let preference = "test"; static let reviewedOnly = Set(["it","id"]) }
""" + s + """
let expected = try JSONDecoder().decode([String:String].self,from:Data(contentsOf: URL(fileURLWithPath:CommandLine.arguments[1])))
let before = try JSONDecoder().decode([String:String].self,from:Data(contentsOf: URL(fileURLWithPath:CommandLine.arguments[2])))
let code = CommandLine.arguments[3]
let stage = CommandLine.arguments[4] == "stage"
let observed = expected.filter { CatalogLanguage.title($0.key,code) == $0.value }
let direct = expected.filter { CatalogLanguage.catalogEntry($0.key,code) == $0.value }
precondition(expected.count == (code=="ar" ? 46 : 49))
if stage {
  precondition(observed.count == expected.count && direct.count == expected.count)
} else {
  precondition(direct.isEmpty)
  precondition(observed.count == 0)
}
precondition(before.allSatisfy { CatalogLanguage.catalogEntry($0.key,code) == $0.value })
print("\\(code) \\(stage ? "staged" : "baseline"): \\(observed.count)/\\(expected.count) exact target labels, \\(direct.count) direct catalog keys, \\(before.count) unrelated keys preserved")
"""
out.write_text(test)
PY
swiftc "$o/CatalogCheck.swift" -o "$app/Contents/MacOS/CatalogQA"
cp "$r/CatalogEnglish.json" "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/en.lproj"
cp "$r/en.lproj/"{TextbookCatalog,Localizable}.strings "$app/Contents/Resources/en.lproj/"
for l in "$@"; do
  inputs="$o/$l-draft.json"; if [[ "$l" == ar ]]; then inputs="$o/ar-reviewed.json"; fi
  mkdir -p "$app/Contents/Resources/$l.lproj"
  cp "$r/$l.lproj/Localizable.strings" "$app/Contents/Resources/$l.lproj/"
  if [[ -f "$r/$l.lproj/TextbookCatalog.strings" ]]; then cp "$r/$l.lproj/TextbookCatalog.strings" "$app/Contents/Resources/$l.lproj/"; fi
  "$app/Contents/MacOS/CatalogQA" "$inputs" "$o/base-$l.json" "$l" baseline
  cp "$o/Resources/$l.lproj/TextbookCatalog.strings" "$app/Contents/Resources/$l.lproj/"
  "$app/Contents/MacOS/CatalogQA" "$inputs" "$o/base-$l.json" "$l" stage
done
