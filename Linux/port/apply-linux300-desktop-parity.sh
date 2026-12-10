#!/bin/sh
# Apply to the extracted MedCore 300 Avalonia source tree (contains MedCore.App and MedCore.Core).
# Build the result with dotnet build <tree>/MedCore.App -c Release -r linux-arm64 (or linux-x64).
set -eu
if [ "$#" -ne 1 ]; then
    echo 'Usage: apply-linux300-desktop-parity.sh /path/to/Linux300-source' >&2
    exit 2
fi
source_root=$(cd "$1" && pwd)
port=$(cd "$(dirname "$0")" && pwd)
core="$port/../../Windows/Avalonia/MedCore.Core"
patchfile="$port/linux300-desktop-parity.patch"
app="$source_root/MedCore.App"
test -f "$app/MedCore.App.csproj" && test -f "$source_root/MedCore.Core/MedCore.Core.csproj"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
# Linux resolves the validated anatomy edition in the signed-package loader itself.
sed 's/ApprovedAnatomyEditionScope.Isbn/"9787524700302"/g' "$core/Data/ReviewedQuestionCorrections.cs" > "$scratch/ReviewedQuestionCorrections.cs"
cp "$core/Resources/ReviewedPublicCorrections.json" "$port/mac235/Mac235Evidence.cs" "$port/mac235/Mac235Evidence.json.gz" "$scratch/"
for f in ReviewedQuestionCorrections.cs ReviewedPublicCorrections.json Mac235Evidence.cs Mac235Evidence.json.gz; do
    if [ -e "$app/$f" ] && ! cmp -s "$scratch/$f" "$app/$f"; then
        echo "Existing file differs: $app/$f" >&2
        exit 1
    fi
done
for f in "$port"/mac235/Fonts/*; do
    target="$app/Fonts/${f##*/}"
    if [ -e "$target" ] && ! cmp -s "$f" "$target"; then
        echo "Existing file differs: $target" >&2
        exit 1
    fi
done
if git -C "$source_root" apply --check "$patchfile" 2>/dev/null; then
    git -C "$source_root" apply "$patchfile"
else
    git -C "$source_root" apply --reverse --check "$patchfile"
fi
for f in ReviewedQuestionCorrections.cs ReviewedPublicCorrections.json Mac235Evidence.cs Mac235Evidence.json.gz; do
    if [ ! -e "$app/$f" ]; then cp "$scratch/$f" "$app/$f"; fi
done
mkdir -p "$app/Fonts"
for f in "$port"/mac235/Fonts/*; do
    target="$app/Fonts/${f##*/}"
    if [ ! -e "$target" ]; then cp "$f" "$target"; fi
done
