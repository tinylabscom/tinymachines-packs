# Claude Code pack design

Status: **approved** by the owner, 2027-01-01. Nothing is published until the steps under "Before publishing" are done.
Facts are from tinymachines `531dd18` unless said otherwise.

## Intent

The second official pack (`specs/plan.md`, "Second official pack: Claude Code"): one
prompt in, one reply out, from the unmodified Claude Code binary in a machine with no
network. The user's API key stays on the host.

Not in this version: tools, MCP, hooks, a shared workspace, follow-up turns, sessions,
subscription sign-in, choosing a model.

## What exists

| Piece | State |
| --- | --- |
| Host checks the guest's one Messages request, substitutes the key, streams the reply from `api.anthropic.com` (`tm-runtime/src/claude*`) | Built; live turns passed on HVF and Firecracker before #140, not rerun since |
| Guest entrypoint: loopback server, runs Claude Code with a placeholder key | Test program only (`tests/support/claude-turn-app.c`) |
| `--model-credential FILE` (mode 0600) | Built, for sealed machines and project builds; **not** for `--pack` runs |
| Disk from pinned npm tarball and Debian glibc | Fixture script (`tools/seed/claude-fixture.sh`), version 2.1.337 |
| Deterministic ext4 writer and tar layer flattening (`tm-oci`) | Built, used for OCI images |
| Download a published pack by name (`PUBLISHED`, size and SHA-384 pins) | Built, whole `.tinypack` files only |
| Release scripts for several packs (`tools/`) | Planned: Task 5 of the packs-by-name plan, not started |

## Distribution

Anthropic's binary is never in our releases or packs we host (decision log,
"Anthropic terms for the host-held model key"). The user's machine downloads it.

### Approaches

1. **Sign the pack, assemble it on the user's machine (recommended).** We publish the
   signed prefix (manifest and signature, a few KB) and a `parts` tarball of what we may
   ship: our entrypoint, glibc and licence texts. `tinymachine` downloads both and
   Anthropic's npm tarball, builds the disk with the `tm-oci` writer, and appends it to
   the prefix. The result is byte for byte an ordinary `.tinypack`, checked against the
   same size and SHA-384 pin as `python`. No format change.
   Cost: any change to the writer's output breaks the pin, so pack and `tinymachine`
   revision move together.
2. **Build a local pack signed with the user's key.** Less code, but no official
   signature, so nothing says the disk is the one we tested.
3. **Ship the binary in the release.** Same as `python`, but needs an agreement with
   Anthropic that we do not have.

```mermaid
flowchart LR
  R["Our release: signed prefix, parts tarball"] --> B["tinymachine builds the disk"]
  N["npm: pinned Claude Code tarball"] --> B
  B --> P["prefix + disk = .tinypack, checked against the pin"]
```

Every download is checked by size and digest before use. A mismatch installs nothing.
Before downloading, the command prints each URL and size, and that Claude Code is
Anthropic's software under Anthropic's terms, billed to the user's key.

### The pack

- Name `claude-code`, version `2.1.358-r0`, architectures `aarch64` and `x86_64`,
  publisher `tinylabscom`, the existing key.
- Disk: `bin/tm-claude` (ours, static), `lib/` (glibc), `package/` (the npm package
  unchanged), `licenses/`. The loader is named on the command line; the binary is not
  patched.
- Applications `claude`, program `bin/tm-claude`, and `version` (the same program with
  `--version`, so a release can be boot-tested without a key). No user arguments or `--env`.
- glibc is LGPL, so its source goes in the `sources` release, as Task 5 and 6 do.
- 2.1.358 (owner, 2027-01-01), for a smaller disk. The host check was captured from
  2.1.337, so it is captured again from 2.1.358 before the pack is built.

## Commands

No new subcommand.

```sh
printf 'Explain vsock in two sentences' |
  tinymachine machine run --pack claude-code --model-credential ~/.config/anthropic.key -- claude
```

- The prompt is standard input (or `--input FILE`), never an argument: arguments are
  sealed into the machine. One machine file is therefore reused for every prompt.
- The reply is standard output. A failed turn is a non-zero exit and a line on standard
  error saying the host refused the request or the upstream failed. The guest is told no
  more than that today, and this design does not change the protocol.
