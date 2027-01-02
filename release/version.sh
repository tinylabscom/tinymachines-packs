#!/usr/bin/env bash
# Print the version in a pack's recipe.
# usage: release/version.sh NAME
set -euo pipefail
version=$(sed -n 's/^version = "\([a-z0-9._-]*\)"$/\1/p' "$(dirname "$0")/../packs/$1.toml")
[[ -n $version && $version != *$'\n'* ]] || { echo "packs/$1.toml has no single version line" >&2; exit 1; }
echo "$version"
