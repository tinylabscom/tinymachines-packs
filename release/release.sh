#!/usr/bin/env bash
# Build and sign each pack that is not published yet, boot the x86_64 one, and draft
# its release, which publish.sh then publishes.
# The Release workflow runs this once the owner approves the run.
# usage: release/release.sh KEY_FILE TINYMACHINE FIXTURES_DIR NAME... (x86_64 Linux with KVM)
# FIXTURES_DIR is `tools/seed/linux-fixtures.sh`'s `fixtures` directory in TinyMachines.
set -euo pipefail
[[ $# -ge 4 && -f $1 && -x $2 && -d $3 ]] || { sed -n '/^# usage/,/^# FIX/p' "$0" >&2; exit 2; }
die() { echo "$*" >&2; exit 1; }
key=$1 cli=$2 guest=$3
here=$(cd "$(dirname "$0")" && pwd -P)
key_id=$(shasum -a 384 "$here/../tinylabscom.public" | cut -d' ' -f1)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
released=()
for name in "${@:4}"; do
  recipe=$here/../packs/$name.toml
  # Checked here too: this is what uploads.
  grep -qxF -- "$name" "$here/packs.txt" || die "$name is not in release/packs.txt"
  # Without a lock the build would choose packages that nobody reviewed.
  [[ -f ${recipe%.toml}.lock ]] || die "$name has no lock"
  said=$("$cli" package build --key "$key" "$recipe" "$work")
  echo "$said"
  grep -q "publisher key id: $key_id" <<< "$said" || die "the key is not the one in tinylabscom.public"
  assets=$("$here/assets.sh" "$name")
  # tinymachine read the recipe properly and wrote a prefix if the disk is not ours to
  # hand out. Any disagreement with assets.sh stops here, before an upload.
  prefix=no listed=no
  [[ ! -f $work/$name-x86_64.tinypack-prefix ]] || prefix=yes
  [[ $assets != *-prefix* ]] || listed=yes
  [[ $prefix == "$listed" ]] || die "$name: write its sources as [[source]] tables"
  cp "$recipe" "${recipe%.toml}.lock" "$work"
  files=()
  for file in $assets; do files+=("$work/$file"); done
  "$here/boot-test.sh" "$name" "$work/$name-x86_64.tinypack" \
    "$here/../tinylabscom.public" "$cli" "$guest"
  tag=$name/$("$here/version.sh" "$name")
  # A draft needs no tag yet, so a second run would silently draft another.
  if ! gh release view "$tag" > /dev/null 2>&1; then
    gh release create "$tag" --draft --target "$(git -C "$here" rev-parse HEAD)" --title "$tag" \
      --notes "Signed, waiting to be published."
  fi
  gh release upload "$tag" "${files[@]}" --clobber
  # shellcheck disable=SC2206 # One word for each file.
  released+=($assets)
done
# publish.sh takes only files with these digests.
{ echo 'packs<<END'; (cd "$work" && shasum -a 256 -- "${released[@]}"); echo END; } >> "${GITHUB_OUTPUT:-/dev/stdout}"
