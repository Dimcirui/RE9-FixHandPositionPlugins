import struct, os, sys
sys.stdout.reconfigure(encoding='utf-8')

SRC_DIR = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

tml_files = []
for root, dirs, files in os.walk(SRC_DIR):
    for f in files:
        if 'tmlfsm2' in f.lower():
            tml_files.append(os.path.join(root, f))

def is_leon_node(path):
    path_lower = path.lower()
    # Check if this node path belongs to Leon
    # Leon prefixes: ch0a0, ch0a1, ch0, leon, cha002 (in csa003 motlist)
    parts = [p.strip().lower() for p in path_lower.split('/')]
    for part in parts:
        if part.startswith('ch0') or 'leon' in part:
            return True
    return False

def analyze_leon_physics(filepath):
    with open(filepath, 'rb') as f: data = f.read()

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

    if not main_clip_off: return []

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
    nodes = {}
    parent_map = {}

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

    leon_restrictions = []

    for n in range(node_cnt):
        nd = nodes[n]
        node_name = nd['name']
        path = get_full_path(n)
        if not is_leon_node(path):
            continue

        p_cnt = nd['prop_cnt']
        p_off = nd['prop_start']
        for pi in range(p_cnt):
            p_idx = p_off + pi
            p_raw = data[prop_tbl + p_idx * 56 : prop_tbl + (p_idx + 1) * 56]
            p_words = struct.unpack('<14I', p_raw)
            prop_name = get_s8(p_words[4])
            k_start = p_words[8]
            k_cnt = p_words[10] & 0xffff

            # Check Chain.Enabled
            if 'chain' in node_name.lower() and prop_name.lower() == 'enabled':
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_f = struct.unpack_from('<f', data, k_pos)[0]
                    val = struct.unpack_from('<I', data, k_pos + 16)[0]
                    if val == 0:
                        leon_restrictions.append((path, f"Chain.Enabled=0 at f={k_f:.1f}", k_pos, 'I', 1))

            # Check FreezeRate
            if any(frz in prop_name.lower() for frz in ['motionfreezerate', 'windfreezerate']):
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_f = struct.unpack_from('<f', data, k_pos)[0]
                    val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if val_d > 0.05:
                        leon_restrictions.append((path, f"{prop_name}={val_d:.2f} at f={k_f:.1f}", k_pos, 'd', 0.0))

            # Check GpuCloth BlendAmount
            if 'blendamount' in prop_name.lower():
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_f = struct.unpack_from('<f', data, k_pos)[0]
                    val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if val_d > 0.05:
                        leon_restrictions.append((path, f"{prop_name}={val_d:.2f} at f={k_f:.1f}", k_pos, 'd', 0.0))

            # Check GpuCloth SimulationStrength / SimulationBlend
            if prop_name in ['SimulationStrength', 'SimulationBlend']:
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_f = struct.unpack_from('<f', data, k_pos)[0]
                    val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if val_d < 0.95:
                        leon_restrictions.append((path, f"{prop_name}={val_d:.2f} at f={k_f:.1f}", k_pos, 'd', 1.0))

    return leon_restrictions

print("Checking Leon physics restrictions in all files...")
files_with_leon = {}
for tf in sorted(tml_files):
    rel = os.path.relpath(tf, SRC_DIR)
    restr = analyze_leon_physics(tf)
    if restr:
        files_with_leon[rel] = restr

print(f"\nTotal files with LEON physics restrictions: {len(files_with_leon)}")
for rel, restr in files_with_leon.items():
    print(f"\n>>> {rel} ({len(restr)} keys):")
    for path, desc, pos, typ, target_val in restr:
        print(f"    {path} -> {desc}")
