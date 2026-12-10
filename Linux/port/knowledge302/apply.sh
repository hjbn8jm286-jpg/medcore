#!/bin/sh
set -eu
root=$(cd "$1" && pwd)
port=$(cd "$(dirname "$0")" && pwd)
if git -C "$root" apply --check "$port/knowledge302.patch" 2>/dev/null; then
    git -C "$root" apply "$port/knowledge302.patch"
else
    git -C "$root" apply --reverse --check "$port/knowledge302.patch"
fi
for name in LinuxKnowledgeOrder.cs Assets/PublicKnowledgeSourceOrdinals.json; do
    src="$port/${name##*/}"
    dst="$root/MedCore.App/$name"
    if [ -e "$dst" ] && ! cmp -s "$src" "$dst"; then
        echo "Existing file differs: $dst" >&2
        exit 1
    fi
    cp "$src" "$dst"
done
