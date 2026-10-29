#!/bin/bash
set -eu
echo "user $(id -un)"
echo "docker $(command -v docker || echo missing)"
echo "go126 $([ -x /tmp/go1.26.4/bin/go ] && echo yes || echo no)"
echo "edabuilder $([ -x /tmp/edabuilder-v26.8.1-linux-amd64 ] && echo yes || echo no)"
echo "key $([ -f /home/clab/.config/edabuilder/keys/default.key ] && echo yes || echo no)"
echo "pass $([ -f /home/clab/.config/edabuilder/keys/default.password ] && echo yes || echo no)"
echo "gh $(command -v gh || echo missing)"
gh auth status 2>&1 | awk 'NR<=4'
docker info >/dev/null 2>&1 && echo docker-daemon yes || echo docker-daemon no
