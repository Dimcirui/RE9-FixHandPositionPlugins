import struct
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\fl00.tmlfsm2.41054003'
with open(filepath, 'rb') as f:
    d = f.read()

clip_off = 8632
magic, ver, total_frame = struct.unpack_from('<IIf', d, clip_off)
root_num, track_num, ukn_num, clip_num, node_num, prop_num, key_num = struct.unpack_from('<7I', d, clip_off + 12)
ptrs = struct.unpack_from('<15Q', d, clip_off + 40)

c8_ptr = ptrs[7]
c16_ptr = ptrs[11]
node_tbl = ptrs[4]
prop_tbl = ptrs[5]
key_tbl = ptrs[6]

print(f'nodes={node_num}, props={prop_num}, keys={key_num}')
print(f'c8_ptr={c8_ptr}, c16_ptr={c16_ptr}')

target_strings = [
    'disableVillainChain',
    'enableVillainChain',
    'SimulationStrength',
    'SimulationBlend',
    'MotionFreezeRate',
    'WindFreezeRate',
    'ChainSubReduceDistance',
    'requestResetSimulation',
    'reset',
    'AutoMotionBlendEnabled',
]

target_c8_offsets = {}
for ts in target_strings:
    idx = d.find(ts.encode('latin1') + b'\x00', c8_ptr)
    if idx != -1:
        off = idx - c8_ptr
        target_c8_offsets[off] = ts
        print(f'Target "{ts}" is at c8_ptr + {off}')

# Also let's find all c8 string offsets in this range to identify any property
print('\nSearching all 5199 properties...')
prop_sz = 72

# In RE_CLIP_TML.bt:
# float beginFrame (4)
# float endFrame (4)
# uint32 nameHash (4)
# uint32 unicodeNameHash (4)
# StringRead nameOffset(0) (8) -> uint64 offset from c8_ptr
# uint64 ukn3 (8)
# uint32 childStartIndex (4)
# uint32 keyNum (4)
# uint16 childMembershipCount (2)
# int16 ukn4 (2)
# int16 ukn5 (2)
# PropertyType propertyType : 8; (1) + 7 bytes padding/etc.
# uint64 specialKeyOffset (8)
# uint64 ukn7 (8)
# uint64 ukn8 (8)
# total = 4+4+4+4+8+8+4+4+2+2+2+8+8+8+8 = 76? Wait, let's verify prop_sz:
# (key_tbl - prop_tbl) / prop_num
actual_prop_sz = (key_tbl - prop_tbl) / prop_num
print(f'actual prop_sz = (key_tbl - prop_tbl) / prop_num = ({key_tbl} - {prop_tbl}) / {prop_num} = {actual_prop_sz}')

