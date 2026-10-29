#!/bin/bash
# Read-only: can nokia run containerlab without sudo on k0r4.
set -eu
SSH=/tmp/k0r4_key
cp /mnt/c/Users/darrenri/.ssh/id_rsa "$SSH"
chmod 600 "$SSH"
trap 'rm -f "$SSH"' EXIT
ssh -i "$SSH" -o StrictHostKeyChecking=accept-new nokia@100.124.186.51 'bash -s' << 'REMOTE'
id | tr ',' '\n' | grep -E "clab|docker|sudo" | sed 's/^/  group /'
ls -l "$(command -v containerlab)"
containerlab version 2>&1 | grep -iE "^ *version|error|permission" | head -3
containerlab inspect -t /home/nokia/pan-d3l/pan-d3l.clab.yml 2>&1 | grep -E "clab-pan-d3l-|rror|ermission" | head -12
grep -m3 -iE "sudo|containerlab deploy" /home/nokia/pan-d3l/deploy.log | head -3
REMOTE
