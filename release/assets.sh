#!/usr/bin/env bash
# Print the files a pack's release holds, one a line. A recipe with a [[source]]
# holds software we may not hand out, so its release holds what signs the disk and
# what rebuilds it, and never the pack.
# usage: release/assets.sh NAME
set -euo pipefail
recipe=$(dirname "$0")/../packs/$1.toml
[[ -f $recipe ]] || { echo "no recipe $recipe" >&2; exit 1; }
if grep -q '^\[\[source\]\]' "$recipe"; then
  printf '%s\n' "$1"-{aarch64,x86_64}.tinypack-prefix "$1.toml" "$1.lock"
else
  printf '%s\n' "$1"-{aarch64,x86_64}.tinypack
fi
