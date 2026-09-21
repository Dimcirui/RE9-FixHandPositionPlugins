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

# Build tree
node_info = []
for n in range(node_cnt):
    raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
    words = struct.unpack('<20I', raw_n)
    name = get_s16(words[12])
    child_cnt = words[0] # or words[0] & 0xffff
    prop_cnt = words[1]
    node_info.append({'id': n, 'name': name, 'child_cnt': child_cnt, 'prop_cnt': prop_cnt, 'children': []})

# Preorder reconstruction:
# Stack of (node_dict, remaining_children)
stack = []
roots = []

for n in range(node_cnt):
    curr = node_info[n]
    if stack:
        parent = stack[-1][0]
        parent['children'].append(curr)
        curr['parent'] = parent
        stack[-1][1] -= 1
        while stack and stack[-1][1] == 0:
            stack.pop()
    else:
        curr['parent'] = None
        roots.append(curr)
    
    if curr['child_cnt'] > 0:
        stack.append([curr, curr['child_cnt']])

def print_tree(node, depth=0):
    indent = '  ' * depth
    print(f"{indent}[{node['id']}] {node['name']} (props={node['prop_cnt']})")
    for ch in node['children']:
        print_tree(ch, depth + 1)

print("=== TREE RECONSTRUCTION ===")
# Let's find the chara node (id=26) and print its subtree
chara_node = node_info[26]
print_tree(chara_node)

