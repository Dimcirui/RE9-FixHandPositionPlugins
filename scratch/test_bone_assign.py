import bpy
from mathutils import Matrix, Vector

cloth_obj = bpy.data.objects.get('Cloth1_Head')
bpy.context.view_layer.objects.active = cloth_obj
bpy.ops.object.mode_set(mode='EDIT')
eb = cloth_obj.data.edit_bones.get('R_DI_Eyebrow_01')

print('Before test:')
print('  matrix:\n', eb.matrix)
print('  head:', eb.head)
print('  tail:', eb.tail)
print('  roll:', eb.roll)

# Let's test with reference rotation
ref_rot_3x3 = Matrix([
    [ 0.9284, -0.2733, -0.2516],
    [-0.3625, -0.5184, -0.7745],
    [ 0.0812,  0.8103, -0.5804]
])

orig_head = eb.head.copy()
orig_len = eb.length

new_mat = ref_rot_3x3.to_4x4()
new_mat.translation = orig_head
eb.matrix = new_mat

print('\nAfter eb.matrix = new_mat:')
print('  matrix:\n', eb.matrix)
print('  head:', eb.head)
print('  tail:', eb.tail)
print('  roll:', eb.roll)
print('  length:', eb.length)

y_dir = ref_rot_3x3.col[1].normalized()
eb.tail = orig_head + y_dir * orig_len

print('\nAfter eb.tail = ...:')
print('  matrix:\n', eb.matrix)
print('  head:', eb.head)
print('  tail:', eb.tail)
print('  roll:', eb.roll)
print('  length:', eb.length)

bpy.ops.object.mode_set(mode='OBJECT')