- Trailing whitespace in the prompt is ignored by both the entrypoint and the host, which
  require the request's text to equal the submitted prompt.
- `--model-credential`, or its existing variable `TINYMACHINES_MODEL_CREDENTIAL` (a path,
  never the key), starts working on `--pack` runs. A `model_credential` stored in a
  config file is not applied to them, so no key is granted without being asked for.
- `--pack claude-code` without a key refuses before downloading or booting. The published
  list records that this pack needs one; there is no manifest field. A sealed machine run
  without a key fails at the request, with the refusal above.
- `package seal --pack claude-code app.tinymachine -- claude` works as for any pack; the
  sealed file holds the binary, so sharing it is redistribution. Say so in the README.

## The key and the one turn

The guest gets a placeholder and has no network device. The host builds the upstream
request itself from the submitted prompt and its own constants, sends the real key only
over TLS to `api.anthropic.com`, and allows one request per run. This is all built.
Raise the witness limits, each checked on the host:

| Limit | Witness | Proposed |
| --- | --- | --- |
| Prompt | within a 16 KiB request | 16 KiB of UTF-8 |
| Request from the guest | 16 KiB | 65,495 bytes (the guest's frame bound) |
| Output tokens | 256 | 4,096 |
| Model | `claude-sonnet-4-6` | unchanged |
| Duration | no cap; 10 min of upstream silence fails | unchanged |

The guest entrypoint and the host must agree on the token limit.

Passing `--model-credential` lets whatever is in that machine make one request with the
user's key. That is the same grant project builds give today.

## Memory and disk

| | Limit |
| --- | --- |
| Software disk | 512 MiB, the existing maximum. With 2.1.337 the `aarch64` disk was 395 MiB; 2.1.358 should be about 58 MiB smaller |
| Guest memory | default and minimum 512 MiB, so `--memory-mib` is only needed to go higher |
| Host disk, first run | about 200 MB downloaded, a pack of about 0.5 GB and a sealed machine of about 0.5 GB |

The downloads are deleted once the pack is installed. Not yet measured: peak guest
memory during a full-length reply, and whether the `x86_64` disk has room to spare. If
either does not fit, stop and ask before raising a limit.

## Changes

No new crate, and none for a pack. The application is the pack's: its entrypoint and
recipe live here. `tinymachines` changes only what a pack cannot carry, because a pack
runs in the guest and the key stays on the host.

`tinymachines`, in existing crates:

1. `claude.rs`, the host check that already exists: the limits above.
2. `--model-credential` on `--pack` runs.
3. `packs.rs`: a published pack may list parts to assemble; build with `tm-oci`.
4. A command or test helper that writes the disk the same way, for the release
   (`SealedPack::write` in `tm-build` already writes prefix and disk).

`tinymachines-packs`, on top of Task 5: a `claude-code/` directory with the entrypoint
(errors on standard error, prompt passed after `--`) and the recipe. Its release signs the
pack, publishes only the prefix and `parts`, and **fails if any asset is a whole pack, a
disk or the Claude binary**. The workflow downloads Claude Code to build and boot-test.
The boot test runs `--version` only; CI holds no API key.

Order: Task 5 and phase B's `run.rs`/`packs.rs` work first, then this.

## Checks

- Both architectures assemble to the pinned bytes, on macOS and Linux.
- Wrong or truncated npm tarball, parts or prefix: refused, nothing installed.
- No key, a key file that is not 0600, an oversized prompt, a second request: refused.
- One live turn with an owner-run key on HVF, and Firecracker `x86_64` and `aarch64`,
  before the pack is announced. A skipped test is not a witness.
- The key appears in no output, log, receipt or machine file.

## Before publishing (owner)

Not legal advice. The legal page, read again 2027-01-01, says products running Claude
Code require agreeing to the Commercial Terms, even though we ship no binary; the binary
must be unmodified with no built-in authentication method removed or restricted; each
user brings their own credential and billing; and we may not "intermediate Claude usage".

1. Agree to the Commercial Terms.
2. Ask Anthropic: is a host holding the user's key for a sandboxed guest allowed; does
   `--bare`, which skips OAuth, count as restricting sign-in; is a pack named
   `claude-code` acceptable use of the name; does this download arrangement need more?
3. If the answer to any is no, do not publish.

Until then the code can be built and tested with the owner's own key.
