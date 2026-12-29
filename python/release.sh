#!/usr/bin/env bash
# Sign the drafted disks, boot the x86_64 pack with a Python script, and publish.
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
  said=$("$cli" package seal-pack --name python --publisher tinylabscom --arch "$arch" \
    --disk "python-$arch.ext4" --default-memory-mib 512 --minimum-memory-mib 512 \
    --key "$key" "python-$arch.tinypack")
  echo "$said"
  grep -q "publisher key id: $key_id" <<< "$said" || die "the key is not the one in tinylabscom.public"
done

echo "Booting the x86_64 pack"
umask 077
export TINYMACHINES_HOME=$work/home
"$cli" init > /dev/null
# A throwaway base: its keys and trust last only for this run.
for name in boot app; do
  "$cli" key generate "$name" > /dev/null
  publisher=fixture
  [[ $name == app ]] || publisher=boot-fixture
  printf 'version = 1\nsuite = "tm-dev-mldsa87-sha384-v1"\ngeneration = 1\nvalid_from = 0\nvalid_until = %s\npublisher = "%s"\npublic_key = "%s"\nrevoked_keys = []\nrevoked_manifests = []\n' \
    $(($(date +%s) + 3600)) "$publisher" "$(od -An -v -tx1 "$name.public" | tr -d ' \n')" > "$name-trust.toml"
done
pin=$("$cli" base seal-fixture --arch x86_64 --software-mount --kernel "$guest/mailbox/kernel" \
  --initramfs "$guest/mailbox/initramfs.cpio" --provenance "$guest/mailbox/boot.provenance" \
  --key boot.key base.boot | sed 's/.*sha384://')
trust='snapshot = "boot-trust.toml"
publisher = "boot-fixture"
minimum_generation = 1'
printf '%s\n' 'boot_signing_key = "boot.key"' 'workload_base = "base.boot"' "workload_base_pin = \"$pin\"" \
  'app_signing_key = "app.key"' '[workload_base_trust]' "$trust" '[prepared_base_trust]' "$trust" > owner-build.toml
"$cli" package install python-x86_64.tinypack --key "$public" --key-id "$key_id" --config owner-build.toml
printf '#!/usr/bin/env python3\nimport sys\nprint(sys.stdin.read().upper(), end="")\n' > app.py
sealed=$("$cli" package seal --program app.py --pack python --config owner-build.toml app.tinymachine)
pack_trust=$(ls packs/*trust.toml)
cat > run.toml << TOML
expected_application = "$(awk -F'sha384:' '/^application/ { print $2 }' <<< "$sealed")"
app_trust = "app-trust.toml"
app_publisher = "fixture"
app_minimum_generation = 1
boot_trust = "boot-trust.toml"
boot_publisher = "boot-fixture"
boot_minimum_generation = 1
max_vcpus = 1
max_memory_mib = 512
evidence = "$work/home/state/evidence"
evidence_key = "$work/home/state/keys/evidence.pkcs8"

[firecracker]
program = "$guest/firecracker"
sha384 = "$(shasum -a 384 "$guest/firecracker" | cut -d' ' -f1)"

[[packs]]
trust = "$pack_trust"
publisher = "tinylabscom"
minimum_generation = 1
TOML
echo booted > input
result=$("$cli" machine run app.tinymachine --config run.toml --input input --json) || true
grep -q '"stdout":"BOOTED\\n"' <<< "$result" || die "the pack did not run a script: $result"
echo "It ran a Python script."

cd "$here"
gh release upload "$tag" "$work"/python-*.tinypack --clobber
for asset in python-aarch64.ext4 python-x86_64.ext4 SHA256SUMS; do
  gh release delete-asset "$tag" "$asset" --yes
done
# Nothing someone else put in the draft goes out, and the tag names this revision.
assets=$(gh release view "$tag" --json assets --jq '[.assets[].name] | sort | join(" ")')
[[ $assets == "python-aarch64.tinypack python-x86_64.tinypack" ]] || die "unexpected files in $tag: $assets"
gh release edit "$tag" --target "$(git rev-parse HEAD)" --draft=false --notes "Signed Python packs. aarch64 was not boot-tested."
echo "Published $tag"
