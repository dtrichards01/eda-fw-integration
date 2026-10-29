#!/bin/bash
# Copy the edited EDA skills from Windows into the WSL clab user's skills.
set -eu
SRC=/mnt/c/Users/darrenri/.cursor/skills
for s in eda eda-dci; do
  for dst in /home/clab/.cursor/skills/$s; do
    if [ -d "$dst" ]; then
      cp "$SRC/$s/SKILL.md" "$dst/SKILL.md"
      sed -i 's/\r$//' "$dst/SKILL.md"
      echo "synced $dst ($(wc -c < "$dst/SKILL.md") bytes)"
    else
      echo "missing $dst"
    fi
  done
done
