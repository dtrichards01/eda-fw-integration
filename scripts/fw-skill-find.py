from pathlib import Path

path = Path("/mnt/c/Users/darrenri/.cursor/skills/eda-dci/SKILL.md")
lines = path.read_text(encoding="utf-8").splitlines()
for i, line in enumerate(lines, 1):
    low = line.lower()
    if "v1.2" in line or "firewall" in low:
        print(f"{i}:{line}")
