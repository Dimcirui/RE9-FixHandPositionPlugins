import bpy, json
from mathutils import Matrix, Vector

# Open Game2_RE4.blend
bpy.ops.wm.open_mainfile(filepath=r'D:\RE9MOD\Eku\Game2_RE4.blend')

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

cloth_obj = bpy.data.objects['Cloth1_Head']
re4_obj = bpy.data.objects['cha000_10 Armature']
bpy.context.view_layer.objects.active = cloth_obj
bpy.ops.object.mode_set(mode='EDIT')
edit_bones = cloth_obj.data.edit_bones

eyebrows = [
    'R_DI_Eyebrow_01', 'R_DI_Eyebrow_02', 'R_DO_Eyebrow_01', 'R_DO_Eyebrow_02',
    'L_DI_Eyebrow_01', 'L_DI_Eyebrow_02', 'L_DO_Eyebrow_01', 'L_DO_Eyebrow_02'
]

print('=== RE-CALCULATING EYEBROW ROOTS WITH FIX ===')
for bname in eyebrows:
    root_name = f'{bname}_Root'
    t_bone = edit_bones[bname]
    root_bone = edit_bones[root_name]

    r_data = ref_dict[bname]
    m_ref = Matrix(r_data["matrix_local"])

    ref_armature_matrix = reconstruct_ref_bone_matrix(ref_dict, bname)
    ref_rot_3x3 = ref_armature_matrix.to_3x3()

    t_bone_original_head = t_bone.head.copy()
    t_bone_original_length = max(t_bone.length, 0.001)

    t_bone_y_dir = ref_rot_3x3.col[1].to_3d().normalized()
    t_bone.head = t_bone_original_head
    t_bone.tail = t_bone_original_head + t_bone_y_dir * t_bone_original_length
    new_t_matrix = ref_rot_3x3.to_4x4()
    new_t_matrix.translation = t_bone_original_head
    t_bone.matrix = new_t_matrix

    root_mat = t_bone.matrix @ m_ref.inverted()

    p_name = r_data.get("parent")
    root_length = 0.01
    if p_name and p_name in ref_dict:
        p_data = ref_dict[p_name]
        p_head = Vector(p_data["head"])
        p_tail = Vector(p_data["tail"])
        root_length = max((p_tail - p_head).length, 0.001)

    root_y_dir = root_mat.col[1].to_3d().normalized()
    root_bone.head = root_mat.translation
    root_bone.tail = root_mat.translation + root_y_dir * root_length
    root_bone.matrix = root_mat

    err = max(max(abs(c) for c in row) for row in ((root_bone.matrix.inverted() @ t_bone.matrix) - m_ref))
    print(f'{bname}:')
    print(f'  Root head: {root_bone.head}, tail: {root_bone.tail}, dir: {root_y_dir}')
    print(f'  Target head: {t_bone.head}, tail: {t_bone.tail}')
    print(f'  Local matrix error: {err:.8f}')

bpy.ops.object.mode_set(mode='OBJECT')
