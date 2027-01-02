#!/usr/bin/env bash
# Print the packs in packs.txt whose version has no published release, on one line.
# usage: release/unpublished.sh (needs gh)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
# Listed once, so a failed request is an error and not a pack to release.
published=$(gh api --paginate 'repos/{owner}/{repo}/releases' --jq '.[] | select(.draft | not).tag_name')
names=()
listed=$(grep -v '^#' "$here/packs.txt")
for name in $listed; do
  version=$("$here/version.sh" "$name")
  grep -qxF "$name/$version" <<< "$published" || names+=("$name")
done
echo "${names[*]}"
