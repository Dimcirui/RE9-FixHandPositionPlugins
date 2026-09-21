import struct, os, sys
sys.stdout.reconfigure(encoding='utf-8')

SRC_DIR = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

tml_files = []
for root, dirs, files in os.walk(SRC_DIR):
    for f in files:
        if 'tmlfsm2' in f.lower():
            tml_files.append(os.path.join(root, f))

# Let's inspect all character names across all tml files
all_chara_names = set()

for tf in tml_files:
    with open(tf, 'rb') as f: data = f.read()

    pos = 0; main_clip_off = None; max_nodes = 0
    while True:
        idx = data.find(b'CLIP', pos)
        if idx == -1: break
        magic, ver, total_frame = struct.unpack_from('<IIf', data, idx)
        if ver >= 40:
            node_cnt = struct.unpack_from('<I', data, idx + 28)[0]
            if node_cnt > max_nodes:
                max_nodes = node_cnt; main_clip_off = idx
        pos = idx + 4

    if not main_clip_off: continue

    ptrs = struct.unpack_from('<15Q', data, main_clip_off + 40)
    c16_ptr = ptrs[11]; node_tbl = ptrs[4]
    def get_s16(off):
        p = c16_ptr + off * 2
        end = data.find(b'\x00\x00', p)
        if (end - p) % 2 != 0: end += 1
        return data[p:end].decode('utf-16le', errors='ignore')

    node_cnt = struct.unpack_from('<I', data, main_clip_off + 28)[0]
    for n in range(node_cnt):
        raw_n = data[node_tbl + n * 80 : node_tbl + (n + 1) * 80]
        words = struct.unpack('<20I', raw_n)
        name = get_s16(words[12])
        if name.startswith('ch') or 'leon' in name.lower() or 'cha' in name.lower():
            all_chara_names.add(name)

print("All character node names found across all cutscenes:")
for name in sorted(all_chara_names):
    print(f"  {name}")
