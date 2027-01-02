#!/usr/bin/env bash
# Build packs from their locks, signed with a throwaway key, and boot the ones for this
# machine's architecture. check.yml runs this on x86_64. GitHub has no aarch64 machine
# with KVM, so run it on one, such as a Raspberry Pi 5, for the aarch64 packs.
# Every pack is tested, for at most 15 minutes, and it fails if any did.
# usage: release/boot-packs.sh DIR [NAME...] (Linux with KVM, not as root; all packs if none is named)
# DIR keeps TinyMachines and its guest for the next run; the first takes much longer.
set -euo pipefail
[[ $# -ge 1 && $1 != -* ]] || { sed -n '/^# usage/,/^# DIR/p' "$0" >&2; exit 2; }
die() { echo "$*" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd -P)
[[ $(uname -s) == Linux ]] || die "This needs Linux"
[[ $(id -u) != 0 ]] || die "Run this as an ordinary user"
[[ -r /dev/kvm && -w /dev/kvm ]] || die "No read and write access to /dev/kvm"
command -v cargo > /dev/null || die "Missing cargo: install Rust from https://rustup.rs"
mkdir -p "$1"
dir=$(cd "$1" && pwd -P)
names=("${@:2}")
if [[ ${#names[@]} == 0 ]]; then
  for recipe in "$here"/../packs/*.toml; do names+=("$(basename "$recipe" .toml)"); done
fi
for name in "${names[@]}"; do
  [[ -f $here/../packs/$name.toml && -f $here/../packs/$name.test ]] || die "no pack $name"
done
exec 9> "$dir/lock"
flock -n 9 || die "Another run is using $dir"

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
rev=$(cat "$here/tinymachines.rev")
[[ $rev =~ ^[0-9a-f]{40}$ ]] || die "release/tinymachines.rev is not a commit"
tm=$dir/tinymachines
# The marker is written last, so a run that was cut short is built again.
if [[ $(cat "$dir/ready" 2> /dev/null) != "$rev" ]]; then
  rm -rf "$dir/ready" "$tm"
  "$here/tinymachines.sh" "$tm"
  bash "$tm/tools/seed/linux-fixtures.sh" "$dir/guest"
  echo "$rev" > "$dir/ready"
fi

export TINYMACHINES_HOME=$work/home
cli=$tm/target/release/tinymachine
arch=$(uname -m)
failed=()
for name in "${names[@]}"; do
  echo "== $name for $arch"
  if "$cli" package build "$here/../packs/$name.toml" "$work/packs" 9>&- &&
    timeout --kill-after=30s 15m "$here/boot-test.sh" "$name" "$work/packs/$name-$arch.tinypack" \
      "$TINYMACHINES_HOME/state/keys/pack.public" "$cli" "$dir/guest/fixtures" 9>&-; then
    echo "PASS $name $arch"
  else
    echo "FAIL $name $arch"
    failed+=("$name")
  fi
done
[[ ${#failed[@]} == 0 ]] || die "Failed on $arch: ${failed[*]}"
echo "All passed on $arch: ${names[*]}"
