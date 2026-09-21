-- DualWield.lua
-- Final version for RE9 Dual Wielding (arm0007) with Toggle & Weapon Check

local cfg = {
    flip_p_x = true,
    flip_p_y = true,
    flip_p_z = true,
    flip_q_x = false,
    flip_q_y = false,
    flip_q_z = false,
    off_pos_x = 0.0,
    off_pos_y = 0.0,
    off_pos_z = 0.0,
    off_rot_x = 0.0,
    off_rot_y = 180.0,
    off_rot_z = 180.000,
    hotkey = "T", -- Changed to T because CapsLock is often intercepted by Windows
    
    -- Arm mirroring configs
    r_arm_offset_x = 0.0,
    r_arm_offset_y = 0.0,
    r_arm_offset_z = 0.0,
    l_arm_offset_x = 10.0,
    l_arm_offset_y = 40.0,
    l_arm_offset_z = 30.0,
    
    sync_weapon_anim = true,
    sync_arm_posture = true
}

local state = {
    request_sent = false,
    request_time = 0,
    left_wep_go = nil,
    right_wep_go = nil,
    player_go = nil,
    is_dw_toggled = false,
    was_key_down = false,
    
    r_upper_last_anim_r = nil,
    r_upper_last_target_r = nil
}

-- Keyboard setup
local kb_singleton = nil
local kb_typedef = nil
local kb_enum = nil
local toggle_key_val = nil

local function init_keyboard()
    if not kb_singleton then kb_singleton = sdk.get_native_singleton("via.hid.Keyboard") end
    if not kb_typedef then kb_typedef = sdk.find_type_definition("via.hid.Keyboard") end
    if not kb_enum then kb_enum = sdk.find_type_definition("via.hid.KeyboardKey") end
    
    if kb_enum and not toggle_key_val then
        local field = kb_enum:get_field(cfg.hotkey)
        if field then
            toggle_key_val = field:get_data(nil)
        end
    end
end

local function check_toggle()
    if not kb_singleton or not toggle_key_val then return false end
    local dev = sdk.call_native_func(kb_singleton, kb_typedef, "get_Device")
    if not dev then return false end
    local ok, is_down = pcall(dev.call, dev, "isDown", toggle_key_val)
    if ok then
        if is_down and not state.was_key_down then
            state.is_dw_toggled = not state.is_dw_toggled
            log.info("[DualWield] Toggled state: " .. tostring(state.is_dw_toggled))
        end
        state.was_key_down = is_down
    end
end

-- Math-- Helper functions for pure Lua table quaternion math
local function euler_to_quat(x, y, z)
    local rad_x, rad_y, rad_z = math.rad(x), math.rad(y), math.rad(z)
    local sx, cx = math.sin(rad_x * 0.5), math.cos(rad_x * 0.5)
    local sy, cy = math.sin(rad_y * 0.5), math.cos(rad_y * 0.5)
    local sz, cz = math.sin(rad_z * 0.5), math.cos(rad_z * 0.5)
    return {
        x = sx * cy * cz - cx * sy * sz,
        y = cx * sy * cz + sx * cy * sz,
        z = cx * cy * sz - sx * sy * cz,
        w = cx * cy * cz + sx * sy * sz
    }
end

local function qmul(a, b)
    return {
        x = a.w*b.x + a.x*b.w + a.y*b.z - a.z*b.y,
        y = a.w*b.y - a.x*b.z + a.y*b.w + a.z*b.x,
        z = a.w*b.z + a.x*b.y - a.y*b.x + a.z*b.w,
        w = a.w*b.w - a.x*b.x - a.y*b.y - a.z*b.z
    }
end

local temp_quat = nil

local function set_rotation_from_table(bone, tq)
    if not temp_quat then
        temp_quat = bone:call("get_LocalRotation")
    end
    if temp_quat then
        temp_quat.x, temp_quat.y, temp_quat.z, temp_quat.w = tq.x, tq.y, tq.z, tq.w
        bone:call("set_LocalRotation", temp_quat)
    end
end

