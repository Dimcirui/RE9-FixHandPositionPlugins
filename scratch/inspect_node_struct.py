import struct, os, sys
sys.stdout.reconfigure(encoding='utf-8')

p = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\fl00.tmlfsm2.41054003'
with open(p, 'rb') as f: data = f.read()

pos = 0; main_clip_off = None; max_nodes = 0
while True:
    idx = data.find(b'CLIP', pos)
    if idx == -1: break
    magic, ver, total_frame = struct.unpack_from('<IIf', data, idx)
    if ver >= 40:
        node_cnt = struct.unpack_from('<I', data, idx + 28)[0]
        if node_cnt > max_nodes:
            max_nodes = node_cnt; main_clip_off = idx
    pos = idx + 4

ptrs = struct.unpack_from('<15Q', data, main_clip_off + 40)
c8_ptr = ptrs[7]; c16_ptr = ptrs[11]; node_tbl = ptrs[4]; prop_tbl = ptrs[5]; key_tbl = ptrs[6]

def get_s16(off):
    p = c16_ptr + off * 2
    end = data.find(b'\x00\x00', p)
    if (end - p) % 2 != 0: end += 1
    return data[p:end].decode('utf-16le', errors='ignore')

node_cnt = struct.unpack_from('<I', data, main_clip_off + 28)[0]

# Let's inspect the 80-byte node structure in detail
# 80 bytes = 20 uint32 or 40 uint16
for n in [26, 27, 28, 29, 30, 31, 32, 33, 36, 51, 52, 53, 54, 57, 62, 65, 66]:
    raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
    words = struct.unpack('<20I', raw_n)
    u16s = struct.unpack('<40H', raw_n)
    name = get_s16(words[12])
    print(f"Node {n:2d} ({name:15s}): u32={words[:10]} u16_0-10={u16s[:10]}")

