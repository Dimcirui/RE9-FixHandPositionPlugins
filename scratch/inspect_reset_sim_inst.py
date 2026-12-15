import struct
import json
import sys

sys.stdout.reconfigure(encoding='utf-8')

with open(r'F:\MakeMod\RE_RSZ-main\rszre4.json', 'r', encoding='utf-8') as f:
    rsz_db = json.load(f)

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\chara_mini.scn.20'
with open(filepath, 'rb') as f:
    d = f.read()

# Parse SCN header
magic, info_cnt, res_cnt, fld_cnt, pfb_cnt, ud_cnt = struct.unpack_from('<4siiiii', d, 0)
fld_tbl, res_tbl, pfb_tbl, ud_tbl, data_off = struct.unpack_from('<QQQQQ', d, 24)

rsz_idx = data_off
magic, ver, obj_count, inst_count, ud_count, res = struct.unpack_from('<IIiiII', d, rsz_idx)
inst_off, data_offset_rsz, ud_offset_rsz = struct.unpack_from('<qqq', d, rsz_idx + 24)

# In RSZ: data starts at rsz_idx + data_offset_rsz
data_start = rsz_idx + data_offset_rsz
inst_start = rsz_idx + inst_off

# To find where each instance's data starts, RSZ has an instance table of (typeId, CRC)
# and the data section contains instances sequentially in order of instance index 1..inst_count-1
# (instance 0 is null/empty).
# Let's parse all instances sequentially from data_start!

type_infos = []
for i in range(inst_count):
    type_id, crc = struct.unpack_from('<II', d, inst_start + i * 8)
    hex_id = f'{type_id:x}'
    info = rsz_db.get(hex_id, {})
    type_infos.append((hex_id, info.get('name', ''), info.get('fields', [])))

pos = data_start
inst_offsets = {}
for i in range(1, inst_count):
    hex_id, name, fields = type_infos[i]
    inst_offsets[i] = pos
    # Let's see how much data this instance consumes
    # For simple instances like TimelineEventResetSimulation:
    if name == 'chainsaw.TimelineEventResetSimulation':
        print(f'Inst {i} [{name}] at offset {pos}:')
        # fields:
        # v0: align 1, size 1, type Data
        # _OverWriteStabilizeNum: align 4, size 4, type U32
        # _UseStabilizeNumFromClip: align 1, size 1, type Bool
        # _StabliizeNumFromClip: align 4, size 4, type U32
        # _StrandWindDamping: align 4, size 4, type F32
        # _ChainSubReduceDistance: align 4, size 4, type F32
        print('  raw bytes:', [hex(x) for x in d[pos:pos+32]])
        # align pos
        p = pos
        # v0
        v0 = d[p]
        p += 1
        # align 4
        if p % 4 != 0: p += 4 - (p % 4)
        ow_stab = struct.unpack_from('<I', d, p)[0]; p += 4
        use_stab = d[p]; p += 1
        if p % 4 != 0: p += 4 - (p % 4)
        stab_clip = struct.unpack_from('<I', d, p)[0]; p += 4
        if p % 4 != 0: p += 4 - (p % 4)
        strand_damp = struct.unpack_from('<f', d, p)[0]; p += 4
        if p % 4 != 0: p += 4 - (p % 4)
        chain_sub = struct.unpack_from('<f', d, p)[0]; p += 4
        print(f'  _OverWriteStabilizeNum={ow_stab}, _UseStabilizeNumFromClip={use_stab}, _StabliizeNumFromClip={stab_clip}, _StrandWindDamping={strand_damp}, _ChainSubReduceDistance={chain_sub}')
        break
