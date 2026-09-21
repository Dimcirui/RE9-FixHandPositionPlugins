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
    sync_arm_posture = true,
    alternating_fire = true
}

local state = {
    request_sent = false,
    request_time = 0,
    left_wep_go = nil,
    right_wep_go = nil,
    player_go = nil,
    is_dw_toggled = false,
    was_key_down = false,
    
    current_wep_name = nil,
    cached_left_weps = {},      -- wep_name -> GameObject
    preload_requested = {},     -- wep_name -> timestamp
    last_preload_time = 0,
    
    r_upper_last_anim_r = nil,
    r_upper_last_target_r = nil,
    
    fire_count = 0,
    is_left_turn = false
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

local last_fire_time = 0
local function handle_fire_event()
    local now = os.clock()
    if now - last_fire_time < 0.08 then return end
    last_fire_time = now
    
    state.fire_count = (state.fire_count or 0) + 1
    state.is_left_turn = (state.fire_count % 2 == 1)
    
    if state.is_left_turn then
        state.left_shot_time = now
    else
        state.right_shot_time = now
    end
    
    if state.is_dw_toggled and cfg.alternating_fire and state.is_left_turn and state.right_wep_go and state.left_wep_go then
        pcall(function()
            local rt = state.right_wep_go:call("get_Transform")
            local lt = state.left_wep_go:call("get_Transform")
            if rt and lt then
                local m_bones = {"vfx_muzzle1", "vfx_muzzle2", "vfx_muzzle3"}
                for _, mb in ipairs(m_bones) do
                    local r_muz = rt:call("getJointByName(System.String)", mb)
                    local l_muz = lt:call("getJointByName(System.String)", mb)
                    if r_muz and l_muz then
                        local p = l_muz:call("get_Position")
                        local q = l_muz:call("get_Rotation")
                        if p and q then
                            r_muz:call("set_Position", p)
                            r_muz:call("set_Rotation", q)
                        end
                    end
                end
            end
        end)
    end
end

pcall(function()
    local pe_type = sdk.find_type_definition("app.PlayerEquipment")
    if pe_type then
        local exec_fire = pe_type:get_method("execFire")
        if exec_fire then
            sdk.hook(exec_fire,
                function(args) handle_fire_event() end,
                function(retval) return retval end
            )
        end
    end
end)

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

local function quat_to_euler(q)
    if not q then return 0, 0, 0 end
    local x, y, z, w = q.x, q.y, q.z, q.w
    local sinr_cosp = 2 * (w * x + y * z)
    local cosr_cosp = 1 - 2 * (x * x + y * y)
    local roll = math.deg(math.atan(sinr_cosp, cosr_cosp))

    local sinp = 2 * (w * y - z * x)
    local pitch = 0
    if math.abs(sinp) >= 1 then
        pitch = math.deg(math.pi / 2 * (sinp > 0 and 1 or -1))
    else
        pitch = math.deg(math.asin(sinp))
    end

    local siny_cosp = 2 * (w * z + x * y)
    local cosy_cosp = 1 - 2 * (y * y + z * z)
    local yaw = math.deg(math.atan(siny_cosp, cosy_cosp))

    return roll, pitch, yaw
end

local function quat_slerp(q1, q2, t)
    local dot = q1.x*q2.x + q1.y*q2.y + q1.z*q2.z + q1.w*q2.w
    local q2_adj = q2
    if dot < 0.0 then
        dot = -dot
        q2_adj = {x = -q2.x, y = -q2.y, z = -q2.z, w = -q2.w}
    end
    
    local rx = q1.x + t * (q2_adj.x - q1.x)
    local ry = q1.y + t * (q2_adj.y - q1.y)
    local rz = q1.z + t * (q2_adj.z - q1.z)
    local rw = q1.w + t * (q2_adj.w - q1.w)
    local len = math.sqrt(rx*rx + ry*ry + rz*rz + rw*rw)
    if len > 0 then
        return {x = rx/len, y = ry/len, z = rz/len, w = rw/len}
    end
    return q1
end

local function get_recoil_weight(shot_time, duration)
    local elapsed = os.clock() - (shot_time or 0)
    if elapsed < 0 or elapsed >= duration then return 0.0 end
    local p = elapsed / duration
    return math.cos(p * (math.pi * 0.5))^2
end

local function qmul(a, b)
    return {
        x = a.w*b.x + a.x*b.w + a.y*b.z - a.z*b.y,
        y = a.w*b.y - a.x*b.z + a.y*b.w + a.z*b.x,
        z = a.w*b.z + a.x*b.y - a.y*b.x + a.z*b.w,
        w = a.w*b.w - a.x*b.x - a.y*b.y - a.z*b.z
    }
end

local function set_rotation_from_table(bone, tq)
    if bone and tq then
        local q = bone:call("get_LocalRotation")
        if q then
            q.x, q.y, q.z, q.w = tq.x, tq.y, tq.z, tq.w
            bone:call("set_LocalRotation", q)
        end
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

local function is_valid_pistol_name(name)
    if not name then return false end
    name = string.lower(tostring(name))
    -- Must start with arm00
    if string.sub(name, 1, 5) ~= "arm00" then
        return false
    end
    -- Exclude arm0005 and arm0006 as requested by user
    if name == "arm0005" or name == "arm0006" or name == "arm0000" then
        return false
    end
    return true
end

local function get_weapon_id_value(wep_name)
    if not wep_name then return nil end
    local type_def = sdk.find_type_definition("app.WeaponID")
    if not type_def then return nil end
    local field = type_def:get_field(wep_name)
    if field then
        return field:get_data(nil)
    end
    local fields = type_def:get_fields()
    if fields then
        for _, f in ipairs(fields) do
            if string.lower(f:get_name()) == string.lower(wep_name) then
                return f:get_data(nil)
            end
        end
    end
    return nil
end

local function ensure_player()
    if state.player_go then
        local ok_v, v = pcall(state.player_go.call, state.player_go, "get_Valid")
        if ok_v and v then
            local ok_d, d = pcall(state.player_go.call, state.player_go, "get_DrawSelf")
            if ok_d and d then return state.player_go end
        end
    end
    
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    local scene = sdk.call_native_func(sm, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    if not scene then return nil end
    
    local target_names = {"cp_A000", "ch0100", "cp_A100", "ch0200", "cp_A110", "ch01", "ch02"}
    state.player_go = nil
    for _, pname in ipairs(target_names) do
        local go = scene:call("findGameObject(System.String)", pname)
        if go then
            local ok_v, v = pcall(go.call, go, "get_Valid")
            if ok_v and v then
                local ok_d, d = pcall(go.call, go, "get_DrawSelf")
                if ok_d and d then
                    state.player_go = go
                    return go
                end
            end
        end
    end
    return nil
end

local function get_equipped_weapon_id_string()
    local p = ensure_player()
    if not p then return nil end
    
    local ok_pe, pe = pcall(p.call, p, "getComponent(System.Type)", sdk.typeof("app.PlayerEquipment"))
    if not ok_pe or not pe then return nil end
    
    local ok_eid, eid = pcall(pe.get_field, pe, "<EquipWeaponID>k__BackingField")
    if not ok_eid or not eid then return nil end
    
    local eid_str = nil
    local ok_s, s = pcall(eid.call, eid, "ToString()")
    if ok_s and s then eid_str = s else
        local ok_v, val = pcall(eid.get_field, eid, "value__")
        if ok_v then eid_str = tostring(val) end
    end
    if eid_str then
        state.current_wid = eid
        return string.lower(eid_str)
    end
    return nil
end

local function get_right_weapon(wep_name)
    if not wep_name or not state.player_go then return nil end
    local pt = state.player_go:call("get_Transform")
    if not pt then return nil end
    
    local left_addr = state.left_wep_go and state.left_wep_go:get_address() or 0
    local child = pt:call("get_Child")
    while child do
        local go = child:call("get_GameObject")
        if go and (left_addr == 0 or go:get_address() ~= left_addr) then
            local name = tostring(go:call("get_Name") or ""):lower()
            if name == wep_name then
                local ok_d, d = pcall(go.call, go, "get_DrawSelf")
                if ok_d and d then
                    return go
                end
            end
        end
        child = child:call("get_Next")
    end
    
    -- Fallback: Check pool for wep_name
    local equip_man = sdk.get_managed_singleton("app.EquipmentManager")
    if not equip_man then return nil end
    local wid = state.current_wid or get_weapon_id_value(wep_name)
    if not wid then return nil end
    local pool = equip_man:get_field("ManagedWeaponPool")
    if not pool then return nil end
    
    local list = nil
    pcall(function() list = pool:call("get_Item", wid) end)
    if not list then return nil end
    local count = 0
    pcall(function() count = list:call("get_Count") end)
    local items_arr = nil
    pcall(function() items_arr = list:get_field("_items"):get_elements() end)
    for i = 0, count - 1 do
        local entry = nil
        pcall(function() entry = list:call("get_Item", i) end)
        if not entry and items_arr then entry = items_arr[i + 1] end
        if entry then
            local is_used = entry:get_field("IsUsed")
            local inst = entry:get_field("Instance")
            if is_used and inst and inst:get_address() ~= left_addr then
                local ok_d, d = pcall(inst.call, inst, "get_DrawSelf")
                if ok_d and d then
                    return inst
                end
            end
        end
    end
    return nil
end

local function preload_all_dual_wield_weapons()
    local now = os.clock()
    if now - (state.last_preload_time or 0) < 1.0 then return end
    state.last_preload_time = now
    
    local equip_man = sdk.get_managed_singleton("app.EquipmentManager")
    if not equip_man or not state.player_go then return end
    local pool = equip_man:get_field("ManagedWeaponPool")
    if not pool then return end
    
    local type_def = sdk.find_type_definition("app.WeaponID")
    if not type_def then return end
    local fields = type_def:get_fields()
    if not fields then return end
    
    local pt = state.player_go:call("get_Transform")
    if not pt then return end
    local lh = pt:call("getJointByName(System.String)", "L_Arm_Hand")
    if not lh then return end
    
    for _, f in ipairs(fields) do
        local fname = string.lower(f:get_name())
        if is_valid_pistol_name(fname) then
            local wid = f:get_data(nil)
            if wid then
                local list = nil
                pcall(function() list = pool:call("get_Item", wid) end)
                local count = 0
                if list then
                    pcall(function() count = list:call("get_Count") end)
                end
                
                local cached_go = state.cached_left_weps[fname]
                local is_cached_valid = false
                if cached_go then
                    local ok_v, v = pcall(cached_go.call, cached_go, "get_Valid")
                    is_cached_valid = ok_v and v
                end
                
                if not is_cached_valid then
                    if count <= 1 then
                        if not state.preload_requested[fname] or (now - state.preload_requested[fname] > 3.0) then
                            pcall(function() equip_man:call("requestCreateWeaponPoolInstance(app.WeaponID, via.Folder)", wid, nil) end)
                            state.preload_requested[fname] = now
                        end
                    elseif list then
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
                            if wep_go then
                                local wt = wep_go:call("get_Transform")
                                wt:call("set_Parent(via.Transform)", pt)
                                wt:call("set_ParentJoint(System.String)", "L_Arm_Hand")
                                pcall(function() entry:set_field("IsUsed", true) end)
                                pcall(function() wep_go:call("set_DrawSelf", false) end)
                                state.cached_left_weps[fname] = wep_go
                                log.info("[DualWield] Pre-cached left pistol: " .. fname)
                            end
                        end
                    end
                end
            end
        end
    end
end

local function process_dual_wield()
    ensure_player()
    
    local equipped_raw = get_equipped_weapon_id_string()
    state.detected_raw_weapon = equipped_raw
    
    local is_pistol = is_valid_pistol_name(equipped_raw)
    
    -- If player is NOT holding a dual-wieldable pistol (e.g. rifle, shotgun, arm0000, arm0005, arm0006, unequipped):
    if not is_pistol then
        -- Automatically turn off dual-wield toggle so switching back requires pressing T again
        state.is_dw_toggled = false
        state.current_wep_name = nil
        state.right_wep_go = nil
        state.left_wep_go = nil
        
        -- Hide all cached left weapons immediately
        for _, wep_go in pairs(state.cached_left_weps) do
            pcall(function() wep_go:call("set_DrawSelf", false) end)
        end
        return
    end
    
    -- Holding a valid dual-wield pistol!
    state.current_wep_name = equipped_raw
    
    -- Handle T hotkey toggle
    init_keyboard()
    check_toggle()
    
    -- Preload in background
    preload_all_dual_wield_weapons()
    
    state.right_wep_go = get_right_weapon(equipped_raw)
    
    local should_show = state.is_dw_toggled
    local equip_man = sdk.get_managed_singleton("app.EquipmentManager")
    local pt = state.player_go and state.player_go:call("get_Transform")
    local lh = pt and pt:call("getJointByName(System.String)", "L_Arm_Hand")
    
    if should_show and equip_man and pt and lh then
        local active_left = state.cached_left_weps[equipped_raw]
        local is_valid = false
        if active_left then
            local ok_v, v = pcall(active_left.call, active_left, "get_Valid")
            is_valid = ok_v and v
        end
        
        if is_valid then
            state.left_wep_go = active_left
            pcall(function() active_left:call("set_DrawSelf", true) end)
            apply_transform()
        else
            -- Proactively create & fetch instance for equipped pistol!
            local wid = state.current_wid or get_weapon_id_value(equipped_raw)
            local pool = equip_man:get_field("ManagedWeaponPool")
            if wid and pool then
                local list = nil
                pcall(function() list = pool:call("get_Item", wid) end)
                local count = 0
                if list then
                    pcall(function() count = list:call("get_Count") end)
                end
                
                if count <= 1 then
                    local now = os.clock()
                    if not state.preload_requested[equipped_raw] or (now - state.preload_requested[equipped_raw] > 1.0) then
                        pcall(function() equip_man:call("requestCreateWeaponPoolInstance(app.WeaponID, via.Folder)", wid, nil) end)
                        state.preload_requested[equipped_raw] = now
                    end
                elseif list then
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
                        if wep_go then
                            local wt = wep_go:call("get_Transform")
                            wt:call("set_Parent(via.Transform)", pt)
                            wt:call("set_ParentJoint(System.String)", "L_Arm_Hand")
                            pcall(function() entry:set_field("IsUsed", true) end)
                            pcall(function() wep_go:call("set_DrawSelf", true) end)
                            state.cached_left_weps[equipped_raw] = wep_go
                            state.left_wep_go = wep_go
                            apply_transform()
                            log.info("[DualWield] Attached active left pistol: " .. equipped_raw)
                        end
                    end
                end
            end
            state.left_wep_go = nil
        end
    else
        state.left_wep_go = nil
    end
    
    -- Ensure all other cached weapons are hidden
    for fname, wep_go in pairs(state.cached_left_weps) do
        if not should_show or fname ~= equipped_raw then
            pcall(function() wep_go:call("set_DrawSelf", false) end)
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
                            
                            -- Muzzle redirection for alternating fire (ONLY vfx_muzzle1/2/3):
                            if cfg.alternating_fire and state.is_left_turn then
                                local ok_n, jname = pcall(src_j.call, src_j, "get_Name")
                                if ok_n and jname and (jname == "vfx_muzzle1" or jname == "vfx_muzzle2" or jname == "vfx_muzzle3") then
                                    local p = dst_j:call("get_Position")
                                    local q = dst_j:call("get_Rotation")
                                    if p and q then
                                        src_j:call("set_Position", p)
                                        src_j:call("set_Rotation", q)
                                    end
                                end
                            end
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
                    
                    if bname == "Arm_Upper" then
                        local w_left = get_recoil_weight(state.left_shot_time, 0.5)
                        local w_right = get_recoil_weight(state.right_shot_time, 0.5)
                        local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                        
                        local NEAR = 0.0001
                        local arx, ary, arz, arw = q_R.x, q_R.y, q_R.z, q_R.w
                        
                        if state.r_upper_last_target_r and math.abs(q_R.x - state.r_upper_last_target_r.x) < NEAR then
                            arx, ary, arz, arw = state.r_upper_last_anim_r.x, state.r_upper_last_anim_r.y, state.r_upper_last_anim_r.z, state.r_upper_last_anim_r.w
                        end
                        
                        local true_q_R = {x=arx, y=ary, z=arz, w=arw}
                        
                        if not is_in_recoil then
                            state.steady_r_upper = {x=arx, y=ary, z=arz, w=arw}
                        end
                        local steady_upper = state.steady_r_upper or true_q_R
                        
                        -- Smooth soft cushioning for right arm during left shot
                        local active_q_R = true_q_R
                        if w_left > 0.001 then
                            active_q_R = quat_slerp(true_q_R, steady_upper, w_left * 0.85)
                        end
                        
                        -- Process Right Arm
                        local has_r_offset = (cfg.r_arm_offset_x ~= 0.0 or cfg.r_arm_offset_y ~= 0.0 or cfg.r_arm_offset_z ~= 0.0)
                        if has_r_offset or (w_left > 0.001) then
                            local q_off_R = euler_to_quat(cfg.r_arm_offset_x, cfg.r_arm_offset_y, cfg.r_arm_offset_z)
                            local new_q_R = qmul(active_q_R, q_off_R)
                            
                            set_rotation_from_table(r_bone, new_q_R)
                            state.r_upper_last_anim_r = {x=arx, y=ary, z=arz, w=arw}
                            state.r_upper_last_target_r = {x=new_q_R.x, y=new_q_R.y, z=new_q_R.z, w=new_q_R.w}
                        else
                            state.r_upper_last_anim_r = nil
                            state.r_upper_last_target_r = nil
                        end
                        
                        -- Smooth cushioning for left arm during right shot, and full recoil during left shot
                        local active_q_L = true_q_R
                        if w_right > 0.001 then
                            active_q_L = quat_slerp(true_q_R, steady_upper, w_right * 0.85)
                        end
                        local q_off_L = euler_to_quat(cfg.l_arm_offset_x, cfg.l_arm_offset_y, cfg.l_arm_offset_z)
                        local new_q_L = qmul(active_q_L, q_off_L)
                        set_rotation_from_table(l_bone, new_q_L)
                    elseif bname == "Arm_Clavicle" or bname == "Arm_Lower" or bname == "Arm_Hand" or bname == "Hand_Palm" then
                        local w_left = get_recoil_weight(state.left_shot_time, 0.5)
                        local w_right = get_recoil_weight(state.right_shot_time, 0.5)
                        local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                        
                        if not state.steady_r_bones then state.steady_r_bones = {} end
                        if not is_in_recoil then
                            state.steady_r_bones[bname] = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        end
                        local steady_b = state.steady_r_bones[bname] or {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        
                        if w_left > 0.001 then
                            -- Left shot: Left arm gets full game recoil, Right arm gets smooth soft damping
                            if bname ~= "Arm_Clavicle" then l_bone:call("set_LocalRotation", q_R) end
                            local soft_R = quat_slerp({x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, w_left * 0.85)
                            set_rotation_from_table(r_bone, soft_R)
                        elseif w_right > 0.001 then
                            -- Right shot: Right arm plays game recoil naturally, Left arm gets smooth soft damping
                            if bname ~= "Arm_Clavicle" then
                                local soft_L = quat_slerp({x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, w_right * 0.85)
                                set_rotation_from_table(l_bone, soft_L)
                            end
                        else
                            if bname ~= "Arm_Clavicle" then l_bone:call("set_LocalRotation", q_R) end
                        end
                    else
                        l_bone:call("set_LocalRotation", q_R)
                    end
                end
            end
            
            -- Symmetrical Spine Recoil Inversion with Smooth Cosine Blending
            local w_left = get_recoil_weight(state.left_shot_time, 0.5)
            local w_right = get_recoil_weight(state.right_shot_time, 0.5)
            local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
            
            if not state.steady_spine then state.steady_spine = {} end
            local torso_bones = {"Spine_2", "Spine_1", "Spine_0", "Spine2", "Spine1"}
            for _, tname in ipairs(torso_bones) do
                local t_bone = pt:call("getJointByName(System.String)", tname)
                if t_bone then
                    local q_t = t_bone:call("get_LocalRotation")
                    if q_t then
                        local cur_x, cur_y, cur_z = quat_to_euler(q_t)
                        if not is_in_recoil then
                            state.steady_spine[tname] = {x = cur_x, y = cur_y, z = cur_z}
                        end
                        local steady_s = state.steady_spine[tname] or {x = cur_x, y = cur_y, z = cur_z}
                        
                        if w_left > 0.001 then
                            -- Invert X and Z recoil deltas smoothly scaled by cosine weight w_left
                            local dx = cur_x - steady_s.x
                            local dz = cur_z - steady_s.z
                            local target_x = steady_s.x - dx * w_left
                            local target_y = cur_y -- Y unchanged as requested!
                            local target_z = steady_s.z - dz * w_left
                            local new_q_t = euler_to_quat(target_x, target_y, target_z)
                            set_rotation_from_table(t_bone, new_q_t)
                        end
                    end
                end
            end
        end)
        if not ok then log.info("Sync Arm Error: " .. tostring(err)) end
    end
end)

re.on_draw_ui(function()
    if imgui.tree_node("Dual Wield (Toggle & Mirror)") then
        local is_pistol = is_valid_pistol_name(state.detected_raw_weapon)
        if is_pistol then
            imgui.text_colored(string.format("Equipped Pistol: %s", state.detected_raw_weapon), 0xFF00FF00)
        else
            imgui.text_colored(string.format("Equipped Weapon: %s (Dual Wield Disabled)", state.detected_raw_weapon or "None"), 0xFFAAAAAA)
        end
        imgui.text(string.format("Right Wep Found: %s", tostring(state.right_wep_go ~= nil)))
        imgui.text(string.format("Left Wep Active: %s", tostring(state.left_wep_go ~= nil)))
        
        local changed, new_toggle = imgui.checkbox("Force Toggle Dual Wield (or press T)", state.is_dw_toggled)
        if changed then state.is_dw_toggled = new_toggle end
        
        imgui.spacing()
        local ca, na = imgui.checkbox("Alternating Left/Right Fire (Muzzle Snap)", cfg.alternating_fire)
        if ca then cfg.alternating_fire = na end
        if cfg.alternating_fire then
            imgui.text(string.format("Next Firing Hand: %s (Shots Count: %d)", state.is_left_turn and "Left Hand [Synced]" or "Right Hand [Default]", state.fire_count or 0))
            if imgui.button("Force Left Hand Next") then state.is_left_turn = true end
            imgui.same_line()
            if imgui.button("Force Right Hand Next") then state.is_left_turn = false; state.fire_count = 0 end
        end
        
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
