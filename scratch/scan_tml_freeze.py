import struct
import os
import sys

sys.stdout.reconfigure(encoding='utf-8')

src_dir = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

# Scan all tmlfsm2 files for MotionFreezeRate or Chain disable
results = []
for root, dirs, files in os.walk(src_dir):
    for f in files:
        if 'tmlfsm2' in f.lower():
            p = os.path.join(root, f)
            with open(p, 'rb') as fp:
                d = fp.read()
            has_freeze = (b'MotionFreezeRate' in d)
            has_disable_chain = (b'disableVillainChain' in d)
            has_chain = (b'Chain' in d or b'chain\x00' in d)
            has_cloth = (b'GpuCloth' in d or b'gpucloth' in d.lower())
            if has_freeze or has_disable_chain:
                rel = os.path.relpath(p, src_dir)
                results.append((rel, has_freeze, has_disable_chain))

print(f"Total tmlfsm2 files with MotionFreezeRate or disableVillainChain: {len(results)}")
for r in results:
    print(f"  {r[0]} | MotionFreezeRate={r[1]}, disableVillainChain={r[2]}")
