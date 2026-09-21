local is_enabled = true
local auto_x = true
local auto_y = true
local auto_z = true
local auto_rot = true
local default_target_x = 0.0
local default_target_y = -0.357
local default_target_z = -0.12

local weapon_category_offsets = {
    ['arm00'] = { target_y = -0.136, target_z = -0.372 },
    ['arm01'] = { target_y = -0.178, target_z = -0.194 },
    ['arm04'] = { target_y = -0.167, target_z = -0.327 },
    ['arm05'] = { target_y = -0.172, target_z = -0.309 },
    ['arm06'] = { target_y = -0.134, target_z = -0.087 },
}

local weapon_specific_offsets = {
    ['arm0503'] = { target_y = -0.244, target_z = -0.309 },
    ['arm0005'] = { target_y = -0.1656, target_z = -0.3265 }, 
}
local smooth_speed = 13.0
local pos_speed_ramp_time = 1.3
local current_pos_speed = 0.0
local rot_speed_small = 1.0
local rot_speed_large = 0.0
local recoil_vel_min = 0.0
local recoil_vel_max = 0.1
local debug_current_vel = 0.0
local debug_current_speed = 0.0
local debug_cover_hold = "N/A"
local debug_cover_type = "N/A"
local debug_is_wall_aiming = false
local prev_target_D = {x=0, y=0, z=0, w=1}
local aim_settled_to_y = 0.0
local last_target_y = -999.0
local aim_settled_to_z = 0.0
local last_target_z = -999.0
local swap_cooldown_duration = 0.5
local rot_aim_delay = 0.3
local rot_swap_cooldown_duration = swap_cooldown_duration + rot_aim_delay
local allow_third_person = false
local hide_crosshair = false

local current_fov_display = 46.0
local _cached_fov_accessor = nil

-- CameraOffset 联动: 读取每角色 CameraOffset json, 把位移叠加到手臂偏移上
local CAMOFF_LEON_FILE  = "CamDriverFind/camera_offset_leon.json"
local CAMOFF_GRACE_FILE = "CamDriverFind/camera_offset_grace.json"
local _camoff_cache = { leon = nil, grace = nil }
local _camoff_load_time = 0
local function get_camoff(char_key)
    local now = os.clock()
    if now - _camoff_load_time > 1.0 then
        _camoff_cache.leon  = json.load_file(CAMOFF_LEON_FILE)
        _camoff_cache.grace = json.load_file(CAMOFF_GRACE_FILE)
        _camoff_load_time = now
    end
    return _camoff_cache[char_key]
end
local function get_active_char_key()
    local cm = sdk.get_managed_singleton("app.CharacterManager")
    if not cm then return nil end
    local ok, ctx = pcall(cm.call, cm, "get_PlayerContextFast")
    if not ok or not ctx then return nil end
    local ok2, is_leon = pcall(ctx.call, ctx, "get_IsCp_A0Character")
    if ok2 and is_leon == true then return "leon" end
    return "grace"
end

local cur_x, cur_y, cur_z = 0, 0, 0
local cur_rot_delta = {w=1, x=0, y=0, z=0}
local camoff_blend = 0.0   -- CameraOffset 联动的平滑淡入淡出 (避免取消瞄准跳变)
local cam_euler_display = {0, 0, 0}
local wep_euler_display = {0, 0, 0}
local auto_detected_offset = {0, 0, 0}
local is_aiming = false
local was_aiming = false
local aiming_start_time = 0.0
local last_eid = nil
local swap_cooldown_end = 0
local rot_swap_cooldown_end = 0
local aim_settled_to_y = 0.0
local aim_settled_to_z = 0.0

local last_flashlight_state = false
local flashlight_toggle_cooldown_end = 0
local debug_l5_bank = -1
local debug_l5_mot = -1
local debug_body_name = "None"
local cached_body_go = nil

local debug_cached_player = nil
local debug_tracked_weapon_addr = nil

-- DualWield interop: its mirrored left-gun clones reuse the equipped weapon's
-- GameObject name (parented under the player at L_Arm_Hand). Tracking a clone
-- here makes the clavicle alignment chase a weapon that DualWield re-poses
-- every frame -> self-chasing feedback loop (arm flies off / spins).
-- Never align to a left clone.
local function addr_of(go)
    local ok, a = pcall(go.get_address, go)
    if ok and a then return tostring(a) end
    return nil
end

local function get_left_clone_addrs()
    if _G.DualWieldGetLeftCloneAddrs then
        local ok, t = pcall(_G.DualWieldGetLeftCloneAddrs)
        if ok and type(t) == "table" then return t end
    end
    return nil
end

-- Resolve the REAL (right-hand) weapon among the player transform's direct
-- children. Prefers a visible, non-clone match; falls back to a hidden
-- non-clone. Never returns DualWield's left clones (excluded by address, and
-- they are DrawSelf=false outside dual wield anyway).
local function find_right_weapon_child(player, wep_name, exclude_addrs)
    local pt = player:call("get_Transform")
    if not pt then return nil end
    local hidden_fallback = nil
    local child = pt:call("get_Child")
    while child do
        local go = nil
        pcall(function() go = child:call("get_GameObject") end)
        if go then
            local ok_n, n = pcall(go.call, go, "get_Name")
            if ok_n and n and string.lower(tostring(n)) == wep_name then
                local addr = addr_of(go)
                local is_clone = (exclude_addrs ~= nil and addr ~= nil and exclude_addrs[addr] == true)
                if not is_clone then
                    local ok_d, draw = pcall(go.call, go, "get_DrawSelf")
                    if (not ok_d) or draw == true then
                        return go
                    end
                    if hidden_fallback == nil then hidden_fallback = go end
                end
            end
        end
        local ok_next
        ok_next, child = pcall(child.call, child, "get_Next")
        if not ok_next then child = nil end
    end
    return hidden_fallback
end

