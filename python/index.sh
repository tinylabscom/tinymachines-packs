#!/usr/bin/env bash
# index-v1.toml is the list `tinymachine` reads to find official packs. Rewrite it
# from the published release that VERSION names, or, with --check, prove that
# every file it lists has the size and SHA-384 it states.
# usage: python/index.sh [--check]
set -euo pipefail
[[ $# == 0 || $*  == --check ]] || { sed -n '/^# usage/p' "$0" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd -P)
index=$here/../index-v1.toml
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
die() { echo "$*" >&2; exit 1; }
fetch() { curl -fsSL --retry 3 --proto '=https' -o "$work/pack" "$1"; }
size() { wc -c < "$work/pack" | tr -d ' '; }
sha384() { shasum -a 384 "$work/pack" | cut -d' ' -f1; }

if [[ ${1-} == --check ]]; then
  # The values are quoted strings or a number, one a line.
  awk -F' = ' '{ gsub(/"/, "", $2) }
    $1 == "url" { url = $2 } $1 == "size" { size = $2 } $1 == "sha384" { print url, size, $2 }' \
    "$index" > "$work/listed"
  [[ -s $work/listed ]] || die "index-v1.toml lists nothing"
  while read -r url bytes pin; do
    fetch "$url"
    [[ $(size) == "$bytes" && $(sha384) == "$pin" ]] || die "$url is not the file listed"
    echo "$url: as listed"
  done < "$work/listed"
  exit
fi

version=$(cat "$here/VERSION")
{
  echo "# The official packs. Written by python/index.sh; \`just index\` after a release."
  for arch in aarch64 x86_64; do
    url=https://github.com/tinylabscom/tinymachines-packs/releases/download/python/$version/python-$arch.tinypack
    fetch "$url"
    printf '\n[[pack]]\nname = "python"\nversion = "%s"\narch = "%s"\nurl = "%s"\nsize = %s\nsha384 = "%s"\n' \
      "$version" "$arch" "$url" "$(size)" "$(sha384)"
  done
} > "$work/index"
mv "$work/index" "$index"
echo "Wrote index-v1.toml for python $version"
