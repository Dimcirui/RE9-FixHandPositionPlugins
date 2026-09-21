import os
import re
import sys

sys.stdout.reconfigure(encoding='utf-8')

src_dir = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"
cha0_files = []

for root, dirs, files in os.walk(src_dir):
    for f in files:
        if f.lower().startswith("cha0"):
            cha0_files.append(os.path.join(root, f))

print(f"Total files starting with cha0: {len(cha0_files)}")
extensions = {}
patterns = {}
for p in cha0_files:
    fname = os.path.basename(p)
    ext = os.path.splitext(fname)[1]
    extensions[ext] = extensions.get(ext, 0) + 1
    # match prefix like cha000_00, cha002_00, cha002_10, etc.
    m = re.match(r'^(cha0\d\d_\d\d)', fname)
    if m:
        pref = m.group(1)
        patterns[pref] = patterns.get(pref, 0) + 1

print("Extensions:")
for k, v in sorted(extensions.items()):
    print(f"  {k}: {v}")

print("\nPrefix patterns (parts):")
for k, v in sorted(patterns.items()):
    print(f"  {k}: {v}")