local function apply_transform()
    if not state.left_wep_go or not state.player_go then return end
    local wt = state.left_wep_go:call("get_Transform")
    local pt = state.player_go:call("get_Transform")
    if not wt or not pt then return end
    
    local r_wep = pt:call("getJointByName(System.String)", "R_Wep")
    if not r_wep then return end
    
    local rw_pos = r_wep:call("get_LocalPosition")
    local rw_rot = r_wep:call("get_LocalRotation")
    
    local px = cfg.flip_p_x and -rw_pos.x or rw_pos.x
    local py = cfg.flip_p_y and -rw_pos.y or rw_pos.y
    local pz = cfg.flip_p_z and -rw_pos.z or rw_pos.z
    
    local qx = cfg.flip_q_x and -rw_rot.x or rw_rot.x
    local qy = cfg.flip_q_y and -rw_rot.y or rw_rot.y
    local qz = cfg.flip_q_z and -rw_rot.z or rw_rot.z
    local base_q = {x=qx, y=qy, z=qz, w=rw_rot.w}
    
    local final_pos = Vector3f.new(px + cfg.off_pos_x, py + cfg.off_pos_y, pz + cfg.off_pos_z)
    local fine_q = euler_to_quat(cfg.off_rot_x, cfg.off_rot_y, cfg.off_rot_z)
    local final_rot = qmul(base_q, fine_q)
    
    wt:call("set_LocalPosition", final_pos)
    set_rotation_from_table(wt, final_rot)
end

local function is_holding_target_weapon()
    if not state.player_go then
        local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
        if scene then
            state.player_go = scene:call("findGameObject(System.String)", "cp_A000")
        end
    end
    
    if not state.player_go then return false end
    
    local ok_valid, valid = pcall(state.player_go.call, state.player_go, "get_Valid")
    if not ok_valid or not valid then
        state.player_go = nil
        return false
    end
    
    local ok_pe, pe = pcall(state.player_go.call, state.player_go, "getComponent(System.Type)", sdk.typeof("app.PlayerEquipment"))
    if not ok_pe or not pe then return false end
    
    local ok_eid, eid = pcall(pe.get_field, pe, "<EquipWeaponID>k__BackingField")
    if ok_eid and eid then
        local eid_str = nil
        local ok_s, s = pcall(eid.call, eid, "ToString()")
        if ok_s and s then
            eid_str = s
        else
            local ok_v, v = pcall(eid.get_field, eid, "value__")
            if ok_v then eid_str = tostring(v) end
        end
        if eid_str and string.find(string.lower(eid_str), "arm0007") then
            return true
        end
    end
    
    return false
end

local function get_right_weapon_from_pool()
    local equip_man = sdk.get_managed_singleton("app.EquipmentManager")
    if not equip_man then return nil end
    local type_def = sdk.find_type_definition("app.WeaponID")
    local wid = type_def:get_field("arm0007"):get_data(nil)
    local pool = equip_man:get_field("ManagedWeaponPool")
    if not pool then return nil end
    
    local list = nil
    pcall(function() list = pool:call("get_Item", wid) end)
    
    if not list then return nil end
    local count = list:call("get_Count")
    
    local items_arr = nil
    pcall(function() items_arr = list:get_field("_items"):get_elements() end)
    
    for i = 0, count - 1 do
        local entry = nil
        pcall(function() entry = list:call("get_Item", i) end)
        if not entry and items_arr then entry = items_arr[i + 1] end
        
        if entry then
            local is_used = entry:get_field("IsUsed")
            local inst = entry:get_field("Instance")
            local left_addr = state.left_wep_go and state.left_wep_go:get_address() or 0
            if is_used and inst and inst:get_address() ~= left_addr then
                return inst
            end
        end
    end
    return nil
end

local function process_dual_wield()
    init_keyboard()
    check_toggle()
    
    local is_holding_pistol = is_holding_target_weapon()
    local should_show = is_holding_pistol and state.is_dw_toggled
    
    if is_holding_pistol then
        state.right_wep_go = get_right_weapon_from_pool()
    else
        state.right_wep_go = nil
    end
    
    if not should_show then
        if state.left_wep_go then
            pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
        end
        return
    end
    
    local equip_man = sdk.get_managed_singleton("app.EquipmentManager")
    if not equip_man then return end
    
    local type_def = sdk.find_type_definition("app.WeaponID")
    local wid = type_def:get_field("arm0007"):get_data(nil)
    local pool = equip_man:get_field("ManagedWeaponPool")
    if not pool then return end
    
    local list = nil
    pcall(function() list = pool:call("get_Item", wid) end)
    
    local count = 0
    if list then
        pcall(function() count = list:call("get_Count") end)
    end
    
    if state.left_wep_go then
        local ok_valid, valid = pcall(state.left_wep_go.call, state.left_wep_go, "get_Valid")
        if ok_valid and valid then
            pcall(function() state.left_wep_go:call("set_DrawSelf", true) end)
            apply_transform()
            return
        else
            state.left_wep_go = nil
            state.request_sent = false
        end
    end
    
    if count <= 1 then
        if not state.request_sent or (os.clock() - state.request_time > 5.0) then
            pcall(function() equip_man:call("requestCreateWeaponPoolInstance(app.WeaponID, via.Folder)", wid, nil) end)
            state.request_sent = true
            state.request_time = os.clock()
        end
    elseif count > 1 and list then
        local entry = nil
        pcall(function() entry = list:call("get_Item", count - 1) end)
        if not entry then 
            pcall(function() 
                local items = list:get_field("_items"):get_elements()
                entry = items[count] 
            end)
        end
        
        if entry then
            local wep_go = entry:get_field("Instance")
            if wep_go and state.player_go then
                local pt = state.player_go:call("get_Transform")
                local lh = pt:call("getJointByName(System.String)", "L_Arm_Hand")
                if lh then
                    local wt = wep_go:call("get_Transform")
                    wt:call("set_Parent(via.Transform)", pt)
                    wt:call("set_ParentJoint(System.String)", "L_Arm_Hand")
                    state.left_wep_go = wep_go
                    pcall(function() entry:set_field("IsUsed", true) end)
                    pcall(function() wep_go:call("set_DrawSelf", true) end)
                    apply_transform()
                end
            end
        end
    end
