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
def get_s8(off):
    p = c8_ptr + off
    end = data.find(b'\x00', p)
    return data[p:end].decode('latin1', errors='ignore')
def get_s16(off):
    p = c16_ptr + off * 2
    end = data.find(b'\x00\x00', p)
    if (end - p) % 2 != 0: end += 1
    return data[p:end].decode('utf-16le', errors='ignore')

node_cnt = struct.unpack_from('<I', data, main_clip_off + 28)[0]

# Let's inspect the node fields by checking the template or structure of Node in RE Engine CLIP
# Node size is 80 bytes (20 uint32 or 10 uint64)
# Let's print the first 60 nodes with their properties and see how hierarchy works
for n in range(node_cnt):
    raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
    words = struct.unpack('<20I', raw_n)
    name = get_s16(words[12])
    # parent index? prev/next/child sibling?
    # words[0]: parent index?
    # words[1]: prop_count
    # words[2]: child_index?
    # words[3]: next_sibling?
    print(f"Node {n:3d}: name={name:25s} w0={words[0]:3d} w1={words[1]:3d} w2={words[2]:3d} w3={words[3]:3d} w4={words[4]:10d} w12={words[12]:5d} w18={words[18]:3d}")
    if n > 70:
        break
