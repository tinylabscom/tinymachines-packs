# Claude Code Pack Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `tinymachine machine run --pack claude-code --model-credential FILE -- claude` sends standard input to Claude Code in a machine with no network and prints the reply.

**Architecture:** The host check and key substitution already exist. We raise their limits, allow the key on `--pack` runs, and describe the pack as a `package build` recipe. We publish only its signed prefix, lock and entrypoint; `tinymachine` builds the disk on the user's machine from the files the lock names.

**Tech Stack:** Rust (`tm-runtime`, `tm-client`, the CLI), C entrypoint, TOML recipe.

**Spec:** `docs/superpowers/specs/2027-01-01-claude-code-pack-design.md` in `tinymachines-packs`.

Paths are in `tinylabscom/tinymachines` unless marked `packs:`. Written against `531dd18`.

## Global Constraints

- Tasks 1, 2, 3 and 8 are done; Task 9 is done in tinymachines #83 (in the merge queue on 2027-01-02: confirm it merged). Tasks 5, 6 and 7 remain. Re-read `recipe.rs` and `release/` before starting them.
- No release, pack or `sources` asset ever holds the Claude Code binary or a disk containing it.
- Claude Code `2.1.358`, unpatched. Model `claude-sonnet-4-6`. Pack `claude-code`, version `2.1.358-r0`, publisher `tinylabscom`.
- Prompt at most 16384 bytes of UTF-8; guest request body at most 65495 bytes; 4096 output tokens; one request per run.
- Software disk at most 512 MiB. Guest memory default and minimum 512 MiB. If either does not fit, stop and ask.
- The key never enters the guest, an argument, an environment value, output, a log, a receipt or a machine file.
- No new dependency. No new mailbox protocol message. No new pack manifest field.
- No crate for a pack. A pack's application and recipe live in `tinymachines-packs`; `tinymachines` changes only in what any pack could use, plus the host's existing key handling.
- Follow `AGENTS.md`: no AI or tool attribution in commits or pull requests.
- Each `tinymachines` task ends with `just check` and `just coverage-check` passing; `just deps` unchanged.
- Publishing, signing and live turns with a real key are the owner's.
- The Claude pack needs the image kernel for `epoll`: PR #64, merged.

## Review Focus

1. A prompt from `echo`, ending in a newline: the turn works (Task 1).
2. No input, empty input or non-UTF-8 input: a line saying so, no model request (Task 2).
3. A missing or wrong-mode key file: refused before any download (Task 3).
4. A download that fails or is cut short: nothing installed, the next run starts clean (Task 5).
5. The build fails partway, such as a full host disk: no partial pack or disk is left (Task 5).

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

Done: PR #71, merged as `56da757`.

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

### Task 4: removed

Done, then reverted on PR #57: `package build` writes the disk, so there is no second builder.

---

### Task 9: What recipes need for Claude Code (before Tasks 5 and 6)

Done in tinymachines #83 and packs #39.

- A recipe takes `[[source]]` tables: `into`, and an `aarch64` and an `x86_64` HTTPS URL of a `.tar.gz`. The lock holds each SHA-256. Source files are not relocated, removed or mirrored.
- For such a recipe `package build` also writes `NAME-ARCH.tinypack-prefix`. The release publishes only the prefixes, the recipe and the lock (`release/assets.sh`).
- `tests/features/images.feature` is `@images` as a whole, so its scenarios do not count toward coverage.

---

### Task 5: Published packs built on this machine

**Files:** Modify `crates/tm-client/src/packs.rs`, `crates/tm-client/src/lib.rs`, `src/commands/project.rs` (`Packs::fetch`).

**Interfaces:**
- Consumes: Task 9's builder, given a lock.
- A published entry is either a whole pack, or a prefix and a lock, each with URL, size and SHA-384; the entry's `size` and `pin` are the final `.tinypack`'s, and `model: bool` says it needs a model key.
- Produces: `pub fn needs_model_credential(name: &str) -> bool`.

- [ ] **Step 1: Write failing tests** with a test list and an in-memory `download`: the built pack equals the sealed one; a changed or short part installs nothing; a failed download leaves no files and a retry succeeds.
- [ ] **Step 2:** Implement: install `prefix || disk` only after it matches `size` and `pin`; work in a per-process directory under `packs/`, removed on every path; hash by streaming.
- [ ] **Step 3:** In the CLI, a pack that needs a key refuses without one (`pack claude-code needs --model-credential FILE; nothing was downloaded`), and before downloading prints `Claude Code is Anthropic's software under Anthropic's terms; your key is billed for its use.`
- [ ] **Step 4:** Commit: `Build a published pack from its lock`.

### Task 6 (`packs:`): The `claude-code` recipe

`tinymachines-packs` `main` requires `python`, `boot`, `arm`, `mac` and `index`. `boot` builds every `packs/*.toml` and runs its test on `x86_64` with no key, and `arm` and `mac` must make the same disks. Move `release/tinymachines.rev` to a commit with #83 first. Do not add `claude-code` to `release/packs.txt` before Task 7 is cleared.

**Files:** Create `packs/claude-code.{toml,lock,test}`, `packs/claude-code/tm-claude.c` (moved from `claude-code/`, with its test), licence texts. Modify `README.md`.

- [ ] **Step 1:** Point `tm-claude.c` at the musl loader where the recipe puts it (`ld-musl-{aarch64,x86_64}.so.1`). Run its test.
- [ ] **Step 2:** Build the entrypoint tarball reproducibly (pinned Zig 0.16.0) and publish it from the release.
- [ ] **Step 3:** Recipe: `name = "claude-code"`, `version = "2.1.358-r0"`, `memory_mib = 512`, Alpine `musl`, Anthropic's tarballs and our entrypoint as `[[source]]` tables (which makes the release publish the prefix only). The npm tarballs unpack to `package/claude` below `into`. Applications `claude` and `version` (`--version`), neither taking arguments or `env`. The boot test expects `2.1.358 (Claude Code)`.
- [ ] **Step 4:** Repeat Task 8's capture with the musl binary; check both disks are under 512 MiB. If the musl build does not run, stop and say so; the fallback is Debian glibc as more pinned downloads.
- [ ] **Step 5:** README: what is downloaded from whom, Anthropic's terms, and that sharing a sealed machine redistributes the binary. Commit; open a PR.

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
