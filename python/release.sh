#!/usr/bin/env bash
# Sign the drafted disks, boot the x86_64 pack with a Python script, and add both
# packs to the draft, which publish.sh then publishes.
# The Release disks workflow runs this once the owner approves the run.
# usage: python/release.sh KEY_FILE TINYMACHINE FIXTURES_DIR (x86_64 Linux with KVM)
# FIXTURES_DIR is `tools/seed/linux-fixtures.sh`'s `fixtures` directory in TinyMachines.
set -euo pipefail
[[ $# == 3 && -f $1 && -x $2 && -d $3 ]] || { sed -n '/^# usage/,/^# FIX/p' "$0" >&2; exit 2; }
die() { echo "$*" >&2; exit 1; }
absolute() { echo "$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"; }
key=$(absolute "$1") cli=$(absolute "$2") guest=$(absolute "$3")
here=$(cd "$(dirname "$0")" && pwd -P)
public=$here/../tinylabscom.public
key_id=$(shasum -a 384 "$public" | cut -d' ' -f1)
tag=python/$(cat "$here/VERSION")
[[ $(gh release view "$tag" --json isDraft --jq .isDraft) == true ]] || die "$tag is not a draft"

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
chmod 700 "$work"
(cd "$here" && gh release download "$tag" -p '*.ext4' -D "$work")
cd "$work"
# Sign only what this checkout's recipe builds, whatever the release holds.
sed 's/  /  python-/' "$here/disks.txt" | shasum -a 256 -c -

for arch in aarch64 x86_64; do
  said=$("$cli" package seal-pack --name python --publisher tinylabscom --arch "$arch" --pack-version "$(cat "$here/VERSION")" \
    --disk "python-$arch.ext4" --applications "$here/applications.toml" --default-memory-mib 512 --minimum-memory-mib 512 \
    --key "$key" "python-$arch.tinypack")
  echo "$said"
  grep -q "publisher key id: $key_id" <<< "$said" || die "the key is not the one in tinylabscom.public"
done

"$here/boot-test.sh" python-x86_64.tinypack "$cli" "$guest"

# publish.sh takes only packs with these digests.
{ echo 'packs<<END'; shasum -a 256 python-*.tinypack; echo END; } >> "${GITHUB_OUTPUT:-/dev/stdout}"
cd "$here"
gh release upload "$tag" "$work"/python-*.tinypack --clobber
