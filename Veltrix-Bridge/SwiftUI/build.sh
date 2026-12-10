#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${VELTRIX_BUILD_ROOT:-$HOME/Veltrix-Workspace/projects/Veltrix-Bridge-Build}/Veltrix Bridge.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/cli"
xcrun swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-macosx14.0 SwiftUI/VeltrixBridge.swift SwiftUI/AIHub.swift SwiftUI/TriAIView.swift SwiftUI/CognitiveView.swift SwiftUI/Phase1Views.swift SwiftUI/Phase2Views.swift SwiftUI/Phase3Views.swift SwiftUI/Phase7Views.swift SwiftUI/Phase12Views.swift SwiftUI/Phase13Views.swift SwiftUI/Phase14Views.swift SwiftUI/Phase15Views.swift SwiftUI/Phase16Views.swift SwiftUI/Phase17Views.swift SwiftUI/Phase18Views.swift SwiftUI/Phase19Views.swift -o "$app/Contents/MacOS/VeltrixBridge"
cp -X bridge goals.py veltrix.py pool.py milestones.py fabric.py buildmatrix.py workspace.py portal.py migrate.py compat.py fusion.py apps.py desktop.py aiops.py autonomy.py clipboard.py factory.py repair.py phoenix.py infra.py dataspace.py fsearch.py knowledge.py ops.py center_bridge.py inventory.py ai_hub.py tri_ai.py tri_workflow.py tri_scheduler.py grok_ui.py cognitive.py nodes.py memory.py policy.py hooks.py modules.py evolution.py flow.py search.py cloud.py forge.py resources.py "$app/Contents/Resources/cli/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.veltrix.bridge.console</string>
<key>CFBundleName</key><string>Veltrix Bridge</string>
<key>CFBundleExecutable</key><string>VeltrixBridge</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/bin/xattr -r -d com.apple.FinderInfo "$app" 2>/dev/null || true
/usr/bin/xattr -r -d com.apple.ResourceFork "$app" 2>/dev/null || true
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
