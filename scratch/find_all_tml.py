import os
import sys

sys.stdout.reconfigure(encoding='utf-8')

src_dir = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"
tml_files = []

for root, dirs, files in os.walk(src_dir):
    for f in files:
        if 'tmlfsm2' in f.lower():
            tml_files.append(os.path.join(root, f))

print(f"Total tmlfsm2 files: {len(tml_files)}")
for p in tml_files[:20]:
    print(" ", os.path.relpath(p, src_dir))
