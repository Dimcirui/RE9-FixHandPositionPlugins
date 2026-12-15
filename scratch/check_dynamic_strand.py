import struct

filepath = r'D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs\csa003\csa003_dynamicresource.user.2'
with open(filepath, 'rb') as f:
    d = f.read()

# Search for the string _IsLockStrand or inspect the value
print("Length:", len(d))
# In ActorItem, let's find the byte values of _IsLockStrand
for i in [64, 432, 592, 872, 1144]:
    print(f"{i}: {d[i:i+30]}")
