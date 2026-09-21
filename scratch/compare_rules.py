import struct, os, sys
sys.stdout.reconfigure(encoding='utf-8')

SRC_DIR = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

tml_files = []
for root, dirs, files in os.walk(SRC_DIR):
    for f in files:
        if 'tmlfsm2' in f.lower():
            tml_files.append(os.path.join(root, f))

def is_leon_path(path):
    parts = [p.strip().lower() for p in path.lower().split('/')]
    for part in parts:
        if part.startswith('ch0') or 'leon' in part:
            return True
    return False

def parse_clip(filepath):
    with open(filepath, 'rb') as f: data = bytearray(f.read())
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
    if not main_clip_off: return None, None, None, None, None, None, None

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
    nodes = {}; parent_map = {}
    for n in range(node_cnt):
        raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
        words = struct.unpack('<20I', raw_n)
        name = get_s16(words[12])
        nodes[n] = {'id': n, 'name': name, 'child_cnt': words[0], 'child_start': words[16], 'prop_cnt': words[1], 'prop_start': words[18]}
        for c in range(words[0]): parent_map[words[16] + c] = n

    def get_full_path(nid):
        path = [nodes[nid]['name']]; curr = nid
        while curr in parent_map: curr = parent_map[curr]; path.append(nodes[curr]['name'])
        return " / ".join(reversed(path))

    return data, nodes, parent_map, get_full_path, get_s8, prop_tbl, key_tbl

print("Checking Rule A vs Rule B...")
rule_a_files = {}
rule_b_files = {}

for tf in sorted(tml_files):
    rel = os.path.relpath(tf, SRC_DIR)
    data, nodes, parent_map, get_full_path, get_s8, prop_tbl, key_tbl = parse_clip(tf)
    if not data: continue

    a_changes = []
    b_changes = []

    for n, nd in nodes.items():
        path = get_full_path(n)
        if not is_leon_path(path): continue
        node_name = nd['name']
        if not any(x in node_name.lower() for x in ['chain', 'cloth']): continue

        p_cnt = nd['prop_cnt']; p_off = nd['prop_start']
        for pi in range(p_cnt):
            p_idx = p_off + pi
            p_words = struct.unpack('<14I', data[prop_tbl + p_idx * 56 : prop_tbl + (p_idx + 1) * 56])
            prop_name = get_s8(p_words[4])
            k_start = p_words[8]; k_cnt = p_words[10] & 0xffff

            # Rule A: Chain.Enabled == 0 -> 1, FreezeRate > 0.05 -> 0.0
            if 'chain' in node_name.lower() and prop_name.lower() == 'enabled':
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    f = struct.unpack_from('<f', data, k_pos)[0]
                    v = struct.unpack_from('<I', data, k_pos + 16)[0]
                    if v == 0:
                        a_changes.append(f"[{path}] Chain.Enabled f={f:.1f}: 0->1")
                        b_changes.append(f"[{path}] Chain.Enabled f={f:.1f}: 0->1")

            if any(frz in prop_name.lower() for frz in ['motionfreezerate', 'windfreezerate']):
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    f = struct.unpack_from('<f', data, k_pos)[0]
                    vd = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if vd > 0.05:
                        a_changes.append(f"[{path}] {prop_name} f={f:.1f}: {vd:.2f}->0.0")
                        b_changes.append(f"[{path}] {prop_name} f={f:.1f}: {vd:.2f}->0.0")

            # Rule B additions: Chain.BlendRate < 0.5 -> 1.0, GpuCloth.Enabled == 0 -> 1
            if 'chain' in node_name.lower() and prop_name.lower() == 'blendrate':
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    f = struct.unpack_from('<f', data, k_pos)[0]
                    vd = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if vd < 0.5:
                        b_changes.append(f"[{path}] Chain.BlendRate f={f:.1f}: {vd:.2f}->1.0")

            if 'cloth' in node_name.lower() and prop_name.lower() == 'enabled':
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    f = struct.unpack_from('<f', data, k_pos)[0]
                    v = struct.unpack_from('<I', data, k_pos + 16)[0]
                    if v == 0:
                        b_changes.append(f"[{path}] GpuCloth.Enabled f={f:.1f}: 0->1")

    if a_changes: rule_a_files[rel] = a_changes
    if b_changes: rule_b_files[rel] = b_changes

print(f"Rule A (Pure Chain.Enabled + FreezeRate on Leon): {len(rule_a_files)} files")
for r, ch in rule_a_files.items():
    print(f"  {r}: {len(ch)} keys")

print(f"\nRule B (Rule A + BlendRate suppression + GpuCloth.Enabled on Leon): {len(rule_b_files)} files")
for r, ch in rule_b_files.items():
    print(f"  {r}: {len(ch)} keys")
