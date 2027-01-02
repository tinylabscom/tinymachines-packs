# Claude Code Pack Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `tinymachine machine run --pack claude-code --model-credential FILE -- claude` sends standard input to Claude Code in a machine with no network and prints the reply.

**Architecture:** The host check and key substitution already exist. We raise their limits, ship the entrypoint on the pack's disk, allow the key on `--pack` runs, and let `tinymachine` assemble the signed pack on the user's machine from a published signature prefix, our `parts` tarball and Anthropic's npm tarball.

**Tech Stack:** Rust (`tm-runtime`, `tm-oci`, `tm-client`, the CLI), C entrypoint, Bash recipes, GitHub releases.

**Spec:** `docs/superpowers/specs/2027-01-01-claude-code-pack-design.md` in `tinymachines-packs`.

Paths are in `tinylabscom/tinymachines` unless marked `packs:`. Written against `531dd18`.

## Global Constraints

- Tasks 1, 2, 4 and 8 can start now; Task 8 comes before Task 6. Tasks 3 and 5 wait for the packs-by-name plan's `run.rs` and `packs.rs` changes to merge; re-read both first. Task 6 needs that plan's Task 5.
- No release, pack or `sources` asset ever holds the Claude Code binary or a disk containing it.
- Claude Code `2.1.358`, unpatched (`2.1.337` until Task 8). Model `claude-sonnet-4-6`. Pack `claude-code`, version `2.1.358-r0`, publisher `tinylabscom`.
- Prompt at most 16384 bytes of UTF-8; guest request body at most 65495 bytes; 4096 output tokens; one request per run.
- Software disk at most 512 MiB. Guest memory default and minimum 512 MiB. If either does not fit, stop and ask.
- The key never enters the guest, an argument, an environment value, output, a log, a receipt or a machine file.
- No new dependency. No new mailbox protocol message. No new pack manifest field.
- No crate for a pack. A pack's application and recipe live in `tinymachines-packs`; `tinymachines` changes only in what any pack could use, plus the host's existing key handling.
- Follow `AGENTS.md`: no AI or tool attribution in commits or pull requests.
- Each `tinymachines` task ends with `just check` and `just coverage-check` passing; `just deps` unchanged.
- Publishing, signing and live turns with a real key are the owner's.

## Review Focus

1. A prompt from `echo`, ending in a newline: the turn works (Task 1).
2. No input, empty input or non-UTF-8 input: a line saying so, no model request (Task 2).
3. A missing or wrong-mode key file: refused before any download (Task 3).
4. A download that fails or is cut short: nothing installed, the next run starts clean (Task 5).
5. Assembly fails partway, such as a full host disk: no partial pack or disk is left (Task 5).

---

### Task 1: Product limits in the host check

**Files:** Modify `crates/tm-runtime/src/claude.rs` (constants, `validate`, its tests).

**Interfaces:**
- Produces: `pub const MAX_PROMPT_BYTES: usize = 16 * 1024`; `MAX_TOKENS: u16 = 4096`; `MAX_REQUEST_BYTES: usize = 65_495`. `validate` compares the request's text with `prompt.trim_end_matches(|c: char| c.is_ascii_whitespace())`.

- [ ] **Step 1: Write failing tests** in `claude.rs`:
  - `trailing_whitespace_in_the_prompt_is_ignored`: prompt `"Reply with OK.\n"` and the existing body pass.
  - `bounds_the_prompt_and_output`: `max_tokens` 4096 passes and 4097 is `Refusal::Policy`; a 16384-byte matching prompt passes and 16385 is `Refusal::Policy`; a prompt of only whitespace is `Refusal::Policy`.
- [ ] **Step 2:** `cargo test --locked -p tm-runtime claude::` — expect FAIL.
- [ ] **Step 3:** Change the constants and `validate`; update existing assertions that use 256 as the ceiling.
- [ ] **Step 4:** Run again, then `cargo test --locked -p tm-runtime --test claude_upstream` — expect PASS.
- [ ] **Step 5:** Commit: `Raise the model turn's limits for the Claude Code pack`.

### Task 2 (`packs:`): The entrypoint, part of the pack

**Files:**
- Create: `claude-code/tm-claude.c`, `claude-code/test-entrypoint.sh`

The program is the pack's application, so it lives with the pack. Start from `tinymachines`' `tests/support/claude-turn-app.c`, which stays there unchanged as the witness of the host side.

