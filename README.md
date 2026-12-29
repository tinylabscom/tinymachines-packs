# TinyMachines packs

Recipes for software that a TinyMachines machine can include as a signed
`.tinypack`. The pack format, its verifier and the launch checks are in
[tinymachines](https://github.com/auser/tinymachines); nothing there depends on
this repository.

| Pack | Software | Guests |
| --- | --- | --- |
| [`python`](python) | Alpine's CPython 3.14.11, no `pip` or `readline` | `aarch64`, `x86_64` |

These are recipes, not published packs.

## Build and sign

On x86_64 Linux, with `bash`, `curl`, `tar` and `debugfs`:

```sh
python/check.sh disks
```

This builds the disk for each guest in the new directory `disks`, checks both
against [`python/disks.txt`](python/disks.txt), and runs the x86_64 interpreter.
Everything that goes in, `mke2fs` included, is pinned in
[`python/packages.txt`](python/packages.txt), so every build gives the same bytes.

Sign a disk with a key you use for nothing else:

```sh
openssl genpkey -algorithm ML-DSA-87 -outform DER -out python-key.der
tinymachine package seal-pack --name python --publisher YOUR-NAME --arch x86_64 \
  --disk disks/x86_64.ext4 --default-memory-mib 512 --minimum-memory-mib 512 \
  --key python-key.der python.tinypack
```

It prints the pin for `[pack_sources.python]` in `owner-build.toml`. Signing
grants no trust: whoever builds a machine enrolls the key and pins the file.

## Run Python in a machine

Keep the name `python`: the guest mounts the disk at `/software/NAME`. The
machine's own program starts the interpreter; the pack does not change it. On an
`aarch64` guest the loader is `ld-musl-aarch64.so.1`.

```sh
PYTHONHOME=/software/python/usr /software/python/lib/ld-musl-x86_64.so.1 \
  --library-path /software/python/lib:/software/python/usr/lib \
  /software/python/usr/bin/python3.14 -I -S -B -c 'print("hello")'
```

## Licenses

The disk holds no GPL or LGPL library. `readline`, `libgcc` and `libstdc++` are left
out, with the one Python module and the one library that need them. `xz-libs` lists
GPL terms for XZ Utils as a whole; the disk has only its `liblzma`, which is 0BSD.
The other packages are permissive, and SQLite is public domain.

The license texts are in [`python/licenses`](python/licenses), from each project's
own release, and in `/licenses` on the disk. Python's is
`/usr/lib/python3.14/LICENSE.txt`. The `sources` release does hold GPL packages:
the pinned `e2fsprogs` that builds the disk, which is not on it.

## Update the pins

Edit `packages.txt`, update `licenses` to match, build, and put the new digests in `disks.txt`. Alpine deletes
superseded packages, so also add each new one to this repository's `sources`
release, named by its SHA-256. `build.sh` falls back to that copy.
