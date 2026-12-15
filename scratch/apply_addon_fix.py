import sys

target_path = r'C:\Users\Motoka\AppData\Roaming\Blender Foundation\Blender\4.3\scripts\addons\Fake_Retarget_Root_Bone\__init__.py'

with open(target_path, 'r', encoding='utf-8') as f:
    lines = f.readlines()

# Let's locate the lines to replace:
start_idx = None
end_idx = None

for i, l in enumerate(lines):
    if 'm_ref = Matrix(r_data["matrix_local"])' in l:
        start_idx = i
    if 'root_bone.length = root_length' in l:
        end_idx = i + 1
        break

if start_idx is None or end_idx is None:
    print(f'Could not find block: start={start_idx}, end={end_idx}')
    sys.exit(1)

print(f'Found block at lines {start_idx+1} to {end_idx}')

new_block_lines = [
    '            m_ref = Matrix(r_data["matrix_local"])\n',
    '\n',
    '            # ── Step 1: 对齐目标骨骼的旋转（保持目标骨骼 head 坐标与长度不变）\n',
    '            ref_armature_matrix = reconstruct_ref_bone_matrix(ref_dict, r_bone_name)\n',
    '            ref_rot_3x3 = ref_armature_matrix.to_3x3()\n',
    '\n',
    '            t_bone_original_head = t_bone.head.copy()\n',
    '            t_bone_original_length = max(t_bone.length, 0.001)\n',
    '\n',
    '            t_bone_y_dir = ref_rot_3x3.col[1].to_3d().normalized()\n',
    '            t_bone.head = t_bone_original_head\n',
    '            t_bone.tail = t_bone_original_head + t_bone_y_dir * t_bone_original_length\n',
    '            new_t_matrix = ref_rot_3x3.to_4x4()\n',
    '            new_t_matrix.translation = t_bone_original_head\n',
    '            t_bone.matrix = new_t_matrix\n',
    '\n',
    '            # ── Step 2: 生成 X_Root 作为父骨骼\n',
    '            root_bone = edit_bones.new(root_name)\n',
    '            \n',
    '            # 反推 Root 骨骼的世界矩阵，使得 target_bone 相对于 root_bone 的局部矩阵恰好为 m_ref\n',
    '            root_mat = t_bone.matrix @ m_ref.inverted()\n',
    '            \n',
    '            # 获取原版父骨骼的长度作为视觉长度\n',
    '            p_name = r_data.get("parent")\n',
    '            root_length = 0.01\n',
    '            if p_name and p_name in ref_dict:\n',
    '                p_data = ref_dict[p_name]\n',
    '                p_head = Vector(p_data["head"])\n',
    '                p_tail = Vector(p_data["tail"])\n',
    '                root_length = max((p_tail - p_head).length, 0.001)\n',
    '\n',
    '            # 关键修复：edit_bones.new() 创建的新骨骼长度为 0，直接赋值 matrix 会导致朝向退化丢失！\n',
    '            # 必须先基于 root_mat 的 Y 轴方向设置 head 与 tail 赋予有效长度，然后再赋予完整 matrix！\n',
    '            root_y_dir = root_mat.col[1].to_3d().normalized()\n',
    '            root_bone.head = root_mat.translation\n',
    '            root_bone.tail = root_mat.translation + root_y_dir * root_length\n',
    '            root_bone.matrix = root_mat\n',
]

new_lines = lines[:start_idx] + new_block_lines + lines[end_idx:]

with open(target_path, 'w', encoding='utf-8') as f:
    f.writelines(new_lines)

print('Updated __init__.py successfully!')
