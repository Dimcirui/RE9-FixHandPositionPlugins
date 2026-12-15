import struct
import os
import shutil
import re
import sys

sys.stdout.reconfigure(encoding='utf-8')

SRC_DIR = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"
DESKTOP_DIR = os.path.join(os.path.expanduser("~"), "Desktop")
OUTPUT_ROOT = os.path.join(DESKTOP_DIR, "natives", "stm", "_chainsaw", "event", "cs")

print("=" * 80)
print("RE4R CUTSCENE FIX: OPTION A (TIMELINE PHYSICS UNFREEZE) + ALL CHA0** MOTLISTS")
print(f"Source: {SRC_DIR}")
print(f"Output: {OUTPUT_ROOT}")
print("=" * 80)

# ==============================================================================
# SECTION 1: MURMUR3 & SKELETON CONFIGURATION FOR MOTLIST PROCESSING
# ==============================================================================
def murmur3_32(key, seed=0xFFFFFFFF):
    if isinstance(key, str):
        key = key.encode('utf-16le')
    length = len(key)
    nblocks = length // 4
    h1 = seed
    c1 = 0xcc9e2d51
    c2 = 0x1b873593
    for i in range(0, nblocks * 4, 4):
        k1 = key[i] | (key[i+1] << 8) | (key[i+2] << 16) | (key[i+3] << 24)
        k1 = (k1 * c1) & 0xFFFFFFFF
        k1 = (k1 << 15 | k1 >> 17) & 0xFFFFFFFF
        k1 = (k1 * c2) & 0xFFFFFFFF
        h1 ^= k1
        h1 = (h1 << 13 | h1 >> 19) & 0xFFFFFFFF
        h1 = (h1 * 5 + 0xe6546b64) & 0xFFFFFFFF
    tail_index = nblocks * 4
    k1 = 0
    tail_len = length & 3
    if tail_len >= 3: k1 ^= key[tail_index+2] << 16
    if tail_len >= 2: k1 ^= key[tail_index+1] << 8
    if tail_len >= 1:
        k1 ^= key[tail_index]
        k1 = (k1 * c1) & 0xFFFFFFFF
        k1 = (k1 << 15 | k1 >> 17) & 0xFFFFFFFF
        k1 = (k1 * c2) & 0xFFFFFFFF
        h1 ^= k1
    h1 ^= length
    h1 ^= h1 >> 16
    h1 = (h1 * 0x85ebca6b) & 0xFFFFFFFF
    h1 ^= h1 >> 13
    h1 = (h1 * 0xc2b2ae35) & 0xFFFFFFFF
    h1 ^= h1 >> 16
    return h1

JSON_BONES = [
    'Head', 'Hip', 'L_Foot', 'L_Forearm', 'L_Hand',
    'L_IndexF1', 'L_IndexF2', 'L_IndexF3', 'L_MiddleF1',
    'L_MiddleF2', 'L_MiddleF3', 'L_Palm', 'L_PinkyF1',
    'L_PinkyF2', 'L_PinkyF3', 'L_RingF1', 'L_RingF2',
    'L_RingF3', 'L_Shin', 'L_Shoulder', 'L_Thigh',
    'L_Thumb1', 'L_Thumb2', 'L_Thumb3', 'L_Toe',
    'L_ToeEnd', 'L_UpperArm', 'L_Wep', 'Neck_0',
    'Neck_1', 'Null_Offset', 'R_Foot', 'R_Forearm',
    'R_Hand', 'R_IndexF1', 'R_IndexF2', 'R_IndexF3',
    'R_MiddleF1', 'R_MiddleF2', 'R_MiddleF3', 'R_Palm',
    'R_PinkyF1', 'R_PinkyF2', 'R_PinkyF3', 'R_RingF1',
    'R_RingF2', 'R_RingF3', 'R_Shin', 'R_Shoulder',
    'R_Thigh', 'R_Thumb1', 'R_Thumb2', 'R_Thumb3',
    'R_Toe', 'R_ToeEnd', 'R_UpperArm', 'R_Wep',
    'Spine_0', 'Spine_1', 'Spine_2', 'root'
]

