import struct
import json
import sys

sys.stdout.reconfigure(encoding='utf-8')

with open(r'F:\MakeMod\RE_RSZ-main\rszre4.json', 'r', encoding='utf-8') as f:
    rsz_db = json.load(f)

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\csa003_dynamicresource.user.2'
with open(filepath, 'rb') as f:
    d = f.read()

rsz_idx = d.find(b'RSZ\x00')
magic, ver, obj_count, inst_count, ud_count, res = struct.unpack_from('<IIiiII', d, rsz_idx)
inst_off, data_off, ud_off = struct.unpack_from('<qqq', d, rsz_idx + 24)

# ObjectTable
obj_tbl = struct.unpack_from(f'<{obj_count}i', d, rsz_idx + 48)

# Instances
inst_start = rsz_idx + inst_off
type_infos = []
for i in range(inst_count):
    type_id, crc = struct.unpack_from('<II', d, inst_start + i * 8)
    hex_id = f'{type_id:x}'
    info = rsz_db.get(hex_id, {})
    type_infos.append((hex_id, info.get('name', ''), info.get('fields', [])))

pos = rsz_idx + data_off

def align_to(p, align):
    if align > 1 and (p % align) != 0:
        return p + (align - (p % align))
    return p

def read_field(p, fld):
    p = align_to(p, fld['align'])
    ftype = fld['type']
    is_array = fld.get('array', False)
    
    if is_array:
        count = struct.unpack_from('<I', d, p)[0]
        p += 4
        items = []
        for _ in range(count):
            # item
            item_fld = dict(fld)
            item_fld['array'] = False
            p, item_val = read_field(p, item_fld)
            items.append(item_val)
        return p, items

    if ftype in ('S32', 'U32', 'Object'):
        val = struct.unpack_from('<I', d, p)[0]
        return p + 4, val
    elif ftype in ('S16', 'U16'):
        val = struct.unpack_from('<H', d, p)[0]
        return p + 2, val
    elif ftype in ('S8', 'U8', 'Bool'):
        val = d[p]
        return p + 1, (val != 0) if ftype == 'Bool' else val
    elif ftype == 'F32':
        val = struct.unpack_from('<f', d, p)[0]
        return p + 4, val
    elif ftype == 'F64':
        val = struct.unpack_from('<d', d, p)[0]
        return p + 8, val
    elif ftype == 'String':
        # UTF-16 string with 4-byte char count prefix (or null terminated)
        char_cnt = struct.unpack_from('<I', d, p)[0]
        p += 4
        s_bytes = d[p : p + char_cnt * 2]
        s = s_bytes.decode('utf-16le', errors='ignore').rstrip('\x00')
        return p + char_cnt * 2, s
    elif ftype == 'GameObjectRef':
        val = d[p : p + 16]
        return p + 16, val.hex()
    elif ftype in ('Vec3', 'Quaternion', 'Float4'):
        p = align_to(p, 16)
        vals = struct.unpack_from('<4f', d, p)
        return p + 16, vals
    elif ftype == 'Data':
        sz = fld['size']
        val = d[p : p + sz]
        return p + sz, val.hex()
    else:
        sz = fld.get('size', 4)
        val = d[p : p + sz]
        return p + sz, val.hex()

parsed_instances = {}
for i in range(1, inst_count):
    hex_id, name, fields = type_infos[i]
    inst_data = {}
    for fld in fields:
        pos, val = read_field(pos, fld)
        inst_data[fld['name']] = val
    parsed_instances[i] = (name, inst_data)

for i, (name, idata) in parsed_instances.items():
    if name == 'chainsaw.TimelineEventDynamicResourceData.ActorItem':
        print(f'\n=== ActorItem [{i}]: EventName = {idata.get("_EventName")} ===')
        print(f'  _IsLockStrand: {idata.get("_IsLockStrand")}')
        print(f'  _KeepDisableGroundAdsorber: {idata.get("_KeepDisableGroundAdsorber")}')
        print(f'  _IsOffCollisionOnlyTerrain: {idata.get("_IsOffCollisionOnlyTerrain")}')
        print(f'  _IsOffCollisionTrrainAndIK: {idata.get("_IsOffCollisionTrrainAndIK")}')
        print(f'  _KeepCharacterControllerSleep: {idata.get("_KeepCharacterControllerSleep")}')
        print(f'  _SetDisableGravityAfterEvent: {idata.get("_SetDisableGravityAfterEvent")}')
