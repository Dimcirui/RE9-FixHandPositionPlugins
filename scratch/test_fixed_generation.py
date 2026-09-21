import bpy, json
from mathutils import Matrix, Vector

cloth_obj = bpy.data.objects.get('Cloth1_Head')
re4_obj = bpy.data.objects.get('cha000_10 Armature')

with open(r'C:\Users\Motoka\AppData\Roaming\Blender Foundation\Blender\4.3\scripts\addons\Fake_Retarget_Root_Bone\skeletons\cha000_10 Armature.json', 'r', encoding='utf-8') as f:
    ref_dict = json.load(f)

def reconstruct_ref_bone_matrix(ref_dict, bone_name):
    chain = []
    current = bone_name
    while current is not None:
        chain.append(current)
        current = ref_dict[current]["parent"]
    chain.reverse() 

    result = Matrix.Identity(4)
    for name in chain:
        if name in ref_dict:
            result = result @ Matrix(ref_dict[name]["matrix_local"])
    return result

bname = 'R_DI_Eyebrow_01'
r_data = ref_dict[bname]
m_ref = Matrix(r_data['matrix_local'])

# Check what happens with the fix
bpy.context.view_layer.objects.active = cloth_obj
bpy.ops.object.mode_set(mode='EDIT')
edit_bones = cloth_obj.data.edit_bones

t_bone = edit_bones[bname]
current_parent = t_bone.parent

ref_armature_matrix = reconstruct_ref_bone_matrix(ref_dict, bname)
ref_rot_3x3 = ref_armature_matrix.to_3x3()

t_bone_original_head = t_bone.head.copy()
t_bone_original_length = max(t_bone.length, 0.001)

# Step 1: Align t_bone
new_t_matrix = ref_rot_3x3.to_4x4()
new_t_matrix.translation = t_bone_original_head

t_bone_y_dir = ref_rot_3x3.col[1].normalized()
t_bone.head = t_bone_original_head
t_bone.tail = t_bone_original_head + t_bone_y_dir * t_bone_original_length
t_bone.matrix = new_t_matrix

# Step 2: Root bone
root_mat = t_bone.matrix @ m_ref.inverted()

p_name = r_data.get("parent")
root_length = 0.01
if p_name and p_name in ref_dict:
    p_data = ref_dict[p_name]
    p_head = Vector(p_data["head"])
    p_tail = Vector(p_data["tail"])
    root_length = max((p_tail - p_head).length, 0.001)

root_name = 'Fixed_Root'
if root_name in edit_bones:
    edit_bones.remove(edit_bones[root_name])

root_bone = edit_bones.new(root_name)
root_y_dir = root_mat.col[1].to_3d().normalized()
root_bone.head = root_mat.translation
root_bone.tail = root_mat.translation + root_y_dir * root_length
root_bone.matrix = root_mat

print('=== FIXED RESULTS ===')
print('t_bone.matrix:\n', t_bone.matrix)
print('root_bone.matrix:\n', root_bone.matrix)
local_m = root_bone.matrix.inverted() @ t_bone.matrix
print('Local matrix (root.inv @ t_bone):\n', local_m)
print('Original m_ref:\n', m_ref)
print('Diff with m_ref:\n', local_m - m_ref)

print('\nPositions:')
print('  t_bone head:', t_bone.head)
print('  root_bone head:', root_bone.head)
print('  root_bone tail:', root_bone.tail)
print('  root_bone length:', root_bone.length)

# Compare with original RE4
re4_p = ref_dict[p_name]
print('\nRE4 parent bone:', p_name)
print('  RE4 parent head:', re4_p['head'])
print('  RE4 parent tail:', re4_p['tail'])
print('  RE4 bone head:', r_data['head'])
print('  RE4 displacement (bone - parent):', Vector(r_data['head']) - Vector(re4_p['head']))
print('  Fixed displacement (t_bone - root):', t_bone.head - root_bone.head)

edit_bones.remove(root_bone)
bpy.ops.object.mode_set(mode='OBJECT')
