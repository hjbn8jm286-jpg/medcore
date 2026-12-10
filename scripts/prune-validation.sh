#!/bin/sh
# 清理可再生成的验证快照（Validation/ 下的日期目录）。
#
# 默认 dry-run，只打印将删除的内容；确认后加 --delete 才会真正删除。
# 安全约束：只处理 Validation/ 下、未被 git 跟踪、且匹配已知前缀的目录。
set -eu
cd "$(dirname "$0")/.."

DELETE=0
[ "${1:-}" = "--delete" ] && DELETE=1
total_kb=0
count=0

for dir in Validation/difficulty-audit-* Validation/quiz-localization-* \
           Validation/tcm-catalog-* Validation/desktop-language* Validation/desktop-*; do
    [ -d "$dir" ] || continue
    case "$dir" in
        Validation/*) ;;
        *) echo "跳过异常路径：$dir" >&2; continue ;;
    esac
    if [ -n "$(git ls-files "$dir")" ]; then
        echo "跳过（含已跟踪文件）：$dir"
        continue
    fi
    size_kb=$(du -sk "$dir" | awk '{print $1}')
    total_kb=$((total_kb + size_kb))
    count=$((count + 1))
    if [ "$DELETE" = 1 ]; then
        rm -rf -- "$dir"
        echo "[已删除] $dir"
    else
        echo "[dry-run] 可删除 ${dir}（$((size_kb / 1024)) MB）"
    fi
done

echo "共 $count 个目录，合计约 $((total_kb / 1024)) MB"
if [ "$DELETE" = 0 ]; then
    echo "确认无误后执行：sh scripts/prune-validation.sh --delete"
fi
