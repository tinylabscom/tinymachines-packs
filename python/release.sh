#!/usr/bin/env bash
# Release the Python packs: draft the disks in CI, then sign, boot and publish
# them from this Mac. The signing key never leaves it.
# usage: python/release.sh KEY_FILE (on Apple Silicon, from an up-to-date main)
# TINYMACHINE names the CLI to use; BUILDER_HOME is where `just builder` put its base.
set -euo pipefail
[[ $# == 1 && -f $1 ]] || { sed -n '/^# usage/,/^# TINY/p' "$0" >&2; exit 2; }
die() { echo "$*" >&2; exit 1; }
key=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
here=$(cd "$(dirname "$0")" && pwd -P)
cli=$(command -v "${TINYMACHINE:-tinymachine}") || die "set TINYMACHINE to your tinymachine binary"
cli=$(cd "$(dirname "$cli")" && pwd -P)/$(basename "$cli")
home=${BUILDER_HOME:-${TINYMACHINES_HOME:-$HOME/.config/tinymachines}}
[[ -f $home/builder/disk-packs.boot ]] || die "no base in $home: run \`just builder\` in TinyMachines"
[[ $(uname -sm) == "Darwin arm64" ]] || die "the boot check needs Apple Silicon"
cd "$here/.."
git fetch -q origin main
[[ $(git rev-parse HEAD) == $(git rev-parse origin/main) && -z $(git status --porcelain) ]] ||
  die "check out a clean, up-to-date main first"

tag=python/$(cat "$here/VERSION")
public=$here/../tinylabscom.public
key_id=$(shasum -a 384 "$public" | cut -d' ' -f1)

if ! draft=$(gh release view "$tag" --json isDraft --jq .isDraft 2> /dev/null); then
  latest() { gh run list --workflow release.yml --limit 1 --json databaseId --jq '.[0].databaseId'; }
  before=$(latest)
  gh workflow run release.yml --ref main
  while run=$(latest); [[ $run == "$before" ]]; do sleep 5; done
  gh run watch "$run" --exit-status
  draft=$(gh release view "$tag" --json isDraft --jq .isDraft)
fi
[[ $draft == true ]] || die "$tag is already published"

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
chmod 700 "$work"
cd "$work"
gh -R "$(cd "$here" && gh repo view --json nameWithOwner --jq .nameWithOwner)" \
  release download "$tag" -p '*.ext4'
# Sign only what this checkout's recipe builds, whatever the release holds.
sed 's/  /  python-/' "$here/disks.txt" | shasum -a 256 -c -

for arch in aarch64 x86_64; do
  said=$("$cli" package seal-pack --name python --publisher tinylabscom --arch "$arch" \
    --disk "python-$arch.ext4" --default-memory-mib 512 --minimum-memory-mib 512 \
    --key "$key" "python-$arch.tinypack")
  echo "$said"
  grep -q "publisher key id: $key_id" <<< "$said" || die "$1 is not the key in tinylabscom.public"
done

echo "Booting the aarch64 pack"
umask 077
mkdir home
cp -R "$home/builder" home/builder
# Without the owner's installed packs: one is likely already called `python`.
sed '/^\[pack_sources\./,$d' "$home/owner-build.toml" > home/owner-build.toml
export TINYMACHINES_HOME=$work/home
"$cli" init > /dev/null
"$cli" package install python-aarch64.tinypack --key "$public" --key-id "$key_id" \
  --config home/owner-build.toml
printf '#!/usr/bin/env python3\nimport sys\nprint(sys.stdin.read().upper(), end="")\n' > app.py
sealed=$("$cli" package seal --program app.py --base disk-packs --pack python \
  --config home/owner-build.toml app.tinymachine)
application=$(awk -F'sha384:' '/^application/ { print $2 }' <<< "$sealed")
trust=$(ls home/packs/*trust.toml)
cat > home/run.toml <<TOML
expected_application = "$application"
app_trust = "builder/app-trust.toml"
app_publisher = "fixture"
app_minimum_generation = 1
boot_trust = "builder/boot-trust.toml"
boot_publisher = "boot-fixture"
boot_minimum_generation = 1
max_vcpus = 1
max_memory_mib = 512
evidence = "$work/home/state/evidence"
evidence_key = "$work/home/state/keys/evidence.pkcs8"

[[packs]]
trust = "${trust#home/}"
publisher = "tinylabscom"
minimum_generation = 1
TOML
echo booted > input
result=$("$cli" machine run app.tinymachine --config home/run.toml --input input --json) || true
grep -q '"stdout":"BOOTED\\n"' <<< "$result" || die "the pack did not run a script: $result"
echo "It ran a Python script."

cd "$here/.."
gh release upload "$tag" "$work"/python-*.tinypack --clobber
read -r -p "Publish $tag? It cannot be changed afterwards. Type publish: " answer
[[ $answer == publish ]] || die "left as a draft with the signed packs uploaded"
for asset in python-aarch64.ext4 python-x86_64.ext4 SHA256SUMS; do
  gh release delete-asset "$tag" "$asset" --yes
done
gh release edit "$tag" --draft=false --notes "Signed Python packs. x86_64 was not boot-tested."
echo "Published $tag"
