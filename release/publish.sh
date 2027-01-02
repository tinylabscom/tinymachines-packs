#!/usr/bin/env bash
# Publish the draft that release.sh signed, with notes that say what is in it.
# The Release workflow runs this. A published release cannot be changed.
# usage: release/publish.sh NAME PACK_DIR, which holds the two packs just checked
set -euo pipefail
[[ $# == 2 && -f $2/$1-aarch64.tinypack && -f $2/$1-x86_64.tinypack ]] ||
  { sed -n '/^# usage/p' "$0" >&2; exit 2; }
die() { echo "$*" >&2; exit 1; }
name=$1
packs=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."
tag=$name/$(release/version.sh "$name")
revision=$(git rev-parse HEAD)
repo=https://github.com/tinylabscom/tinymachines-packs
key_id=$(shasum -a 384 tinylabscom.public | cut -d' ' -f1)
code='```'
# shellcheck disable=SC2016 # The backquotes are Markdown.
inside=$(sed -n 's/^"\(.*\)\.apk" = .*/- `\1`/p' "packs/$name.lock" | sort -u)
notes="Signed \`$name\` packs for \`aarch64\` and \`x86_64\` guests. aarch64 was not boot-tested.

Publisher \`tinylabscom\`, with [this public key]($repo/raw/$revision/tinylabscom.public), whose ID is:

$code
$key_id
$code

SHA-256 of each pack:

$code
$(cd "$packs" && shasum -a 256 "$name-aarch64.tinypack" "$name-x86_64.tinypack")
$code

Built from [this recipe]($repo/blob/$revision/packs/$name.toml). To check that this repository's
release workflow made a pack:

$code
gh attestation verify $name-x86_64.tinypack -R tinylabscom/tinymachines-packs \\
  --signer-workflow tinylabscom/tinymachines-packs/.github/workflows/release.yml
$code

Alpine packages inside:

$inside"

[[ $(gh release view "$tag" --json isDraft --jq .isDraft) == true ]] || die "$tag is not a draft"
# Nothing someone else put in the draft goes out, and the tag names this revision.
assets=$(gh release view "$tag" --json assets --jq '[.assets[].name] | sort | join(" ")')
[[ $assets == "$name-aarch64.tinypack $name-x86_64.tinypack" ]] || die "unexpected files in $tag: $assets"
gh release edit "$tag" --target "$revision" --draft=false --notes "$notes"
echo "Published $tag"
