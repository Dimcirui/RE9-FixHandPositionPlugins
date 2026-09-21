import bpy

cloth_obj = bpy.data.objects.get('Cloth1_Head')
print('=== Cloth1_Head bones in blend ===')
if cloth_obj:
    for b in cloth_obj.data.bones:
        if 'Eye' in b.name or 'Mouth' in b.name:
            print(f'{b.name}: head={b.head_local}, tail={b.tail_local}, length={b.length}, parent={b.parent.name if b.parent else None}')
else:
    print('Cloth1_Head not found!')
