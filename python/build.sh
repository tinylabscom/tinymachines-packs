#!/usr/bin/env bash
# Build the Python software disk for one guest architecture, from pinned Alpine
# packages, with a pinned mke2fs. The same inputs always give the same bytes.
# usage: python/build.sh aarch64|x86_64 NEW_DISK (on x86_64 Linux, as any user)
set -euo pipefail
[[ $# == 2 && $1 =~ ^(aarch64|x86_64)$ && ! -e $2 ]] || { sed -n '/^# usage/p' "$0" >&2; exit 2; }
[[ $(uname -sm) == "Linux x86_64" ]] || { echo "The pinned mke2fs needs x86_64 Linux" >&2; exit 1; }
arch=$1 disk=$2
here=$(cd "$(dirname "$0")" && pwd -P)
alpine=https://dl-cdn.alpinelinux.org/alpine/v3.25/main
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT

# unpack SET ALPINE_ARCH DIR: check each package against its pin, then extract it.
unpack() {
  mkdir "$3"
  while read -r name pin; do
    curl -fsSL --retry 3 -o "$work/apk" "$alpine/$2/$name" ||
      # Alpine deletes superseded packages, so our release keeps a copy of each.
      (cd "$here" && gh release download sources -p "$pin" -O "$work/apk" --clobber)
    echo "$pin  $work/apk" | sha256sum -c --status || { echo "$name does not match its pin" >&2; exit 1; }
    # -p: the caller's umask must not decide what the guest may read.
    tar -xzpf "$work/apk" -C "$3" --exclude '.*' --warning=no-unknown-keyword
  done < <(awk -v set="$1" '$1 == set { print $2, $3 }' "$here/packages.txt")
}
unpack "$arch" "$arch" "$work/root"
unpack tools x86_64 "$work/tools"
chmod 0755 "$work/root"
# These need GPL libraries that packages.txt leaves out, and a program run in a
# machine uses neither: line editing at a prompt, and mpdecimal's C++ interface.
rm "$work/root"/usr/lib/python3.14/lib-dynload/readline.*.so "$work/root"/usr/lib/libmpdec++.so.*
# Let a script start with `#!/software/python/bin/python3`. The kernel looks for the
# loader where the interpreter says, and the loader for its libraries in ../etc. The
# new path is no longer than the old one, so it is written over it.
mkdir "$work/root/bin"
ln -s "../lib/ld-musl-$arch.so.1" "$work/root/bin/ld"
ln -s ../usr/bin/python3.14 "$work/root/bin/python3"
echo /software/python/lib:/software/python/usr/lib > "$work/root/etc/ld-musl-$arch.path"
chmod 0644 "$work/root/etc/ld-musl-$arch.path"
python=$work/root/usr/bin/python3.14 old=/lib/ld-musl-$arch.so.1 new=/software/python/bin/ld
LC_ALL=C sed -i "s|$old\x00|$new$(printf '\\x00%.0s' $(seq $((${#old} - ${#new} + 1))))|" "$python"
grep -qaF "$new" "$python"
# Alpine's packages leave these texts out. Python's own is beside its library.
install -d -m 0755 "$work/root/licenses"
install -m 0644 "$here"/licenses/* "$work/root/licenses"

tool() { "$work/tools/lib/ld-musl-x86_64.so.1" --library-path "$work/tools/lib:$work/tools/usr/lib" "$work/tools$1" "${@:2}"; }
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
tool /usr/sbin/debugfs -w -f "$work/fix" "$work/disk" > "$work/log" 2>&1
tool /sbin/e2fsck -fn "$work/disk" > "$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
cp "$work/disk" "$disk"
sha256sum "$disk"
