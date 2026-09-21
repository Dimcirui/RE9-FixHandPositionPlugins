import re

src_file = r'c:\Users\Motoka\RE9-LHandIKForceEnable\WeaponPoseFix_ForRe4\reframework\autorun\WepJointFix\lhand_ik.lua'
with open(src_file, 'r', encoding='utf-8') as f:
    content = f.read()

# Target block to replace: from "state.telemetry_local_z = off_z * 100.0" to "read_live_telemetry()\nend"
old_block = """                            state.telemetry_local_x = off_x * 100.0
                            state.telemetry_local_y = off_y * 100.0
                            state.telemetry_local_z = off_z * 100.0

                        else
                            -- Non-aiming / wall-hit: release override to allow Capcom native carry
                            state.active_target_pos = nil
                            state.gun_slide_active = false
                            state.gun_slide_amount = 0.0
                            state.smoothed_slide = 0.0
                            if p_clean_base then
                                target_x, target_y, target_z = p_clean_base.x, p_clean_base.y, p_clean_base.z
                                state.telemetry_local_x = 0.0
                                state.telemetry_local_y = (raw_y or 0.0) * 100.0
                                state.telemetry_local_z = (raw_z or 0.0) * 100.0
                            end
                        end

                        state.target_s = state.auto_s
                        state.target_r = state.auto_r

                    state.telemetry_target = { x = target_x, y = target_y, z = target_z }

                    -- Calculate deviation between L_Hand and Target
                    if p_hd and p_hd.x == p_hd.x then
                        local hdx = p_hd.x - target_x
                        local hdy = p_hd.y - target_y
                        local hdz = p_hd.z - target_z
                        state.telemetry_hand_diff = math.sqrt(hdx*hdx + hdy*hdy + hdz*hdz) * 100.0
                    end
                end
            end

            -- Live hand distance from shoulder
            if j_shoulder and j_hand then
                local p_sh = j_shoulder:call("get_Position")
                local p_hd = j_hand:call("get_Position")
                if p_sh and p_hd and p_hd.x == p_hd.x then
                    local hdx = p_hd.x - p_sh.x
                    local hdy = p_hd.y - p_sh.y
                    local hdz = p_hd.z - p_sh.z
                    state.live_hand_dist = math.sqrt(hdx*hdx + hdy*hdy + hdz*hdz)
                    state.live_hand_ratio = state.live_hand_dist / state.solver_reach
                end
            end
        end)
    end

    -- 5. Apply ReachRate and Target to IK Unit & ArmData
    local target_s = state.target_s or state.auto_s or VANILLA_BASE_S
    local target_r = state.target_r or state.auto_r or DEFAULT_R

    local smooth_speed = 35.0
    local alpha = math.min(1.0, dt * smooth_speed)
    if force_immediate or not state.effective_s then
        state.effective_s = target_s
        state.effective_r = target_r
    else
        state.effective_s = state.effective_s + (target_s - state.effective_s) * alpha
        state.effective_r = state.effective_r + (target_r - state.effective_r) * alpha
    end

    local final_s = state.effective_s
    local final_r = state.effective_r

    if state.left_arm_ref then
        apply_reach_rate_to_arm(state.left_arm_ref, final_s, final_r)
        if state.active_target_pos then
            pcall(function()
                state.left_arm_ref:call("set_TargetPosition", state.active_target_pos)
            end)
        end
    end
    if state.sync_right_hand and state.right_arm_ref then
        apply_reach_rate_to_arm(state.right_arm_ref, final_s, final_r)
    end

    -- Also proactively apply target to IkArmFitUnit if active
    if state.arm_unit_ref and state.active_target_pos and (not state.is_gun_wall_hit) and (not state.is_action_cycling) then
        pcall(function()
            state.arm_unit_ref:call("setTarget(System.Int32, via.vec3, System.Boolean)", 0, state.active_target_pos, true)
            state.was_custom_targeted = true
        end)
    elseif state.arm_unit_ref and state.was_custom_targeted and (not state.active_target_pos) then
        pcall(function()
            state.arm_unit_ref:call("clear()")
            state.was_custom_targeted = false
        end)
    end

    state.applied_s = final_s
    state.applied_count = state.applied_count + 1
    read_live_telemetry()
end"""

