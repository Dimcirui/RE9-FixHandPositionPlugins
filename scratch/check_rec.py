import bpy, json
from mathutils import Matrix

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

re4_obj = bpy.data.objects.get('cha000_10 Armature')
bpy.context.view_layer.objects.active = re4_obj
bpy.ops.object.mode_set(mode='EDIT')
eb = re4_obj.data.edit_bones['R_DI_Eyebrow_01']

rec = reconstruct_ref_bone_matrix(ref_dict, 'R_DI_Eyebrow_01')
print('reconstructed matrix:\n', rec)
print('actual eb.matrix:\n', eb.matrix)
print('diff:\n', rec - eb.matrix)

bpy.ops.object.mode_set(mode='OBJECT')