**Interfaces:**
- Consumes: `tools/boot-bundle/mailbox-app.h` from a `tinymachines` checkout at `claude-code/tinymachines.rev`, by include path. Do not copy it.
- Produces: `tm-claude.c`, built `-static`, with `#ifndef CLAUDE_ROOT` / `"/software/claude-code"`. Loader `CLAUDE_ROOT/lib/ld-linux-{aarch64,x86-64}.so.{1,2}`, binary `CLAUDE_ROOT/package/claude`.
- `test-entrypoint.sh TINYMACHINES_DIR` (Linux) compiles it with `-DCLAUDE_ROOT=<temp>` and a fake loader, an executable shell script at the loader path.
- `tm-claude` reads the prompt from stdin; `tm-claude --version` runs `claude --version` and makes no request.
- Exit 0 reply printed; 4 turn failed; 5 bad input. Every non-zero exit writes one line to stderr, none containing the prompt or reply:
  - `tm-claude: give a prompt on standard input, as UTF-8 of at most 16384 bytes`
  - `tm-claude: the model turn failed: the host refused the request or the upstream failed; check --model-credential`

- [ ] **Step 1: Write the failing cases** in `test-entrypoint.sh`:
  - empty, whitespace only, a `0xff` byte and 16385 bytes of input each exit 5 with the first line above;
  - `--version` with a fake that prints its arguments exits 0, output ending `package/claude --version`;
  - a fake that exits 1 gives exit 4 with the second line.
- [ ] **Step 2:** `claude-code/test-entrypoint.sh ../tinymachines` — expect FAIL (no source file).
- [ ] **Step 3:** Write the program: strip trailing ASCII whitespace from the prompt, pass `--` before it, keep the fixture's other flags, set `CLAUDE_CODE_MAX_OUTPUT_TOKENS=4096`.
- [ ] **Step 4:** Run it — expect PASS. Commit: `Add the Claude Code entrypoint`.

---

### Task 3: A key on `--pack` runs

**Files:** Modify `src/commands/run.rs` (the `settings != Settings::default()` refusal near line 114), `src/commands/project.rs` (`run`, `run_words`), `tests/cold_cli.rs` or the CLI test file that covers `--pack` refusals.

**Interfaces:**
- Consumes: `ModelGrant::anthropic(&Path)`.
- Produces: `run` and `run_words` take `model_credential: Option<PathBuf>`. It is `--model-credential`, else a non-empty `TINYMACHINES_MODEL_CREDENTIAL`, and only when `--pack` is given. Config files do not supply it to `run_words`. In `run` (a project folder) the flag overrides `owner-build.toml`.

- [ ] **Step 1: Write failing tests:**
  - `a_pack_run_accepts_a_model_credential`: `--pack NAME --model-credential FILE -- app` gets past argument checks (fails later on the missing pack, not with "launch settings").
  - `other_launch_settings_are_still_refused_when_building`: `--max-vcpus 2` still gives the "launch settings" message; so does `--model-credential` with no `--pack`.
  - `a_bad_key_file_refuses_before_any_download`: a missing file and a mode-0644 file fail with the credential error, and nothing was downloaded or sealed.
- [ ] **Step 2:** Run them — expect FAIL.
- [ ] **Step 3:** Take the key out of a clone of `settings` before the comparison; call `ModelGrant::anthropic` before `packs.fetch`; pass the path to `launch_built`.
- [ ] **Step 4:** Run — expect PASS. Add the flag to the README's `--pack` section. Commit: `Allow a model key on a pack run`.

### Task 4: Assemble a disk from tarballs

**Files:**
- Create: `crates/tm-oci/src/assemble.rs`; modify `crates/tm-oci/src/lib.rs`, `crates/tm-oci/src/pull.rs` (share its gzip `apply`)
- Modify: `src/commands/package.rs` (hidden subcommand)

**Interfaces:**
- Produces: `pub fn assemble(layers: &[&Path], spool: &Path, disk: &Path) -> Result<u64, Error>` — applies gzip tar layers in order with `Tree`, writes a new ext4 file with `BuildOptions { max_len: Some(MAX_DISK), ..Default::default() }`, returns its length. `spool` is an existing empty private directory.
- Produces: `tinymachine package assemble-disk --layer FILE.tar.gz... OUTPUT` (`hide = true`), for the release.

