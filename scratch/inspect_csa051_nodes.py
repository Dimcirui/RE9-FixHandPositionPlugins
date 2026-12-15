import struct
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa051\flow\fl00\fl00.tmlfsm2.41054003'
with open(filepath, 'rb') as f:
    d = f.read()

clip_off = 9208
ptrs = struct.unpack_from('<15Q', d, clip_off + 40)
c8_ptr = ptrs[7]
c16_ptr = ptrs[11]
node_tbl = ptrs[4]
prop_tbl = ptrs[5]
key_tbl = ptrs[6]

def get_s16(off):
    p = c16_ptr + off * 2
    if p >= len(d) or p < c16_ptr: return ''
    end = d.find(b'\x00\x00', p)
    if (end - p) % 2 != 0: end += 1
    return d[p:end].decode('utf-16le', errors='ignore')

def get_s8(off):
    p = c8_ptr + off
    if p >= len(d) or p < c8_ptr: return ''
    end = d.find(b'\x00', p)
    return d[p:end].decode('latin1', errors='ignore')

# Print nodes 45 to 70
for n_idx in range(45, 75):
    raw = d[node_tbl + n_idx * 80 : node_tbl + (n_idx + 1) * 80]
    words = struct.unpack('<20I', raw)
    name = get_s16(words[12])
    prop_cnt = words[1]
    p_off = words[18]
    p_names = []
    for pi in range(prop_cnt):
        pw = struct.unpack('<14I', d[prop_tbl + (p_off + pi)*56 : prop_tbl + (p_off + pi + 1)*56])
        p_names.append(f'{p_off+pi}:{get_s8(pw[4])}')
    print(f'Node {n_idx:2d} [{name:20s}] props={prop_cnt}: {", ".join(p_names)}')
