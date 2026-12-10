#!/bin/zsh
set -euo pipefail
root="${0:A:h}"
resource="${1:?unsigned bundle directory}"
exe="$resource/Contents/MacOS/MedCore"
d="$HOME/Documents/ChatGPT/MedCore-Work/localization-install-v-20261122"
r="$d/../question-intake-126-20261121/variant-pass"
book="$HOME/Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCoreTextbookOriginals/9787524700302-clean-reading-final.txt"
test "$(shasum -a 256 "$book" | awk '{print $1}')" = 43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c
"$exe" --textbook-selection-ai-checks --reviewed-bundle-checks "--reviewed-resources=$resource/Contents/Resources" "--reviewed-questions=$d/bundle-questions.json"
"$exe" "--reviewed-anatomy-intake-questions=$r/anatomy-next-fixture.json" "--reviewed-anatomy-intake-book=$book"
"$exe" --new-locale-preview-checks
"$exe" --reviewed-knowledge-checks "--reviewed-knowledge-coverage=$r/release-111/knowledge-fixture.json"
"$exe" --interface-language-checks
