import bpy

cloth_obj = bpy.data.objects.get('Cloth1_Head')
if cloth_obj:
    print('Total bones in Cloth1_Head (Game2_RE4.blend1):', len(cloth_obj.data.bones))
    for b in cloth_obj.data.bones:
        if 'Eye' in b.name or 'Brow' in b.name or 'Root' in b.name:
            print(f'{b.name}: head={b.head_local}, parent={b.parent.name if b.parent else None}')