local function get_active_weapon_transform(scene, player)
    local pe = player:call("getComponent(System.Type)", sdk.typeof("app.PlayerEquipment"))
    if pe then
        local ok_eid, eid = pcall(pe.get_field, pe, "<EquipWeaponID>k__BackingField")
        if ok_eid and eid then
            local ok_s, eid_str = pcall(eid.call, eid, "ToString()")
            if not ok_s or not eid_str then
                local ok_v, val = pcall(eid.get_field, eid, "value__")
                if ok_v then eid_str = tostring(val) end
            end
            if eid_str then
                eid_str = eid_str:lower()
                -- Preferred: resolve among the player's own children. A
                -- scene-wide findGameObject is unstable here -- DualWield's
                -- clones AND the extra weapon-pool instances it requests all
                -- reuse the weapon name, and which one is "first" flips as
                -- objects are created/recycled. Aligning to a stray pool gun
                -- (not attached to any arm) is what yanks the arms away.
                local clone_addrs = get_left_clone_addrs()
                local right_go = find_right_weapon_child(player, eid_str, clone_addrs)
                if right_go then
                    return right_go, eid_str
                end
                -- Fallback: scene-wide search, but never a DualWield clone
                local wep_go = scene:call("findGameObject(System.String)", eid_str)
                if wep_go then
                    local found_addr = addr_of(wep_go)
                    if clone_addrs and found_addr and clone_addrs[found_addr] then
                        return nil, eid_str
                    end
                    return wep_go, eid_str
                end
            end
        end
    end
    -- -- Fallback: try to find common weapon names
    -- for _, name in ipairs({"arm0000", "arm0001", "arm0003", "arm0004", "arm0005", 
    --                         "arm0006", "arm0007", "arm0100", "arm0103", "arm0104", 
    --                         "arm0400_leon", "arm0400_grace", "arm0500", "arm0501", 
    --                         "arm0503", "arm0505", "arm0600", "arm0601"}) do
    --     local w = scene:call("findGameObject(System.String)", name)
    --     if w then return w:call("get_Transform") end
    -- end
    -- return nil
end

local function inverse_quat(q)
    return { w = q.w, x = -q.x, y = -q.y, z = -q.z }
end

local function quat_mul(q1, q2)
    return {
        w = q1.w*q2.w - q1.x*q2.x - q1.y*q2.y - q1.z*q2.z,
        x = q1.w*q2.x + q1.x*q2.w + q1.y*q2.z - q1.z*q2.y,
        y = q1.w*q2.y - q1.x*q2.z + q1.y*q2.w + q1.z*q2.x,
        z = q1.w*q2.z + q1.x*q2.y - q1.y*q2.x + q1.z*q2.w
    }
end

local function euler_to_quat(x, y, z)
    local cx = math.cos(x * 0.5); local sx = math.sin(x * 0.5)
    local cy = math.cos(y * 0.5); local sy = math.sin(y * 0.5)
    local cz = math.cos(z * 0.5); local sz = math.sin(z * 0.5)
    return {
        w = cx * cy * cz + sx * sy * sz,
        x = sx * cy * cz - cx * sy * sz,
        y = cx * sy * cz + sx * cy * sz,
        z = cx * cy * sz - sx * sy * cz,
    }
end

local function quat_to_euler(q)
    local x, y, z
    local sinr_cosp = 2 * (q.w * q.x + q.y * q.z)
    local cosr_cosp = 1 - 2 * (q.x * q.x + q.y * q.y)
    x = math.atan(sinr_cosp, cosr_cosp)
    
    local sinp = 2 * (q.w * q.y - q.z * q.x)
    if math.abs(sinp) >= 1 then
        y = math.pi / 2 * (sinp > 0 and 1 or -1)
    else
        y = math.asin(sinp)
    end
    
    local siny_cosp = 2 * (q.w * q.z + q.x * q.y)
    local cosy_cosp = 1 - 2 * (q.y * q.y + q.z * q.z)
    z = math.atan(siny_cosp, cosy_cosp)
    
    return math.deg(x), math.deg(y), math.deg(z)
end

local function quat_nlerp(q1, q2, t)
    local dot = q1.x*q2.x + q1.y*q2.y + q1.z*q2.z + q1.w*q2.w
    local q2_sign = dot < 0 and -1 or 1
    
    local nx = q1.x + (q2.x * q2_sign - q1.x) * t
    local ny = q1.y + (q2.y * q2_sign - q1.y) * t
    local nz = q1.z + (q2.z * q2_sign - q1.z) * t
    local nw = q1.w + (q2.w * q2_sign - q1.w) * t
    
    local len = math.sqrt(nx*nx + ny*ny + nz*nz + nw*nw)
    if len < 0.000001 then return {x=0, y=0, z=0, w=1} end
    return { x = nx/len, y = ny/len, z = nz/len, w = nw/len }
end

local function get_quat_angle_deg(q)
    local w = q.w
    if w < 0 then w = -w end
    if w > 1.0 then w = 1.0 end
    return math.deg(math.acos(w)) * 2.0
end

local function quat_mul_vec3(q, v)
    local qv = { x = q.x, y = q.y, z = q.z }
    local uv = {
        x = qv.y * v.z - qv.z * v.y,
        y = qv.z * v.x - qv.x * v.z,
        z = qv.x * v.y - qv.y * v.x
    }
    local uuv = {
        x = qv.y * uv.z - qv.z * uv.y,
        y = qv.z * uv.x - qv.x * uv.z,
        z = qv.x * uv.y - qv.y * uv.x
    }
    return {
        x = v.x + ((uv.x * q.w) + uuv.x) * 2.0,
        y = v.y + ((uv.y * q.w) + uuv.y) * 2.0,
        z = v.z + ((uv.z * q.w) + uuv.z) * 2.0
    }
end

