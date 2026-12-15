import bpy

cloth_obj = bpy.data.objects.get('Cloth1_Head')
if cloth_obj:
    for b in cloth_obj.data.bones:
        if 'Eyebrow' in b.name or 'Brow' in b.name:
            print(f'{b.name}: head={b.head_local}, parent={b.parent.name if b.parent else None}')
