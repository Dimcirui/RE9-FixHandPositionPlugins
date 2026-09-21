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

# Test method 1: set head & tail first, then matrix
b1 = cloth_obj.data.edit_bones.new('Test1')
b1.head = root_mat.translation
y_axis = root_mat.col[1].to_3d().normalized()
b1.tail = b1.head + y_axis * root_length
b1.matrix = root_mat

print('Method 1 (head/tail first, then matrix):')
print('  b1.matrix:\n', b1.matrix)
print('  b1.head:', b1.head)
print('  b1.tail:', b1.tail)
print('  diff from root_mat translation:', b1.matrix.translation - root_mat.translation)
print('  diff from root_mat rotation (col 1):', b1.matrix.col[1].to_3d() - root_mat.col[1].to_3d())

# Test method 2: set head & tail, then calculate roll or check matrix
# In Blender, edit_bone.matrix column 1 is always the Y axis (tail - head).
# What does b1.matrix give?
print('  b1.length:', b1.length)
diff_mat = b1.matrix - root_mat
print('  diff_mat:\n', diff_mat)

cloth_obj.data.edit_bones.remove(b1)
bpy.ops.object.mode_set(mode='OBJECT')
