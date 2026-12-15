import struct
import sys

sys.stdout.reconfigure(encoding='utf-8')

def parse_motlist_bones(filepath):
    print(f'=== {filepath} ===')
    with open(filepath, 'rb') as f:
        data = f.read()

    num_offs = struct.unpack_from('<I', data, 0x30)[0]
    ptr_offs = struct.unpack_from('<Q', data, 0x10)[0]

    unique_mot_ptrs = set()
    for i in range(num_offs):
        p = struct.unpack_from('<Q', data, ptr_offs + i * 8)[0]
        if p != 0:
            unique_mot_ptrs.add(p)

    all_bones = {}
    for p in sorted(unique_mot_ptrs):
        mot_ver, mot_id = struct.unpack_from('<I4s', data, p)
        if mot_id != b'mot ':
            continue

        bone_count, clip_count = struct.unpack_from('<HH', data, p + 112)
        clip_offs = struct.unpack_from('<Q', data, p + 24)[0]
        clip_base = p + clip_offs

        for j in range(clip_count):
            ch_pos = clip_base + j * 12
            bone_idx, flags, b_hash, trk_off = struct.unpack_from('<HHII', data, ch_pos)
            has_t = bool(flags & 1)
            has_r = bool(flags & 2)
            has_s = bool(flags & 4)
            all_bones.setdefault(b_hash, []).append((has_t, has_r, has_s))

    print(f'Total motions: {len(unique_mot_ptrs)}, unique bone hashes: {len(all_bones)}')
    t_count = sum(1 for h, clips in all_bones.items() if any(c[0] for c in clips))
    print(f'Bones with Translation (T): {t_count} / {len(all_bones)}')
    return all_bones

for f in ['cha002_00.motlist.663', 'cha002_01.motlist.663', 'cha002_10.motlist.663', 'cha002_20.motlist.663']:
    parse_motlist_bones(r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\csa003_s00\chara\cha002_00\\' + f)
