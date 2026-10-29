from pathlib import Path

roots = [
    Path("/mnt/c/Users/darrenri/.cursor/skills"),
    Path("/mnt/c/Users/darrenri/Projects"),
    Path("/mnt/c/Users/darrenri/Documents"),
]
needles = ("mermaid", "pan-d3l", "topology")
skip = {".git", "node_modules", ".pytest_cache", "agent-transcripts", "terminals"}
hits = []
for root in roots:
    if not root.exists():
        print("missing", root)
        continue
    for path in root.rglob("*.md"):
        if any(part in skip for part in path.parts):
            continue
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        low = text.lower()
        if "pan-d3l" not in low and "firewall.eda.labs" not in low:
            continue
        has_mermaid = "```mermaid" in text or "mermaid" in low
        hits.append((str(path), has_mermaid, "topology" in low))

for path, mermaid, topo in sorted(hits):
    print(f"mermaid={mermaid} topology={topo} {path}")
