#!/usr/bin/env python3
"""Print the paragraph text of a .docx file. Usage: fw-docx-text.py FILE [MAXCHARS]"""
import re
import sys
import zipfile

path = sys.argv[1]
limit = int(sys.argv[2]) if len(sys.argv) > 2 else 20000
xml = zipfile.ZipFile(path).read("word/document.xml").decode("utf-8", "replace")
out = []
for para in re.findall(r"<w:p[ >].*?</w:p>", xml, re.S):
    text = "".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", para)).strip()
    if text:
        out.append(text)
print("\n".join(out)[:limit])
