#!/usr/bin/env bash
# Build the Python software disk for one guest architecture, from pinned Alpine
# packages, with a pinned mke2fs. The same inputs always give the same bytes.
# usage: python/build.sh aarch64|x86_64 NEW_DISK (on aarch64 or x86_64 Linux, as any user)
set -euo pipefail
[[ $# == 2 && $1 =~ ^(aarch64|x86_64)$ && ! -e $2 ]] || { sed -n '/^# usage/p' "$0" >&2; exit 2; }
# The pinned tools for this machine; the disk is the same whichever builds it.
host=$(uname -m)
case "$(uname -s) $host" in
  "Linux x86_64") patchelf=ce84f2447fb7a8679e58bc54a20dc2b01b37b5802e12c57eece772a6f14bf3f0 ;;
  "Linux aarch64") patchelf=ae13e2effe077e829be759182396b931d8f85cfb9cfe9d49385516ea367ef7b2 ;;
  *) echo "The pinned tools need aarch64 or x86_64 Linux; python/linux.sh runs this in Lima" >&2; exit 1 ;;
esac
arch=$1 disk=$2
here=$(cd "$(dirname "$0")" && pwd -P)
alpine=https://dl-cdn.alpinelinux.org/alpine/v3.25/main
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

# fetch URL PIN FILE: download, or take our release's copy, and check the pin.
fetch() {
  curl -fsSL --retry 3 -o "$3" "$1" ||
    # Alpine deletes superseded packages, so our release keeps a copy of each.
    curl -fsSL --retry 3 -o "$3" \
      "https://github.com/tinylabscom/tinymachines-packs/releases/download/sources/$2"
  sha256sum -c --status <<< "$2  $3" || { echo "${1##*/} does not match its pin" >&2; exit 1; }
}

# unpack SET ALPINE_ARCH DIR: check each package against its pin, then extract it.
unpack() {
  local pins
  pins=$(awk -v set="$1" '$1 == set { print $2, $3 }' "$here/packages.txt")
  mkdir "$3"
  while read -r name pin; do
    fetch "$alpine/$2/$name" "$pin" "$work/apk"
    # -p: the caller's umask must not decide what the guest may read.
    tar -xzpf "$work/apk" -C "$3" --exclude '.*' --warning=no-unknown-keyword
  done <<< "$pins"
}
unpack "$arch" "$arch" "$work/root"
unpack "tools-$host" "$host" "$work/tools"
chmod 0755 "$work/root"
# Name the loader and libraries inside Python itself, so that a `#!` line is all a
# program needs: the guest has neither at the usual paths.
fetch "https://github.com/NixOS/patchelf/releases/download/0.18.0/patchelf-0.18.0-$host.tar.gz" \
  "$patchelf" "$work/patchelf.tar.gz"
tar -xzf "$work/patchelf.tar.gz" -C "$work" ./bin/patchelf
at=/software/python
"$work/bin/patchelf" --set-interpreter "$at/lib/ld-musl-$arch.so.1" \
  --set-rpath "$at/usr/lib:$at/lib" "$work/root/usr/bin/python3.14"
# These need GPL libraries that packages.txt leaves out, and a program run in a
# machine uses neither: line editing at a prompt, and mpdecimal's C++ interface.
rm "$work/root"/usr/lib/python3.14/lib-dynload/readline.*.so "$work/root"/usr/lib/libmpdec++.so.*
# Alpine's packages leave these texts out. Python's own is beside its library.
install -d -m 0755 "$work/root/licenses"
install -m 0644 "$here"/licenses/* "$work/root/licenses"

tool() { "$work/tools/lib/ld-musl-$host.so.1" --library-path "$work/tools/lib:$work/tools/usr/lib" "$work/tools$1" "${@:2}"; }
# One fixed time and identity for everything in the image.
export SOURCE_DATE_EPOCH=1764547200 MKE2FS_CONFIG="$work/tools/etc/mke2fs.conf"
id=74696e79-6d61-4368-a96e-65732d707974
tool /sbin/mke2fs -q -F -t ext4 -b 4096 -m 0 -U $id -E "hash_seed=$id,root_owner=0:0" \
  -d "$work/root" "$work/disk" 64M
# Files belong to whoever ran this, and carry the time they were extracted.
(cd "$work/root" && find . -mindepth 1 | LC_ALL=C sort) | while read -r path; do
  for field in uid gid; do echo "sif \"${path#.}\" $field 0"; done
  for field in atime ctime crtime mtime; do echo "sif \"${path#.}\" $field @$SOURCE_DATE_EPOCH"; done
done > "$work/fix"
# mke2fs records whether this machine's `char` is signed, which only x86_64's is.
echo "ssv flags 1" >> "$work/fix"
tool /usr/sbin/debugfs -w -f "$work/fix" "$work/disk" > "$work/log" 2>&1
tool /sbin/e2fsck -fn "$work/disk" > "$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
cp "$work/disk" "$disk"
sha256sum "$disk"
