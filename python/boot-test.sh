#!/usr/bin/env bash
# Boot a signed pack under Firecracker with a `#!/usr/bin/env python3` script, then by name.
# release.sh runs this on x86_64; run it on an arm64 machine for the aarch64 pack.
# usage: python/boot-test.sh PACK TINYMACHINE FIXTURES_DIR (Linux with KVM, the pack's arch)
# FIXTURES_DIR is `tools/seed/linux-fixtures.sh`'s `fixtures` directory in TinyMachines.
set -euo pipefail
[[ $# == 3 && -f $1 && -x $2 && -d $3 ]] || { sed -n '/^# usage/,/^# FIX/p' "$0" >&2; exit 2; }
die() { echo "$*" >&2; exit 1; }
absolute() { echo "$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"; }
pack=$(absolute "$1") cli=$(absolute "$2") guest=$(absolute "$3")
public=$(cd "$(dirname "$0")/.." && pwd -P)/tinylabscom.public
key_id=$(shasum -a 384 "$public" | cut -d' ' -f1)
arch=$(uname -m)

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
chmod 700 "$work"
cd "$work"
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
pin=$("$cli" base seal-fixture --arch "$arch" --software-mount --kernel "$guest/mailbox/kernel" \
  --initramfs "$guest/mailbox/initramfs.cpio" --provenance "$guest/mailbox/boot.provenance" \
  --key boot.key base.boot | sed 's/.*sha384://')
trust='snapshot = "boot-trust.toml"
publisher = "boot-fixture"
minimum_generation = 1'
printf '%s\n' 'boot_signing_key = "boot.key"' 'workload_base = "base.boot"' "workload_base_pin = \"$pin\"" \
  'app_signing_key = "app.key"' '[workload_base_trust]' "$trust" '[prepared_base_trust]' "$trust" > owner-build.toml
"$cli" package install "$pack" --key "$public" --key-id "$key_id" --config owner-build.toml
printf '#!/usr/bin/env python3\nimport sys\nprint(sys.stdin.read().upper(), end="")\n' > app.py
sealed=$("$cli" package seal --program app.py --pack python --config owner-build.toml app.tinymachine)
pack_trust=$(ls packs/*trust.toml)
cat > run.toml << TOML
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
# Run the machine `package seal` just described, and print the result.
run() { # SEAL_OUTPUT MACHINE [OPTIONS]
  { printf 'expected_application = "%s"\n' "$(awk -F'sha384:' '/^application/ { print $2 }' <<< "$1")"
    cat run.toml; } > "$2.toml"
  "$cli" machine run "$2" --config "$2.toml" "${@:3}" --json || true
}
echo booted > input
result=$(run "$sealed" app.tinymachine --input input)
grep -q '"stdout":"BOOTED\\n"' <<< "$result" || die "the pack did not run a script: $result"
echo "It ran a Python script."
sealed=$("$cli" package seal --pack python --config owner-build.toml name.tinymachine -- python -c 'print(6*7)')
result=$(run "$sealed" name.tinymachine)
grep -q '"stdout":"42\\n"' <<< "$result" || die "the pack did not run by name: $result"
echo "It ran Python by name."
