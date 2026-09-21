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
c16_ptr = ptrs[11]; node_tbl = ptrs[4]; prop_tbl = ptrs[5]; key_tbl = ptrs[6]

def get_s16(off):
    p = c16_ptr + off * 2
    end = data.find(b'\x00\x00', p)
    if (end - p) % 2 != 0: end += 1
    return data[p:end].decode('utf-16le', errors='ignore')

node_cnt = struct.unpack_from('<I', data, main_clip_off + 28)[0]

nodes = {}
parent_map = {} # child_id -> parent_id

for n in range(node_cnt):
    raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
    words = struct.unpack('<20I', raw_n)
    name = get_s16(words[12])
    child_cnt = words[0]
    prop_cnt = words[1]
    child_start = words[16]
    prop_start = words[18]
    nodes[n] = {
        'id': n, 'name': name, 'child_cnt': child_cnt, 'child_start': child_start,
        'prop_cnt': prop_cnt, 'prop_start': prop_start
    }
    for c in range(child_cnt):
        cid = child_start + c
        parent_map[cid] = n

def get_full_path(nid):
    path = [nodes[nid]['name']]
    curr = nid
    while curr in parent_map:
        curr = parent_map[curr]
        path.append(nodes[curr]['name'])
    return " / ".join(reversed(path))

print("=== ALL CHAIN & CLOTH NODES IN CSA003 ===")
for n in range(node_cnt):
    name = nodes[n]['name']
    if any(k in name.lower() for k in ['chain', 'cloth']):
        path = get_full_path(n)
        print(f"Node {n:3d} ({name:10s}): Path = {path}")
