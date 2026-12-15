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

print(f'RSZ at {rsz_idx}: data_off={data_off}, inst_off={inst_off}')

# Let's find occurrences of ActorItem
# ActorItem hash is in rszre4.json
# Let's search by class name
target_hash = None
for k, v in rsz_db.items():
    if v.get('name') == 'chainsaw.TimelineEventDynamicResourceData.ActorItem':
        target_hash = int(k, 16)
        print(f'ActorItem hash: {k} ({target_hash})')
        fields = v.get('fields', [])
        break

# In RSZ data, let's search for the fields of ActorItem
# Notice the last field is _IsLockStrand (Bool, align 1, size 1)
# Let's print all fields of ActorItem
print('ActorItem fields count:', len(fields))
for fi, fld in enumerate(fields):
    print(f'  fld {fi}: {fld["name"]} ({fld["type"]}, size={fld["size"]}, align={fld["align"]})')
