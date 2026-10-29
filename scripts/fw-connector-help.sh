#!/bin/bash
# Read-only: clab-connector integrate options and the onboarding part of the last pan-d3l integrate.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
set -u
export COLUMNS=160
timeout 30 clab-connector integrate --help 2>&1 | grep -E "^\s*--|│ +--" | cut -c1-150 | head -40
echo "== integrate.log onboarding"
sed -n '/Onboarding nodes/,+20p' /home/nokia/pan-d3l/integrate.log | cut -c1-150
echo "== integrate.log interface lines"
grep -iE "interface|edge|toponode|label" /home/nokia/pan-d3l/integrate.log | cut -c1-150 | head -12
REMOTE
