# TinyMachines packs

Software that a [TinyMachines](https://github.com/tinylabscom/tinymachines) machine can
include without building it: each pack is one signed `.tinypack` file. This
repository holds the recipes that make the packs. The pack format and every check
on it are in TinyMachines, which does not depend on this repository.

| Pack | Software | Guests | Booted on |
| --- | --- | --- | --- |
| [`python`](python) | Alpine's CPython 3.14.11, no `pip` or `readline` | `aarch64`, `x86_64` | Intel and Raspberry Pi 5 (Firecracker), Apple M1 (HVF) |

Each pack's [releases](https://github.com/tinylabscom/tinymachines-packs/releases) are
under its name, such as `python/3.14.11-r1`. The boots above used the signed packs in
`python/3.14.11-r0`, on 2026-12-29. Since then each release boots its `x86_64` pack on
Intel or AMD before it is published, and its `aarch64` pack nowhere.

## Official signing key

Official packs name the publisher `tinylabscom` and are signed with the key in
[`tinylabscom.public`](tinylabscom.public). Its ID is:

```
0daed2c999c1bd612b2a8560cbd80ad298ee08e548224a289034193fea2d0e257154375e915f5d53c87486e09f9a504a
```

Compare the ID with one you got from us some other way: whoever could change this
repository could change both.

This key replaced an earlier one on 2026-12-29. `python/3.14.11-r0` was published
before that, so it needs the
[earlier public key](https://raw.githubusercontent.com/tinylabscom/tinymachines-packs/7edc3afc2e25facc3e4b2f74277351b0d8626b16/tinylabscom.public),
whose ID is:

```
db1de3acb92e8a816689ae36485bb2a34c0672a73a30f383bcbe8dc504440af0777bc50949f56905c147c3295537065a
```

## How packs work

A pack is software someone else built and signed, ready to go into your machine. You
do not build it, and you do not have to trust wherever you downloaded it from.

```mermaid
flowchart LR
  P["Publisher signs a pack"] --> I["You install it with the publisher's key ID"]
  I --> S["You seal your program, a base and packs into one machine"]
  S --> L["Launch checks every signature, then boots"]
  L --> G["Your program finds the software at /software/NAME"]
```

**What is in the file.** A `.tinypack` is a signed manifest followed by the software.
The manifest gives the pack's name, publisher, guest architecture, memory needs and
the software's digest. The software is one of:

- a **disk**: a read-only ext4 image, up to 512 MiB, that the guest mounts at
  `/software/NAME`. It stays a disk, so nothing is unpacked into memory. Python is one;
- a **file archive**: up to 4 MiB of files that are added to the guest's root
  filesystem under `/opt/tinymachine`.

**Whom you trust.** A pack names its publisher but cannot vouch for itself. When you
install one, you give the publisher's public key and that key's ID. TinyMachines
then checks the signature and every byte, and trusts that key for packs only. A
project cannot add a publisher; only the owner of the computer can.

**Putting packs together.** `package seal` combines your program, a signed base (the
Linux kernel and first program that boot) and up to four packs, in the order you
name them, into one `.tinymachine` file:

- Disks sit side by side, each under its own name. Two with one name are refused.
- Archives share one filesystem. Two that contain the same file are refused, rather
  than one silently replacing the other.
- Every pack's minimum memory must be met. If you set no amount, the last pack that
  suggests one decides.
- The result is a new base, signed with your key, that contains the archives' files
  and names the exact disks. Each publisher's manifest and signature also go into the
  machine unchanged.

**At launch.** Before anything boots, TinyMachines checks the signatures on the
program, the base and each pack against your trust, and that the disks are the ones
the base names. Revoking a publisher's key therefore also stops machines already
sealed with its packs. A disk's contents are checked block by block as the guest
reads them, by the guest's kernel on Linux and by TinyMachines on a Mac: a changed
block gives a read error, never changed data.

**What a pack cannot do.** It does not choose the program that runs, open the network,
carry credentials or change another pack. Your program decides whether to use it.

## The list

[`index-v1.toml`](index-v1.toml) on `main` is how `tinymachine` finds official packs:
it reads it to fetch a pack by name, and installs only a file that has the listed size
and digest and the official signature. After publishing a release, run `just index`
and send the change as a pull request; `tinymachine` moves an installed pack to a
higher version only. A pack that older `tinymachine` releases or their bases cannot
run belongs in a new `index-v2.toml`, leaving `index-v1.toml` with what they can.

## Install a pack

```sh
gh release download python/3.14.11-r3 -R tinylabscom/tinymachines-packs -p python-aarch64.tinypack
tinymachine package install python-aarch64.tinypack --key tinylabscom.public --key-id KEY_ID
```

Take the pack for the guest's architecture, `aarch64` or `x86_64`.

`KEY_ID` is the SHA-384 of the publisher's public key. Get it from the publisher, not
from the page you downloaded the pack from: it is what decides whom you trust. The
command verifies the pack and adds it to your `owner-build.toml`.

Releases after `python/3.14.11-r0` also carry GitHub's record of the workflow that made
them, which does not depend on our key:

```sh
gh attestation verify python-aarch64.tinypack -R tinylabscom/tinymachines-packs \
  --signer-workflow tinylabscom/tinymachines-packs/.github/workflows/release.yml
```

Then seal it into a machine with a Linux program you compiled:

```sh
tinymachine package seal --program app --base disk-packs --pack python app.tinymachine
```

The first `tinymachine machine run --pack` sets up the `disk-packs` base on Apple
Silicon and on Linux with KVM, as `just builder` in TinyMachines does on a Mac. To run the machine from a config file, add a `[[packs]]` entry
with the publisher's trust; the
[TinyMachines README](https://github.com/tinylabscom/tinymachines#readme) shows both.

## Run Python in a machine

The pack declares the application `python`, so it runs with no program of yours:

```sh
tinymachine machine run --pack python -- python -c 'print(6*7)'
tinymachine package seal --pack python app.tinymachine -- python -c 'print(6*7)'
```

This needs `python/3.14.11-r2` or newer. A `tinymachine` built before
[applications](https://github.com/tinylabscom/tinymachines/pull/3) refuses that pack,
and a base built before them exits 126, so build both again (`just builder`).
The arguments are stored in the machine, so never pass a credential. `--env` is refused.

Your own program can start Python too, and it can be a Python script with the usual
first line:

```python
#!/usr/bin/env python3
import sys

print(sys.stdin.read().upper(), end="")
```

Seal it as any other program:

```sh
tinymachine package seal --program app.py --base disk-packs --pack python app.tinymachine
```

The machine takes `python3` from this pack. That line takes no options; for
`-I` or `-B`, name `/software/python/usr/bin/python3.14` instead, which works
while the pack is named `python`. A machine whose base predates script support
cannot start a `#!` program: build its base again.

This needs `python/3.14.11-r1` or newer: the `r0` pack cannot be named on a `#!` line.

## Build and sign

On x86_64 or ARM Linux, with `bash`, `curl`, `tar` and `debugfs`, or on a Mac with
[Lima](https://lima-vm.io) 2.3.2 or newer (`brew install lima`):

```sh
python/linux.sh check disks
```

This builds the disk for each guest in the new directory `disks`, checks both
against [`python/disks.txt`](python/disks.txt), and runs the interpreter for the machine
it is on. On a Mac all of that happens in a Linux VM named `tinymachines-packs`, made the
first time, that sees none of the Mac's files; `limactl delete tinymachines-packs` removes it.
Everything that goes in is pinned in
[`python/packages.txt`](python/packages.txt), and the two build tools' downloads
there and in [`python/build.sh`](python/build.sh), so every build gives the same bytes.

Sign a disk with a key you use for nothing else:

```sh
tinymachine key generate python
tinymachine package seal-pack --name python --publisher YOUR-NAME --arch x86_64 \
  --pack-version 1 \
  --disk disks/x86_64.ext4 --default-memory-mib 512 --minimum-memory-mib 512 \
  --key python.key python.tinypack
```

It writes `python.key`, which stays secret, and `python.public`, and prints the
key ID. Whoever installs the pack needs the public file and that ID. On a Mac with
a Secure Enclave, `python.key` works on that Mac only.

Keep `python.key` out of repositories and CI.

## Release

The **Release disks** workflow starts when `python/VERSION` or
`python/tinymachines.rev` changes on `main`, or when you run it. Approve it. It builds and checks
the disks, drafts a release named `python/VERSION`, then signs both packs and boots
the `x86_64` one with a Python script and by name. GitHub's `aarch64` runners have no KVM, so the
`aarch64` pack is not boot-tested there; [`python/boot-test.sh`](python/boot-test.sh)
runs the same check on an `aarch64` Linux machine with KVM, and the published
`python/3.14.11-r1` passed it on a Raspberry Pi 5. Last, the workflow
attests that this workflow made both packs and publishes them, with notes that give the
key ID, the digests, the recipe's revision and the Alpine packages. A published release
cannot be changed.

[`python/tinymachines.rev`](python/tinymachines.rev) is the TinyMachines revision
that signs and boots. Change it in a pull request to use a newer one.

The official key is a secret of the `release` environment, so whoever can approve
a run can sign. [`python/new-key.sh`](python/new-key.sh) replaces the key.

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

## Common commands

The [`Justfile`](Justfile) needs [`just`](https://just.systems), and all but `check`
and `build` need [`gh`](https://cli.github.com) or `git` signed in to GitHub:

| Command | What it does |
| --- | --- |
| `just` | Lists the commands |
| `just check [DIR]` | Builds and checks both disks, keeping them in the new directory `DIR` if given |
| `just build ARCH DISK` | Builds the disk for `aarch64` or `x86_64` as the new file `DISK` |
| `just index` | Rewrites `index-v1.toml` from the releases each pack's `VERSION` names |
| `just release` | Starts the **Release disks** workflow; signing still waits for approval |
| `just runs` | Shows recent workflow runs |
| `just main` | Switches to `main` and pulls |
| `just pr [OPTIONS]` | Pushes your branch, opens a pull request if it has none, and returns to `main` |

`just pr` needs a branch with everything committed. `OPTIONS`, such as `--title`, go
to `gh pr create`. When `auser` runs it, the pull request also merges itself once the
required check passes, if the repository's **Allow auto-merge** setting is on.

## Update the pins

Edit `packages.txt`, update `licenses` to match, build, and put the new digests in
`disks.txt`. Put the release's name in `python/VERSION`: Python's version, then `-r`
and a number that goes up with each release of ours. Alpine deletes superseded packages, so also add each new one to this
repository's `sources` release, named by its SHA-256. `build.sh` falls back to that
copy. When a GPL or LGPL package there changes, add its source and recipe too.
