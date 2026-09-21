import struct
import os
import sys

sys.stdout.reconfigure(encoding='utf-8')

def analyze_tmlfsm(tml_path):
    with open(tml_path, 'rb') as f:
        d = f.read()
    
    # find CLIP headers
    pos = 0
    clips = []
    while True:
        idx = d.find(b'CLIP', pos)
        if idx == -1:
            break
        clips.append(idx)
        pos = idx + 4
        
    print(f'=== {os.path.basename(os.path.dirname(os.path.dirname(tml_path)))}: {os.path.basename(tml_path)} ===')
    print(f'  Found {len(clips)} CLIPs: {clips}')
    
    # Check for the largest CLIP (usually main event clip)
    for c_off in clips:
        magic, ver, total_frame = struct.unpack_from('<IIf', d, c_off)
        if ver >= 40:
            root_num, track_num, ukn_num, clip_num, node_num, prop_num, key_num = struct.unpack_from('<7I', d, c_off + 12)
            ptrs = struct.unpack_from('<15Q', d, c_off + 40)
            c8_ptr = ptrs[7]
            c16_ptr = ptrs[11]
            node_tbl = ptrs[4]
            prop_tbl = ptrs[5]
            key_tbl = ptrs[6]
            
            if node_num > 50:
                print(f'  Main Clip at {c_off}: frames={total_frame:.1f}, nodes={node_num}, props={prop_num}, keys={key_num}')
                # Search for Chain nodes and their properties
                # Let's inspect how many Chain nodes exist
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
                    
                chain_nodes = []
                for n_idx in range(node_num):
                    raw = d[node_tbl + n_idx * 80 : node_tbl + (n_idx + 1) * 80]
                    words = struct.unpack('<20I', raw)
                    name = get_s16(words[12])
                    if 'chain' in name.lower() or 'cloth' in name.lower() or 'resetsimulation' in name.lower():
                        prop_cnt = words[1]
                        p_off = words[18]
                        p_names = []
                        for pi in range(prop_cnt):
                            p_raw = d[prop_tbl + (p_off + pi) * 56 : prop_tbl + (p_off + pi + 1) * 56]
                            pw = struct.unpack('<14I', p_raw)
                            p_names.append(get_s8(pw[4]))
                        chain_nodes.append((n_idx, name, prop_cnt, p_names))
                print(f'    Found {len(chain_nodes)} physics/chain nodes:')
                for cn in chain_nodes[:15]:
                    print(f'      Node {cn[0]} [{cn[1]}]: {", ".join(cn[3])}')

cs_base = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs'
for cs in ['csa003', 'csa007', 'csa008', 'csa010', 'csa011', 'csa012', 'csa015']:
    p = os.path.join(cs_base, cs)
    if os.path.exists(p):
        for root, dirs, files in os.walk(p):
            for f in files:
                if 'tmlfsm2' in f:
                    analyze_tmlfsm(os.path.join(root, f))
