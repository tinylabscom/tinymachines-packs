#!/usr/bin/env bash
# Set up an aarch64 Debian machine with KVM, such as a Raspberry Pi 5, to boot the packs
# of each new commit on main. Run it again to update watch.sh or the token.
# Use a machine that runs nothing else's code: another CI runner on it is not kept apart.
# usage: sudo release/arm64/install.sh
set -euo pipefail
die() { echo "$*" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd -P)
[[ $(id -u) == 0 ]] || die "usage: sudo release/arm64/install.sh"
[[ $(uname -m) == aarch64 ]] || die "This needs an aarch64 machine"
[[ -e /dev/kvm ]] || die "This machine has no /dev/kvm"
home=/var/lib/packs-boot

apt-get update -qq
apt-get install -y -qq bc bison ca-certificates cmake curl flex g++ gcc git gpgv libc6-dev \
  libelf-dev make perl python3 xz-utils zlib1g-dev > /dev/null

id packs-boot > /dev/null 2>&1 ||
  useradd --system --user-group --create-home --home-dir "$home" --shell /usr/sbin/nologin packs-boot
usermod -aG kvm packs-boot
as_tester() { runuser -u packs-boot -- env -i HOME="$home" PATH=/usr/local/bin:/usr/bin:/bin "$@"; }
as_tester test -r /dev/kvm -a -w /dev/kvm || die "packs-boot cannot use /dev/kvm: is its group kvm?"

# The rustup that TinyMachines pins; it then fetches the Rust that TinyMachines names.
if [[ ! -x $home/.cargo/bin/rustup ]]; then
  # shellcheck disable=SC2016 # The tester's shell expands these.
  as_tester bash -euc 'cd "$(mktemp -d)"
    curl -fsSLo rustup-init https://static.rust-lang.org/rustup/archive/1.28.2/aarch64-unknown-linux-gnu/rustup-init
    echo "e3853c5a252fca15252d07cb23a1bdd9377a8c6f3efa01531109281ae47f841c  rustup-init" | sha256sum -c --quiet
    chmod +x rustup-init
    ./rustup-init -y -q --no-modify-path --default-toolchain none'
fi

install -d -m 700 /etc/packs-watch
if [[ ! -s /etc/packs-watch/token || -t 0 ]]; then
  echo "A fine-grained token for tinylabscom/tinymachines-packs only, with"
  echo "\"Commit statuses: read and write\" and nothing else. Empty keeps the current one."
  read -rsp "Token: " token
  echo
  [[ -z $token ]] || (umask 077; printf '%s\n' "$token" > /etc/packs-watch/token)
  [[ -s /etc/packs-watch/token ]] || die "No token"
fi

install -D -m 755 "$here/watch.sh" /usr/local/libexec/packs-watch
cat > /etc/systemd/system/packs-watch.service << 'UNIT'
[Unit]
Description=Boot the aarch64 TinyMachines packs of new commits on main
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/libexec/packs-watch
# A watcher that was stopped leaves its boot test running.
ExecStopPost=/bin/sh -c 'if systemctl -q is-active packs-boot.service; then systemctl stop packs-boot.service; fi'
TimeoutStartSec=infinity
UNIT
cat > /etc/systemd/system/packs-watch.timer << 'UNIT'
[Unit]
Description=Look for new commits on main each minute

[Timer]
OnBootSec=1min
OnUnitInactiveSec=1min

[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable -q --now packs-watch.timer
# A new timer has no last run to count from.
systemctl start --no-block packs-watch.service
echo "Watching main. Follow it with: journalctl -fu packs-watch"
