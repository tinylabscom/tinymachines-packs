#!/usr/bin/env bash
# Let a GitHub x86_64 Linux runner build the guest and boot it under Firecracker.
# usage: release/allow-firecracker.sh
set -euo pipefail
sudo apt-get update -qq
sudo apt-get install -y -qq bc bison flex gcc-12 gpgv libelf-dev zlib1g-dev > /dev/null
sudo chmod 666 /dev/kvm
sudo sysctl -qw kernel.apparmor_restrict_unprivileged_userns=0
