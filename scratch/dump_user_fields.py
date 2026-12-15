import struct
import json
import sys

sys.stdout.reconfigure(encoding='utf-8')

with open(r'F:\MakeMod\RE_RSZ-main\rszre4.json', 'r', encoding='utf-8') as f:
    rsz_db = json.load(f)

def dump_user_file(filepath):
    print(f'=== {filepath} ===')
    with open(filepath, 'rb') as f:
        d = f.read()
    rsz_idx = d.find(b'RSZ\x00')
    magic, ver, obj_count, inst_count, ud_count, res = struct.unpack_from('<IIiiII', d, rsz_idx)
    inst_off, data_off, ud_off = struct.unpack_from('<qqq', d, rsz_idx + 24)
    
    inst_start = rsz_idx + inst_off
    instances = []
    for i in range(inst_count):
        type_id, crc = struct.unpack_from('<II', d, inst_start + i * 8)
        hex_id = f'{type_id:x}'
        info = rsz_db.get(hex_id, {})
        instances.append((hex_id, info.get('name', ''), info.get('fields', [])))
        
    for i, (hid, name, fields) in enumerate(instances):
        if name:
            f_names = [f['name'] for f in fields]
            print(f'  [{i}] {name}: {", ".join(f_names)}')

dump_user_file(r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\csa003.user.2')
dump_user_file(r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\csa003_dynamicresource.user.2')
