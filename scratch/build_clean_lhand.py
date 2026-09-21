import os

src_path = r'e:\Program Files (x86)\Steam\steamapps\common\RESIDENT EVIL 4  BIOHAZARD RE4\reframework\LHandIKFix_RE4.lua'
with open(src_path, 'r', encoding='utf-8') as f:
    lines = f.readlines()

ui_start = -1
for i, line in enumerate(lines):
    if line.strip().startswith('re.on_draw_ui('):
        ui_start = i
        break

print('UI starts at line:', ui_start + 1)
base_code = ''.join(lines[:ui_start])

tail_code = """
--------------------------------------------------------------------------------
-- Module Export & Lifecycle Link for WepJointFix
--------------------------------------------------------------------------------
local M = {}

function M.set_enabled(val)
    local target = (val == true)
    if state.enabled == target then return end
    state.enabled = target
    if not state.enabled then
        if state.arm_unit_ref then
            pcall(function() state.arm_unit_ref:call("clear()") end)
        end
        restore_original_reach_rates()
    else
        scan_and_adapt()
        apply_all_reach_rates(true)
    end
end

function M.is_enabled()
    return state.enabled
end

return M
"""

final_content = base_code + tail_code

ws_dest = r'c:\Users\Motoka\RE9-LHandIKForceEnable\WepJointFix\lhand_ik.lua'
os.makedirs(os.path.dirname(ws_dest), exist_ok=True)
with open(ws_dest, 'w', encoding='utf-8') as f:
    f.write(final_content)
print('Wrote workspace:', ws_dest)

game_dest = r'e:\Program Files (x86)\Steam\steamapps\common\RESIDENT EVIL 4  BIOHAZARD RE4\reframework\autorun\WepJointFix\lhand_ik.lua'
os.makedirs(os.path.dirname(game_dest), exist_ok=True)
with open(game_dest, 'w', encoding='utf-8') as f:
    f.write(final_content)
print('Wrote game autorun:', game_dest)
