import struct
import os
import sys

sys.stdout.reconfigure(encoding='utf-8')

def check_motlist(path):
    print(f'=== {os.path.basename(path)} ===')
    with open(path, 'rb') as f:
        d = f.read()
    pos = 0
    mots = []
    while True:
        idx = d.find(b'mot \x00', pos)
        if idx == -1:
            break
        mots.append(idx)
        pos = idx + 4
    print(f'Found {len(mots)} mot headers')
    for m in mots[:3]:
        words = struct.unpack_from('<16I', d, m)
        # In RE_Engine_motlist.bt:
        # MOT_HEADER:
        # magic (4), version (4), motSize (4), frameCount (float, 4)
        # blendFrame (float, 4), ...
        # boneCount (u16), boneClipCount (u16)
        # offsToBoneHdrOffs (u64), boneClipHdrOffs (u64)
        print(f'  mot at {m}: size={words[2]}, frames={struct.unpack_from("<f", d, m+12)[0]:.1f}, boneCount={words[8] & 0xffff}, boneClipCount={words[8] >> 16}')
        # Check bone header count if offsToBoneHdrOffs exists:
        offs_to_bone = struct.unpack_from('<Q', d, m + 40)[0]
        if offs_to_bone:
            b_hdr_off = m + offs_to_bone
            b_hdr_ptr, b_hdr_cnt = struct.unpack_from('<QQ', d, b_hdr_off)
            print(f'    bone header count: {b_hdr_cnt} at ptr={b_hdr_ptr}')

base = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\csa003_s00\chara\cha002_00'
for f in ['cha002_00.motlist.663', 'cha002_01.motlist.663', 'cha002_10.motlist.663', 'cha002_20.motlist.663']:
    check_motlist(os.path.join(base, f))
