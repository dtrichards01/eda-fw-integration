#!/bin/bash
# Read-only: locate the FortiGate start scripts on .50.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new ubuntu@100.124.186.50 'bash -s' << 'REMOTE'
find / -xdev \( -path /proc -o -path /sys \) -prune -o -name 'start-fg*vm.sh' -print 2>/dev/null
ls -la ~/fw-vms 2>/dev/null | head -30
REMOTE
