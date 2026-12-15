import struct
import os
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa051\flow\fl00\fl00.tmlfsm2.41054003'
if not os.path.exists(filepath):
    print("csa051 tmlfsm2 not found")
    sys.exit(0)

with open(filepath, 'rb') as f:
    d = f.read()

pos = 0
clips = []
while True:
    idx = d.find(b'CLIP', pos)
    if idx == -1: break
    clips.append(idx)
    pos = idx + 4

for c_off in clips:
    magic, ver, total_frame = struct.unpack_from('<IIf', d, c_off)
    if ver >= 40:
        root_num, track_num, ukn_num, clip_num, node_num, prop_num, key_num = struct.unpack_from('<7I', d, c_off + 12)
        if node_num > 50:
            ptrs = struct.unpack_from('<15Q', d, c_off + 40)
            c8_ptr = ptrs[7]
            c16_ptr = ptrs[11]
            node_tbl = ptrs[4]
            prop_tbl = ptrs[5]
            key_tbl = ptrs[6]
            print(f'csa051 Main Clip at {c_off}: frames={total_frame:.1f}, nodes={node_num}, props={prop_num}')
            
            def get_s8(off):
                p = c8_ptr + off
                end = d.find(b'\x00', p)
                return d[p:end].decode('latin1', errors='ignore')

            def get_s16(off):
                p = c16_ptr + off * 2
                end = d.find(b'\x00\x00', p)
                if (end - p) % 2 != 0: end += 1
                return d[p:end].decode('utf-16le', errors='ignore')

            for n_idx in range(node_num):
                raw = d[node_tbl + n_idx * 80 : node_tbl + (n_idx + 1) * 80]
                words = struct.unpack('<20I', raw)
                name = get_s16(words[12])
                prop_cnt = words[1]
                p_off = words[18]
                p_names = [get_s8(struct.unpack('<14I', d[prop_tbl + (p_off + pi)*56 : prop_tbl + (p_off + pi + 1)*56])[4]) for pi in range(prop_cnt)]
                if any(k in name.lower() for k in ['chain', 'cloth']) or any('freeze' in pn.lower() for pn in p_names):
                    print(f'  Node {n_idx} [{name}]: {", ".join(p_names)}')
