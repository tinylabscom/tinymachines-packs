# Boot an image as root (phase A, part 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A sealed machine runs a command from an Alpine image with that image as its root filesystem, on Firecracker and HVF.

**Architecture:** The image is an ordinary software disk named `root`. The signed program is not an ELF but a small "image launch" record (user, directory, arguments, environment). The guest recognizes it and runs the command in new PID and mount namespaces, over a writable in-memory overlay of the disk, with most capabilities dropped. A separate `image` kernel profile adds what this needs.

**Tech Stack:** C (guest PID 1), Bash (kernel and fixtures), Rust (sealing and tests).

**Spec:** [the design](../specs/2026-12-29-oci-images-and-packs-design.md). All code paths below are in `tinylabscom/tinymachines`.

**Not in this plan (part 2, written after this one works):** pulling and converting images, `machine run IMAGE`, sending `--env` and arguments at launch, `--memory-mib`, the larger disk limit, `package inspect`.

## Global Constraints

- The guest gets no network device. The kernel and first program come from a signed base.
- The `workload` kernel and non-image machines do not change behavior.
- A changed disk block is a read error, never good data (existing verity and host checks; don't bypass them).
- The program must not be able to trace or signal the trusted first program, open vsock, or remount the verified disk.
- Guest code stays in `guest-init.c`: the builder compiles exactly `guest-init.c` and `mailbox-app.h` (`INIT_SOURCES`, `crates/tm-build/src/project.rs:307`).
- One vCPU, 512 MiB, disk at most 512 MiB.
- No AI or tool attribution in commits or pull requests (`AGENTS.md`).

## Launch record format

All integers big-endian; every string ends in NUL.

```
"TMIMAGE1" | u32 uid | u32 gid | u16 argc | u16 envc | cwd | argv[0..argc] | env[0..envc]
```

Limits: record at most 65,536 bytes; `argc` 1..=256; `envc` 0..=256; `cwd` starts with `/`; no bytes after the last string.

## Review Focus

1. The program dies by a signal: the run reports 128 plus the number, as today. (Task 3)
2. It leaves a background process holding stdout: the run still ends when the main program exits. (Task 3)
3. `argv[0]` has no slash: it is found on the record's `PATH`; a missing one exits 127. (Task 3)
4. The image has no `/proc`, `/dev` or `/tmp`, or the record's `cwd` is missing: the first are created, the second exits 126. (Task 3)
5. A root program writes `/proc/sys/kernel/core_pattern` to have the kernel run its code outside the sandbox: refused. (Task 3)

---

### Task 1: `image` kernel profile

**Files:**
- Modify: `tools/boot-bundle/build-kernel.sh` (argument parsing ~L13-20, `required` ~L115, provenance)
- Modify: `tools/seed/jobs/kernel.sh`, `tools/seed/coverage-fixtures.sh` (`kernels`, `outputs` links), `tools/seed/builder-install.sh`
- Modify: `tools/boot-bundle/README.md`

**Interfaces:**
- Produces: `build-kernel.sh ... --image [--arch A]`; after `just builder`, a custom base named `image` in `owner-build.toml`, sealed with `--software-mount`, file `builder/image.boot`.

- [x] **Step 1: Add `--image`** beside `--builder`. Its `required+=` is exactly: `NAMESPACES PID_NS SYSVIPC ADVISE_SYSCALLS EPOLL EVENTFD FILE_LOCKING FUTEX INOTIFY_USER MEMBARRIER OVERLAY_FS POSIX_TIMERS SIGNALFD TIMERFD TMPFS_XATTR`. For this profile also disable `USER_NS NET_NS`. Provenance line: `profile=image`. The `denied` check stays.
- [x] **Step 2: Build it** on an x86_64 or aarch64 Linux host as `tools/boot-bundle/README.md` describes, with `--image`.
  Expected: ends `Built verified-source ... kernel`; `grep -E '^CONFIG_(PID_NS|OVERLAY_FS|FUTEX|EPOLL)=y' OUT/kernel.config` prints four lines.
- [x] **Step 3: Check the workload kernel is unchanged.** Build without `--image` before and after; `kernel.config` files are identical.
- [x] **Step 4: Wire `just builder`.** `jobs/kernel.sh` builds `workload builder image` and returns all three; `builder-install.sh` seals `image.boot` like `disk-packs.boot` but with `$in/image/Image`, and writes `[custom_bases.image]` with the same trust block.
- [x] **Step 5: Run** `just builder` (Apple Silicon). Expected: `owner-build.toml` contains `[custom_bases.image]`.
- [x] **Step 6: Commit** `Add an image kernel profile`

### Task 2: Parse the launch record in the guest

**Files:**
- Modify: `tools/boot-bundle/guest-init.c` (above `exec_app`)
- Test: `tests/boot_bundle.rs`

**Interfaces:**
- Produces:
  ```c
  enum { image_max_bytes = 65536, image_max_strings = 256 };
  struct image_launch { uint32_t uid, gid; char *cwd; char *argv[image_max_strings + 1]; char *envp[image_max_strings + 1]; };
  /* 0, or -1 if the record breaks the format. Pointers point into `bytes`. */
  static int parse_image_launch(unsigned char *bytes, size_t size, struct image_launch *out);
  ```

- [x] **Step 1: Write the failing test** `guest_parses_an_image_launch_record`, a C harness in the style of `guest_runs_a_script_or_a_binary_program`. Assert: a record with uid 0, gid 0, cwd `/`, argv `["sh","-c","true"]`, env `["PATH=/bin"]` parses to those values with NULL terminators; and each of these returns -1: wrong magic, truncated at every length from 0 to size-1, `argc` 0, `argc` 257, `envc` 257, `cwd` `tmp`, one extra trailing byte, size 65,537.
- [x] **Step 2: Run** `cargo test --test boot_bundle guest_parses_an_image_launch_record` (Linux). Expected: FAIL, `parse_image_launch` undeclared.
- [x] **Step 3: Implement** `parse_image_launch`.
- [x] **Step 4: Run** the same command. Expected: PASS.
- [x] **Step 5: Commit** `Parse the image launch record`

### Task 3: Run the program with the image as root

**Files:**
- Modify: `tools/boot-bundle/guest-init.c` (`exec_app`, `run_mailbox`)
- Test: `tests/boot_bundle.rs`

**Interfaces:**
- Consumes: `parse_image_launch`, `struct image_launch`, `deny_vsock`.
- Produces: `static void exec_image(const struct image_launch *launch);` (never returns), and macros `IMAGE_ROOT` (default `SOFTWARE_ROOT "/root"`) and `IMAGE_WORK` (default `"/image"`), overridable by the test as `SCRIPT_PATH` is.

Behavior, in order:

1. `exec_app`: a program starting `TMIMAGE1` is parsed (invalid exits 126) and passed to `exec_image`. Others behave as now.
2. `exec_image` closes fds 3 and up, then `unshare(CLONE_NEWNS | CLONE_NEWPID)`, makes `/` private, and forks a namespace init. The outer process waits and reproduces the program's wait status: exit code, or the same signal raised on itself. The status comes over a pipe from the namespace init, because PID 1 of a namespace cannot kill itself.
3. Namespace init (non-dumpable): tmpfs at `IMAGE_WORK`; overlay with `lowerdir=IMAGE_ROOT`, upper and work in that tmpfs, `nosuid,nodev`. In it, creating directories as needed: new `proc`; `/proc/sys` bind-remounted read-only if present; `/proc/sysrq-trigger` masked if present; tmpfs `/dev` with `null zero full random urandom`, links `fd stdin stdout stderr`, and tmpfs `/dev/shm`; tmpfs `/tmp` mode 1777. Then `chdir` to the new root, `mount(".", "/", NULL, MS_MOVE, NULL)`, `chroot(".")`.
4. It forks the program and reaps every child until the program exits, then reports and exits, which kills the rest.
5. Program child: drop from the bounding set every capability except `CHOWN DAC_OVERRIDE FOWNER FSETID KILL SETGID SETUID SETPCAP NET_BIND_SERVICE`; `setgroups(0)`, `setresgid`, `setresuid` to the record's ids; for uid 0 `capset` effective and permitted to the same list; `no_new_privs`; `deny_vsock()`; `chdir(cwd)`; `execvpe` with the record's environment as `environ`. Exit 127 if not found, 126 for any other failure.
6. `run_mailbox`: for an image program, don't drop to uid 65534 or assert it (the child needs privilege to build the sandbox, and drops it itself). Keep `chmod /init` and non-dumpable. Refuse any submission but `app_run`. Non-image programs take today's path unchanged.

- [x] **Step 1: Write the failing test** `guest_runs_a_program_inside_an_image_root`, `#[ignore = "needs Linux root"]`. The harness builds an image directory holding a static BusyBox at `bin/busybox` with a `bin/sh` link and nothing else, compiles with `-DIMAGE_ROOT` and `-DIMAGE_WORK` pointing at it, and for each case forks `exec_app` on a memfd holding the record, capturing stdout. Assert, as `(argv, env, cwd, uid) -> exit, stdout`:
  - `sh -c 'echo $GREETING; pwd'`, `GREETING=hi PATH=/bin`, `/`, 0 → 0, `hi\n/\n`
  - `sh -c 'echo x >/marker && cat /marker'` → 0, `x\n`; and `marker` does not exist in the image directory afterwards
  - `sh -c 'kill -TERM $$'` → signaled by SIGTERM
  - `sh -c 'sleep 30 & echo done'` → 0, `done\n`, within 5 s
  - `nope`, `PATH=/bin` → 127
  - `sh -c true`, cwd `/missing` → 126
  - `sh -c 'id -u'`, uid 1000 → 0, `1000\n`
  - `sh -c 'echo $$; cat /proc/1/comm'` → first line is not `1`, and the parent test process is not visible in `/proc`
  - each prints `refused` (command fails): `mount -o remount,rw /`, `mknod /tmp/d b 254 0`, `echo '|/x' >/proc/sys/kernel/core_pattern`, `chroot /tmp /bin/sh`
  - a static helper calling `socket(AF_VSOCK, SOCK_STREAM, 0)` fails with `EAFNOSUPPORT`; `ptrace(PTRACE_ATTACH, 1)` fails with `EPERM`
- [x] **Step 2: Run** `cargo test --test boot_bundle -- --ignored guest_runs_a_program_inside_an_image_root` as root on Linux. Expected: FAIL (the record is executed as a program, exit 126).
- [x] **Step 3: Implement** the behavior above.
- [x] **Step 4: Run** the same command. Expected: PASS. Then `cargo test --test boot_bundle` and `python3 tools/boot-bundle/test-mailbox-relay.py` (root). Expected: PASS, unchanged.
- [x] **Step 5: Commit** `Run a program with an image as its root`

### Task 4: Let `package seal` take a launch record

**Files:**
- Modify: `crates/tm-build/src/project.rs:573-619` (`seal_program`, beside `runs_on`, and `example_tests`)

**Interfaces:**
- Produces: `package seal --program RECORD --base image --pack root OUT` succeeds.

- [x] **Step 1: Write the failing test** in `example_tests`, `an_image_record_needs_the_root_pack`:
  ```rust
  let packs = |names: &[&str]| names.iter().map(ToString::to_string).collect::<Vec<_>>();
  assert!(is_image_launch(b"TMIMAGE1rest", &packs(&["root"])));
  assert!(!is_image_launch(b"TMIMAGE1rest", &packs(&["python"])));
  assert!(!is_image_launch(b"TMIMAGE1rest", &packs(&[])));
  assert!(!is_image_launch(b"\x7fELF", &packs(&["root"])));
  ```
- [x] **Step 2: Run** `cargo test -p tm-build an_image_record_needs_the_root_pack`. Expected: FAIL to compile.
- [x] **Step 3: Implement** `fn is_image_launch(program: &[u8], packs: &[String]) -> bool`; `seal_program` accepts a program when `runs_on` or this is true. Update the doc comment.
- [x] **Step 4: Run** `cargo test -p tm-build`. Expected: PASS.
- [x] **Step 5: Commit** `Seal an image launch record with a root pack`

### Task 5: Alpine end to end

**Files:**
- Create: `tools/seed/image-fixture.sh`
- Modify: `tools/pins.txt` (Alpine minirootfs per architecture, if not already pinned there), `tests/firecracker_cli.rs`, `tools/boot-bundle/REFERENCE.md`

**Interfaces:**
- Consumes: the `image` base (Task 1), the guest (Task 3), sealing (Task 4).
- Produces: `image-fixture.sh DOWNLOAD_DIR NEW_OUT_DIR -- COMMAND...` writes `OUT/root.ext4` (from the pinned Alpine minirootfs, `mke2fs -d`, under `fakeroot` when present) and `OUT/launch` (uid 0, cwd `/`, Alpine's default `PATH`, the given argv).

- [x] **Step 1: Write the fixture script**, following `tools/seed/python-fixture.sh` for pin checks.
- [x] **Step 2: Write the failing test** in `firecracker_cli.rs`, modeled on the Python disk test (~L937), with the same kind of `#[ignore]`: seal the disk as pack `root`, seal `launch` with `--base image`, run. Cases: `cat /etc/alpine-release` → stdout is the pinned version; `sh -c 'echo ok >/x; cat /x; exit 3'` → `ok`, exit 3; `sh -c 'test ! -e /x && touch /x'` run twice on one machine exits 0 both times (each boot starts clean); flipping one data block of the disk inside the sealed file makes the run fail.
- [x] **Step 3: Run** it on a KVM host. Expected: PASS. A failure here is a guest or kernel bug: use superpowers:systematic-debugging, and add to the profile in Task 1 only what the failure shows is missing.
- [x] **Step 4: Run by hand on HVF**: `just builder`, then `package seal-pack`, `package install`, `package seal --base image --pack root`, `machine run`. Expected: the same outputs.
- [x] **Step 5: Record** in `REFERENCE.md` the two commands run, the hosts, boot time next to an ordinary disk-pack machine's, and the `root.ext4` size.
- [x] **Step 6: Commit** `Witness an Alpine image booting as root`
