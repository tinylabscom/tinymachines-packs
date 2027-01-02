#!/usr/bin/env bash
# Boot a signed pack under Firecracker and run packs/NAME.test, which calls `by_name`
# and `script` below.
# check.yml and release.sh run this on x86_64; run it on an arm64 machine for the aarch64 pack.
# usage: release/boot-test.sh NAME PACK PUBLIC_KEY TINYMACHINE FIXTURES_DIR (Linux with KVM, the pack's arch)
# FIXTURES_DIR is `tools/seed/linux-fixtures.sh`'s `fixtures` directory in TinyMachines.
set -euo pipefail
[[ $# == 5 && -f $2 && -f $3 && -x $4 && -d $5 ]] || { sed -n '/^# usage/,/^# FIX/p' "$0" >&2; exit 2; }
die() { echo "$*" >&2; exit 1; }
absolute() { echo "$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"; }
name=$1 pack=$(absolute "$2") public=$(absolute "$3") cli=$(absolute "$4") guest=$(absolute "$5")
root=$(cd "$(dirname "$0")/.." && pwd -P)
# A pack that asks for more memory than the usual 512 MiB gets it.
memory=$(sed -n 's/^memory_mib = //p' "$root/packs/$name.toml")
key_id=$(shasum -a 384 "$public" | cut -d' ' -f1)
arch=$(uname -m)

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
chmod 700 "$work"
cd "$work"
umask 077
export TINYMACHINES_HOME=$work/home
"$cli" init > /dev/null
# A throwaway base on the guest that users' packs run on. Its keys and trust last only
# for this run.
for role in boot app; do
  "$cli" key generate "$role" > /dev/null
  publisher=fixture
  [[ $role == app ]] || publisher=boot-fixture
  printf 'version = 1\nsuite = "tm-dev-mldsa87-sha384-v1"\ngeneration = 1\nvalid_from = 0\nvalid_until = %s\npublisher = "%s"\npublic_key = "%s"\nrevoked_keys = []\nrevoked_manifests = []\n' \
    $(($(date +%s) + 3600)) "$publisher" "$(od -An -v -tx1 "$role.public" | tr -d ' \n')" > "$role-trust.toml"
done
pin=$("$cli" base seal-fixture --arch "$arch" --software-mount --kernel "$guest/image/kernel" \
  --initramfs "$guest/image/initramfs.cpio" --provenance "$guest/image/boot.provenance" \
  --key boot.key base.boot | sed 's/.*sha384://')
trust='snapshot = "boot-trust.toml"
publisher = "boot-fixture"
minimum_generation = 1'
printf '%s\n' 'boot_signing_key = "boot.key"' 'workload_base = "base.boot"' "workload_base_pin = \"$pin\"" \
  'app_signing_key = "app.key"' '[workload_base_trust]' "$trust" '[prepared_base_trust]' "$trust" > owner-build.toml
"$cli" package install "$pack" --key "$public" --key-id "$key_id" --config owner-build.toml
pack_trust=$(ls packs/*trust.toml)
cat > run.toml << TOML
app_trust = "app-trust.toml"
app_publisher = "fixture"
app_minimum_generation = 1
boot_trust = "boot-trust.toml"
boot_publisher = "boot-fixture"
boot_minimum_generation = 1
max_vcpus = 1
max_memory_mib = ${memory:-512}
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
tests=0
# Seal a machine with SEAL_OPTIONS, run it, and compare what it prints.
boots() { # OUTPUT INPUT SEAL_OPTIONS...
  local machine result
  tests=$((tests + 1))
  machine=test-$tests.tinymachine
  printf '%s\n' "$2" > input
  sealed=$("$cli" package seal --pack "$name" --config owner-build.toml \
    ${memory:+--memory-mib "$memory"} "$machine" "${@:3}")
  { printf 'expected_application = "%s"\n' "$(awk -F'sha384:' '/^application/ { print $2 }' <<< "$sealed")"
    cat run.toml; } > "$machine.toml"
  result=$(RUST_LOG=debug "$cli" machine run "$machine" --config "$machine.toml" --input input --json 2> log || true)
  grep -qF "\"stdout\":\"$1\\n\"" <<< "$result" ||
    { cat log >&2; die "$name did not print $1: $result"; }
}
# An application the pack declares, by its name, must print OUTPUT.
by_name() { # OUTPUT WORDS...
  boots "$1" "" -- "${@:2}"
  echo "It ran $2 by name."
}
# The `#!` script on stdin, given INPUT, must print OUTPUT.
script() { # OUTPUT INPUT
  cat > program
  boots "$1" "$2" --program program
  echo "It ran a script."
}
# shellcheck source=/dev/null
source "$root/packs/$name.test"
[[ $tests -gt 0 ]] || die "packs/$name.test tests nothing"
