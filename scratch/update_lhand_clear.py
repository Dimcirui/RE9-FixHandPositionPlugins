import os, re

# 1. Update WepJointFix/lhand_ik.lua
lhand_path = r'c:\Users\Motoka\RE9-LHandIKForceEnable\WepJointFix\lhand_ik.lua'
with open(lhand_path, 'r', encoding='utf-8') as f:
    code = f.read()

# Replace restore_original_reach_rates
old_restore = """local function restore_original_reach_rates()
    local left_s = state.orig_left_s or VANILLA_BASE_S
    local left_r = state.orig_left_r or 0.35
    local right_s = state.orig_right_s or VANILLA_BASE_S
    local right_r = state.orig_right_r or 0.35

    if state.left_arm_ref then
        apply_reach_rate_to_arm(state.left_arm_ref, left_s, left_r)
    end
    if state.right_arm_ref then
        apply_reach_rate_to_arm(state.right_arm_ref, right_s, right_r)
    end
    read_live_telemetry()
end"""

new_restore = """local function restore_original_reach_rates()
    local left_s = state.orig_left_s
    local left_r = state.orig_left_r
    -- 若未捕获或捕获到的正好是插件注入的倍率值(0.95/0.35)，则还原为原版卡普空默认值 (0.0 / 0.0)
    if (not left_s) or (math.abs(left_s - VANILLA_BASE_S) < 0.001 and math.abs((left_r or 0) - DEFAULT_R) < 0.001) then
        left_s = 0.0
        left_r = 0.0
    end
    local right_s = state.orig_right_s or 0.0
    local right_r = state.orig_right_r or 0.0

    if state.left_arm_ref then
        apply_reach_rate_to_arm(state.left_arm_ref, left_s, left_r)
    end
    if state.right_arm_ref then
        apply_reach_rate_to_arm(state.right_arm_ref, right_s, right_r)
    end
    read_live_telemetry()
end

local function clear_ik_override()
    state.active_target_pos = nil
    state.gun_slide_active = false
    state.gun_slide_amount = 0.0
    state.smoothed_slide = 0.0

    if state.arm_unit_ref then
        pcall(function() state.arm_unit_ref:call("clear()") end)
    end
    if state.left_arm_ref then
        pcall(function()
            local v0 = Vector3f.new(0, 0, 0)
            state.left_arm_ref:call("set_TargetPosition", v0)
        end)
    end
    restore_original_reach_rates()
    state.was_custom_targeted = true -- 触发一次 resolveIk 内部 clear
end"""

code = code.replace(old_restore, new_restore)

# Update resolveIk hook to clear custom target when disabled
old_hook = """    sdk.hook(m, function(args)
        if not state.enabled then return end"""

new_hook = """    sdk.hook(m, function(args)
        local this = sdk.to_managed_object(args[2])
        if not this then return end

        if not state.enabled then
            if state.was_custom_targeted then
                pcall(function()
                    this:call("clear()")
                end)
                state.was_custom_targeted = false
            end
            return
        end"""

code = code.replace(old_hook, new_hook)

# Update scan_and_adapt cfg check to check cfg.enabled
old_cfg = """        local cfg = json.load_file("WepJointFix/joint_wep_fix_" .. simple_name .. ".json")
        if cfg and cfg.joints and cfg.joints.R_Wep then
            state.jwep_l_x = cfg.joints.R_Wep.x or 0.0
        else
            state.jwep_l_x = 0.0
        end"""

new_cfg = """        local cfg = json.load_file("WepJointFix/joint_wep_fix_" .. simple_name .. ".json")
        if cfg then
            if cfg.enabled == false then
                if state.enabled then
                    M.set_enabled(false)
                end
                return
            elseif cfg.enabled == true and not state.enabled then
                M.set_enabled(true)
            end

            if cfg.joints and cfg.joints.R_Wep then
                state.jwep_l_x = cfg.joints.R_Wep.x or 0.0
            else
                state.jwep_l_x = 0.0
            end
        else
            state.jwep_l_x = 0.0
        end"""

code = code.replace(old_cfg, new_cfg)

# Update M.set_enabled
old_set_enabled = """function M.set_enabled(val)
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
end"""

new_set_enabled = """function M.set_enabled(val)
    local target = (val == true)
    if state.enabled == target then return end
    state.enabled = target
    if not state.enabled then
        clear_ik_override()
    else
        scan_and_adapt()
        apply_all_reach_rates(true)
    end
end"""

code = code.replace(old_set_enabled, new_set_enabled)

# Also fix orig_recorded in scan_and_adapt so it doesn't discard true vanilla s/r
old_orig = """                        if math.abs(r - DEFAULT_R) < 0.001 then
                            state.orig_left_s = VANILLA_BASE_S
                            state.orig_left_r = 0.35
                        else
                            state.orig_left_s = s
                            state.orig_left_r = r
                        end"""

new_orig = """                        state.orig_left_s = s
                        state.orig_left_r = r"""

code = code.replace(old_orig, new_orig)

# Save workspace lhand_ik.lua
with open(lhand_path, 'w', encoding='utf-8') as f:
    f.write(code)
print('Updated workspace lhand_ik.lua')

# Save game autorun lhand_ik.lua
game_lhand = r'e:\Program Files (x86)\Steam\steamapps\common\RESIDENT EVIL 4  BIOHAZARD RE4\reframework\autorun\WepJointFix\lhand_ik.lua'
with open(game_lhand, 'w', encoding='utf-8') as f:
    f.write(code)
print('Updated game autorun lhand_ik.lua')
