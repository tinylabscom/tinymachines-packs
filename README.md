# TinyMachines packs

Recipes for software that a TinyMachines machine can include as a signed
`.tinypack`. The pack format, its verifier and the launch checks are in
[tinymachines](https://github.com/auser/tinymachines); nothing there depends on
this repository.

| Pack | Software | Guests |
| --- | --- | --- |
| [`python`](python) | Alpine's CPython 3.14.11, no `pip` | `aarch64`, `x86_64` |

These are recipes, not published packs. No signed pack may be given to anyone
else until its packages' license terms have been reviewed: some are GPL.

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

## Update the pins

Edit `packages.txt`, build, and put the new digests in `disks.txt`. Alpine deletes
superseded packages, so also add each new one to this repository's `sources`
release, named by its SHA-256. `build.sh` falls back to that copy.
