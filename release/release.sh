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
for name in "${@:4}"; do
  recipe=$here/../packs/$name.toml
  # Checked here too: this is what uploads.
  grep -qxF -- "$name" "$here/packs.txt" || die "$name is not in release/packs.txt"
  # Without a lock the build would choose packages that nobody reviewed.
  [[ -f ${recipe%.toml}.lock ]] || die "$name has no lock"
  said=$("$cli" package build --key "$key" "$recipe" "$work")
  echo "$said"
  grep -q "publisher key id: $key_id" <<< "$said" || die "the key is not the one in tinylabscom.public"
  "$here/boot-test.sh" "$name" "$work/$name-x86_64.tinypack" \
    "$here/../tinylabscom.public" "$cli" "$guest"
  tag=$name/$("$here/version.sh" "$name")
  # A draft needs no tag yet, so a second run would silently draft another.
  if ! gh release view "$tag" > /dev/null 2>&1; then
    gh release create "$tag" --draft --target "$(git -C "$here" rev-parse HEAD)" --title "$tag" \
      --notes "Signed, waiting to be published."
  fi
  gh release upload "$tag" "$work/$name"-{aarch64,x86_64}.tinypack --clobber
done
# publish.sh takes only packs with these digests.
{ echo 'packs<<END'; (cd "$work" && shasum -a 256 -- *.tinypack); echo END; } >> "${GITHUB_OUTPUT:-/dev/stdout}"
