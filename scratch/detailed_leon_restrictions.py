import struct, os, sys
sys.stdout.reconfigure(encoding='utf-8')

SRC_DIR = r"D:\r\re_chunk_000\natives\stm\_chainsaw\event\cs"

from scratch.check_leon_all_props import all_leon_props

# Group by (rel_file, path, node_name, prop_name)
grouped = {}
for rel, path, nn, pn, f, vi, vd in all_leon_props:
    k = (rel, path, nn, pn)
    if k not in grouped: grouped[k] = []
    grouped[k].append((f, vi, vd))

# Find restrictions specifically on Leon
leon_restricted_files = {}

for (rel, path, nn, pn), vals in grouped.items():
    # Only Chain and GpuCloth
    restr_keys = []
    for f, vi, vd in vals:
        # Enabled == 0
        if pn == 'Enabled' and vi == 0:
            restr_keys.append((f, f"Enabled=0"))
        # FreezeRate > 0.05
        elif 'FreezeRate' in pn and vd > 0.05:
            restr_keys.append((f, f"{pn}={vd:.2f}"))
        # BlendRate < 0.5 (suppression)
        elif pn == 'BlendRate' and vd < 0.95:
            restr_keys.append((f, f"BlendRate={vd:.2f}"))
    
    if restr_keys:
        if rel not in leon_restricted_files:
            leon_restricted_files[rel] = []
        leon_restricted_files[rel].append((path, nn, pn, restr_keys))

print(f"Total files with LEON physics restrictions: {len(leon_restricted_files)}\n")
for rel, items in sorted(leon_restricted_files.items()):
    print(f"=== {rel} ===")
    for path, nn, pn, keys in items:
        key_strs = [f"f={f:.1f}:{desc}" for f, desc in keys]
        print(f"  [{nn}.{pn}] in {path}:")
        print(f"    {', '.join(key_strs)}")

