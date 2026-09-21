import struct
import os
import sys

sys.stdout.reconfigure(encoding='utf-8')

src_dir = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

# Let's inspect all tmlfsm2 files and identify precisely which cutscenes have:
# 1. Leon's Chain / GpuCloth disabled or frozen
# 2. Any character's Chain / GpuCloth disabled or frozen

files_with_leon_restrictions = {}
all_files_with_restrictions = {}

for root, dirs, files in os.walk(src_dir):
    for f in files:
        if 'tmlfsm2' in f.lower():
            fpath = os.path.join(root, f)
            with open(fpath, 'rb') as fp:
                data = fp.read()
            
            # Find main CLIP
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
                continue
                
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
            rel = os.path.relpath(fpath, src_dir)

            leon_mods = []
            all_mods = []
            
            # Find which nodes belong to Leon (ch0a0z0_00)
            # A node belongs to Leon if it is ch0a0z0_00 or a descendant of ch0a0z0_00
            leon_node_indices = set()
            for n in range(node_cnt):
                raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
                words = struct.unpack('<20I', raw_n)
                name = get_s16(words[12])
                if 'ch0a0' in name.lower() or 'leon' in name.lower():
                    # add this node and all its children/descendants
                    leon_node_indices.add(n)
                    child_cnt = words[0]
                    child_start = words[16]
                    # simple BFS for descendants
                    q = [(child_start, child_cnt)]
                    while q:
                        c_start, c_num = q.pop(0)
                        for ci in range(c_num):
                            c_idx = c_start + ci
                            if c_idx < node_cnt:
                                leon_node_indices.add(c_idx)
                                c_raw = data[node_tbl + c_idx * 80 : node_tbl + (c_idx + 1) * 80]
                                c_words = struct.unpack('<20I', c_raw)
                                if c_words[0] > 0:
                                    q.append((c_words[16], c_words[0]))

            for n in range(node_cnt):
                raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
                words = struct.unpack('<20I', raw_n)
                node_name = get_s16(words[12])
                p_cnt = words[1]
                p_off = words[18]
                is_leon = (n in leon_node_indices)

                for pi in range(p_cnt):
                    p_idx = p_off + pi
                    p_raw = data[prop_tbl + p_idx * 56 : prop_tbl + (p_idx + 1) * 56]
                    p_words = struct.unpack('<14I', p_raw)
                    prop_name = get_s8(p_words[4])
                    k_start = p_words[8]
                    k_cnt = p_words[10] & 0xffff

                    # Chain.Enabled == 0
                    if 'chain' in node_name.lower() and prop_name.lower() == 'enabled':
                        for k in range(k_cnt):
                            k_pos = key_tbl + (k_start + k) * 32
                            val = struct.unpack_from('<I', data, k_pos + 16)[0]
                            k_f = struct.unpack_from('<f', data, k_pos)[0]
                            if val == 0:
                                msg = f"Node {n} [{node_name}] Chain.Enabled=0 at frame {k_f:.1f}"
                                all_mods.append(msg)
                                if is_leon: leon_mods.append(msg)

                    # MotionFreezeRate > 0
                    if 'motionfreezerate' in prop_name.lower() or 'windfreezerate' in prop_name.lower():
                        for k in range(k_cnt):
                            k_pos = key_tbl + (k_start + k) * 32
                            val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                            k_f = struct.unpack_from('<f', data, k_pos)[0]
                            if val_d > 0.001:
                                msg = f"Node {n} [{node_name}] {prop_name}={val_d:.2f} at frame {k_f:.1f}"
                                all_mods.append(msg)
                                if is_leon: leon_mods.append(msg)

                    # GpuCloth BlendAmount > 0
                    if 'blendamount' in prop_name.lower():
                        for k in range(k_cnt):
                            k_pos = key_tbl + (k_start + k) * 32
                            val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                            k_f = struct.unpack_from('<f', data, k_f)[0]
                            if val_d > 0.001:
                                msg = f"Node {n} [{node_name}] {prop_name}={val_d:.2f} at frame {k_f:.1f}"
                                all_mods.append(msg)
                                if is_leon: leon_mods.append(msg)

            if leon_mods:
                files_with_leon_restrictions[rel] = leon_mods
            if all_mods:
                all_files_with_restrictions[rel] = all_mods

print(f"Total files with Leon restrictions: {len(files_with_leon_restrictions)}")
for rel, mods in files_with_leon_restrictions.items():
    print(f"\n=== {rel} ({len(mods)} restrictions on Leon) ===")
    for m in mods[:10]:
        print("  *", m)
    if len(mods) > 10:
        print(f"  * ... and {len(mods)-10} more")

print(f"\nTotal files with any character restrictions: {len(all_files_with_restrictions)}")
for rel in all_files_with_restrictions:
    if rel not in files_with_leon_restrictions:
        print("  Other:", rel)
