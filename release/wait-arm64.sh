#!/usr/bin/env bash
# Wait until a Raspberry Pi has booted this commit's aarch64 packs, and fail if one did
# not boot or no answer came. release/arm64 is what reports it.
# usage: release/wait-arm64.sh COMMIT (needs gh)
set -euo pipefail
[[ $# == 1 && $1 =~ ^[0-9a-f]{40}$ ]] || { sed -n '/^# usage/p' "$0" >&2; exit 2; }
state=
for ((i = 0; i < ${TRIES:-120}; i++)); do
  [[ $i == 0 ]] || sleep "${PAUSE:-30}"
  # A failed request is no answer: ask again.
  state=$(gh api "repos/{owner}/{repo}/commits/$1/status" \
    --jq '.statuses[] | select(.context == "boot-arm64").state') || state=
  case $state in
    success) echo "The aarch64 packs booted"; exit ;;
    failure | error) echo "An aarch64 pack did not boot: see the Pi's log" >&2; exit 1 ;;
  esac
done
echo "No answer about the aarch64 packs (${state:-nothing reported}). Is the Pi on? Re-run this job once it has reported." >&2
exit 1
