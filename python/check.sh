#!/usr/bin/env bash
# Build both disks, compare them with the digests in disks.txt, and compute with
# this machine's interpreter. A changed pin or recipe must change disks.txt too.
# usage: python/check.sh [NEW_DIR], which keeps the disks (on aarch64 or x86_64 Linux)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
out=${1:-$work/disks}
mkdir "$out"
for arch in aarch64 x86_64; do bash "$here/build.sh" "$arch" "$out/$arch.ext4"; done
(cd "$out" && sha256sum -c "$here/disks.txt")

# Read the files back out of the finished image: that is what a guest gets.
mkdir "$work/python"
debugfs=$(command -v debugfs || echo /usr/sbin/debugfs)
"$debugfs" -R "rdump / $work/python" "$out/$(uname -m).ext4" 2> /dev/null
said=$(env -i PYTHONHOME="$work/python/usr" "$work/python/lib/ld-musl-$(uname -m).so.1" \
  --library-path "$work/python/lib:$work/python/usr/lib" "$work/python/usr/bin/python3.14" -I -S -B -c \
  'import _bz2, _ctypes, _curses_panel, _decimal, _lzma, _sqlite3, hashlib, pyexpat, ssl, sys, zlib
print(sys.version.split()[0], sum(n * n for n in range(1001)), hashlib.sha384(b"tinymachines").hexdigest()[:16])')
[[ $said == "3.14.11 333833500 ab6bf96c28da2d02" ]] || { echo "Python said: $said" >&2; exit 1; }
echo "Python runs: $said"
