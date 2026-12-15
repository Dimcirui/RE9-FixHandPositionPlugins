import struct
import json
import sys

sys.stdout.reconfigure(encoding='utf-8')

with open(r'F:\MakeMod\RE_RSZ-main\rszre4.json', 'r', encoding='utf-8') as f:
    rsz_db = json.load(f)

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\flow\fl00\chara_mini.scn.20'
with open(filepath, 'rb') as f:
    d = f.read()

# SCN header
magic, info_cnt, res_cnt, fld_cnt, pfb_cnt, ud_cnt = struct.unpack_from('<4siiiii', d, 0)
fld_tbl, res_tbl, pfb_tbl, ud_tbl, data_off = struct.unpack_from('<QQQQQ', d, 24)

rsz_idx = data_off
magic, ver, obj_count, inst_count, ud_count, res = struct.unpack_from('<IIiiII', d, rsz_idx)
inst_off, data_offset_rsz, ud_offset_rsz = struct.unpack_from('<qqq', d, rsz_idx + 24)
obj_tbl = struct.unpack_from(f'<{obj_count}i', d, rsz_idx + 48)

inst_start = rsz_idx + inst_off
instances = []
for i in range(inst_count):
    type_id, crc = struct.unpack_from('<II', d, inst_start + i * 8)
    hex_id = f'{type_id:x}'
    info = rsz_db.get(hex_id, {})
    instances.append((hex_id, info.get('name', f'Unknown_{hex_id}'), info.get('fields', [])))

# Let's inspect instances that are TimelineEventResetSimulation or Chain
for i, (hex_id, name, fields) in enumerate(instances):
    if 'Chain' in name or 'ResetSimulation' in name or 'TimelineEventChara' in name:
        print(f'Inst {i}: {name}')
