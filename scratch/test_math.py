import json
from mathutils import Matrix, Vector

with open(r'C:\Users\Motoka\AppData\Roaming\Blender Foundation\Blender\4.3\scripts\addons\Fake_Retarget_Root_Bone\skeletons\cha000_10 Armature.json', 'r', encoding='utf-8') as f:
    ref_dict = json.load(f)

bname = 'R_DI_Eyebrow_01'
r_data = ref_dict[bname]
m_ref = Matrix(r_data['matrix_local'])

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

ref_mat = reconstruct_ref_bone_matrix(ref_dict, bname)
ref_rot = ref_mat.to_3x3()

print('ref_mat (RE4 bone matrix):\n', ref_mat)
print('m_ref (RE4 bone local matrix):\n', m_ref)

p_name = r_data['parent']
ref_p_mat = reconstruct_ref_bone_matrix(ref_dict, p_name)
print('ref_p_mat (RE4 parent bone matrix):\n', ref_p_mat)

# Let's check: ref_p_mat @ m_ref == ref_mat?
diff = (ref_p_mat @ m_ref) - ref_mat
print('ref_p_mat @ m_ref - ref_mat:\n', diff)

# Now, suppose t_bone has original head (-0.0300, -0.0664, 1.4838)
t_head = Vector((-0.0300, -0.0664, 1.4838))
new_t_mat = ref_rot.to_4x4()
new_t_mat.translation = t_head
print('\nnew_t_mat:\n', new_t_mat)

root_mat = new_t_mat @ m_ref.inverted()
print('\nroot_mat (new_t_mat @ m_ref.inverted()):\n', root_mat)
print('root_mat rotation:\n', root_mat.to_3x3())
print('ref_p_mat rotation:\n', ref_p_mat.to_3x3())
