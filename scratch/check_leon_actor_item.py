import struct
import json
import sys

sys.stdout.reconfigure(encoding='utf-8')

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\csa003_dynamicresource.user.2'
with open(filepath, 'rb') as f:
    d = f.read()

# Let's search for the strings: ch0a0z0_00, ch2b0z0_00, wp4000_00_00
for name in [b'ch0a0z0_00', b'ch2b0z0_00', b'wp4000_00_00']:
    p = 0
    while True:
        idx = d.find(name, p)
        if idx == -1: break
        print(f'Found {name.decode()} at {idx}')
        p = idx + len(name)

# In RSZ data, let's see how strings are stored or referenced.
# In RSZ user.2:
# String table or RSZ strings?
# Earlier we saw strings at 592: ch0a0z0_00, 872: ch2b0z0_00, 1144: wp4000_00_00!
# Notice: 592 is offset in the file!
# Let's inspect the bytes from 576 to 850 (that's the ActorItem for ch0a0z0_00 / Leon!)
print('\n--- ActorItem for Leon (around 576-850) ---')
leon_chunk = d[576:860]
# In ActorItem:
# fld 0: _EventName (offset to wstring at 592? 592 - 576 = 16 bytes?)
print('first 32 bytes:', [hex(x) for x in leon_chunk[:32]])
print('last 32 bytes:', [hex(x) for x in leon_chunk[-32:]])
# The last field is _IsLockStrand!
print('last 4 bytes of ActorItem 1:', [hex(x) for x in leon_chunk[-4:]])
