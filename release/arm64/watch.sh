#!/usr/bin/env bash
# Boot the aarch64 packs of each new commit on main, and report the commit status
# `boot-arm64`. install.sh puts a copy on the machine, which systemd runs as root each
# minute. Only this copy reads the token; the commit's own code runs as `packs-boot`,
# which cannot. The copy changes only when install.sh runs again.
# usage: packs-watch [COMMIT], to test one commit on main again
set -euo pipefail
repo=tinylabscom/tinymachines-packs
url=${PACKS_URL:-https://github.com/$repo}
state=${PACKS_STATE:-/var/lib/packs-watch}
token=${PACKS_TOKEN:-/etc/packs-watch/token}
home=${PACKS_HOME:-/var/lib/packs-boot}
die() { echo "$*" >&2; exit 1; }
umask 077
mkdir -p "$state"
exec 9> "$state/lock"
flock -n 9 || die "Already running"

report() { # COMMIT STATE DESCRIPTION, which has no quotes
  # The header comes on stdin, because every user can read a command line.
  printf 'header = "Authorization: Bearer %s"\n' "$(cat "$token")" |
    curl -fsS --retry 5 --retry-all-errors --max-time 60 -o /dev/null --config - \
      -H 'Accept: application/vnd.github+json' \
      -d "{\"state\":\"$2\",\"context\":\"boot-arm64\",\"description\":\"$3\"}" \
      "https://api.github.com/repos/$repo/statuses/$1"
  echo "$1 $2: $3"
}
# Everything the commit starts ends with this unit, VMs included.
# shellcheck disable=SC2016 # The tester's shell expands these.
boot() { # COMMIT
  systemd-run --quiet --wait --pipe --collect --unit=packs-boot --uid=packs-boot --gid=packs-boot \
    --property=RuntimeMaxSec=3h --property=WorkingDirectory="$home" --property=NoNewPrivileges=yes \
    --setenv=HOME="$home" --setenv=PATH="$home/.cargo/bin:/usr/local/bin:/usr/bin:/bin" \
    bash -euc 'rm -rf source; git clone -q "$1" source; git -C source checkout -q --detach "$2"
      exec source/release/boot-packs.sh kept' boot "$url" "$1" 9>&- < /dev/null
}

git=(git --git-dir="$state/main.git")
[[ -d $state/main.git ]] || git init -q --bare "$state/main.git"
"${git[@]}" fetch -q "$url" +refs/heads/main:refs/heads/main
head=$("${git[@]}" rev-parse refs/heads/main)
last=$(cat "$state/last" 2> /dev/null || true)
if [[ $# -gt 0 ]]; then
  [[ $1 =~ ^[0-9a-f]{40}$ ]] && "${git[@]}" merge-base --is-ancestor "$1" "$head" ||
    die "usage: packs-watch [COMMIT], the full ID of a commit on main"
  commits=$1
  rm -f "$state/passed"
elif [[ -z $last ]]; then
  commits=$head
else
  commits=$("${git[@]}" rev-list --first-parent --reverse "$last..$head")
fi

for commit in $commits; do
  # Commits with the same packs and scripts as the last that passed need no new boot.
  inputs=$("${git[@]}" rev-parse "$commit:packs" "$commit:release")
  if [[ $inputs == "$(cat "$state/passed" 2> /dev/null)" ]]; then
    report "$commit" success "The same packs as a commit that booted"
  else
    report "$commit" pending "Booting the aarch64 packs"
    if boot "$commit"; then
      echo "$inputs" > "$state/passed"
      report "$commit" success "Every aarch64 pack booted"
    else
      report "$commit" failure "See: journalctl -u packs-watch"
    fi
  fi
  [[ $# -gt 0 ]] || echo "$commit" > "$state/last"
done
