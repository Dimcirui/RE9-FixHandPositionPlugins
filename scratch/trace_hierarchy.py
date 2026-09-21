import struct
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\fl00.tmlfsm2.41054003'
with open(filepath, 'rb') as f:
    d = f.read()

node_tbl = 9168
c16_ptr = 1204608
c8_ptr = 1194168
prop_tbl = 42128
key_tbl = 333272

def get_str16(off):
    p = c16_ptr + off * 2
    if p >= len(d) or p < c16_ptr:
        return ''
    end = d.find(b'\x00\x00', p)
    if (end - p) % 2 != 0:
        end += 1
    return d[p:end].decode('utf-16le', errors='ignore')

def get_str8(off):
    p = c8_ptr + off
    if p >= len(d) or p < c8_ptr:
        return ''
    end = d.find(b'\x00', p)
    return d[p:end].decode('latin1', errors='ignore')

# Print nodes 0 to 120
for n_idx in range(100):
    raw = d[node_tbl + n_idx * 80 : node_tbl + (n_idx + 1) * 80]
    words = struct.unpack('<20I', raw)
    f0, f1 = struct.unpack('<ff', raw[8:16])
    # name is at word 12 (uint64)
    name = get_str16(words[12])
    # childOffset is at word 16 (uint64)
    child_off = words[16]
    # propOffset is at word 18 (uint64)
    prop_off = words[18]
    node_num = words[0]
    prop_num = words[1]
    
    prop_names = []
    if prop_num > 0:
        for p in range(prop_num):
            p_raw = d[prop_tbl + (prop_off + p) * 56 : prop_tbl + (prop_off + p + 1) * 56]
            p_words = struct.unpack('<14I', p_raw)
            p_name = get_str8(p_words[4])
            prop_names.append(f'{prop_off+p}:{p_name}')
    
    print(f'[{n_idx:2d}] {name:30s} | ch={node_num}(start={child_off}) props={prop_num}(start={prop_off}): {", ".join(prop_names)}')
