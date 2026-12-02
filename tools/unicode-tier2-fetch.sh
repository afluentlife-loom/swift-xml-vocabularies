#!/bin/zsh
# tools/unicode-tier2-fetch.sh — fetch the tier-2 Unicode test data pinned in
# tools/unicode-tier2-pins.tsv into the user cache, refusing a file whose
# SHA-256 is not the pinned one. The tier-1 sources (UnicodeData,
# CompositionExclusions, Blocks) are tools/unicode-tables.sh's.
set -e
cd "$(dirname "$0")/.."
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/cl-xml-vocabularies/sources"
mkdir -p "$CACHE"
grep -v '^#' tools/unicode-tier2-pins.tsv | while IFS=$'\t' read -r version sha location; do
  [ -n "$version" ] || continue
  file="$CACHE/NormalizationTest-$version.txt"
  [ -f "$file" ] || curl -sS -f -m 300 -o "$file" "https://www.unicode.org/Public/$location"
  got=$(shasum -a 256 "$file" | cut -d' ' -f1)
  [ "$got" = "$sha" ] || { echo "REFUSING: $file has sha256 $got, expected $sha" >&2; exit 2; }
  echo "verified: $file"
done
