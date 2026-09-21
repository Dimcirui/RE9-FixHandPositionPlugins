import struct
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\fl00.tmlfsm2.41054003'
with open(filepath, 'rb') as f:
    d = f.read()

clip_off = 8632
ptrs = struct.unpack_from('<15Q', d, clip_off + 40)
c8_ptr = ptrs[7]
c16_ptr = ptrs[11]
node_tbl = ptrs[4]
prop_tbl = ptrs[5]
key_tbl = ptrs[6]

def get_str8(off):
    p = c8_ptr + off
    if p >= len(d) or p < c8_ptr:
        return ''
    end = d.find(b'\x00', p)
    return d[p:end].decode('latin1', errors='ignore')

def decode_keys(prop_idx, prop_name):
    raw = d[prop_tbl + prop_idx * 56 : prop_tbl + (prop_idx + 1) * 56]
    words = struct.unpack('<14I', raw)
    f0, f1 = struct.unpack('<ff', raw[:8])
    key_start = words[8]
    key_cnt = words[10] & 0xffff
    prop_type = words[11] & 0xff
    print(f'=== Prop {prop_idx} [{prop_name}] (type={prop_type:#x}, active frames {f0:.1f}-{f1:.1f}) ===')
    for k in range(key_cnt):
        k_raw = d[key_tbl + (key_start + k) * 32 : key_tbl + (key_start + k + 1) * 32]
        k_frame = struct.unpack('<f', k_raw[:4])[0]
        # Check if type is double or bool or int
        val_d = struct.unpack('<d', k_raw[16:24])[0]
        val_u64 = struct.unpack('<Q', k_raw[16:24])[0]
        val_u32 = struct.unpack('<I', k_raw[16:20])[0]
        print(f'  Frame {k_frame:7.1f}: double={val_d:.4f}, u64={val_u64}, u32={val_u32}')

# Let's inspect hair and jacket properties
print('--- Leon Hair Chain Properties ---')
decode_keys(225, 'Hair Chain.Enabled')
decode_keys(226, 'Hair Chain.reset')
decode_keys(227, 'Hair Chain.BlendRate')
decode_keys(228, 'Hair Chain.AutoMotionBlendEnabled')
decode_keys(229, 'Hair Chain.MotionFreezeRate')
decode_keys(230, 'Hair Chain.WindFreezeRate')
decode_keys(231, 'Hair Chain.SubReduceDistance')

print('\n--- Leon Jacket GpuCloth Properties ---')
decode_keys(239, 'Jacket GpuCloth.Enabled')
decode_keys(240, 'Jacket GpuCloth.reset')
decode_keys(243, 'Jacket GpuCloth.BlendAmountTranslation')
decode_keys(244, 'Jacket GpuCloth.BlendAmountRotation')
decode_keys(245, 'Jacket GpuCloth.SimulationStrength')
decode_keys(246, 'Jacket GpuCloth.SimulationBlend')

print('\n--- Leon Jacket Chain Properties ---')
decode_keys(247, 'Jacket Chain.Enabled')
decode_keys(248, 'Jacket Chain.reset')
decode_keys(249, 'Jacket Chain.BlendRate')
decode_keys(250, 'Jacket Chain.AutoMotionBlendEnabled')
decode_keys(251, 'Jacket Chain.MotionFreezeRate')
decode_keys(252, 'Jacket Chain.SubReduceDistance')

print('\n--- Leon ResetSimulation Properties ---')
decode_keys(198, 'requestResetSimulation')
decode_keys(199, 'disableVillainChain')
decode_keys(200, 'enableVillainChain')
decode_keys(201, 'setVillainChainSubReduceDistance')
decode_keys(202, 'ChainSubReduceDistance')