- [ ] **Step 1: Write failing tests** in `assemble.rs`:
  - `the_same_layers_give_the_same_disk`: two layers built in the test with fixed contents, one with files but no directory entries; assert the SHA-384 of the disk equals a constant written in the test, length a multiple of 4096. The constant is the guard: a writer change that alters published packs fails here.
  - `a_failed_assembly_leaves_no_disk`: a truncated gzip layer errors and `disk` does not exist.
- [ ] **Step 2:** `cargo test --locked -p tm-oci assemble` — expect FAIL.
- [ ] **Step 3:** Implement it and the subcommand; record the constant from the first good run, after `e2fsck -fn` passes on that disk.
- [ ] **Step 4:** Run — expect PASS on macOS and Linux with the same constant. Commit: `Assemble a software disk from tarballs`.

### Task 5: Published packs assembled on this machine

**Files:** Modify `crates/tm-client/src/packs.rs` (`Published`, `add_listed`, `with_download`, `search_packs`, tests), `crates/tm-client/src/lib.rs`, `src/commands/project.rs` (`Packs::fetch`).

**Interfaces:**
- Consumes: `tm_oci::assemble`.
- Produces:
  ```rust
  struct Download<'a> { url: &'a str, size: u64, pin: &'a str }
  enum Source<'a> {
      Whole { url: &'a str },
      Assembled { prefix: Download<'a>, layers: &'a [Download<'a>] },
  }
  ```
  `Published { name, arch, source, size, pin, model }`: `size` and `pin` are of the final `.tinypack`; `model: bool` means it needs a model key.
- Produces: `pub fn needs_model_credential(name: &str) -> bool`.
- The installed file is `prefix bytes || assemble(layers)`, checked against `size` and `pin` before `add`. `announce` is called once per download. Hash by streaming, not `fs::read`, for both kinds.

- [ ] **Step 1: Write failing tests** with a test list and an in-memory `download`:
  - `an_assembled_pack_equals_the_sealed_one`: `seal_pack` a disk made by `assemble`, split it into prefix and layers, publish those; `add_listed` installs it.
  - `a_wrong_or_short_part_installs_nothing`: for the prefix and each layer, one changed byte and one byte short.
  - `a_failed_download_leaves_no_files`: `download` errors on the second layer; the `packs` directory holds nothing and a retry succeeds.
- [ ] **Step 2:** `cargo test --locked -p tm-client packs::` — expect FAIL.
- [ ] **Step 3:** Implement; work in a per-process directory under `packs/`, removed on every path.
- [ ] **Step 4:** In the CLI, when a `--pack` name is not installed and `needs_model_credential` is true: refuse without a key (`pack claude-code needs --model-credential FILE; nothing was downloaded`), and before downloading print `Claude Code is Anthropic's software under Anthropic's terms; your key is billed for its use.` Test the refusal beside Task 3's.
- [ ] **Step 5:** Run — expect PASS. Commit: `Assemble a published pack from its parts`.

### Task 6 (`packs:`): The `claude-code` recipe and release

**Files:**
- Create: `claude-code/{VERSION,tinymachines.rev,packages.txt,disks.txt,applications.toml,build.sh,check.sh,smoke.sh,licenses/}`
- Modify: `tools/{release,publish,boot-test}.sh`, `.github/workflows/release.yml`, `Justfile`, `README.md`

**Interfaces:**
- Consumes: `package assemble-disk` at `tinymachines.rev`; `claude-code/tm-claude.c` (Task 2).
- `claude-code/build.sh ARCH NEW_DIR` writes `parts-ARCH.tar.gz`: `bin/tm-claude`, `lib/` (Debian glibc files pinned as in `tools/pins.txt`), `licenses/`. Built with pinned Zig 0.16.0; sorted names, owner 0, fixed mtime `1764547200`, `gzip -n`.
- The disk is `assemble-disk --layer parts-ARCH.tar.gz --layer claude-code-linux-{arm64,x64}-2.1.358.tgz`. `disks.txt` pins both disks and both parts tarballs.
- `release.sh` seals with `--name claude-code --publisher tinylabscom --pack-version 2.1.358-r0 --default-memory-mib 512 --minimum-memory-mib 512` and the official key.
- `applications.toml`: `claude` = `bin/tm-claude`; `version` = `bin/tm-claude` with `args = ["--version"]`. Neither takes arguments or `env`.
- A release of this pack holds exactly `claude-code-ARCH.tinypack-prefix` and `parts-ARCH.tar.gz` for both architectures. The prefix is the first `(pack length - disk length)` bytes of the sealed pack.