end

-- Removed re.on_frame process_dual_wield from here

-- Helper functions removed as we are using quaternion math directly

-- We must run AFTER the game's IK and Motion solvers have finished.
-- LateUpdateBehavior usually contains IK, so we hook the POST-entry of it, or just use a later phase.
re.on_application_entry("LateUpdateBehavior", function()
    process_dual_wield()
    
    if not state.is_dw_toggled or not state.left_wep_go or not state.player_go then return end
    
    if cfg.sync_weapon_anim and state.right_wep_go then
        pcall(function()
            local rt = state.right_wep_go:call("get_Transform")
            local lt = state.left_wep_go:call("get_Transform")
            if rt and lt then
                local rj = rt:call("get_Joints")
                local lj = lt:call("get_Joints")
                if rj and lj then
                    local rj_arr = rj:get_elements()
                    local lj_arr = lj:get_elements()
                    for i, src_j in ipairs(rj_arr) do
                        local dst_j = lj_arr[i]
                        if src_j and dst_j then
                            dst_j:call("set_LocalPosition", src_j:call("get_LocalPosition"))
                            dst_j:call("set_LocalRotation", src_j:call("get_LocalRotation"))
                        end
                    end
                end
            end
        end)
    end
    
    if cfg.sync_arm_posture then
        local ok, err = pcall(function()
            local pt = state.player_go:call("get_Transform")
            local bone_names = {
                "Arm_Clavicle", "Arm_Upper", "Arm_Lower", "Arm_Hand", "Hand_Palm",
                "Hand_IndexF_1", "Hand_IndexF_2", "Hand_IndexF_3",
                "Hand_MiddleF_1", "Hand_MiddleF_2", "Hand_MiddleF_3",
                "Hand_RingF_1", "Hand_RingF_2", "Hand_RingF_3",
                "Hand_PinkyF_1", "Hand_PinkyF_2", "Hand_PinkyF_3",
                "Hand_ThumbF_1", "Hand_ThumbF_2", "Hand_ThumbF_3"
            }
            
            for _, bname in ipairs(bone_names) do
                local r_bone = pt:call("getJointByName(System.String)", "R_" .. bname)
                local l_bone = pt:call("getJointByName(System.String)", "L_" .. bname)
                
                if r_bone and l_bone then
                    local q_R = r_bone:call("get_LocalRotation")
                    
                    if bname == "Arm_Clavicle" then
                        -- The user confirmed that negating the Z component of the quaternion fixed the Clavicle!
                        -- local q_z = Quaternion.new(q_R.x, q_R.y, -q_R.z, q_R.w)
                        -- safe_set_rotation(l_bone, q_z)
                    elseif bname == "Arm_Upper" then
                        local true_q_R = {x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}
                        
                        -- Process Right Arm ONLY if offset is non-zero
                        if cfg.r_arm_offset_x ~= 0.0 or cfg.r_arm_offset_y ~= 0.0 or cfg.r_arm_offset_z ~= 0.0 then
                            local NEAR = 0.0001
                            local arx, ary, arz, arw = q_R.x, q_R.y, q_R.z, q_R.w
                            
                            if state.r_upper_last_target_r and math.abs(q_R.x - state.r_upper_last_target_r.x) < NEAR then
                                arx, ary, arz, arw = state.r_upper_last_anim_r.x, state.r_upper_last_anim_r.y, state.r_upper_last_anim_r.z, state.r_upper_last_anim_r.w
                            end
                            
                            true_q_R = {x=arx, y=ary, z=arz, w=arw}
                            local q_off_R = euler_to_quat(cfg.r_arm_offset_x, cfg.r_arm_offset_y, cfg.r_arm_offset_z)
                            local new_q_R = qmul(true_q_R, q_off_R)
                            
                            if math.abs(new_q_R.x - q_R.x) > 1e-5 or math.abs(new_q_R.y - q_R.y) > 1e-5 or math.abs(new_q_R.z - q_R.z) > 1e-5 then
                                set_rotation_from_table(r_bone, new_q_R)
                                if not state.r_upper_last_target_r then
                                    state.r_upper_last_anim_r = {x=arx, y=ary, z=arz, w=arw}
                                    state.r_upper_last_target_r = {x=new_q_R.x, y=new_q_R.y, z=new_q_R.z, w=new_q_R.w}
                                else
                                    state.r_upper_last_anim_r.x, state.r_upper_last_anim_r.y, state.r_upper_last_anim_r.z, state.r_upper_last_anim_r.w = arx, ary, arz, arw
                                    state.r_upper_last_target_r.x, state.r_upper_last_target_r.y, state.r_upper_last_target_r.z, state.r_upper_last_target_r.w = new_q_R.x, new_q_R.y, new_q_R.z, new_q_R.w
                                end
                            end
                        else
                            -- Reset state if offset is 0 so it doesn't get stuck later
                            state.r_upper_last_anim_r = nil
                            state.r_upper_last_target_r = nil
                        end
                        
                        -- Process Left Arm Offset
                        if cfg.l_arm_offset_x ~= 0.0 or cfg.l_arm_offset_y ~= 0.0 or cfg.l_arm_offset_z ~= 0.0 then
                            local q_off_L = euler_to_quat(cfg.l_arm_offset_x, cfg.l_arm_offset_y, cfg.l_arm_offset_z)
                            local new_q_L = qmul(true_q_R, q_off_L)
                            set_rotation_from_table(l_bone, new_q_L)
                        else
                            set_rotation_from_table(l_bone, true_q_R)
                        end
                    else
                        l_bone:call("set_LocalRotation", q_R)
                    end
                end
            end
        end)
        if not ok then log.info("Sync Arm Error: " .. tostring(err)) end
    end
end)

