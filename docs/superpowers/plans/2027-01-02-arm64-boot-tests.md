# Boot the `aarch64` packs before a release

**Goal:** no release is published until each of its `aarch64` packs has booted on real
ARM hardware and passed `packs/NAME.test`, as its `x86_64` pack already must.

**Today:** GitHub's `aarch64` runners have no KVM, so `release.sh` boots only the `x86_64`
packs, and the release notes say "aarch64 was not boot-tested".

## Design

A Raspberry Pi watches `main`. For each new commit it builds the packs from their locks,
boots them, and reports one commit status, `boot-arm64`. The Release workflow publishes
only when that status on its own commit is `success`.

```mermaid
flowchart LR
  M["Merge to main"] --> P["Pi: build, boot, test"]
  M --> S["GitHub: sign, boot x86_64, draft"]
  P -->|"boot-arm64 status"| G{"Both passed?"}
  S --> G
  G -->|yes| R["Publish"]
  G -->|no| D["Stays a draft"]
```

**Why the Pi is not a GitHub runner here.** This repository is public. A pull request from
a fork can edit a workflow to send its own code to a self-hosted runner, and
[GitHub advises against them](https://docs.github.com/en/actions/reference/security/secure-use#hardening-for-self-hosted-runners)
on public repositories. Pulling `main` means the Pi runs only merged code.

**What is tested.** The Pi signs with a throwaway key, as `check.yml` does. The lock fixes
the disk's digest, so it boots the same disk as the release, but not the same signed file.
Neither the official key nor a draft release goes near the Pi.

**What a compromised Pi could do.** Report a false pass. Its token can write commit
statuses on this repository and nothing else. Required checks must therefore name GitHub
Actions as their source, or that token could also fake `python` and `boot`.

## Steps

### 1. A script, run by hand

- [x] Add `release/boot-packs.sh DIR [NAME...]`. It builds the pinned TinyMachines and its
  guest, keeping both in `DIR`, then builds each pack and runs `release/boot-test.sh` on it.
  It tests every pack and exits nonzero if any failed. `check.yml` runs the same script on
  `x86_64`, so the Pi runs nothing that GitHub has not tried.
- [x] Run it on the Pi for the four published packs. If one fails, fix it in a new version:
  a published release cannot be changed.
- [x] Put the result in the README's "Booted on" column.

**Done when** python, node, busybox and go have each passed or have a known fault.

### 2. Run it for each commit on `main`

- [x] `release/arm64/watch.sh` fetches `main` each minute and tests every new commit, oldest
  first: a release waits for its own commit. One whose `packs` and `release` are the same as
  the last that passed succeeds without a boot.
- [x] `release/arm64/install.sh` sets up the Pi: a systemd timer, and a user `packs-boot` with
  access to `/dev/kvm` and nothing else. The commit's code runs as that user. Only the
  watcher, a copy that root owns, can read the token.
- [x] Run the installer on the Pi, with a fine-grained token for this repository only and
  "Commit statuses: read and write".

**Done when** a merge gets a status without anyone touching the Pi.

### 3. Make a release wait for it

- [x] In `release.yml`, before `publish` attests anything, wait up to 60 minutes for
  `boot-arm64` on `$GITHUB_SHA`. Stop on `failure`, and on no answer.
- [x] Cover success, failure and no answer in `release/test.sh`.
- [x] Remove "aarch64 was not boot-tested" from `publish.sh` and the README, and from
  `registry.toml` with each pack's next release.

**Done when** a release whose `aarch64` test fails stays a draft.

If the Pi is offline, releases stop at the draft. Bring it back and re-run the failed job:
the signed draft is still there. Skipping the test takes a reviewed change to `release.yml`.

## To check in step 1

- The Pi's free memory: `go` asks for a 2048 MiB guest.
- The time for one run. A first run also builds the guest's kernels.
- That the packages `linux-fixtures.sh` needs are installed.

## Not in this plan

- Testing on pull requests. That would run unreviewed code on the Pi.
- Booting on Apple silicon (HVF).
