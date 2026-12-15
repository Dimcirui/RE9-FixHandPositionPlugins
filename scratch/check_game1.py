import bpy

cloth_obj = bpy.data.objects.get('Cloth1_Head')
if cloth_obj:
    b = cloth_obj.data.bones.get('R_DI_Eyebrow_01')
    if b:
        print('R_DI_Eyebrow_01 in Game1_RE4.blend:')
        print('  matrix_local:\n', b.matrix_local)
        print('  head:', b.head_local)
        print('  tail:', b.tail_local)
        print('  parent:', b.parent.name if b.parent else None)
    else:
        print('R_DI_Eyebrow_01 NOT FOUND in Game1_RE4')