re.on_draw_ui(function()
    if imgui.tree_node("Dual Wield (Toggle & Mirror)") then
        imgui.text(string.format("Right Wep Found: %s", tostring(state.right_wep_go ~= nil)))
        
        local is_holding = is_holding_target_weapon()
        local changed, new_toggle = imgui.checkbox("Force Toggle Dual Wield (or press T)", state.is_dw_toggled)
        if changed then state.is_dw_toggled = new_toggle end
        
        imgui.spacing()
        local cw, nw = imgui.checkbox("Sync Weapon Animation (Slide/Trigger)", cfg.sync_weapon_anim)
        if cw then cfg.sync_weapon_anim = nw end
        
        changed, cfg.sync_arm_posture = imgui.checkbox("Force Left Arm Posture Sync (FK Clone)", cfg.sync_arm_posture)
        
        imgui.spacing()
        if imgui.tree_node("Arm Aim Offsets (Arm_Upper)") then
            local cx, nx = imgui.drag_float("Right Arm Offset X", cfg.r_arm_offset_x, 0.5, -180.0, 180.0)
            if cx then cfg.r_arm_offset_x = nx end
            local cy, ny = imgui.drag_float("Right Arm Offset Y", cfg.r_arm_offset_y, 0.5, -180.0, 180.0)
            if cy then cfg.r_arm_offset_y = ny end
            local cz, nz = imgui.drag_float("Right Arm Offset Z", cfg.r_arm_offset_z, 0.5, -180.0, 180.0)
            if cz then cfg.r_arm_offset_z = nz end
            
            imgui.spacing()
            
            local clx, nlx = imgui.drag_float("Left Arm Offset X", cfg.l_arm_offset_x, 0.5, -180.0, 180.0)
            if clx then cfg.l_arm_offset_x = nlx end
            local cly, nly = imgui.drag_float("Left Arm Offset Y", cfg.l_arm_offset_y, 0.5, -180.0, 180.0)
            if cly then cfg.l_arm_offset_y = nly end
            local clz, nlz = imgui.drag_float("Left Arm Offset Z", cfg.l_arm_offset_z, 0.5, -180.0, 180.0)
            if clz then cfg.l_arm_offset_z = nlz end
            
            imgui.tree_pop()
        end
        
        imgui.tree_pop()
    end
end)
