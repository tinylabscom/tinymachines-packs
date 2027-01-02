#!/usr/bin/env bash
# index-v1.toml is the list `tinymachine` reads to find official packs. Rewrite it
# from the published release of each pack in release/packs.txt, or, with --check,
# prove that every file it lists has the size and SHA-384 it states.
# usage: ./index.sh [--check]
set -euo pipefail
[[ $# == 0 || $*  == --check ]] || { sed -n '/^# usage/p' "$0" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd -P)
index=$here/index-v1.toml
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

names=$(grep -v '^#' "$here/release/packs.txt")
# shortcut: every listed version must be published, so one unreleased bump stops the whole
# rewrite; keep that pack's old entries if releases start to overlap.
{
  echo "# The official packs. Written by index.sh; \`just index\` after a release."
  for name in $names; do
    # The list holds whole packs only; a pack built on each machine has none.
    [[ $("$here/release/assets.sh" "$name") != *-prefix* ]] || continue
    version=$("$here/release/version.sh" "$name")
    for arch in aarch64 x86_64; do
      url=https://github.com/tinylabscom/tinymachines-packs/releases/download/$name/$version/$name-$arch.tinypack
      fetch "$url"
      printf '\n[[pack]]\nname = "%s"\nversion = "%s"\narch = "%s"\nurl = "%s"\nsize = %s\nsha384 = "%s"\nlicenses = "%s"\n' \
        "$name" "$version" "$arch" "$url" "$(size)" "$(sha384)" \
        "https://github.com/tinylabscom/tinymachines-packs/releases/tag/$name/$version"
    done
  done
} > "$work/index"
mv "$work/index" "$index"
echo "Wrote index-v1.toml"
