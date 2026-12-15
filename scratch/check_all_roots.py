import bpy, json
from mathutils import Matrix, Vector

cloth_obj = bpy.data.objects.get('Cloth1_Head')
re4_obj = bpy.data.objects.get('cha000_10 Armature')

print('=== ALL ROOT BONES IN Cloth1_Head ===')
for b in cloth_obj.data.bones:
    if b.name.endswith('_Root'):
        direction = (b.tail_local - b.head_local).normalized()
        print(f'{b.name:25s}: head={b.head_local}, tail={b.tail_local}, dir={direction}')