KEEP_BONES = {'root', 'Null_Offset', 'Hip', 'L_Wep', 'R_Wep'}
TARGET_BONES_TO_CLEAR = set(JSON_BONES) - KEEP_BONES
TARGET_HASHES = {murmur3_32(b): b for b in TARGET_BONES_TO_CLEAR}

def process_motlist(src_filepath, dst_filepath):
    with open(src_filepath, 'rb') as f:
        data = bytearray(f.read())

    version, magic = struct.unpack_from('<I4s', data, 0)
    if magic != b'mlst':
        return False, 0

    num_offs = struct.unpack_from('<I', data, 0x30)[0]
    ptr_offs = struct.unpack_from('<Q', data, 0x10)[0]

    unique_mot_ptrs = set()
    for i in range(num_offs):
        p = struct.unpack_from('<Q', data, ptr_offs + i * 8)[0]
        if p != 0:
            unique_mot_ptrs.add(p)

    modified_count = 0

    for p in sorted(unique_mot_ptrs):
        mot_ver, mot_id = struct.unpack_from('<I4s', data, p)
        if mot_id != b'mot ':
            continue

        bone_count, clip_count = struct.unpack_from('<HH', data, p + 112)
        clip_offs = struct.unpack_from('<Q', data, p + 24)[0]
        clip_base = p + clip_offs

        for j in range(clip_count):
            ch_pos = clip_base + j * 12
            bone_idx, flags, b_hash, trk_off = struct.unpack_from('<HHII', data, ch_pos)

            if b_hash not in TARGET_HASHES:
                continue

            has_t = bool(flags & 1)
            has_s = bool(flags & 4)

            if has_t or has_s:
                new_flags = flags & ~0x0005
                new_trk_off = trk_off
                if has_t:
                    new_trk_off += 20
                struct.pack_into('<H', data, ch_pos + 2, new_flags)
                struct.pack_into('<I', data, ch_pos + 8, new_trk_off)
                modified_count += 1

    if modified_count > 0:
        os.makedirs(os.path.dirname(dst_filepath), exist_ok=True)
        with open(dst_filepath, 'wb') as f:
            f.write(data)
        return True, modified_count
    return False, 0

# ==============================================================================
# SECTION 2: TIMELINE TMLFSM2 PHYSICS UNFREEZING
# ==============================================================================
def patch_tmlfsm2_physics(src_filepath, dst_filepath):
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
        return False, "No valid CLIP found"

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

    # Find all property tracks under Leon's nodes or physics nodes
    node_cnt = struct.unpack_from('<I', data, main_clip_off + 28)[0]
    patched_items = []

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

            # Target 1: Chain.Enabled -> Ensure all keys are 1
            if 'chain' in node_name.lower() and prop_name.lower() == 'enabled':
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_frame = struct.unpack_from('<f', data, k_pos)[0]
                    curr_val = struct.unpack_from('<I', data, k_pos + 16)[0]
                    if curr_val == 0:
                        struct.pack_into('<I', data, k_pos + 16, 1)
                        patched_items.append(f"Node {n} [{node_name}] {prop_name} at frame {k_frame:.1f}: 0 -> 1")

            # Target 2: MotionFreezeRate / WindFreezeRate / SubReduceDistance -> 0.0
            if any(frz in prop_name for frz in ['MotionFreezeRate', 'WindFreezeRate', 'SubReduceDistance']):
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_frame = struct.unpack_from('<f', data, k_pos)[0]
                    curr_val = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if curr_val > 0.001:
                        struct.pack_into('<d', data, k_pos + 16, 0.0)
                        patched_items.append(f"Node {n} [{node_name}] {prop_name} at frame {k_frame:.1f}: {curr_val:.2f} -> 0.0")

            # Target 3: GpuCloth BlendAmountTranslation / BlendAmountRotation -> 0.0
            if 'blendamount' in prop_name.lower():
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_frame = struct.unpack_from('<f', data, k_pos)[0]
                    curr_val = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if curr_val > 0.001:
                        struct.pack_into('<d', data, k_pos + 16, 0.0)
                        patched_items.append(f"Node {n} [{node_name}] {prop_name} at frame {k_frame:.1f}: {curr_val:.2f} -> 0.0")

            # Target 4: GpuCloth SimulationStrength / SimulationBlend -> 1.0
            if prop_name in ['SimulationStrength', 'SimulationBlend']:
                for k in range(k_cnt):
                    k_pos = key_tbl + (k_start + k) * 32
                    k_frame = struct.unpack_from('<f', data, k_pos)[0]
                    curr_val = struct.unpack_from('<d', data, k_pos + 16)[0]
                    if curr_val < 0.999:
                        struct.pack_into('<d', data, k_pos + 16, 1.0)
                        patched_items.append(f"Node {n} [{node_name}] {prop_name} at frame {k_frame:.1f}: {curr_val:.2f} -> 1.0")

    if patched_items:
        os.makedirs(os.path.dirname(dst_filepath), exist_ok=True)
        with open(dst_filepath, 'wb') as f:
            f.write(data)
        return True, patched_items
    return False, "No patches required"

