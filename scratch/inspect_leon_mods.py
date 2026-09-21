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

def inspect_leon_modifications(filepath):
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
        p = c8_ptr + off; end = data.find(b'\x00', p); return data[p:end].decode('latin1', errors='ignore')
    def get_s16(off):
        p = c16_ptr + off * 2; end = data.find(b'\x00\x00', p)
        if (end - p) % 2 != 0: end += 1
        return data[p:end].decode('utf-16le', errors='ignore')

    node_cnt = struct.unpack_from('<I', data, main_clip_off + 28)[0]
    nodes = {}; parent_map = {}
    for n in range(node_cnt):
        raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
        words = struct.unpack('<20I', raw_n)
        nodes[n] = {'id': n, 'name': get_s16(words[12]), 'child_cnt': words[0], 'child_start': words[16], 'prop_cnt': words[1], 'prop_start': words[18]}
        for c in range(words[0]): parent_map[words[16] + c] = n

    def get_full_path(nid):
        path = [nodes[nid]['name']]; curr = nid
        while curr in parent_map: curr = parent_map[curr]; path.append(nodes[curr]['name'])
        return " / ".join(reversed(path))

    changes = []
    for n in range(node_cnt):
        nd = nodes[n]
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

            # 1. Chain.Enabled == 0 -> 1
            if 'chain' in node_name.lower() and prop_name.lower() == 'enabled':
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    f = struct.unpack_from('<f', data, k_pos)[0]
                    v = struct.unpack_from('<I', data, k_pos + 16)[0]
                    if v == 0:
                        changes.append((path, f"Chain.Enabled f={f:.1f}: 0 -> 1"))

            # 2. MotionFreezeRate / WindFreezeRate > 0.05 -> 0.0
            if any(frz in prop_name.lower() for frz in ['motionfreezerate', 'windfreezerate']):
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    f = struct.unpack_from('<f', data, k_pos)[0]
                    vd = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if vd > 0.05:
                        changes.append((path, f"{prop_name} f={f:.1f}: {vd:.2f} -> 0.0"))

            # 3. Chain.BlendRate == 0.0 -> 1.0 (dead physics)
            if 'chain' in node_name.lower() and prop_name.lower() == 'blendrate':
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    f = struct.unpack_from('<f', data, k_pos)[0]
                    vd = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if vd < 0.01: # exactly 0.0
                        changes.append((path, f"Chain.BlendRate f={f:.1f}: {vd:.2f} -> 1.0"))

            # 4. GpuCloth.BlendAmount > 0.05 -> 0.0
            if 'blendamount' in prop_name.lower():
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    f = struct.unpack_from('<f', data, k_pos)[0]
                    vd = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if vd > 0.05:
                        changes.append((path, f"{prop_name} f={f:.1f}: {vd:.2f} -> 0.0"))

            # 5. GpuCloth.SimulationStrength / SimulationBlend < 0.95 -> 1.0
            if prop_name in ['SimulationStrength', 'SimulationBlend']:
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    f = struct.unpack_from('<f', data, k_pos)[0]
                    vd = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if vd < 0.95:
                        changes.append((path, f"{prop_name} f={f:.1f}: {vd:.2f} -> 1.0"))

    return changes

print("Analyzing pure Leon physics restrictions across all cutscenes:")
results = {}
for tf in sorted(tml_files):
    rel = os.path.relpath(tf, SRC_DIR)
    ch = inspect_leon_modifications(tf)
    if ch:
        results[rel] = ch

print(f"\nTotal files with Leon physics modifications: {len(results)}")
for rel, chs in results.items():
    print(f"\n[FILE] {rel} ({len(chs)} changes):")
    for path, desc in chs:
        # short path: e.g. ch0a0z0_00 / hair / Chain
        short_path = " / ".join(path.split(' / ')[-3:])
        print(f"  * {short_path}: {desc}")