local function apply_joint_offset(transform, joint_name, world_delta)
    local joint = transform:call("getJointByName", joint_name)
    if not joint then return end
    
    local parent = joint:call("get_Parent")
    if not parent then return end
    
    local p_rot = parent:call("get_Rotation")
    if not p_rot then return end
    
    local inv_p_rot = inverse_quat(p_rot)
    local local_delta = quat_mul_vec3(inv_p_rot, world_delta)
    local cur_local = joint:call("get_LocalPosition")
    if not cur_local then return end
    
    joint:call("set_LocalPosition", Vector3f.new(
        cur_local.x + local_delta.x,
        cur_local.y + local_delta.y,
        cur_local.z + local_delta.z
    ))
end

local function apply_joint_rotation(transform, joint_name, world_rot_delta)
    local joint = transform:call("getJointByName", joint_name)
    if not joint then return end
    local j_rot = joint:call("get_Rotation")
    if not j_rot then return end
    local new_rot = quat_mul(world_rot_delta, j_rot)
    joint:call("set_Rotation", Vector4f.new(new_rot.x, new_rot.y, new_rot.z, new_rot.w))
end

re.on_application_entry("LateUpdateBehavior", function()
    if not is_enabled then return end

    local dt = 0.016
    if application and get_delta_time_method then
        local engine_dt = get_delta_time_method:call(application)
        if engine_dt and engine_dt > 0.0 then dt = engine_dt end
    end
    if dt > 0.1 then dt = 0.016 end

    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return end
    local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"), sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    if not scene then return end
    
    local player = scene:call("findGameObject(System.String)", "Player")
    if not player or (pcall(player.call, player, "get_UpdateSelf") and player:call("get_UpdateSelf") == false) then
        player = nil
        for _, name in ipairs({"cp_A000", "cp_A100", "cp_A110"}) do
            local cand = scene:call("findGameObject(System.String)", name)
            if cand then
                local ok, update_self = pcall(cand.call, cand, "get_UpdateSelf")
                if not ok or update_self ~= false then
                    player = cand
                    break
                end
            end
        end
    end
    debug_cached_player = player
    if not player then return end

    -- GUI PAUSE DETECTION
    local is_paused_gui = false
    local gui_mgr = sdk.get_managed_singleton("app.GuiManager") or sdk.get_managed_singleton(sdk.game_namespace("GuiManager"))
    if gui_mgr then
        local pause_menu = gui_mgr:call("get_PauseMenu") or gui_mgr:get_field("<PauseMenu>k__BackingField")
        if pause_menu and pause_menu:call("get_Active") then
            is_paused_gui = true
        else
            local inventory = gui_mgr:call("get_Inventory") or gui_mgr:get_field("<Inventory>k__BackingField")
            if inventory and inventory:call("get_Active") then
                is_paused_gui = true
            end
        end
    end

    if is_paused_gui then
        return
    end

    local pos_setting = player:call("getComponent(System.Type)", sdk.typeof("app.PlayerCameraPositionSetting"))
    is_aiming = false
    local is_first_person = false
    local current_char_key = nil    -- 复用下面的 ctx, 避免之后 get_active_char_key() 再取一次

    local char_mgr = sdk.get_managed_singleton("app.CharacterManager")
    if char_mgr and pos_setting then
        local ok_ctx, ctx = pcall(char_mgr.call, char_mgr, "get_PlayerContextFast")
        if ok_ctx and ctx then
            local ok_vm, view_mode = pcall(ctx.get_field, ctx, "<CurrentViewMode>k__BackingField")
            is_first_person = (ok_vm and tonumber(view_mode) == 1)
            local ok_il, is_leon = pcall(ctx.call, ctx, "get_IsCp_A0Character")
            current_char_key = (ok_il and is_leon == true) and "leon" or "grace"
            
            if is_first_person or allow_third_person then
                local ok_h, is_hold = pcall(pos_setting.get_field, pos_setting, "_IsHold")
                if ok_h and is_hold == true then
                    is_aiming = true
                end
            end
        end
    end

    local cam = sdk.get_primary_camera()
    if not cam then return end
    local wep_go, current_eid = get_active_weapon_transform(scene, player)
    if not wep_go or not current_eid then return end
    debug_tracked_weapon_addr = addr_of(wep_go) or "?"

    if last_eid ~= nil and last_eid ~= current_eid then
        -- Weapon changed! Start a cooldown where aim offset is suspended
        swap_cooldown_end = os.clock() + swap_cooldown_duration
        rot_swap_cooldown_end = os.clock() + rot_swap_cooldown_duration
        current_pos_speed = 0.0
    end
    last_eid = current_eid

    local cam_go = cam:call("get_GameObject")
    if not cam_go then return end
    local cam_xform = cam_go:call("get_Transform")
    if not cam_xform then return end
    local c_rot = cam_xform:call("get_Rotation")
    if not c_rot then return end

    local wep_xform = wep_go:call("get_Transform")
    
    if is_aiming then
        if not wep_xform then
            is_aiming = false
        else
            local wep_go = wep_xform:call("get_GameObject")
            if wep_go then
                local wep_name = string.lower(wep_go:call("get_Name") or "")
                -- Ignore grenades (arm02) and melee weapons (arm03)
                if string.find(wep_name, "^arm02") or string.find(wep_name, "^arm03") then
                    is_aiming = false
                end
            end
        end
    end

    if is_aiming and not was_aiming then
        aiming_start_time = os.clock()
        current_pos_speed = 0.0
    elseif not is_aiming and was_aiming then
        current_pos_speed = 0.0
    end
    was_aiming = is_aiming

    if not cached_body_go then
        if scene then
            for _, name in ipairs({"cp_A000", "cp_A100", "cp_A110"}) do
                local char_go = scene:call("findGameObject(System.String)", name)
                if char_go then
                    local ok, update_self = pcall(char_go.call, char_go, "get_UpdateSelf")
                    if not ok or update_self ~= false then
                        cached_body_go = char_go
                        break
                    end
                end
            end
        end
    else
        -- 简单验证缓存的对象是否仍然存活
        local ok = pcall(cached_body_go.call, cached_body_go, "get_Name")
        if ok then
            local ok2, update_self = pcall(cached_body_go.call, cached_body_go, "get_UpdateSelf")
            if ok2 and update_self == false then
                cached_body_go = nil
            end
        else
            cached_body_go = nil
        end
    end
    
    local body_go = cached_body_go

    local is_flashlight_anim = false
    local is_1040_anim = false
    debug_body_name = "None"
    debug_l5_bank = -1
    debug_l5_mot = -1

    if body_go then
        debug_body_name = body_go:call("get_Name") or "Unknown"
        local motion = body_go:call("getComponent(System.Type)", sdk.typeof("via.motion.Motion"))
        if motion then
            local layer = motion:call("getLayer", 5)
            if layer then
                debug_l5_bank = layer:call("get_MotionBankID") or -1
                debug_l5_mot = layer:call("get_MotionID") or -1
                if debug_l5_bank == 100 and (debug_l5_mot == 308 or debug_l5_mot == 310) then
                    is_flashlight_anim = true
                end
            end
            local layer3 = motion:call("getLayer", 3)
            if layer3 then
                local l3_bank = layer3:call("get_MotionBankID") or -1
                local l3_mot = layer3:call("get_MotionID") or -1
                if l3_bank == 100 and l3_mot == 1040 then
                    is_1040_anim = true
                end
            end
        end
    end

    if is_flashlight_anim then
        if last_flashlight_state == false then
            -- Transitioned from not playing to playing
            if is_aiming then
                flashlight_toggle_cooldown_end = os.clock() + 2.0
            end
        end
        last_flashlight_state = true
    else
        last_flashlight_state = false
    end

    local pos_active = is_aiming and (os.clock() >= swap_cooldown_end)
    local rot_active = is_aiming and auto_rot and (os.clock() >= rot_swap_cooldown_end) and (os.clock() >= aiming_start_time + rot_aim_delay)

    if os.clock() < flashlight_toggle_cooldown_end then
        rot_active = false
    end
    
    if is_1040_anim then
        rot_active = false
    end

    debug_cover_hold = "N/A"
    debug_cover_type = "N/A"
    debug_is_wall_aiming = false

    local is_wall_aiming = false
    if player then
        local hold_driver = player:call("getComponent(System.Type)", sdk.typeof("app.PlayerHoldDriver"))
        if hold_driver then
            local ok, cover_hold = pcall(hold_driver.get_field, hold_driver, "_IsApplyCoverHoldState")
            if ok then
                debug_cover_hold = tostring(cover_hold)
                if cover_hold == true then
                    -- CoverType path: hold_driver._Core (get_Unit()) -> get_CoverType()
                    local cover_type_val = nil
                    local dbg = ""

                    local hd_td = sdk.find_type_definition("app.PlayerHoldDriver")
                    local core_field = hd_td and hd_td:get_field("_Core")
                    if core_field then
                        local ok2, core = pcall(function() return core_field:get_data(hold_driver) end)
                        if ok2 and core then
                            dbg = "Core_OK"
                            -- _Core is app.PlayerHoldBlackboardUnit.Core, get the Unit via get_Unit()
                            local ok3, unit = pcall(core.call, core, "get_Unit")
                            if ok3 and unit then
                                dbg = "Unit_OK"
                                local ok4, ct = pcall(unit.call, unit, "get_CoverType")
                                if ok4 then
                                    cover_type_val = ct
                                    dbg = "CoverType=" .. tostring(ct)
                                else
                                    dbg = "get_CoverType_failed"
                                end
                            else
                                dbg = "get_Unit_failed"
                            end
                        else
                            dbg = "Core_get_data_failed"
                        end
                    else
                        dbg = "_Core_field_not_found"
                    end

                    debug_cover_type = dbg
                    if cover_type_val ~= nil then
                        local ct_num = tonumber(cover_type_val)
                        if ct_num == 1 or tostring(cover_type_val) == "1" then
                            is_wall_aiming = true
                        end
                    end
                end
            else
                debug_cover_hold = "Error"
            end
        end
    end
    debug_is_wall_aiming = is_wall_aiming

    if is_wall_aiming then
        rot_active = false
    end

    local w_rot = wep_xform:call("get_Rotation")
    if c_rot then
        local cx, cy, cz = quat_to_euler(c_rot)
        cam_euler_display = {cx, cy, cz}
    end
    if w_rot then
        local wx, wy, wz = quat_to_euler(w_rot)
        wep_euler_display = {wx, wy, wz}
    end

    if rot_active then
        local target_D = {w=1, x=0, y=0, z=0}
        if w_rot and c_rot then
            local current_offset = quat_mul(inverse_quat(c_rot), w_rot)
            local ox, oy, oz = quat_to_euler(current_offset)
            
            local snap_x = math.floor((ox + 45) / 90) * 90
            local snap_y = math.floor((oy + 45) / 90) * 90
            local snap_z = math.floor((oz + 45) / 90) * 90
            
            auto_detected_offset = {snap_x, snap_y, snap_z}
            
            local fixed_offset = euler_to_quat(math.rad(snap_x), math.rad(snap_y), math.rad(snap_z))
            
            local desired_w_rot = quat_mul(c_rot, fixed_offset)
            target_D = quat_mul(desired_w_rot, inverse_quat(w_rot))
        end
        
        local dynamic_rot_speed = rot_speed_small
        if target_D then
            if prev_target_D.w == 1 and prev_target_D.x == 0 and prev_target_D.y == 0 and prev_target_D.z == 0 then
                prev_target_D = target_D
            end
            
            local delta_q = quat_mul(target_D, inverse_quat(prev_target_D))
            local angular_velocity = get_quat_angle_deg(delta_q) / dt
            
            debug_current_vel = angular_velocity
            
            if angular_velocity >= recoil_vel_max then
                dynamic_rot_speed = rot_speed_large
            elseif angular_velocity > recoil_vel_min then
                local t_lerp = (angular_velocity - recoil_vel_min) / (recoil_vel_max - recoil_vel_min)
                dynamic_rot_speed = rot_speed_small + t_lerp * (rot_speed_large - rot_speed_small)
            end
            
            prev_target_D = target_D
        else
            debug_current_vel = 0.0
            prev_target_D = {x=0, y=0, z=0, w=1}
        end
        debug_current_speed = dynamic_rot_speed

        cur_rot_delta = quat_nlerp(cur_rot_delta, target_D, dynamic_rot_speed * dt)
    else
        cur_rot_delta = quat_nlerp(cur_rot_delta, {w=1, x=0, y=0, z=0}, smooth_speed * dt)
    end

    -- Ramp up the positional transition speed over time
    if current_pos_speed < smooth_speed then
        local accel = pos_speed_ramp_time > 0.001 and (smooth_speed / pos_speed_ramp_time) or 9999.0
        current_pos_speed = current_pos_speed + (accel * dt)
        if current_pos_speed > smooth_speed then
            current_pos_speed = smooth_speed
        end
    end

    -- CameraOffset 联动: 跟随瞄准状态平滑淡入淡出 (和 cur 用同一速度, 取消瞄准时不跳变)
    local camoff_target_blend = (is_aiming and os.clock() >= swap_cooldown_end) and 1.0 or 0.0
    camoff_blend = camoff_blend + (camoff_target_blend - camoff_blend) * current_pos_speed * dt
    if camoff_blend < 0.001 then camoff_blend = 0.0 end

    if pos_active then
        local c_pos = cam_xform:call("get_Position")
        local w_pos = wep_xform:call("get_Position")

        if not c_pos or not w_pos then return end

        local predicted_w_pos = w_pos
        if math.abs(cur_rot_delta.x) > 0.001 or math.abs(cur_rot_delta.y) > 0.001 or math.abs(cur_rot_delta.z) > 0.001 then
            local player_xform = player:call("get_Transform")
            local r_clav = player_xform and player_xform:call("getJointByName", "R_Arm_Clavicle")
            if r_clav then
                local clav_pos = r_clav:call("get_Position")
                if clav_pos then
                    local w_rel_clav = { x = w_pos.x - clav_pos.x, y = w_pos.y - clav_pos.y, z = w_pos.z - clav_pos.z }
                    local w_rel_clav_rot = quat_mul_vec3(cur_rot_delta, w_rel_clav)
                    predicted_w_pos = {
                        x = clav_pos.x + w_rel_clav_rot.x,
                        y = clav_pos.y + w_rel_clav_rot.y,
                        z = clav_pos.z + w_rel_clav_rot.z
                    }
                end
            end
        end

        -- X offset is relative to the actual Camera (to ensure crosshair alignment)
        local w_rel_cam = {
            x = predicted_w_pos.x - c_pos.x,
            y = predicted_w_pos.y - c_pos.y,
            z = predicted_w_pos.z - c_pos.z
        }
        local c_rot_inv = inverse_quat(c_rot)
        local w_local_cam = quat_mul_vec3(c_rot_inv, w_rel_cam)

        -- FOV-based Screen Placement
        local fov = 46.0
        
        -- Reflectively find the correct FOV accessor (method or field) just once
        if _cached_fov_accessor == nil then
            _cached_fov_accessor = "NONE"
            local t = cam:get_type_definition()
            -- Try methods
            for _, m in ipairs(t:get_methods()) do
                local name = m:get_name()
                if (name:find("Fov") or name:find("FOV")) and name:find("get") then
                    _cached_fov_accessor = { type = "method", name = name }
                    break
                end
            end
            -- Try fields if no method
            if _cached_fov_accessor == "NONE" then
                for _, f in ipairs(t:get_fields()) do
                    local name = f:get_name()
                    if name == "FOV" or name == "Fov" or name == "vFOV" then
                        _cached_fov_accessor = { type = "field", name = name }
                        break
                    end
                end
            end
        end
        
        -- Retrieve FOV
        if type(_cached_fov_accessor) == "table" then
            local ok_fov, val
            if _cached_fov_accessor.type == "method" then
                ok_fov, val = pcall(cam.call, cam, _cached_fov_accessor.name)
            else
                ok_fov, val = pcall(cam.get_field, cam, _cached_fov_accessor.name)
            end
            
            if ok_fov and type(val) == "number" then 
                fov = val
                -- RE Engine usually returns FOV in degrees, but if it's exceptionally small, it's radians
                if fov < 5.0 then fov = math.deg(fov) end
            end
        end

        current_fov_display = fov
        
        -- Calculate FOV scale relative to the base 46 FOV
        local base_fov = 46.0
        local fov_scale = math.tan(math.rad(fov) / 2.0) / math.tan(math.rad(base_fov) / 2.0)
        
        -- Handle per-weapon offsets
        local current_target_x = default_target_x
        local current_target_y = default_target_y
        local current_target_z = default_target_z
        
        if last_eid then
            local category_key = string.sub(last_eid, 1, 5)
            if weapon_specific_offsets[last_eid] then
                current_target_y = weapon_specific_offsets[last_eid].target_y
                current_target_z = weapon_specific_offsets[last_eid].target_z
            elseif weapon_category_offsets[category_key] then
                current_target_y = weapon_category_offsets[category_key].target_y
                current_target_z = weapon_category_offsets[category_key].target_z
            end
        end

        local scaled_target_x = current_target_x * fov_scale
        local scaled_target_y = current_target_y * fov_scale

        local desired_z = w_local_cam.z
        if auto_z then 
            desired_z = current_target_z / fov_scale 
        end
        if desired_z > -0.05 then
            desired_z = -0.05
        end

        local raw_to_y = w_local_cam.y - scaled_target_y
        local raw_to_z = w_local_cam.z - desired_z
        
        -- Instant snap if UI slider changed
        if math.abs(current_target_y - last_target_y) > 0.0001 then
            aim_settled_to_y = raw_to_y
            last_target_y = current_target_y
        end
        if math.abs(current_target_z - last_target_z) > 0.0001 then
            aim_settled_to_z = raw_to_z
            last_target_z = current_target_z
        end
        
        local time_aiming = os.clock() - aiming_start_time
        local adapt_speed_y = 15.0
        local adapt_speed_z = 15.0
        if time_aiming > 0.5 then
            if raw_to_y < aim_settled_to_y then
                adapt_speed_y = 15.0 -- Weapon dropped (e.g. shoulder drops). Track fast to cancel it.
            else
                adapt_speed_y = 0.5 -- Weapon jumped up. Track slow to let it play freely.
            end
            if raw_to_z < aim_settled_to_z then
                adapt_speed_z = 15.0 -- Weapon pushed back toward cam. Track fast.
            else
                adapt_speed_z = 0.5  -- Weapon kicked forward. Track slow to let recoil play.
            end
        end
        aim_settled_to_y = aim_settled_to_y + (raw_to_y - aim_settled_to_y) * adapt_speed_y * dt
        aim_settled_to_z = aim_settled_to_z + (raw_to_z - aim_settled_to_z) * adapt_speed_z * dt

        local to_x = auto_x and (w_local_cam.x - scaled_target_x) or 0.0
        local to_y = auto_y and aim_settled_to_y or 0.0
        local to_z = auto_z and aim_settled_to_z or 0.0

        -- Smooth interpolation
        cur_x = cur_x + (to_x - cur_x) * current_pos_speed * dt
        cur_y = cur_y + (to_y - cur_y) * current_pos_speed * dt
        cur_z = cur_z + (to_z - cur_z) * current_pos_speed * dt
    else
        cur_x = cur_x + (0 - cur_x) * current_pos_speed * dt
        cur_y = cur_y + (0 - cur_y) * current_pos_speed * dt
        cur_z = cur_z + (0 - cur_z) * current_pos_speed * dt
    end

    if not pos_active and not rot_active then
        -- Stop updating if we are virtually back to normal
        if math.abs(cur_x) < 0.001 and math.abs(cur_y) < 0.001 and math.abs(cur_z) < 0.001 and
           math.abs(cur_rot_delta.x) < 0.001 and math.abs(cur_rot_delta.y) < 0.001 and math.abs(cur_rot_delta.z) < 0.001
           and camoff_blend < 0.001 then
            cur_x, cur_y, cur_z = 0, 0, 0
            cur_rot_delta = {w=1, x=0, y=0, z=0}
            camoff_blend = 0.0
            return
        end
    end

    -- The required offset to the arms is the INVERSE of the camera offset
    -- 叠加 CameraOffset json 里对应角色的位移 (* camoff_blend 跟随瞄准淡入淡出)
    local arm_local = { x = -cur_x, y = -cur_y, z = -cur_z }
    local world_extra = { x = 0, y = 0, z = 0 }
    local camoff_char = current_char_key
    if camoff_char and camoff_blend > 0.001 then
        local co = get_camoff(camoff_char)
        if co then
            local fmul = is_first_person and 2.0 or 1.0
            local ox = (tonumber(co.offset_x) or 0) * camoff_blend * fmul
            local oy = (tonumber(co.offset_y) or 0) * camoff_blend * fmul
            local oz = (tonumber(co.offset_z) or 0) * camoff_blend * fmul
            if co.space == "world" then
                world_extra.x = ox; world_extra.y = oy; world_extra.z = oz
            else
                arm_local.x = arm_local.x + ox
                arm_local.y = arm_local.y + oy
                arm_local.z = arm_local.z + oz
            end
        end
    end
    local world_offset = quat_mul_vec3(c_rot, arm_local)
    world_offset.x = world_offset.x + world_extra.x
    world_offset.y = world_offset.y + world_extra.y
    world_offset.z = world_offset.z + world_extra.z

    local player_xform = player:call("get_Transform")
    if player_xform then
        -- DualWield interop: while its draw/holster animation drives
        -- L_Arm_Clavicle (local rotation writes), skip our world-rotation write
        -- on that bone -- the world read/write pair would clobber the anim pose
        -- every frame. Position offset stays applied (smaller resume pop).
        local dw_clav_anim = false
        if _G.DualWieldIsClavicleAnimating then
            local ok, v = pcall(_G.DualWieldIsClavicleAnimating)
            if ok then dw_clav_anim = (v == true) end
        end

        apply_joint_rotation(player_xform, "R_Arm_Clavicle", cur_rot_delta)
        if not dw_clav_anim then
            apply_joint_rotation(player_xform, "L_Arm_Clavicle", cur_rot_delta)
        end

        apply_joint_offset(player_xform, "R_Arm_Clavicle", world_offset)
        apply_joint_offset(player_xform, "L_Arm_Clavicle", world_offset)
    end
end)

