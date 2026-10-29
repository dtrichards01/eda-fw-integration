#!/bin/bash
set -eu
git -C /tmp/fw-catalog-pub status -sb
echo ---
git -C /tmp/fw-catalog-pub log -1 --oneline
echo ---
git -C /tmp/fw-catalog-pub rev-parse HEAD
git -C /tmp/fw-catalog-pub rev-parse origin/main
echo ---
git -C /tmp/fw-catalog-pub show --stat --format="" HEAD
echo ---
git -C /tmp/fw-catalog-pub tag -l "apps/firewall.eda.labs/v1.2.9"
