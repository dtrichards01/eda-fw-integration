#!/bin/bash
# Copy the edited EDA skills from Windows into the WSL clab user's skills
# (every .md in each skill folder) and into the eda-branch-lab repo copy.
set -eu
SRC=/mnt/c/Users/darrenri/.cursor/skills
for s in eda eda-dci eda-branch; do
  dst=/home/clab/.cursor/skills/$s
  if [ -d "$dst" ]; then
    for f in "$SRC/$s"/*.md; do
      cp "$f" "$dst/"
      sed -i 's/\r$//' "$dst/$(basename "$f")"
    done
    echo "synced $dst ($(ls "$SRC/$s"/*.md | wc -l) files)"
  else
    echo "missing $dst"
  fi
done
REPO=/mnt/c/Users/darrenri/Projects/eda-branch-lab/.cursor/skills/eda-branch
if [ -d "$REPO" ]; then
  cp "$SRC/eda-branch/SKILL.md" "$REPO/SKILL.md"
  echo "synced $REPO"
fi
