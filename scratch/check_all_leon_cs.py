import struct
import os
import sys

sys.stdout.reconfigure(encoding='utf-8')

src_dir = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

# Check all 124 tmlfsm2 files for ch0a0z0_00 physics restrictions
found_restrictions = []

for root, dirs, files in os.walk(src_dir):
    for f in files:
        if 'tmlfsm2' in f.lower():
            p = os.path.join(root, f)
            with open(p, 'rb') as fp:
                d = fp.read()
            if b'ch0a0z0_00' in d and (b'MotionFreezeRate' in d or b'disableVillainChain' in d or b'SimulationBlend' in d):
                rel = os.path.relpath(p, src_dir)
                found_restrictions.append(rel)

print(f"Cutscenes with restrictions on Leon: {found_restrictions}")
