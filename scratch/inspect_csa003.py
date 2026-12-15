import struct
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\fl00.tmlfsm2.41054003'
with open(filepath, 'rb') as f:
    d = f.read()

clip_off = 8632
magic, ver, total_frame = struct.unpack_from('<IIf', d, clip_off)
root_num, track_num, ukn_num, clip_num, node_num, prop_num, key_num = struct.unpack_from('<7I', d, clip_off + 12)
ptrs = struct.unpack_from('<15Q', d, clip_off + 40)
c16_ptr = ptrs[12]
c8_ptr = ptrs[11]
node_tbl = ptrs[4]
prop_tbl = ptrs[5]
print(f'magic={magic}, ver={ver}, totalFrame={total_frame}')
print(f'c16_ptr={c16_ptr}, c8_ptr={c8_ptr}, node_tbl={node_tbl}, prop_tbl={prop_tbl}')
print(f'node_num={node_num}, prop_num={prop_num}')

def read_str16(off):
    p = c16_ptr + off * 2
    if p >= len(d): return '<oob>'
    end = d.find(b'\x00\x00', p)
    if end == -1: end = len(d)
    if (end - p) % 2 != 0: end += 1
    return d[p:end].decode('utf-16le', errors='ignore')

print('\n--- All Clip Nodes ---')
nodes = []
for i in range(node_num):
    no = node_tbl + i * 96
    node_n, prop_n, b_f, e_f = struct.unpack_from('<IIff', d, no)
    name_off = struct.unpack_from('<Q', d, no + 64)[0]
    prop_off = struct.unpack_from('<Q', d, no + 72)[0]
    name = read_str16(name_off)
    nodes.append((i, name, node_n, prop_n, b_f, e_f, prop_off))
    if any(k in name.lower() for k in ['ch', 'chain', 'physics', 'simul', 'body', 'cloth', 'hair', 'mesh']):
        print(f'Node {i:3d}: "{name}" (props={prop_n}, children={node_n}, frames={b_f:.1f}-{e_f:.1f})')

# Let's inspect Properties
print('\n--- Search Properties for Chain/Physics/Simulation ---')
# In RE_CLIP_TML.bt:
# Property struct:
# propType (2), ukn(2), ukn2(4), nodeIndex(4), ... nameOffset
# Let's check RE_CLIP_TML.bt property struct definition
