import struct
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\fl00.tmlfsm2.41054003'
with open(filepath, 'rb') as f:
    data = bytearray(f.read())

clip_off = 8632
ptrs = struct.unpack_from('<15Q', data, clip_off + 40)
c8_ptr = ptrs[7]
prop_tbl = ptrs[5]
key_tbl = ptrs[6]

def get_str8(off):
    p = c8_ptr + off
    end = data.find(b'\x00', p)
    return data[p:end].decode('latin1', errors='ignore')

# Function to patch property keys
def patch_prop_double(prop_idx, target_val):
    raw = data[prop_tbl + prop_idx * 56 : prop_tbl + (prop_idx + 1) * 56]
    words = struct.unpack('<14I', raw)
    key_start = words[8]
    key_cnt = words[10] & 0xffff
    name = get_str8(words[4])
    print(f'Patching Prop {prop_idx} [{name}]: {key_cnt} keys to double={target_val}')
    for k in range(key_cnt):
        k_pos = key_tbl + (key_start + k) * 32
        struct.pack_into('<d', data, k_pos + 16, target_val)

def patch_prop_bool(prop_idx, key_index, target_bool):
    raw = data[prop_tbl + prop_idx * 56 : prop_tbl + (prop_idx + 1) * 56]
    words = struct.unpack('<14I', raw)
    key_start = words[8]
    name = get_str8(words[4])
    k_pos = key_tbl + (key_start + key_index) * 32
    val = 1 if target_bool else 0
    print(f'Patching Prop {prop_idx} [{name}] Key {key_index} to bool={val}')
    struct.pack_into('<I', data, k_pos + 16, val)

# 1. Body Chain.Enabled
patch_prop_bool(210, 1, True) # Frame 321: 0 -> 1

# 2. Hair Chain.Enabled
patch_prop_bool(225, 0, True) # Frame 0: 0 -> 1

# 3. Hair Chain MotionFreezeRate, WindFreezeRate, SubReduceDistance
patch_prop_double(229, 0.0) # MotionFreezeRate -> 0.0
patch_prop_double(230, 0.0) # WindFreezeRate -> 0.0
patch_prop_double(231, 0.0) # SubReduceDistance -> 0.0

# 4. Jacket GpuCloth
patch_prop_double(243, 0.0) # BlendAmountTranslation -> 0.0
patch_prop_double(244, 0.0) # BlendAmountRotation -> 0.0
patch_prop_double(245, 1.0) # SimulationStrength -> 1.0
patch_prop_double(246, 1.0) # SimulationBlend -> 1.0

# 5. Jacket Chain
patch_prop_double(251, 0.0) # MotionFreezeRate -> 0.0
patch_prop_double(252, 0.0) # SubReduceDistance -> 0.0

print('\nPatch test succeeded in memory! Size intact:', len(data))
