import bpy
from mathutils import Matrix, Vector

cloth_obj = bpy.data.objects.get('Cloth1_Head')
re4_obj = bpy.data.objects.get('cha000_10 Armature')

bname = 'R_DI_Eyebrow_01'
root_name = bname + '_Root'

cb = cloth_obj.data.bones.get(bname)
c_root = cloth_obj.data.bones.get(root_name)
rb = re4_obj.data.bones.get(bname)
r_parent = rb.parent if rb else None

print(f'=== BONE: {bname} ===')
print('Target (Cloth) bone:')
print(f'  head: {cb.head_local}')
print(f'  tail: {cb.tail_local}')
print(f'  parent: {cb.parent.name if cb.parent else None}')

print('Generated Root bone:')
print(f'  head: {c_root.head_local}')
print(f'  tail: {c_root.tail_local}')
print(f'  parent: {c_root.parent.name if c_root.parent else None}')

print('Reference (RE4) bone:')
print(f'  head: {rb.head_local}')
print(f'  tail: {rb.tail_local}')
print(f'  parent: {r_parent.name if r_parent else None}')
if r_parent:
    print(f'  parent head: {r_parent.head_local}')
    print(f'  parent tail: {r_parent.tail_local}')
    print(f'  vector from parent head to bone head (RE4): {rb.head_local - r_parent.head_local}')

print(f'Vector from generated root head to target bone head: {cb.head_local - c_root.head_local}')

# Also let's check matrices in edit mode!
bpy.context.view_layer.objects.active = cloth_obj
bpy.ops.object.mode_set(mode='EDIT')
eb_cb = cloth_obj.data.edit_bones.get(bname)
eb_root = cloth_obj.data.edit_bones.get(root_name)
print('\nEditBone matrices in Cloth:')
print(f'  eb_cb.matrix:\n{eb_cb.matrix}')
print(f'  eb_root.matrix:\n{eb_root.matrix}')
print(f'  eb_root.matrix.inverted() @ eb_cb.matrix:\n{eb_root.matrix.inverted() @ eb_cb.matrix}')

bpy.ops.object.mode_set(mode='OBJECT')
bpy.context.view_layer.objects.active = re4_obj
bpy.ops.object.mode_set(mode='EDIT')
eb_rb = re4_obj.data.edit_bones.get(bname)
eb_rp = eb_rb.parent
print('\nEditBone matrices in RE4:')
print(f'  eb_rb.matrix:\n{eb_rb.matrix}')
print(f'  eb_rp.matrix:\n{eb_rp.matrix}')
print(f'  eb_rp.matrix.inverted() @ eb_rb.matrix:\n{eb_rp.matrix.inverted() @ eb_rb.matrix}')
