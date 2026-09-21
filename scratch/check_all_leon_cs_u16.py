import struct
import os
import sys

sys.stdout.reconfigure(encoding='utf-8')

src_dir = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

found_restrictions = []

leon_u16 = 'ch0a0z0_00'.encode('utf-16le')
freeze_u8 = b'MotionFreezeRate'
freeze_u16 = 'MotionFreezeRate'.encode('utf-16le')

for root, dirs, files in os.walk(src_dir):
    for f in files:
        if 'tmlfsm2' in f.lower():
            p = os.path.join(root, f)
            with open(p, 'rb') as fp:
                d = fp.read()
            if leon_u16 in d or b'ch0a0z0_00' in d:
                if freeze_u8 in d or freeze_u16 in d:
                    rel = os.path.relpath(p, src_dir)
                    found_restrictions.append(rel)

print(f"Cutscenes with restrictions on Leon: {len(found_restrictions)}")
for r in found_restrictions:
    print(" ", r)
