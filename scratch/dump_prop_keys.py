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

# Key struct is 32 bytes (key_sz = 32)
# Let's inspect property structure around key offsets:
# In Property struct (56 bytes):
# 0: float beginFrame
# 4: float endFrame
# 8: uint32 nameHash
# 12: uint32 unicodeNameHash
# 16: uint32 nameOffset (offset in c8)
# 20: uint32 ukn3
# 24: uint32 ukn4
# 28: uint32 keyNum
# 32: uint32 keyStartIndex (or keyOffset?)
# 36: uint16 childMembershipCount
# 38: int16 ukn5
# 40: PropertyType propertyType (uint16/uint32)
# 44: uint32 ukn6
# 48: uint64 ukn7

for prop_idx in range(198, 253):
    raw = d[prop_tbl + prop_idx * 56 : prop_tbl + (prop_idx + 1) * 56]
    words = struct.unpack('<14I', raw)
    f0, f1 = struct.unpack('<ff', raw[:8])
    name = get_str8(words[4])
    
    # Let's find keyNum and keyStartIndex in words:
    # words[0..13]
    # Let's print the words
    key_start = words[8]
    key_cnt = words[10] & 0xffff
    prop_type = words[11] & 0xff
    print(f'Prop {prop_idx:3d} [{name}]: frames={f0:.1f}-{f1:.1f}, words8={words[8]}, words9={words[9]}, words10={words[10]:#x}, words11={words[11]:#x}')
    
    # If words[8] is keyStartIndex:
    # Let's inspect keys
    if words[8] < 26903:
        for k in range(min(key_cnt, 10)):
            k_raw = d[key_tbl + (words[8] + k) * 32 : key_tbl + (words[8] + k + 1) * 32]
            k_words = struct.unpack('<8I', k_raw)
            k_frame = struct.unpack('<f', k_raw[:4])[0]
            # float value or int value?
            f_val = struct.unpack('<f', k_raw[4:8])[0]
            i_val = k_words[1]
            print(f'   Key {k}: frame={k_frame:.1f}, val_f={f_val}, val_i={i_val}, raw={[hex(x) for x in k_words]}')
