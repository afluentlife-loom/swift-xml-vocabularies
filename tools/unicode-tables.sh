#!/bin/zsh
# tools/unicode-tables.sh [--check] — regenerate the Unicode table sets,
# one per row of tools/unicode-pins.tsv, from the pinned upstream files.
#
# THE SOURCES ARE PINNED BY HASH, NOT TRACKED (the shape of the CL repo's
# tools/fn40-unicode-tables.sh): ~2 MB of upstream text per version, of
# which the engine needs a few thousand ranges. Each file is fetched into
# the user cache once (the cache the CL repo's scripts share) and REFUSED
# if its SHA-256 is not the pinned one.
#
# Writes, per row:
#   default -> Sources/XPath/UnicodeTables_<v>.generated.swift
#   bundled -> Sources/XPath/Resources/Unicode/ucd-<v>.bin
# With --check, writes nothing: regenerates each set into a temporary
# directory and compares it with the checked-in file byte for byte
# (exit 1 on a difference), which is what the drift guard runs.
set -e
cd "$(dirname "$0")/.."
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/cl-xml-vocabularies/sources"
mkdir -p "$CACHE"
check=0; [[ "$1" == "--check" ]] && check=1

fetch() {  # VERSION NAME SHA256 PATH-UNDER-PUBLIC
  local file="$CACHE/$2-$1.txt"
  if [ ! -f "$file" ]; then
    curl -sS -f -m 300 -o "$file" "https://www.unicode.org/Public/$4"
  fi
  local got=$(shasum -a 256 "$file" | cut -d' ' -f1)
  [ "$got" = "$3" ] || { echo "REFUSING: $file has sha256 $got, expected $3 (upstream moved?)" >&2; exit 2; }
}

stale=0
mkdir -p Sources/XPath/Resources/Unicode
grep -v '^#' tools/unicode-pins.tsv | while IFS=$'\t' read -r version scope data exclusions blocks source; do
  [ -n "$version" ] || continue
  if [ "$source" = ucd ]; then
    paths=("$version/ucd/UnicodeData.txt" "$version/ucd/CompositionExclusions.txt" "$version/ucd/Blocks.txt")
  else
    paths=("${(@s:,:)source}")
  fi
  fetch $version UnicodeData $data "${paths[1]}"
  fetch $version CompositionExclusions $exclusions "${paths[2]}"
  fetch $version Blocks $blocks "${paths[3]}"
  case $scope in
    default) name="UnicodeTables_${version//./_}.generated.swift"; out="Sources/XPath/$name" ;;
    bundled) name="ucd-$version.bin"; out="Sources/XPath/Resources/Unicode/$name" ;;
    *) echo "unknown scope $scope for $version" >&2; exit 2 ;;
  esac
  if (( check )); then
    tmp=$(mktemp -d)
    python3 -I tools/unicode-tables.py "$version" "$scope" "$CACHE" "$data" "$exclusions" "$blocks" > "$tmp/$name"
    if cmp -s "$tmp/$name" "$out"; then echo "current: $out"
    else echo "STALE: $out differs from a regeneration from the pinned $version files" >&2; stale=1; fi
    rm -rf "$tmp"
  else
    python3 -I tools/unicode-tables.py "$version" "$scope" "$CACHE" "$data" "$exclusions" "$blocks" > "$out"
    echo "wrote $out"
  fi
done
exit $stale