# ==============================================================================
# MAIN BATCH EXECUTION
# ==============================================================================
def main():
    # 1. Clean Desktop target dir to prevent old remnants
    if os.path.exists(OUTPUT_ROOT):
        print(f"Cleaning existing output directory: {OUTPUT_ROOT}...")
        shutil.rmtree(OUTPUT_ROOT)

    # 2. Process all tmlfsm2 files
    print("\n>>> 1. SCANNING & PATCHING TIMELINE TMLFSM2 PHYSICS RESTRICTIONS...")
    tml_files = []
    for root, dirs, files in os.walk(SRC_DIR):
        for f in files:
            if 'tmlfsm2' in f.lower():
                tml_files.append(os.path.join(root, f))

    tml_patched_count = 0
    for tf in tml_files:
        rel = os.path.relpath(tf, SRC_DIR)
        dst = os.path.join(OUTPUT_ROOT, rel)
        success, details = patch_tmlfsm2_physics(tf, dst)
        if success:
            tml_patched_count += 1
            print(f"  [TMLFSM2 PATCHED] {rel}: {len(details)} property keys unfreezed/enabled")
            for d in details[:6]:
                print(f"     * {d}")
            if len(details) > 6:
                print(f"     * ... and {len(details)-6} more keys")

    # 3. Process all cha0** motlist files across all parts (_00, _01, _10, _20)
    print("\n>>> 2. SCANNING & PROCESSING ALL LEON (CHA0**) MOTLIST PARTS...")
    mot_files = []
    for root, dirs, files in os.walk(SRC_DIR):
        for f in files:
            if re.match(r'^cha0\d\d_\d\d\.motlist\.\d+$', f, re.IGNORECASE):
                mot_files.append(os.path.join(root, f))

    print(f"Found {len(mot_files)} total cha0** motlist files across all parts (_00, _01, _10, _20)")
    mot_saved_count = 0
    mot_skipped_count = 0
    total_clips_cleared = 0

    part_stats = {}

    for mf in mot_files:
        fname = os.path.basename(mf)
        part = fname.split('.')[0].split('_')[-1]
        rel = os.path.relpath(mf, SRC_DIR)
        dst = os.path.join(OUTPUT_ROOT, rel)
        
        saved, mod_cnt = process_motlist(mf, dst)
        part_stats.setdefault(part, [0, 0, 0]) # [total, modified, cleared_clips]
        part_stats[part][0] += 1
        
        if saved:
            mot_saved_count += 1
            total_clips_cleared += mod_cnt
            part_stats[part][1] += 1
            part_stats[part][2] += mod_cnt
        else:
            mot_skipped_count += 1

    print("\n--- Summary by Part ---")
    for part, stats in sorted(part_stats.items()):
        print(f"  Part _{part}: {stats[0]} files scanned -> {stats[1]} files modified & saved ({stats[2]} tracks cleared T)")

    print("\n" + "=" * 80)
    print("ALL FIXES COMPLETED SUCCESSFULLY!")
    print(f"1. Timeline Physics (tmlfsm2) Patched: {tml_patched_count} files")
    print(f"2. Leon cha0** Motlists Modified & Saved: {mot_saved_count} files ({mot_skipped_count} skipped/already clean)")
    print(f"3. Total Bone Translation Tracks Cleared: {total_clips_cleared}")
    print(f"4. Final Output Path on Desktop: {os.path.dirname(OUTPUT_ROOT)}")
    print("=" * 80)

if __name__ == "__main__":
    main()
