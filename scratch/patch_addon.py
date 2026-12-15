"""
直接修补 Fake_Retarget_Root_Bone __init__.py，加入：
1. fake_retarget_force_rebuild 布尔属性
2. 强制替换现有 _Root 骨骼的逻辑
3. UI 里加一个"Replace Existing Root Bones"复选框
"""

ADDON_PATH = r'C:\Users\Motoka\AppData\Roaming\Blender Foundation\Blender\4.3\scripts\addons\Fake_Retarget_Root_Bone\__init__.py'

with open(ADDON_PATH, 'r', encoding='utf-8') as f:
    src = f.read()

# ---- 替换 1：skip 逻辑 → 支持 force_rebuild ----
OLD_SKIP = '''            root_name = f"{r_bone_name}_Root"
            if root_name in edit_bones:
                self.report({'WARNING'}, f"Root bone '{root_name}' already exists. Skip.")
                continue'''

NEW_SKIP = '''            root_name = f"{r_bone_name}_Root"
            if root_name in edit_bones:
                if not context.scene.fake_retarget_force_rebuild:
                    self.report({'WARNING'}, f"Root bone '{root_name}' already exists. Skip.")
                    continue
                else:
                    # 强制重建：把已有 Root 的子骨骼重新接到 Root 的父骨骼，然后删除旧 Root
                    existing_root = edit_bones[root_name]
                    grandparent = existing_root.parent
                    for child in list(existing_root.children):
                        child.parent = grandparent
                        child.use_connect = False
                    edit_bones.remove(existing_root)
                    # 重新获取 t_bone（可能已被重命名为 r_bone_name）
                    t_bone = edit_bones.get(t_bone_name) or edit_bones.get(r_bone_name)
                    if t_bone is None:
                        self.report({'WARNING'}, f"Cannot find target bone '{t_bone_name}'/'{r_bone_name}' after rebuild. Skip.")
                        continue
                    current_parent = t_bone.parent
                    if not current_parent:
                        self.report({'WARNING'}, f"Target bone '{t_bone.name}' has no parent after rebuild. Skip.")
                        continue'''

# ---- 替换 2：UI 生成按钮前加复选框 ----
OLD_UI = '''        box2.separator()
        box2.operator("scene.generate_root_bones", icon='BONE_DATA', text="Generate Root Bones")'''

NEW_UI = '''        box2.separator()
        box2.prop(scene, "fake_retarget_force_rebuild", text="Replace Existing Root Bones")
        box2.operator("scene.generate_root_bones", icon='BONE_DATA', text="Generate Root Bones")'''

# ---- 替换 3：register() 里注册新属性 ----
OLD_REG = '''    bpy.types.Scene.fake_retarget_bone_pairs = bpy.props.CollectionProperty(type=FakeRetargetBonePair)
    bpy.types.Scene.fake_retarget_pair_index = bpy.props.IntProperty()'''

NEW_REG = '''    bpy.types.Scene.fake_retarget_bone_pairs = bpy.props.CollectionProperty(type=FakeRetargetBonePair)
    bpy.types.Scene.fake_retarget_pair_index = bpy.props.IntProperty()
    bpy.types.Scene.fake_retarget_force_rebuild = bpy.props.BoolProperty(
        name="Replace Existing Root Bones",
        description="If enabled, existing _Root bones will be deleted and regenerated instead of skipped",
        default=False
    )'''

# ---- 替换 4：unregister() 里删除新属性 ----
OLD_UNREG = '''    del bpy.types.Scene.fake_retarget_bone_pairs
    del bpy.types.Scene.fake_retarget_pair_index'''

NEW_UNREG = '''    del bpy.types.Scene.fake_retarget_bone_pairs
    del bpy.types.Scene.fake_retarget_pair_index
    if hasattr(bpy.types.Scene, "fake_retarget_force_rebuild"):
        del bpy.types.Scene.fake_retarget_force_rebuild'''

# 验证并应用替换
def apply(src, old, new, label):
    if old in src:
        print(f"[OK] Found: {label}")
        return src.replace(old, new, 1)
    else:
        print(f"[FAIL] NOT found: {label}")
        return src

src = apply(src, OLD_SKIP, NEW_SKIP, "skip logic")
src = apply(src, OLD_UI,   NEW_UI,   "UI checkbox")
src = apply(src, OLD_REG,  NEW_REG,  "register property")
src = apply(src, OLD_UNREG,NEW_UNREG,"unregister property")

with open(ADDON_PATH, 'w', encoding='utf-8') as f:
    f.write(src)

print("Done. Addon patched.")
