# TinyMachines packs

Software that a [TinyMachines](https://github.com/auser/tinymachines) machine can
include without building it: each pack is one signed `.tinypack` file. This
repository holds the recipes that make the packs. The pack format and every check
on it are in TinyMachines, which does not depend on this repository.

| Pack | Software | Guests | Booted on |
| --- | --- | --- | --- |
| [`python`](python) | Alpine's CPython 3.14.11, no `pip` or `readline` | `aarch64`, `x86_64` | Intel and Raspberry Pi 5 (Firecracker), Apple M1 (HVF) |

Each pack's [releases](https://github.com/tinylabscom/tinymachines-packs/releases) are
under its name, such as `python/python-3.14.11-r0`. The boots above used the signed
packs in that release, once, on 2026-12-29; CI rebuilds the disks but boots nothing.

## Official signing key

Official packs name the publisher `tinylabscom` and are signed with the key in
[`tinylabscom.public`](tinylabscom.public). Its ID is:

```
db1de3acb92e8a816689ae36485bb2a34c0672a73a30f383bcbe8dc504440af0777bc50949f56905c147c3295537065a
```

Compare the ID with one you got from us some other way: whoever could change this
repository could change both.

## How a pack works

- **Contents.** A pack holds a read-only disk, which the guest mounts at
  `/software/NAME`, or a small archive of files. Beside it is a manifest with the
  pack's name, publisher, guest architecture, memory needs and the contents' digest.
- **Signed.** The publisher signs the manifest. A pack never carries its own trust:
  you give TinyMachines the publisher's key and its ID.
- **Composable.** A machine takes up to four packs, in the order you name them. The
  build refuses packs that conflict. Each publisher's signature stays in the machine.
- **Checked again at launch.** The kernel and base that boot are signed too. A
  launch checks the machine, its base and every pack against your trust, and
  refuses a changed byte. The guest checks each disk block as it reads it.
- **Software only.** A pack cannot choose the program that runs, open the network
  or carry credentials.

## Install a pack

```sh
gh release download python/python-3.14.11-r0 -R tinylabscom/tinymachines-packs -p python-aarch64.tinypack
tinymachine package install python-aarch64.tinypack --key tinylabscom.public --key-id KEY_ID
```

Take the pack for the guest's architecture, `aarch64` or `x86_64`.

`KEY_ID` is the SHA-384 of the publisher's public key. Get it from the publisher, not
from the page you downloaded the pack from: it is what decides whom you trust. The
command verifies the pack and adds it to your `owner-build.toml`.

Then seal it into a machine with a Linux program you compiled:

```sh
tinymachine package seal --program app --base disk-packs --pack python app.tinymachine
```

`just builder` in TinyMachines sets up the `disk-packs` base, on Apple Silicon. On
Linux, make one with `tinymachine base seal-fixture --software-mount` and name it in
`owner-build.toml`. To run the machine from a config file, add a `[[packs]]` entry
with the publisher's trust; the
[TinyMachines README](https://github.com/auser/tinymachines#readme) shows both.

## Run Python in a machine

The pack adds Python but does not start it: your program does, and it can be a
Python script. Its first line names the pack's interpreter:

```python
#!/software/python/usr/bin/python3.14 -IB
import sys

print(sys.stdin.read().upper(), end="")
```

Seal it as any other program:

```sh
tinymachine package seal --program app.py --base disk-packs --pack python app.tinymachine
```

Linux takes one option on that first line, so combine them, as `-IB` does. Keep
the pack's name `python`, because the interpreter's path contains it. A machine
whose base predates script support cannot start a `#!` program: build its base
again.

The published `python/python-3.14.11-r0` pack predates this and cannot be named on
a `#!` line. Until a newer one is published, build and sign your own.

## Build and sign

On x86_64 Linux, with `bash`, `curl`, `tar` and `debugfs`:

```sh
python/check.sh disks
```

This builds the disk for each guest in the new directory `disks`, checks both
against [`python/disks.txt`](python/disks.txt), and runs the x86_64 interpreter.
Everything that goes in is pinned in
[`python/packages.txt`](python/packages.txt), and the two build tools' downloads
there and in [`python/build.sh`](python/build.sh), so every build gives the same bytes.

Sign a disk with a key you use for nothing else. OpenSSL must be 3.5 or newer:

```sh
openssl genpkey -algorithm ML-DSA-87 -outform DER -out python-key.der
tinymachine package seal-pack --name python --publisher YOUR-NAME --arch x86_64 \
  --disk disks/x86_64.ext4 --default-memory-mib 512 --minimum-memory-mib 512 \
  --key python-key.der python.tinypack
```

It prints the publisher key ID to give to whoever installs the pack. They also need
the public key, which is the last 2,592 bytes of its DER form:

```sh
openssl pkey -in python-key.der -inform DER -pubout -outform DER | tail -c 2592 > python-pack.public
shasum -a 384 python-pack.public   # the same key ID
```

Keep `python-key.der` out of repositories and CI.

## Release

1. Run the **Release disks** workflow. It builds and checks both disks and puts them
   in a draft release named `python/python-VERSION`, unsigned.
2. Sign each disk as above, with `--publisher tinylabscom`, on the machine that holds
   the official key. That key never goes to CI, so this step stays manual.
3. Upload both `.tinypack` files to the draft. Install and boot them.
4. Delete the `.ext4` files and `SHA256SUMS` from the draft, then publish it. Users
   need only the packs: each one contains its disk.

## Licenses

The recipes in this repository are under the [Apache License 2.0](LICENSE). The
software they package keeps its own licenses.

The disk holds no GPL or LGPL library. `readline`, `libgcc` and `libstdc++` are left
out, with the one Python module and the one library that need them. `xz-libs` lists
GPL terms for XZ Utils as a whole; the disk has only its `liblzma`, which is 0BSD.
The other packages are permissive, and SQLite is public domain.

The license texts are in [`python/licenses`](python/licenses), from each project's
own release, and in `/licenses` on the disk. Python's is
`/usr/lib/python3.14/LICENSE.txt`. The `sources` release does hold GPL packages:
the pinned `e2fsprogs` that builds the disk and `patchelf` that prepares Python,
neither of which is on it. Their
source is in the same release: `e2fsprogs-1.47.4.tar.gz` and
`util-linux-2.42.4.tar.xz` (for `libblkid`), and `patchelf-0.18.0.tar.gz`. The
first two come with the Alpine recipe and
patches that built it (`alpine-NAME-recipe-COMMIT.tar.gz`).

## Update the pins

Edit `packages.txt`, update `licenses` to match, build, and put the new digests in
`disks.txt`. Alpine deletes superseded packages, so also add each new one to this
repository's `sources` release, named by its SHA-256. `build.sh` falls back to that
copy. When a GPL or LGPL package there changes, add its source and recipe too.