local reticle_names = {
    ["ReticleGUI"] = true,
    ["CH8ReticleGUI"] = true,
    ["CH9ReticleGUI"] = true,
    ["GUIReticle"] = true,
    ["GUI_Reticle"] = true,
    ["Gui_ui2020"] = true
}

re.on_pre_gui_draw_element(function(element, context)
    if not hide_crosshair then return true end

    local game_object = element:call("get_GameObject")
    if game_object == nil then return true end

    local name = game_object:call("get_Name")
    if reticle_names[name] then
        -- Return false to prevent the crosshair from being drawn while aiming
        return false
    end

    return true
end)

re.on_draw_ui(function()
    if imgui.collapsing_header("Dynamic Auto-Centering Aim") then
        local changed, val = imgui.checkbox("Enable Dynamic Aim Fix", is_enabled)
        if changed then is_enabled = val end

        imgui.text("Status: " .. (is_aiming and "AIMING" or "IDLE"))
        imgui.text(string.format("Tracking weapon: %s @ %s%s",
            last_eid or "?",
            debug_tracked_weapon_addr or "?",
            (_G.DualWieldActive and " [DualWield ON]" or "")))
        imgui.text(string.format("Current Native FOV: %.2f", current_fov_display))

        imgui.separator()
        imgui.text("Settings:")
        
        local c3, v3 = imgui.checkbox("Allow in Third Person (Funny Glitch)", allow_third_person)
        if c3 then allow_third_person = v3 end

        local hc, hv = imgui.checkbox("Hide Crosshair (Iron Sights)", hide_crosshair)
        if hc then hide_crosshair = hv end

        local current_weapon_key = "Default"
        local current_x = default_target_x
        local current_y = default_target_y
        local current_z = default_target_z
        
        local is_specific = false
        local is_category = false
        local category_key = nil
        
        if last_eid then
            category_key = string.sub(last_eid, 1, 5)
            if weapon_specific_offsets[last_eid] then
                current_weapon_key = last_eid
                current_y = weapon_specific_offsets[last_eid].target_y
                current_z = weapon_specific_offsets[last_eid].target_z
                is_specific = true
            elseif weapon_category_offsets[category_key] then
                current_weapon_key = "Category " .. category_key
                current_y = weapon_category_offsets[category_key].target_y
                current_z = weapon_category_offsets[category_key].target_z
                is_category = true
            end
        end

        local cx, vx = imgui.checkbox("Enable X Alignment (Horizontal)", auto_x)
        if cx then auto_x = vx end
        if auto_x then
            local px, p_vx = imgui.slider_float("  Target X (Right Offset)", current_x, -0.5, 0.5)
            if px then default_target_x = p_vx end
        end

        local cy, vy = imgui.checkbox("Enable Y Alignment (Vertical)", auto_y)
        if cy then auto_y = vy end
        if auto_y then
            local py, p_vy = imgui.slider_float(string.format("  Target Y (%s)", current_weapon_key), current_y, -0.5, 0.5)
            if py then 
                if is_specific then
                    weapon_specific_offsets[last_eid].target_y = p_vy
                elseif is_category then
                    weapon_category_offsets[category_key].target_y = p_vy
                else
                    default_target_y = p_vy
                end
            end
        end

        local cz, vz = imgui.checkbox("Auto-Align Z (Override Distance)", auto_z)
        if cz then auto_z = vz end
        if auto_z then
            local tz, t_vz = imgui.slider_float(string.format("  Target Z (%s)", current_weapon_key), current_z, -1.5, 1.0)
            if tz then 
                if is_specific then
                    weapon_specific_offsets[last_eid].target_z = t_vz
                elseif is_category then
                    weapon_category_offsets[category_key].target_z = t_vz
                else
                    default_target_z = t_vz
                end
            end
        end

        local cr, vr = imgui.checkbox("Enable Rotation Alignment (Angle)", auto_rot)
        if cr then auto_rot = vr end
        -- if auto_rot then
        --     local rd, r_vd = imgui.slider_float("  Rotation Aim Delay (s)", rot_aim_delay, 0.0, 1.0)
        --     if rd then rot_aim_delay = r_vd end
        --     if imgui.is_item_hovered() then
        --         imgui.set_tooltip("Delays rotation alignment upon aiming to prevent twisting during the transition.")
        --     end
        -- end

        -- local cs, vs2 = imgui.slider_float("Target Positional Speed", smooth_speed, 1.0, 50.0)
        -- if cs then smooth_speed = vs2 end
        
        -- local ca, va = imgui.slider_float("Speed Ramp Time (s)", pos_speed_ramp_time, 0.0, 5.0)
        -- if ca then pos_speed_ramp_time = va end

        -- imgui.separator()
        -- imgui.text("Dynamic Recoil Settings:")
        
        -- local c1, v1 = imgui.slider_float("Speed (Small Angle)", rot_speed_small, 0.0, 20.0)
        -- if c1 then rot_speed_small = v1 end
        
        -- local c2, v2 = imgui.slider_float("Speed (Large Angle)", rot_speed_large, 0.0, 20.0)
        -- if c2 then rot_speed_large = v2 end
        
        -- local c3, v3 = imgui.slider_float("Min Velocity (Fast)", recoil_vel_min, 0.0, 500.0)
        -- if c3 then recoil_vel_min = v3 end
        
        -- local c4, v4 = imgui.slider_float("Max Velocity (Slow)", recoil_vel_max, 0.0, 500.0)
        -- if c4 then recoil_vel_max = v4 end
        
        -- imgui.text(string.format("Current Vel: %.2f deg/s", debug_current_vel))
        -- imgui.text(string.format("Current Rot Speed: %.2f", debug_current_speed))

        -- imgui.separator()
        -- imgui.text("Wall Aiming Debug:")
        -- imgui.text("Cover Hold State: " .. debug_cover_hold)
        -- imgui.text("Cover Type: " .. debug_cover_type)
        -- imgui.text("Is Wall Aiming Detected: " .. tostring(debug_is_wall_aiming))
        
        -- imgui.separator()
        -- imgui.text("Flashlight Debug:")
        -- imgui.text("Body Object: " .. debug_body_name)
        -- imgui.text(string.format("Layer 5 -> Bank: %d, Mot: %d", debug_l5_bank, debug_l5_mot))
        -- imgui.text("Flashlight Anim Playing: " .. tostring(last_flashlight_state))
        -- local remain = flashlight_toggle_cooldown_end - os.clock()
        -- if remain > 0 then
        --     imgui.text(string.format("Rotation Cooldown Active: %.2fs remaining", remain))
        -- else
        --     imgui.text("Rotation Cooldown Active: NO")
        -- end
        
        -- if auto_rot then
        --     imgui.text_colored(string.format("Auto-Snapped Model Axes: P %d, Y %d, R %d", auto_detected_offset[1], auto_detected_offset[2], auto_detected_offset[3]), 0xFF00FFFF)
        -- end
        
        -- imgui.spacing()
        -- imgui.text(string.format("Camera Angle: Pitch %.1f, Yaw %.1f, Roll %.1f", cam_euler_display[1], cam_euler_display[2], cam_euler_display[3]))
        -- imgui.text(string.format("Weapon Angle: Pitch %.1f, Yaw %.1f, Roll %.1f", wep_euler_display[1], wep_euler_display[2], wep_euler_display[3]))

        -- local ts, vs = imgui.slider_float("Positional Swap Cooldown (s)", swap_cooldown_duration, 0.0, 5.0)
        -- if ts then swap_cooldown_duration = vs end

        -- local rts, rvs = imgui.slider_float("Rotation Swap Cooldown (s)", rot_swap_cooldown_duration, 0.0, 5.0)
        -- if rts then rot_swap_cooldown_duration = rvs end

        -- local rtd, rvtd = imgui.slider_float("Rotation Aim Delay (s)", rot_aim_delay, 0.0, 2.0)
        -- if rtd then rot_aim_delay = rvtd end
        -- if imgui.is_item_hovered() then
        --     imgui.set_tooltip("Delays rotation alignment upon aiming to prevent twisting during the transition.")
        -- end

        -- local cs, vs2 = imgui.slider_float("Positional Transition Speed", smooth_speed, 1.0, 30.0)
        -- if cs then smooth_speed = vs2 end

        -- local crs, vrs = imgui.slider_float("Rotation Stiffness", rot_smooth_speed, 0.1, 30.0)
        -- if crs then rot_smooth_speed = vrs end
        -- if imgui.is_item_hovered() then
        --     imgui.set_tooltip("Lower values preserve natural weapon sway & recoil. Higher values lock it rigidly to the camera.")
        -- end

        -- imgui.separator()
        -- if imgui.tree_node("Advanced Debugger (Live State Viewer)") then
        --     if debug_cached_player then
        --         local function draw_debug_component(comp_name)
        --             if imgui.tree_node(comp_name) then
        --                 local comp = debug_cached_player:call("getComponent(System.Type)", sdk.typeof(comp_name))
        --                 if comp then
        --                     local t = comp:get_type_definition()
        --                     for _, f in ipairs(t:get_fields()) do
        --                         if f:get_type():get_full_name() == "System.Boolean" then
        --                             local name = f:get_name()
        --                             local ok, val = pcall(comp.get_field, comp, name)
        --                             if ok then
        --                                 if val == true then
        --                                     imgui.text_colored(name .. ": true", 0xFF00FF00)
        --                                 else
        --                                     imgui.text(name .. ": false")
        --                                 end
        --                             end
        --                         end
        --                     end
        --                     for _, m in ipairs(t:get_methods()) do
        --                         local name = m:get_name()
        --                         if (name:find("get_Is") or name:find("get_is")) and m:get_return_type():get_full_name() == "System.Boolean" and m:get_num_params() == 0 then
        --                             local ok, val = pcall(comp.call, comp, name)
        --                             if ok then
        --                                 if val == true then
        --                                     imgui.text_colored(name .. "(): true", 0xFF00FF00)
        --                                 else
        --                                     imgui.text(name .. "(): false")
        --                                 end
        --                             end
        --                         end
        --                     end
        --                 else
        --                     imgui.text_colored("Component not found on Player", 0xFF0000FF)
        --                 end
        --                 imgui.tree_pop()
        --             end
        --         end

        --         draw_debug_component("app.PlayerCameraPositionSetting")
        --         draw_debug_component("app.PlayerCondition")
        --         draw_debug_component("app.CharacterStatus")
        --         draw_debug_component("app.PlayerStatus")
        --         draw_debug_component("app.PlayerGunState")
        --     else
        --         imgui.text("Player not found in scene.")
        --     end
        --     imgui.tree_pop()
        -- end
    end
end)

