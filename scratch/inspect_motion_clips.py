import struct
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\fl00.tmlfsm2.41054003'
with open(filepath, 'rb') as f:
    d = f.read()

clip_off = 8632
ptrs = struct.unpack_from('<15Q', d, clip_off + 40)
c8_ptr = ptrs[7]
c16_ptr = ptrs[11]
node_tbl = ptrs[4]
prop_tbl = ptrs[5]
key_tbl = ptrs[6]
clip_info_tbl = ptrs[10] # wait, or where is clip info?
track_tbl = ptrs[1]
track_child_tbl = ptrs[3]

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

# Check properties for nodes 48, 49, 55, 56, 58, 59, 60, 61, 63, 64
nodes_to_check = [48, 49, 55, 56, 58, 59, 60, 61, 63, 64]
for n_idx in nodes_to_check:
    raw = d[node_tbl + n_idx * 80 : node_tbl + (n_idx + 1) * 80]
    words = struct.unpack('<20I', raw)
    name = get_str16(words[12])
    prop_off = words[18]
    prop_num = words[1]
    clip_num = words[2] # wait, what is word 2 or 3?
    print(f'Node {n_idx:2d} [{name}]: props={prop_num}(off={prop_off}), raw_words={[hex(x) for x in words[:6]]}')
    for p in range(prop_num):
        p_raw = d[prop_tbl + (prop_off + p) * 56 : prop_tbl + (prop_off + p + 1) * 56]
        p_words = struct.unpack('<14I', p_raw)
        p_name = get_str8(p_words[4])
        print(f'   Prop {prop_off+p} [{p_name}]: type={p_words[11]:#x}, keys={p_words[10]&0xffff} at start={p_words[8]}')
        # print keys
        k_cnt = p_words[10] & 0xffff
        for k in range(min(k_cnt, 5)):
            k_raw = d[key_tbl + (p_words[8] + k) * 32 : key_tbl + (p_words[8] + k + 1) * 32]
            k_frame = struct.unpack('<f', k_raw[:4])[0]
            val_u64 = struct.unpack('<Q', k_raw[16:24])[0]
            val_d = struct.unpack('<d', k_raw[16:24])[0]
            val_u32 = struct.unpack('<I', k_raw[16:20])[0]
            # also check if string
            s_val = get_str16(val_u32)
            s_val8 = get_str8(val_u32)
            print(f'      Key {k} (f={k_frame:.1f}): u32={val_u32}, u64={val_u64}, d={val_d:.4f}, s16="{s_val}", s8="{s_val8}"')
