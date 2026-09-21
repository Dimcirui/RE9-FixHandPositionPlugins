import struct
import os
import sys

sys.stdout.reconfigure(encoding='utf-8')

src_dir = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

strictly_needed_files = {}

for root, dirs, files in os.walk(src_dir):
    for f in files:
        if 'tmlfsm2' in f.lower():
            fpath = os.path.join(root, f)
            with open(fpath, 'rb') as fp:
                data = fp.read()
            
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

            reasons = []

            for n in range(node_cnt):
                raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
                words = struct.unpack('<20I', raw_n)
                node_name = get_s16(words[12])
                p_cnt = words[1]
                p_off = words[18]

                for pi in range(p_cnt):
                    p_idx = p_off + pi
                    p_raw = data[prop_tbl + p_idx * 56 : prop_tbl + (p_idx + 1) * 56]
                    p_words = struct.unpack('<14I', p_raw)
                    prop_name = get_s8(p_words[4])
                    k_start = p_words[8]
                    k_cnt = p_words[10] & 0xffff

                    # Check Chain.Enabled == 0
                    if 'chain' in node_name.lower() and prop_name.lower() == 'enabled':
                        for k in range(k_cnt):
                            k_pos = key_tbl + (k_start + k) * 32
                            val = struct.unpack_from('<I', data, k_pos + 16)[0]
                            k_f = struct.unpack_from('<f', data, k_pos)[0]
                            if val == 0:
                                reasons.append(f"[{node_name}] Chain.Enabled=0 at frame {k_f:.1f}")

                    # Check MotionFreezeRate > 0
                    if 'motionfreezerate' in prop_name.lower() or 'windfreezerate' in prop_name.lower():
                        for k in range(k_cnt):
                            k_pos = key_tbl + (k_start + k) * 32
                            val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                            k_f = struct.unpack_from('<f', data, k_pos)[0]
                            if val_d > 0.05:
                                reasons.append(f"[{node_name}] {prop_name}={val_d:.2f} at frame {k_f:.1f}")

                    # Check GpuCloth BlendAmount > 0
                    if 'blendamount' in prop_name.lower():
                        for k in range(k_cnt):
                            k_pos = key_tbl + (k_start + k) * 32
                            val_d = struct.unpack_from('<d', data, k_pos + 16)[0]
                            k_f = struct.unpack_from('<f', data, k_pos)[0]
                            if val_d > 0.05:
                                reasons.append(f"[{node_name}] {prop_name}={val_d:.2f} at frame {k_f:.1f}")

            if reasons:
                strictly_needed_files[rel] = reasons

print(f"Total files strictly needing physics unlock: {len(strictly_needed_files)}")
for rel, r_list in strictly_needed_files.items():
    print(f"\n{rel} ({len(r_list)} reasons):")
    for r in r_list[:8]:
        print("  *", r)
    if len(r_list) > 8:
        print(f"  * ... and {len(r_list)-8} more")
