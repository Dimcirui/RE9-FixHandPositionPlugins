import bpy
from mathutils import Matrix, Vector

cloth_obj = bpy.data.objects.get('Cloth1_Head')
bpy.context.view_layer.objects.active = cloth_obj
bpy.ops.object.mode_set(mode='EDIT')

root_mat = Matrix([
    [ 0.9233, -0.2467, -0.2943, -0.0425],
    [-0.3518, -0.2361, -0.9058, -0.0598],
    [ 0.1540,  0.9399, -0.3048,  1.4900],
    [ 0.0000,  0.0000,  0.0000,  1.0000]
])
root_length = 0.05

b = cloth_obj.data.edit_bones.new('Test_Root')
print('Initial b.matrix:\n', b.matrix)
print('Initial b.head:', b.head, 'b.tail:', b.tail)

b.matrix = root_mat
print('\nAfter b.matrix = root_mat:')
print('b.matrix:\n', b.matrix)
print('b.head:', b.head, 'b.tail:', b.tail)

b.length = root_length
print('\nAfter b.length = root_length:')
print('b.matrix:\n', b.matrix)
print('b.head:', b.head, 'b.tail:', b.tail)

cloth_obj.data.edit_bones.remove(b)
bpy.ops.object.mode_set(mode='OBJECT')
