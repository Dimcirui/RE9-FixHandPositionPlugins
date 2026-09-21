import struct
import os
import shutil
import sys

sys.stdout.reconfigure(encoding='utf-8')

SRC_DIR = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"
DESKTOP_DIR = os.path.join(os.path.expanduser("~"), "Desktop")
OUTPUT_ROOT = os.path.join(DESKTOP_DIR, "natives", "stm", "_chainsaw", "event", "cs")

print("=" * 80)
print("RE4R LEON CUTSCENE PHYSICS UNLOCK (LEON EXCLUSIVE - NO OTHER CHARACTERS)")
print(f"Source: {SRC_DIR}")
print(f"Destination: {OUTPUT_ROOT}")
print("=" * 80)

# Step 1: Clean previous Desktop natives folder completely
desktop_natives = os.path.join(DESKTOP_DIR, "natives")
if os.path.exists(desktop_natives):
    print(f"Cleaning previous {desktop_natives}...")
    shutil.rmtree(desktop_natives)

def is_leon_path(path):
    parts = [p.strip().lower() for p in path.lower().split('/')]
    for part in parts:
        if part.startswith('ch0') or 'leon' in part:
            return True
    return False

def patch_leon_physics_file(src_filepath, dst_filepath):
    with open(src_filepath, 'rb') as f:
        data = bytearray(f.read())

    # Find main CLIP block
    pos = 0
    main_clip_off = None
    max_nodes = 0
    while True:
        idx = data.find(b'CLIP', pos)
        if idx == -1: break
        magic, ver, total_frame = struct.unpack_from('<IIf', data, idx)
        if ver >= 40:
            node_cnt = struct.unpack_from('<I', data, idx + 28)[0]
            if node_cnt > max_nodes:
                max_nodes = node_cnt
                main_clip_off = idx
        pos = idx + 4

    if not main_clip_off:
        return False, []

    ptrs = struct.unpack_from('<15Q', data, main_clip_off + 40)
    c8_ptr = ptrs[7]
    c16_ptr = ptrs[11]
    node_tbl = ptrs[4]
    prop_tbl = ptrs[5]
    key_tbl = ptrs[6]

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
        child_start = words[16]
        prop_cnt = words[1]
        prop_start = words[18]
        nodes[n] = {
            'id': n, 'name': name, 'child_cnt': child_cnt, 'child_start': child_start,
            'prop_cnt': prop_cnt, 'prop_start': prop_start
        }
        for c in range(child_cnt):
            parent_map[child_start + c] = n

    def get_full_path(nid):
        path = [nodes[nid]['name']]
        curr = nid
        while curr in parent_map:
            curr = parent_map[curr]
            path.append(nodes[curr]['name'])
        return " / ".join(reversed(path))

    changes = []

    for n in range(node_cnt):
        nd = nodes[n]
        path = get_full_path(n)

        # STRICT FILTER: Only Leon
        if not is_leon_path(path):
            continue

        node_name = nd['name']
        if not any(k in node_name.lower() for k in ['chain', 'cloth']):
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

            # 1. Chain.Enabled: if 0, unlock to 1
            if 'chain' in node_name.lower() and prop_name.lower() == 'enabled':
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_f = struct.unpack_from('<f', data, k_pos)[0]
                    val = struct.unpack_from('<I', data, k_pos + 16)[0]
                    if val == 0:
                        struct.pack_into('<I', data, k_pos + 16, 1)
                        short_path = " / ".join(path.split(' / ')[-3:])
                        changes.append(f"[{short_path}] Chain.Enabled at f={k_f:.1f}: 0 -> 1")

            # 2. MotionFreezeRate / WindFreezeRate: if > 0.05, unfreeze to 0.0
            if any(frz in prop_name.lower() for frz in ['motionfreezerate', 'windfreezerate']):
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_f = struct.unpack_from('<f', data, k_pos)[0]
                    val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if val_d > 0.05:
                        struct.pack_into('<d', data, k_pos + 16, 0.0)
                        short_path = " / ".join(path.split(' / ')[-3:])
                        changes.append(f"[{short_path}] {prop_name} at f={k_f:.1f}: {val_d:.2f} -> 0.0")

            # 3. Chain.BlendRate: if exactly 0.00 (completely dead physics), restore to 1.0
            if 'chain' in node_name.lower() and prop_name.lower() == 'blendrate':
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_f = struct.unpack_from('<f', data, k_pos)[0]
                    val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if val_d < 0.01:
                        struct.pack_into('<d', data, k_pos + 16, 1.0)
                        short_path = " / ".join(path.split(' / ')[-3:])
                        changes.append(f"[{short_path}] Chain.BlendRate at f={k_f:.1f}: {val_d:.2f} -> 1.0")

            # 4. GpuCloth BlendAmount: if > 0.05, restore to 0.0
            if 'blendamount' in prop_name.lower():
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_f = struct.unpack_from('<f', data, k_pos)[0]
                    val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if val_d > 0.05:
                        struct.pack_into('<d', data, k_pos + 16, 0.0)
                        short_path = " / ".join(path.split(' / ')[-3:])
                        changes.append(f"[{short_path}] {prop_name} at f={k_f:.1f}: {val_d:.2f} -> 0.0")

            # 5. GpuCloth SimulationStrength / SimulationBlend: if < 0.95, restore to 1.0
            if prop_name in ['SimulationStrength', 'SimulationBlend']:
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_f = struct.unpack_from('<f', data, k_pos)[0]
                    val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if val_d < 0.95:
                        struct.pack_into('<d', data, k_pos + 16, 1.0)
                        short_path = " / ".join(path.split(' / ')[-3:])
                        changes.append(f"[{short_path}] {prop_name} at f={k_f:.1f}: {val_d:.2f} -> 1.0")

    if changes:
        os.makedirs(os.path.dirname(dst_filepath), exist_ok=True)
        with open(dst_filepath, 'wb') as f:
            f.write(data)
        return True, changes
    return False, []

# Scan and process
tml_files = []
for root, dirs, files in os.walk(SRC_DIR):
    for f in files:
        if 'tmlfsm2' in f.lower():
            tml_files.append(os.path.join(root, f))

print(f"Scanning {len(tml_files)} total cutscene tmlfsm2 files for Leon physics restrictions...")

patched_files_count = 0
total_changes = 0

for tf in sorted(tml_files):
    rel = os.path.relpath(tf, SRC_DIR)
    dst = os.path.join(OUTPUT_ROOT, rel)
    modified, change_list = patch_leon_physics_file(tf, dst)
    if modified:
        patched_files_count += 1
        total_changes += len(change_list)
        print(f"\n[PATCHED] {rel} ({len(change_list)} keys modified):")
        for ch in change_list:
            print(f"  * {ch}")

print("\n" + "=" * 80)
print("EXECUTION SUMMARY:")
print(f"Total cutscene files scanned: {len(tml_files)}")
print(f"Files with LEON physics restrictions (MODIFIED & SAVED): {patched_files_count}")
print(f"Files without Leon physics restrictions / Other characters (SKIPPED): {len(tml_files) - patched_files_count}")
print(f"Total Leon physics keys unlocked: {total_changes}")
print(f"Desktop Output Location: {desktop_natives}")
print("=" * 80)
