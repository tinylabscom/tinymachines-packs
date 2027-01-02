#!/usr/bin/env bash
# Fetch the TinyMachines revision in tinymachines.rev into NEW_DIR and build its CLI.
# usage: release/tinymachines.sh NEW_DIR, which then has target/release/tinymachine
set -euo pipefail
[[ $# == 1 && ! -e $1 ]] || { sed -n '/^# usage/p' "$0" >&2; exit 2; }
rev=$(cat "$(dirname "$0")/tinymachines.rev")
[[ $rev =~ ^[0-9a-f]{40}$ ]]
git init -q "$1"
cd "$1"
git fetch -q --depth 1 https://github.com/tinylabscom/tinymachines "$rev"
git checkout -q FETCH_HEAD
[[ $(git rev-parse HEAD) == "$rev" ]]
cargo build --locked --release --bin tinymachine
