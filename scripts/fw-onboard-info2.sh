#!/bin/bash
# Read-only: how clab-connector integrate was run for pan-d3l (secrets masked).
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
echo "== shell history"
grep -h "clab-connector" ~/.bash_history 2>/dev/null | sed -E 's/(-p|--eda-password|--password|--client-secret|--kc-password)[ =][^ ]+/\1 ****/g' | tail -5
echo "== scripts mentioning clab-connector"
grep -rl "clab-connector" ~/pan-d3l ~/fw-vms ~/*.sh 2>/dev/null | head -5
echo "== integrate.log onboarding section"
sed -n '/Onboarding nodes/,+25p' /home/nokia/pan-d3l/integrate.log | cut -c1-160
which clab-connector; clab-connector --version 2>&1 | head -2
REMOTE
