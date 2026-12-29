#!/usr/bin/env bash
# Run check.sh or build.sh: here on Linux, or on a Mac in a Lima VM of its own. The
# VM gets a copy of this directory, not the Mac's files, and runs only meanwhile.
# usage: python/linux.sh check [NEW_DIR] | build aarch64|x86_64 NEW_DISK
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
job=${1:-} arch="" out=""
case "$job $#" in
  "check 1") ;;
  "check 2") out=$2 ;;
  "build 3") arch=$2 out=$3 ;;
  *) sed -n '/^# usage/p' "$0" >&2; exit 2 ;;
esac
[[ $(uname -s) == Darwin ]] || exec bash "$here/$job.sh" "${@:2}"
[[ -z $out || ! -e $out ]] || { echo "$out already exists" >&2; exit 1; }
command -v limactl > /dev/null || {
  echo "This needs Linux. Run 'brew install lima' and try again, or let GitHub check it: just pr" >&2; exit 1; }

vm=tinymachines-packs
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
instances=$(limactl list --format '{{.Name}} {{.Status}}')
if ! grep -q "^$vm Running$" <<< "$instances"; then
  trap 'limactl stop "$vm" >&2 || true; rm -rf "${work:?}"' EXIT
  if grep -q "^$vm " <<< "$instances"; then
    limactl start --tty=false "$vm" >&2
  else
    echo "Creating the Lima VM $vm, once" >&2
    # Plain: none of the Mac's directories or ports are shared with it.
    limactl start --tty=false --plain --name "$vm" --cpus 2 --memory 1 --disk 4 \
      --set '.provision += [{"mode": "system", "script":
        "#!/bin/sh\nset -eu\napk add bash coreutils curl e2fsprogs-extra tar\n"}]' template:alpine-3.25 >&2
  fi
fi

# This directory goes in on stdin; what was built comes back on stdout.
# shellcheck disable=SC2016 # The VM's shell expands these.
COPYFILE_DISABLE=1 tar -C "$here" -cf - . | limactl shell --workdir / "$vm" bash -c '
  set -euo pipefail
  work=$(mktemp -d)
  trap "rm -rf \"$work\"" EXIT
  mkdir "$work/python"
  tar -xf - -C "$work/python" --warning=no-unknown-keyword
  if [[ $1 == check ]]; then set -- check "$work/out"; else set -- build "$2" "$work/out"; fi
  bash "$work/python/$1.sh" "${@:2}" >&2 < /dev/null
  tar -C "$work" -cf - out' linux.sh "$job" "$arch" > "$work/out.tar"
[[ -n $out ]] || exit 0
tar -C "$work" -xf "$work/out.tar"
mv "$work/out" "$out"
