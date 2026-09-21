import bpy

bpy.ops.wm.open_mainfile(filepath=r'D:\RE9MOD\Eku\Game2_RE4.blend1')
cloth_obj = bpy.data.objects['Cloth1_Head']

print('All bones in Cloth1_Head (blend1):')
for b in cloth_obj.data.bones:
    if 'Head' in [p.name for p in b.parent_recursive] or b.parent == cloth_obj.data.bones['Head']:
        print(f'{b.name}: parent={b.parent.name if b.parent else None}')
