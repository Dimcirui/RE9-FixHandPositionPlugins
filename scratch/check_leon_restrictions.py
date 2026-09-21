import struct, os, sys
sys.stdout.reconfigure(encoding='utf-8')

from scratch.check_leon_all_props import all_leon_props

print("Analyzing Leon physics values:")
interesting = {}
for rel, path, nn, pn, f, vi, vd in all_leon_props:
    if pn in ['Enabled', 'MotionFreezeRate', 'WindFreezeRate', 'BlendRate', 'AutoMotionBlendEnabled', 'SubReduceDistance']:
        k = f"{rel} -> {path} -> {nn}.{pn}"
        if k not in interesting: interesting[k] = []
        interesting[k].append((f, vi, vd))

for k, vals in interesting.items():
    # check if any restriction
    has_restr = False
    for f, vi, vd in vals:
        if 'Enabled' in k and vi == 0:
            has_restr = True
        elif 'FreezeRate' in k and vd > 0.05:
            has_restr = True
        elif 'BlendRate' in k and vd < 0.95:
            has_restr = True
    if has_restr:
        print(f"\n{k}:")
        for f, vi, vd in vals:
            print(f"  f={f:.1f}, vi={vi}, vd={vd:.3f}")
