#!/bin/sh
# 无障碍静态检查：纯图标按钮必须有 VoiceOver 标签。
#
# 规则：`label: { Image(systemName: …) }` 视为图标按钮；如果在同一行或后续两行
# 内出现 `.accessibilityLabel`，就算已标注。装饰性图标（与文字同排）不在范围内。
set -eu
cd "$(dirname "$0")/.."
python3 - <<'PY'
import pathlib, sys
missing = 0
for path in sorted(pathlib.Path("Sources/MedCore").glob("*.swift")):
    lines = path.read_text().split("\n")
    for i, line in enumerate(lines):
        if "label: { Image(systemName:" not in line:
            continue
        window = "\n".join(lines[i:i+3])
        if "accessibilityLabel" in window:
            continue
        missing += 1
        print(f"{path.name}:{i+1}: {line.strip()[:100]}")
if missing:
    print(f"共 {missing} 处缺少 accessibilityLabel", file=sys.stderr)
    sys.exit(1)
print("所有纯图标按钮都有 VoiceOver 标签。")
PY