Found while doing Tasks 1, 2 and 4: run `claude-code/test-entrypoint.sh` in this repo's CI; the parts tarball needs owner 0 and `bin/`, `lib/` and files readable by uid 65534, as assembly keeps the tarball's modes; measure the `x86_64` disk before sealing (`aarch64` is 395 of 512 MiB without licences).

- [ ] **Step 1:** Write `claude-code/check.sh`: assemble both disks, compare with `disks.txt`, run `--version` from the host's disk. Expect FAIL.
- [ ] **Step 2:** Write the recipe; build twice to the same bytes.
- [ ] **Step 3:** Write `tools/test-publish.sh`: `publish.sh claude-code` fails when the draft also holds a `.tinypack`, an `.ext4` or a `.tgz`, using a stub `gh`. Then make it pass: for this pack the asset list must equal the four names above.
- [ ] **Step 4:** `smoke.sh` boots the sealed pack with `-- version` and expects `2.1.358 (Claude Code)`. No key in CI.
- [ ] **Step 5:** Upload glibc's source to `sources` (owner-approved). README: what is downloaded from whom, Anthropic's terms, and that sharing a sealed machine redistributes the binary.
- [ ] **Step 6:** Commit; open a PR.

### Task 7: Publish, pin and witness (owner-gated)

Do not start until the owner confirms the three items under "Before publishing" in the spec.

**Files:** Modify `crates/tm-client/src/packs.rs` (`PUBLISHED`, two `claude-code` entries, `model: true`), `README.md`, `specs/plan.md`; `packs:README.md`.

- [ ] **Step 1:** Owner runs the release. Record each asset's size and SHA-384 and the sealed packs' size and SHA-384 from the run's log.
- [ ] **Step 2:** Add the entries. From an empty `TINYMACHINES_HOME` on macOS and Linux, `machine run --pack claude-code` installs and matches the pin.
- [ ] **Step 3:** Owner runs one live turn with their key on HVF, Firecracker `x86_64` and `aarch64`: `printf 'Reply with exactly: OK' | tinymachine machine run --pack claude-code --model-credential KEY -- claude` prints `OK`. A skip is not a witness.
- [ ] **Step 4:** Owner runs one long reply (ask for 3000 words) and records peak guest memory. If it fails at 512 MiB, stop and ask.
- [ ] **Step 5:** Search the run's output, receipts and machine file for the key; expect no match.
- [ ] **Step 6:** Tick in `specs/plan.md` only what was witnessed. Commit; open a PR.

---

### Task 8: Move to Claude Code 2.1.358 (before Task 6)

Owner decision, 2027-01-01: it makes the disk smaller. By npm's unpacked sizes, about 58 MiB less on `aarch64` and 97 MiB less on `x86_64`.

**Files:**
- Modify: `tools/pins.txt` (the four `claude-code` and `claude-bin` lines), `crates/tm-runtime/src/claude.rs` (`API_VERSION`, `API_BETA`, their comments), `tests/support/claude-startup-app.c`, `tests/support/claude-gateway-preflight.py`, `tests/cold_cli.rs`, `tests/firecracker_cli.rs`, `tools/boot-bundle/REFERENCE.md`
- Modify (`packs:`): any `2.1.337` left under `claude-code/`

**Interfaces:**
- Produces: `API_BETA` and `API_VERSION` exactly as 2.1.358 sends them with the flags and environment in `claude-code/tm-claude.c`.

- [ ] **Step 1:** Download both npm tarballs, check npm's SHA-512, record the binaries' SHA-256. Check the highest glibc version each needs is no newer than the pinned Debian glibc.
- [ ] **Step 2:** In a Linux container with no external network, run the new binary through the preflight with `tm-claude.c`'s flags and environment and an inert placeholder key. Capture the sanitized request shape.
- [ ] **Step 3:** Run `claude::tests` against that shape (`TM_CLAUDE_MESSAGES_SHAPE_FIXTURE`) — expect FAIL if headers or body changed. A new body field needs the owner's review before the host accepts it.
- [ ] **Step 4:** Update the constants and pins — expect PASS, then `just coverage-fixtures && just check`.
- [ ] **Step 5:** With the same preflight, record on 2.1.358: a refused request ends at once (`CLAUDE_CODE_MAX_RETRIES=0`); what a `max_tokens` stop prints and its exit status; that `/help` makes no request. Fix `tm-claude.c`'s messages if any differ.
- [ ] **Step 6:** Commit in each repository.
