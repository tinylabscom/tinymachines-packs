#!/usr/bin/env bash
# Build tm-claude's release tarballs: the same bytes from the same sources.
# usage: packs/claude-code/build-entrypoint.sh TINYMACHINES_DIR NEW_DIR (Zig 0.16.0 on PATH)
set -euo pipefail
[[ $# == 2 ]] || { sed -n '/^# usage/p' "$0" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd -P)
[[ $(zig version) == 0.16.0 ]] || { echo "needs Zig 0.16.0, not $(zig version)" >&2; exit 1; }
mkdir "$2"
for arch in aarch64 x86_64; do
  zig cc -target "$arch-linux-musl" -static -Os -s -Wall -Wextra -Werror \
    -I "$1/tools/boot-bundle" -o "$2/$arch" "$here/tm-claude.c"
  # Fixed names, order, modes, owners and times. The program holds musl, whose license
  # goes with it.
  python3 -I - "$2/$arch" "$here/../licenses/musl" "$2/tm-claude-$arch.tar.gz" <<'PYTHON'
import gzip, io, sys, tarfile

program, license, out = sys.argv[1:]
with open(out, "wb") as raw, gzip.GzipFile("", "wb", 9, raw, 0) as packed:
    with tarfile.open(fileobj=packed, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        for name, source, mode in (("COPYRIGHT.musl", license, 0o644), ("tm-claude", program, 0o755)):
            with open(source, "rb") as file:
                data = file.read()
            entry = tarfile.TarInfo(name)
            entry.size, entry.mode = len(data), mode
            tar.addfile(entry, io.BytesIO(data))
PYTHON
  rm "$2/$arch"
done
(cd "$2" && shasum -a 256 -- *.tar.gz)
