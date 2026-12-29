#!/usr/bin/env bash
# Publish the draft that release.sh signed, with notes that say what is in it.
# The Release disks workflow runs this. A published release cannot be changed.
# usage: python/publish.sh PACK_DIR, which holds the two packs just checked
set -euo pipefail
[[ $# == 1 && -f $1/python-aarch64.tinypack && -f $1/python-x86_64.tinypack ]] ||
  { sed -n '/^# usage/p' "$0" >&2; exit 2; }
die() { echo "$*" >&2; exit 1; }
packs=$(cd "$1" && pwd -P)
cd "$(dirname "$0")"
tag=python/$(cat VERSION)
revision=$(git rev-parse HEAD)
repo=https://github.com/tinylabscom/tinymachines-packs
key_id=$(shasum -a 384 ../tinylabscom.public | cut -d' ' -f1)
code='```'
notes="Signed Python packs for \`aarch64\` and \`x86_64\` guests. aarch64 was not boot-tested.

Publisher \`tinylabscom\`, with [this public key]($repo/raw/$revision/tinylabscom.public), whose ID is:

$code
$key_id
$code

SHA-256 of each pack:

$code
$(cd "$packs" && shasum -a 256 python-aarch64.tinypack python-x86_64.tinypack)
$code

Built from [this recipe]($repo/tree/$revision/python). To check that this repository's
release workflow made a pack:

$code
gh attestation verify python-x86_64.tinypack -R tinylabscom/tinymachines-packs \\
  --signer-workflow tinylabscom/tinymachines-packs/.github/workflows/release.yml
$code

Alpine packages inside:

$(awk '$1 == "aarch64" || $1 == "x86_64" { sub(/\.apk$/, "", $2); print "- `" $2 "`" }' packages.txt | sort -u)"

[[ $(gh release view "$tag" --json isDraft --jq .isDraft) == true ]] || die "$tag is not a draft"
list() { gh release view "$tag" --json assets --jq '[.assets[].name] | sort | join(" ")'; }
drafted=" $(list) "
for asset in python-aarch64.ext4 python-x86_64.ext4 SHA256SUMS; do
  [[ $drafted != *" $asset "* ]] || gh release delete-asset "$tag" "$asset" --yes
done
# Nothing someone else put in the draft goes out, and the tag names this revision.
assets=$(list)
[[ $assets == "python-aarch64.tinypack python-x86_64.tinypack" ]] || die "unexpected files in $tag: $assets"
gh release edit "$tag" --target "$revision" --draft=false --notes "$notes"
echo "Published $tag"