-- re.on_draw_ui(function()
--     if not imgui.collapsing_header("HoldDriver Method Dumper") then return end
--     if imgui.button("Dump PlayerHoldDriver Methods/Fields to File") then
--         local lines = {}

--         local function dump_type(type_name)
--             local td = sdk.find_type_definition(type_name)
--             if not td then
--                 table.insert(lines, "=== " .. type_name .. ": NOT FOUND ===")
--                 return
--             end
--             table.insert(lines, "\n=== " .. type_name .. " Methods ===")
--             for _, m in ipairs(td:get_methods()) do
--                 local ret_type = m:get_return_type()
--                 local ret_name = ret_type and ret_type:get_full_name() or "?"
--                 table.insert(lines, string.format("  [M] %s -> %s (params: %d)", m:get_name(), ret_name, m:get_num_params()))
--             end
--             table.insert(lines, "\n=== " .. type_name .. " Fields ===")
--             for _, f in ipairs(td:get_fields()) do
--                 local ft = f:get_type()
--                 local ft_name = ft and ft:get_full_name() or "?"
--                 local static = f:is_static() and "[S]" or "   "
--                 table.insert(lines, string.format("  %s [F] %s : %s", static, f:get_name(), ft_name))
--             end
--         end

--         dump_type("app.PlayerHoldDriver")
--         dump_type("app.PlayerHoldBlackboardUnit.Core")
--         dump_type("app.PlayerHoldBlackboardUnit")

--         local file = io.open("reframework/data/hold_driver_methods.txt", "w")
--         if file then
--             file:write(table.concat(lines, "\n"))
--             file:close()
--         end
--     end
-- end)
