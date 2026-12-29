# Run by name: OCI images first, then signed packs

Date: 2026-12-29. Status: approved 2026-12-29.

Paths below are in [TinyMachines](https://github.com/tinylabscom/tinymachines) unless
they say otherwise. Line numbers and limits are as of its revision `5953c5b`.

## Intent

TinyMachines should feel like `smolvm` for command-line software: type a name,
and it runs in a VM. Today you download a pack, find a key ID, install it, set up
a base, write a program and seal it.

"Feel similar" means the experience, not every feature of the
[smol](https://smolmachines.com/registry) or [nono](https://nono.sh/registry)
registries.

## Goals

Phase A, OCI images:

```sh
tinymachine machine run python:3.12-slim -- -c 'print(1)'
tinymachine machine run node:22-alpine --env GREETING=hi -- -e 'console.log(process.env.GREETING)'
tinymachine machine run debian:12 --memory-mib 1024 -- bash -c 'ls /etc'
```

One command pulls a public image, converts it on your machine, seals it with
your own key and runs it. No program of your own, no `Dockerfile`, no Docker.

Phase B, signed packs:

```sh
tinymachine machine run app.py --pack python
tinymachine machine run app.py --pack python/3.14.11-r1
```

Packs are fetched by name. The official public key ships with `tinymachine`.
The catalog starts with `python`, `node`, `go` and `busybox`.

## Non-goals

- Servers: no ports, no long-running services, no persistent volumes.
- Coding agents and nono's sandbox rules: no outbound network, credential
  injection, interactive terminal or host folder access.
- A hosted registry or `search` command. The catalog is a table in the
  `tinymachines-packs` README.
- Private registries and registry logins.
- Building images, or adding packs to an image machine.

Servers and agents are a later, separate design. Section 6b of `specs/plan.md`
already plans ports, services and a credential proxy.

## Anti-goals

This would be a failure even if the commands worked, if:

- the guest gained a network device;
- a changed disk block could be read as good data;
- the program could forge its exit status or receipt, or reach the host channel;
- a `.tinymachine` needed the network to run;
- machines that don't use images got weaker protection or slower launch.

## Constraints

- The kernel and first program always come from a signed base. An image supplies
  a root filesystem, never a kernel.
- Network use happens only while building. A built machine runs offline.
- Both backends: HVF on Apple Silicon, Firecracker on Linux (`aarch64` and
  `x86_64`). `build` makes only `aarch64` today; `package seal` makes both.
- Input stays one bounded stdin message (65,495 bytes), no terminal.
- One vCPU.
- There is no official TinyMachines release yet: no signed base to download and
  no release trust. Linux has no builder.

## Approaches

**Order of work**

- **OCI images first (chosen).** Thousands of images without packaging or
  redistributing any. The catch: no publisher we trust signed them.
- **Signed packs first.** Clear publisher and licensing and less runtime change,
  but the catalog grows one recipe at a time.

**How an image runs**

- **The image's disk becomes the program's root (chosen).** Its own paths,
  loader and libraries work unchanged.
- **Mount it at `/software/NAME`, as packs are.** No new root handling, but
  absolute paths break, so most images fail.
- **Unpack it into the initramfs.** Costs RAM, and a pack's file archive is
  capped at 4 MiB.

## Phase A: design

### Get and convert the image

Reuse `mvm`'s `crates/mvm-fs` (Apache-2.0): registry client, layer unpack with
its hostile-archive checks, image config parsing and the pure-Rust ext4 writer
(`src/ext4`). Bring its attack tests with it. It depends on `mvm-core`,
`mvm-contract` and `mvm-http`, so those uses must be replaced or vendored. Don't
bring its verity code: TinyMachines has its own.

- Short names mean Docker Hub official images, as in `docker`. A full
  `registry/repo:tag` or `@sha256:` reference also works.
- A name that is a local file or folder keeps today's meaning.
- Verify every blob against its digest, and pick the guest's architecture.
- Cache the converted disk by image digest. A tag already resolved is reused;
  `--pull` resolves it again.
- Keep the image's file owners and modes.

### Run options

Arguments, `--env` and memory are sent at launch, not sealed into the machine,
so one cached machine per image serves every run (my call). This guest launch
path and `--memory-mib` are the only parts of 6b that phase A takes, and phase B
reuses them. No signed boot request or manifest redesign yet. `--env` accepts
any name, as the person typing it already controls the run.

### Sign and record

The machine is signed with the user's own key, created if missing. The signed
manifest records the image reference as typed, the resolved manifest digest and
the image's entrypoint, command, environment, working directory and user.
`package inspect` shows them. The first pull prints that the image is checked
only against the registry's digest, not against a publisher.

### Guest

- A new signed pack or application kind, "image root", distinct from a software
  disk. It is verified block by block as software disks are now.
- The guest mounts it read-only, puts a temporary in-memory writable layer over
  it, and runs the program with it as root. `/proc`, `/dev` and `/tmp` exist
  inside. Writes vanish with the machine and count against its memory.
- Arguments follow Docker: anything after `--` replaces the image's command and
  is appended to its entrypoint. `--env NAME=VALUE` adds to the image's
  environment. Values are not secrets; no credential enters the guest.
- The image's user is honored, root included. The program must still be unable
  to trace or signal the trusted first program, open vsock, or remount the
  verified disk. Dropping capabilities and using a PID namespace is left to the
  builder; a test must show each refusal.
- The image base's kernel adds what ordinary Linux software needs: the list the
  `builder` profile has in `tools/boot-bundle/build-kernel.sh` (futex, epoll,
  eventfd, timers, file locking, overlayfs and the rest), without the features
  that file denies. Add only what a witness needs.

### Limits

- `--memory-mib`, default 512, on both backends.
- The disk limit (512 MiB) rises to hold large images such as `node:22`,
  measured on HVF and on a Raspberry Pi 5. `node:22` and `golang:1.23` must
  work; poor measurements mean reworking disk handling, not lowering the target
  (my call). A too-large image refuses with both numbers.

### The base

Phase A uses a base built locally, as `just run` does now. `machine run` builds
it on first use where it can, and otherwise says what command to run.

### Errors

Refuse before boot, naming the cause: unknown image, no variant for this
architecture, unreachable registry with nothing cached, digest mismatch, image
over the disk limit, no command to run, entrypoint absent from the image.

### Done when

On HVF and Firecracker, the three commands under Goals, plus `golang:1.23` compiling
and running a file, `node:22` printing its version and `alpine` running a shell script, each print the expected
output and exit status. The second run works with no network. Tampering with a
disk block, a hostile layer and each guest escape above are refused.

## Phase B: design

Follows section 6b of `specs/plan.md`; this narrows it to what "run by name"
needs. `python/3.14.11-r0` is signed with the retired key and has no signed
version, so fetch by name starts at `r1`, which is still a draft.

- `--pack NAME[/VERSION]` fetches from this repository's releases over HTTPS;
  `publisher/pack/version` is anyone else; `./file.tinypack` is a local file.
- The version is signed into the pack manifest. A download whose name or version
  differs from the request refuses.
- The official public key ships with `tinymachine`; the official publisher name
  is reserved. An unknown publisher's fingerprint is shown and trusted only on a
  yes. Without a terminal, refuse unless the key is supplied.
- The guest starts a program from a pack with arguments and environment, so
  `app.py` needs no pack-specific loader path.
- `tinymachines-packs` gains `node`, `go` and `busybox` recipes like `python`'s,
  pinned and reproducible. `busybox` is GPL and `node` needs GCC's runtime
  libraries, so publish their sources in the `sources` release.
- `tinymachines` builds and releases the signed base and the `tinymachine`
  program, so no checkout or local build is needed. The base has its own signing
  key, and each release carries the kernel source, config and any patches.
  `tinymachines-packs` releases only packs.

## Decisions this changes

- `specs/plan.md` 6b says no pack "carries a bootable disk or kernel". An image
  root is a disk the program runs from. It still carries no kernel.
- The program has run as uid 65534. Image machines may run it as root inside
  the VM.
- OCI imports are listed as deferred (`specs/plan.md` ~1666 and ~2328). This
  takes them up.

## Left to the builder

Crate layout for the reused code, manifest encoding, how the writable layer and
isolation are set up, cache location and cleanup, and the order of work inside a
phase. Phase A and phase B each get their own plan.
