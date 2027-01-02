#!/usr/bin/env bash
# Publish the draft that release.sh signed, with notes that say what is in it.
# The Release workflow runs this. A published release cannot be changed.
# usage: release/publish.sh NAME DIR, which holds the files just checked
set -euo pipefail
[[ $# == 2 && -d $2 ]] || { sed -n '/^# usage/p' "$0" >&2; exit 2; }
die() { echo "$*" >&2; exit 1; }
name=$1
packs=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."
tag=$name/$(release/version.sh "$name")
listed=$(release/assets.sh "$name")
for file in $listed; do [[ -f $packs/$file ]] || die "$file is missing"; done
revision=$(git rev-parse HEAD)
repo=https://github.com/tinylabscom/tinymachines-packs
key_id=$(shasum -a 384 tinylabscom.public | cut -d' ' -f1)
code='```'
# shellcheck disable=SC2016 # The backquotes are Markdown.
inside=$(sed -n 's/^"\(.*\)\.apk" = .*/- `\1`/p' "packs/$name.lock" | sort -u)
first=$(head -n1 <<< "$listed")
# Every license file the recipe names, as a link. The list sends readers here.
licenses=$(grep -o '"licenses/[^"]*"' "packs/$name.toml" | tr -d '"' |
  sed "s|^licenses/\(.*\)|- [\1]($repo/blob/$revision/packs/licenses/\1)|" || true)
if [[ $listed == *-prefix* ]]; then
  summary="Signatures for \`$name\` packs for \`aarch64\` and \`x86_64\` guests. These are not packs: the
software is downloaded from its own publisher, and the disk is built on your machine."
else
  summary="Signed \`$name\` packs for \`aarch64\` and \`x86_64\` guests."
fi
# The asset names have no spaces, so $listed is split into them.
# shellcheck disable=SC2086
notes="$summary aarch64 was not boot-tested.

Publisher \`tinylabscom\`, with [this public key]($repo/raw/$revision/tinylabscom.public), whose ID is:

$code
$key_id
$code

SHA-256 of each file:

$code
$(cd "$packs" && shasum -a 256 -- $listed)
$code

Built from [this recipe]($repo/blob/$revision/packs/$name.toml). To check that this repository's
release workflow made a file:

$code
gh attestation verify $first -R tinylabscom/tinymachines-packs \\
  --signer-workflow tinylabscom/tinymachines-packs/.github/workflows/release.yml
$code

Alpine packages inside:

$inside
${licenses:+
## Licenses

The software keeps its own licenses. Their texts, also in \`/licenses\` on the disk:

$licenses

The source of the GPL, LGPL and MPL software is in the [\`sources\` release]($repo/releases/tag/sources).
See [which packs hold it]($repo/blob/$revision/README.md#licenses).}"

[[ $(gh release view "$tag" --json isDraft --jq .isDraft) == true ]] || die "$tag is not a draft"
# Nothing someone else put in the draft goes out, and the tag names this revision.
assets=$(gh release view "$tag" --json assets --jq '[.assets[].name] | sort | join(" ")')
wanted=$(sort <<< "$listed" | paste -sd' ' -)
[[ $assets == "$wanted" ]] || die "unexpected files in $tag: $assets"
gh release edit "$tag" --target "$revision" --draft=false --notes "$notes"
echo "Published $tag"