new_block = """                            state.telemetry_local_x = off_x * 100.0
                            state.telemetry_local_y = off_y * 100.0
                            state.telemetry_local_z = off_z * 100.0

                            -- 仅在瞄准时应用计算后的 ReachRate 与目标点
                            local target_s = state.auto_s or VANILLA_BASE_S
                            local target_r = state.auto_r or DEFAULT_R
                            local smooth_speed = 35.0
                            local alpha = math.min(1.0, dt * smooth_speed)
                            if force_immediate or not state.effective_s then
                                state.effective_s = target_s
                                state.effective_r = target_r
                            else
                                state.effective_s = state.effective_s + (target_s - state.effective_s) * alpha
                                state.effective_r = state.effective_r + (target_r - state.effective_r) * alpha
                            end

                            local final_s = state.effective_s
                            local final_r = state.effective_r

                            if state.left_arm_ref then
                                apply_reach_rate_to_arm(state.left_arm_ref, final_s, final_r)
                                pcall(function()
                                    state.left_arm_ref:call("set_TargetPosition", state.active_target_pos)
                                end)
                            end
                            if state.sync_right_hand and state.right_arm_ref then
                                apply_reach_rate_to_arm(state.right_arm_ref, final_s, final_r)
                            end

                            if state.arm_unit_ref then
                                pcall(function()
                                    state.arm_unit_ref:call("setTarget(System.Int32, via.vec3, System.Boolean)", 0, state.active_target_pos, true)
                                    state.was_custom_targeted = true
                                end)
                            end

                            state.applied_s = final_s
                            state.applied_count = state.applied_count + 1

                        else
                            -- 非瞄准 / 贴墙 / 动作循环：彻底不修改 IK，立即恢复卡普空原版姿势与 ReachRate
                            state.active_target_pos = nil
                            state.gun_slide_active = false
                            state.gun_slide_amount = 0.0
                            state.smoothed_slide = 0.0
                            state.effective_s = nil
                            state.effective_r = nil

                            if state.was_custom_targeted then
                                if state.arm_unit_ref then
                                    pcall(function() state.arm_unit_ref:call("clear()") end)
                                end
                                restore_original_reach_rates()
                                state.was_custom_targeted = false
                            end

                            if p_clean_base then
                                target_x, target_y, target_z = p_clean_base.x, p_clean_base.y, p_clean_base.z
                                state.telemetry_local_x = 0.0
                                state.telemetry_local_y = (raw_y or 0.0) * 100.0
                                state.telemetry_local_z = (raw_z or 0.0) * 100.0
                            end
                        end

                        state.target_s = state.auto_s
                        state.target_r = state.auto_r

                    state.telemetry_target = { x = target_x, y = target_y, z = target_z }

                    -- Calculate deviation between L_Hand and Target
                    if p_hd and p_hd.x == p_hd.x then
                        local hdx = p_hd.x - target_x
                        local hdy = p_hd.y - target_y
                        local hdz = p_hd.z - target_z
                        state.telemetry_hand_diff = math.sqrt(hdx*hdx + hdy*hdy + hdz*hdz) * 100.0
                    end
                end
            end

            -- Live hand distance from shoulder
            if j_shoulder and j_hand then
                local p_sh = j_shoulder:call("get_Position")
                local p_hd = j_hand:call("get_Position")
                if p_sh and p_hd and p_hd.x == p_hd.x then
                    local hdx = p_hd.x - p_sh.x
                    local hdy = p_hd.y - p_sh.y
                    local hdz = p_hd.z - p_sh.z
                    state.live_hand_dist = math.sqrt(hdx*hdx + hdy*hdy + hdz*hdz)
                    state.live_hand_ratio = state.live_hand_dist / state.solver_reach
                end
            end
        end)
    end

    read_live_telemetry()
end"""

if old_block in content:
    content = content.replace(old_block, new_block)
    with open(src_file, 'w', encoding='utf-8') as f:
        f.write(content)
    print("Successfully updated lhand_ik.lua in workspace!")

    # Deploy to game directory
    game_file = r'e:\Program Files (x86)\Steam\steamapps\common\RESIDENT EVIL 4  BIOHAZARD RE4\reframework\autorun\WepJointFix\lhand_ik.lua'
    with open(game_file, 'w', encoding='utf-8') as f:
        f.write(content)
    print("Successfully deployed to game directory!")
else:
    print("ERROR: old_block not found in content!")
