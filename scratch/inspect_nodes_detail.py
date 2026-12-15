import struct
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\fl00.tmlfsm2.41054003'
with open(filepath, 'rb') as f:
    d = f.read()

node_tbl = 9168
c16_ptr = 1204608

def get_str16(off):
    p = c16_ptr + off * 2
    if p >= len(d) or p < c16_ptr:
        return ''
    end = d.find(b'\x00\x00', p)
    if (end - p) % 2 != 0:
        end += 1
    return d[p:end].decode('utf-16le', errors='ignore')

targets = [45, 46, 47, 48, 49, 50, 51, 52, 196, 197, 198, 199, 200, 226, 227, 228, 229, 230, 240, 241, 242, 243, 244, 250, 251]

for n_idx in targets:
    raw = d[node_tbl + n_idx * 80 : node_tbl + (n_idx + 1) * 80]
    words = struct.unpack('<20I', raw)
    f0, f1 = struct.unpack('<ff', raw[8:16])
    names = []
    for idx in range(len(words)):
        s = get_str16(words[idx])
        if s and len(s) > 1 and s.isprintable():
            names.append(f'(w{idx}={s})')
    print(f'Node {n_idx:3d}: nodeNum={words[0]}, propNum={words[1]}, frames={f0:.1f}-{f1:.1f}, w16={words[16]}, w18={words[18]} | {" ".join(names)}')
