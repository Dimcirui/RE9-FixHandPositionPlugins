import struct
import os
import re
import sys

sys.stdout.reconfigure(encoding='utf-8')

# Import functions from batch_process_re4_cs_leon
sys.path.append(r'c:\Users\Motoka\RE9-LHandIKForceEnable\tools')
import batch_process_re4_cs_leon as bp

src_dir = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

# Check all cha0 files across all parts
parts_summary = {}
for root, dirs, files in os.walk(src_dir):
    for f in files:
        m = re.match(r'^(cha0\d\d_(\d\d))\.motlist\.\d+$', f, re.IGNORECASE)
        if m:
            part = m.group(2)
            fpath = os.path.join(root, f)
            with open(fpath, 'rb') as fp:
                data = fp.read()
            # check how many target bones have translation
            num_offs = struct.unpack_from('<I', data, 0x30)[0]
            ptr_offs = struct.unpack_from('<Q', data, 0x10)[0]
            unique_mot_ptrs = set()
            for i in range(num_offs):
                p = struct.unpack_from('<Q', data, ptr_offs + i * 8)[0]
                if p != 0: unique_mot_ptrs.add(p)
            
            t_mods = 0
            for p in unique_mot_ptrs:
                bone_count, clip_count = struct.unpack_from('<HH', data, p + 112)
                clip_offs = struct.unpack_from('<Q', data, p + 24)[0]
                clip_base = p + clip_offs
                for j in range(clip_count):
                    bone_idx, flags, b_hash, trk_off = struct.unpack_from('<HHII', data, clip_base + j * 12)
                    if b_hash in bp.TARGET_HASHES and (flags & 1):
                        t_mods += 1
            
            parts_summary.setdefault(part, []).append((f, t_mods))

for part, file_list in sorted(parts_summary.items()):
    with_mods = [x for x in file_list if x[1] > 0]
    print(f"Part _{part}: {len(file_list)} total files, {len(with_mods)} files need translation clearing")
    if with_mods:
        for x in with_mods[:5]:
            print(f"   {x[0]}: {x[1]} target bone tracks with T")
