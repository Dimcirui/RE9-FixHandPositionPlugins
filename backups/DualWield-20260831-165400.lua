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
    alternating_fire = true,
    play_draw_anim        = true,
    draw_anim_speed       = 1.5,
    draw_blend_in         = 0.25,
    draw_blend_out        = 0.35,
    holster_blend_in      = 0.0,
    holster_blend_out     = 0.35,
    reload_blend_out      = 0.35,
    clavicle_motion_scale = 0.35,
    weapon_show_frame     = 20,
    
    -- Ammo & Fire Rate Settings
    custom_ammo_input       = 30,
    dw_double_fire_rate     = true,
    dw_fire_rate_multiplier = 2.0,
    custom_fire_rate        = false,
    shot_interval           = 0.08,
    force_full_auto         = false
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
    
    -- Draw / Holster Animation State
    draw_anim = nil,
    is_playing_draw_anim = false,
    draw_anim_start_time = 0,
    draw_initial_rot = {},
    
    is_playing_holster_anim = false,
    holster_anim_start_time = 0,
    holster_initial_rot = {},
    
    is_reloading = false,
    reload_blend_start_time = 0,
    reload_end_rot = nil,
    
    is_rapid_fire = false,
    
    -- Custom Ammo Tracking
    custom_ammo_count = nil,
    custom_ammo_active = false,
    
    -- Vanilla Rate of Fire Cache
    vanilla_shot_interval = nil,
    vanilla_shot_type = nil,
    vanilla_captured = false,
    
    -- Recoil Tracking
    r_upper_last_anim_r = nil,
    r_upper_last_target_r = nil,
    
    fire_count = 0,
    is_left_turn = false
}

-- Forward declarations
local ensure_player
local get_motion_layers
local is_player_reloading
local is_player_rapid_firing
local apply_fire_rate_now
local apply_fire_rate_to_all
local get_effective_fire_settings
local get_weapon_vanilla_interval
local apply_catalog_fire_rates
local find_all_catalogs
local set_gun_loaded_ammo_raw
local set_gun_loaded_ammo
local get_gun_loaded_ammo_info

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
    if now - last_fire_time < 0.03 then return end
    last_fire_time = now
    
    -- Check if currently in rapid-fire motion (L3 B100 M1040)
    local is_rapid = is_player_rapid_firing and is_player_rapid_firing(ensure_player())
    state.is_rapid_fire = is_rapid
    
    if is_rapid then
        -- 【速射状态 (L3 B100 M1040)】：强制仅右手开枪，左手枪不开火，不参与交替轮换
        state.is_left_turn = false
        state.right_shot_time = now
        state.left_shot_time = 0
        return
    end
    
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
        
        local consume_method = pe_type:get_method("consumeLoading(System.Int32)") or pe_type:get_method("consumeLoading")
        if consume_method then
            sdk.hook(consume_method,
                function(args)
                    if state.custom_ammo_active and state.custom_ammo_count and state.custom_ammo_count > 0 then
                        state.custom_ammo_count = state.custom_ammo_count - 1
                        if set_gun_loaded_ammo_raw then
                            set_gun_loaded_ammo_raw(state.custom_ammo_count)
                        end
                        if state.custom_ammo_count <= 0 then
                            state.custom_ammo_active = false
                        end
                        return sdk.PreHookResult.SKIP_ORIGINAL
                    end
                    return sdk.PreHookResult.CALL_ORIGINAL
                end,
                function(retval) return retval end
            )
        end
        
        local get_ammo_count = pe_type:get_method("getLoadedAmmoCount()") or pe_type:get_method("getLoadedAmmoCount")
        if get_ammo_count then
            sdk.hook(get_ammo_count,
                function(args) return sdk.PreHookResult.CALL_ORIGINAL end,
                function(retval)
                    if state.custom_ammo_active and state.custom_ammo_count ~= nil then
                        return sdk.to_ptr(state.custom_ammo_count)
                    end
                    return retval
                end
            )
        end
        
        local get_ammo_cap = pe_type:get_method("getLoadedAmmoCapacity()") or pe_type:get_method("getLoadedAmmoCapacity")
        if get_ammo_cap then
            sdk.hook(get_ammo_cap,
                function(args) return sdk.PreHookResult.CALL_ORIGINAL end,
                function(retval)
                    if state.custom_ammo_active and state.custom_ammo_count ~= nil then
                        local orig_cap = sdk.to_int64(retval) or 15
                        return sdk.to_ptr(math.max(state.custom_ammo_count, orig_cap))
                    end
                    return retval
                end
            )
        end
        
        local setup_method = pe_type:get_method("setupWeaponEquipParam(app.Arms, System.Boolean)") or pe_type:get_method("setupWeaponEquipParam")
        if setup_method then
            sdk.hook(setup_method,
                function(args)
                    thread.get_hook_storage().this_pe = sdk.to_managed_object(args[2])
                    return sdk.PreHookResult.CALL_ORIGINAL
                end,
                function(retval)
                    local pe = thread.get_hook_storage().this_pe
                    if pe then
                        -- Capture baseline ONLY when dual wield and custom fire rate are NOT active!
                        if not state.is_dw_toggled and not cfg.custom_fire_rate then
                            local vi = pe:get_field("_ShotInterval")
                            local vt = pe:get_field("_EquipShotType")
                            if vi and vi > 0.001 then
                                state.current_vanilla_shot_interval = vi
                                state.current_vanilla_shot_type = vt or 0
                            end
                        end
                        
                        if apply_fire_rate_now then
                            apply_fire_rate_now(pe)
                        end
                    end
                    return retval
                end
            )
        end
    end
end)

pcall(function()
    local cis_type = sdk.find_type_definition("app.Inventory.ContainItemState")
    if cis_type then
        local get_stock = cis_type:get_method("get_Stock()") or cis_type:get_method("get_Stock")
        if get_stock then
            sdk.hook(get_stock,
                function(args) return sdk.PreHookResult.CALL_ORIGINAL end,
                function(retval)
                    if state.custom_ammo_active and state.custom_ammo_count ~= nil then
                        return sdk.to_ptr(state.custom_ammo_count)
                    end
                    return retval
                end
            )
        end
    end
end)

-- Math & Quaternion Helpers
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
    if t <= 0.0 then return q1 end
    if t >= 1.0 then return q2 end
    
    local dot = q1.x*q2.x + q1.y*q2.y + q1.z*q2.z + q1.w*q2.w
    local q2x, q2y, q2z, q2w = q2.x, q2.y, q2.z, q2.w
    
    -- Pick the shortest path on the 4D sphere (prevents 360-degree rotation flips)
    if dot < 0.0 then
        dot = -dot
        q2x, q2y, q2z, q2w = -q2x, -q2y, -q2z, -q2w
    end
    
    if dot > 0.9995 then
        local rx = q1.x + t * (q2x - q1.x)
        local ry = q1.y + t * (q2y - q1.y)
        local rz = q1.z + t * (q2z - q1.z)
        local rw = q1.w + t * (q2w - q1.w)
        local len = math.sqrt(rx*rx + ry*ry + rz*rz + rw*rw)
        if len > 0 then
            return {x = rx/len, y = ry/len, z = rz/len, w = rw/len}
        end
        return q1
    end
    
    dot = math.max(-1.0, math.min(1.0, dot))
    local theta_0 = math.acos(dot)
    local theta = theta_0 * t
    local sin_theta = math.sin(theta)
    local sin_theta_0 = math.sin(theta_0)
    
    local s0 = math.cos(theta) - dot * sin_theta / sin_theta_0
    local s1 = sin_theta / sin_theta_0
    
    return {
        x = s0 * q1.x + s1 * q2x,
        y = s0 * q1.y + s1 * q2y,
        z = s0 * q1.z + s1 * q2z,
        w = s0 * q1.w + s1 * q2w
    }
end

local function smooth_ease(t)
    if t <= 0.0 then return 0.0 end
    if t >= 1.0 then return 1.0 end
    return (1.0 - math.cos(t * math.pi)) * 0.5
end

local function load_draw_anim()
    if state.draw_anim then return state.draw_anim end
    local data = json.load_file("dual_wield_draw_anim.json")
    if not data or not data.frames or #data.frames == 0 then
        data = json.load_file("reframework/data/dual_wield_draw_anim.json")
    end
    if data and data.frames and #data.frames > 0 then
        for _, fr in ipairs(data.frames) do
            local rot = {}
            for name, q in pairs(fr.rot or {}) do
                rot[name] = { x = q[1] or q.x, y = q[2] or q.y, z = q[3] or q.z, w = q[4] or q.w }
            end
            fr.rot = rot
        end
        state.draw_anim = data
        log.info(string.format("[DualWield] Loaded draw animation (%d frames).", #data.frames))
        return data
    end
    return nil
end

local function sample_draw_anim(t)
    local anim = state.draw_anim or load_draw_anim()
    if not anim or not anim.frames or #anim.frames == 0 then return nil end
    local fr = anim.frames
    local n = #fr
    if t <= fr[1].t then return fr[1].rot end
    if t >= fr[n].t then return fr[n].rot end
    for i = 1, n - 1 do
        if t >= fr[i].t and t <= fr[i + 1].t then
            local span = fr[i + 1].t - fr[i].t
            local f = span > 1e-6 and (t - fr[i].t) / span or 0
            local out = {}
            for name, qa in pairs(fr[i].rot) do
                local qb = fr[i + 1].rot[name]
                if qb then
                    out[name] = quat_slerp(qa, qb, f)
                else
                    out[name] = qa
                end
            end
            return out
        end
    end
    return fr[n].rot
end

local function start_draw_animation()
    state.is_playing_draw_anim = true
    state.is_playing_holster_anim = false
    state.draw_anim_start_time = os.clock()
    state.draw_initial_rot = {}
    
    local pt = state.player_go and state.player_go:call("get_Transform")
    if pt then
        local anim = state.draw_anim or load_draw_anim()
        local bones = (anim and anim.bones) or {
            "L_Arm_Clavicle", "L_Arm_Upper", "L_Arm_Lower", "L_Arm_Hand", "L_Hand_Palm",
            "L_Hand_ThumbF_1", "L_Hand_ThumbF_2", "L_Hand_ThumbF_3",
            "L_Hand_IndexF_1", "L_Hand_IndexF_2", "L_Hand_IndexF_3",
            "L_Hand_MiddleF_1", "L_Hand_MiddleF_2", "L_Hand_MiddleF_3",
            "L_Hand_RingF_1", "L_Hand_RingF_2", "L_Hand_RingF_3",
            "L_Hand_PinkyF_1", "L_Hand_PinkyF_2", "L_Hand_PinkyF_3"
        }
        for _, bname in ipairs(bones) do
            local bone = pt:call("getJointByName(System.String)", bname)
            if bone then
                local q = bone:call("get_LocalRotation")
                if q then
                    state.draw_initial_rot[bname] = {x=q.x, y=q.y, z=q.z, w=q.w}
                end
            end
        end
    end
end

local function start_holster_animation()
    if state.is_playing_holster_anim then return end
    state.is_playing_holster_anim = true
    state.is_playing_draw_anim = false
    state.holster_anim_start_time = os.clock()
    state.holster_initial_rot = {}
    
    local pt = state.player_go and state.player_go:call("get_Transform")
    if pt then
        local anim = state.draw_anim or load_draw_anim()
        local bones = (anim and anim.bones) or {
            "L_Arm_Clavicle", "L_Arm_Upper", "L_Arm_Lower", "L_Arm_Hand", "L_Hand_Palm",
            "L_Hand_ThumbF_1", "L_Hand_ThumbF_2", "L_Hand_ThumbF_3",
            "L_Hand_IndexF_1", "L_Hand_IndexF_2", "L_Hand_IndexF_3",
            "L_Hand_MiddleF_1", "L_Hand_MiddleF_2", "L_Hand_MiddleF_3",
            "L_Hand_RingF_1", "L_Hand_RingF_2", "L_Hand_RingF_3",
            "L_Hand_PinkyF_1", "L_Hand_PinkyF_2", "L_Hand_PinkyF_3"
        }
        for _, bname in ipairs(bones) do
            local bone = pt:call("getJointByName(System.String)", bname)
            if bone then
                local q = bone:call("get_LocalRotation")
                if q then
                    state.holster_initial_rot[bname] = {x=q.x, y=q.y, z=q.z, w=q.w}
                end
            end
        end
    end
end

local last_toggle_time = 0
local function check_toggle()
    if not kb_singleton or not toggle_key_val then return false end
    local dev = sdk.call_native_func(kb_singleton, kb_typedef, "get_Device")
    if not dev then return false end
    local ok, is_down = pcall(dev.call, dev, "isDown", toggle_key_val)
    if ok then
        local now = os.clock()
        if is_down then
            if not state.was_key_down and (now - last_toggle_time >= 0.35) then
                last_toggle_time = now
                if not state.is_dw_toggled then
                    state.is_dw_toggled = true
                    state.is_playing_holster_anim = false
                    if cfg.play_draw_anim then
                        start_draw_animation()
                    else
                        state.is_playing_draw_anim = false
                    end
                    apply_fire_rate_now()
                    log.info("[DualWield] Toggled state: ON")
                else
                    state.is_dw_toggled = false
                    state.is_playing_draw_anim = false
                    if cfg.play_draw_anim then
                        start_holster_animation()
                    else
                        state.is_playing_holster_anim = false
                        if state.left_wep_go then
                            pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
                        end
                    end
                    apply_fire_rate_now()
                    log.info("[DualWield] Toggled state: OFF (Holstering)")
                end
            end
            state.was_key_down = true
        else
            state.was_key_down = false
        end
    end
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

local function set_position_from_table(bone, tp)
    if bone and tp then
        local p = bone:call("get_LocalPosition")
        if p then
            p.x, p.y, p.z = tp.x, tp.y, tp.z
            bone:call("set_LocalPosition", p)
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

ensure_player = function()
    if state.player_go then
        local ok_v, v = pcall(state.player_go.call, state.player_go, "get_Valid")
        if ok_v and v then
            local ok_d, d = pcall(state.player_go.call, state.player_go, "get_DrawSelf")
            if ok_d and d then return state.player_go end
        end
    end
    
    local cm = sdk.get_managed_singleton("app.CharacterManager")
    if cm then
        local ok, ctx = pcall(cm.call, cm, "getPlayerContextRef")
        if ok and ctx then
            local ok_go, go = pcall(ctx.call, ctx, "get_GameObject")
            if ok_go and go then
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
    end
    
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    local scene = sdk.call_native_func(sm, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    if not scene then return nil end
    
    local target_names = {"cp_A000", "Player", "ch0100", "cp_A100", "ch0200", "cp_A110", "ch01", "ch02"}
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

local function disable_left_hand_ik(player_go)
    if not player_go then return end
    
    -- 1. Disable AnimLHandAdjustIK in AnimationControllerBehavior
    pcall(function()
        local acb = player_go:call("getComponent(System.Type)", sdk.typeof("anim.AnimationControllerBehavior"))
        if acb then
            local type_acb = sdk.find_type_definition("anim.AnimationControllerBehavior")
            local field_ac = type_acb and type_acb:get_field("AnimationController")
            if field_ac then
                local ac = field_ac:get_data(acb)
                if ac then
                    local type_ac = sdk.find_type_definition("anim.AnimationController")
                    local field_ab = type_ac and type_ac:get_field("AnimationBases")
                    if field_ab then
                        local ab = field_ab:get_data(ac)
                        if ab then
                            local count = ab:call("get_Count") or 0
                            for i = 0, count - 1 do
                                local item = ab:call("get_Item(System.Int32)", i)
                                if item then
                                    local td = item:get_type_definition()
                                    if td and td:get_full_name() == "anim.AnimLHandAdjustIK" then
                                        pcall(function()
                                            item:write_qword(16, 0) -- Enable = 0
                                            item:write_qword(24, 1) -- Disable = 1
                                        end)
                                        local field_mbr = td:get_field("MulBlendRate")
                                        if field_mbr then
                                            local mbr = field_mbr:get_data(item)
                                            if mbr then
                                                pcall(mbr.write_float, mbr, 0x10, 0.0)
                                                pcall(mbr.write_float, mbr, 0x14, 0.0)
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end)
    
    -- 2. Disable PlayerGripHandOverWriteDriver
    pcall(function()
        local grip = player_go:call("getComponent(System.Type)", sdk.typeof("app.PlayerGripHandOverWriteDriver"))
        if grip then
            grip:call("requestLeftHandOff(System.Boolean)", true)
            grip:call("requestForceOff(System.Boolean)", true)
            grip:set_field("_RequestLeftHandOff", true)
            grip:set_field("_RequestForceOff", true)
        end
    end)
end

get_motion_layers = function(player_go)
    if not player_go then return nil end
    local motion = player_go:call("getComponent(System.Type)", sdk.typeof("via.motion.Motion"))
    if not motion then return nil end
    local lc = motion:call("getLayerCount")
    if not lc then return nil end
    
    local layers = {}
    local limit = math.min(lc - 1, 8)
    for i = 0, limit do
        local layer = motion:call("getLayer", i)
        if layer then
            layers[i] = {
                bank = layer:call("get_MotionBankID") or -1,
                mot  = layer:call("get_MotionID") or -1
            }
        end
    end
    return layers
end

is_player_reloading = function(player_go)
    local layers = get_motion_layers(player_go)
    if not layers then
        return false, "Motion component not found", "Searching..."
    end
    
    local strs = {}
    local is_rel = false
    local reason = "None"
    
    for i = 0, 8 do
        local ld = layers[i]
        if ld and ld.mot ~= -1 and ld.mot ~= 65535 and ld.mot < 2147483647 then
            table.insert(strs, string.format("L%d[B:%d M:%d]", i, ld.bank, ld.mot))
            
            -- Check reload (Matching LHandIKForceEnable exactly: Bank 100 with Mot 1400/1401/1200/1201 or ranges 1400-1499 / 1200-1299)
            if ld.bank == 100 then
                if ld.mot == 1400 or ld.mot == 1401 or ld.mot == 1200 or ld.mot == 1201 or
                   (ld.mot >= 1400 and ld.mot <= 1499) or (ld.mot >= 1200 and ld.mot <= 1299) then
                    is_rel = true
                    reason = string.format("Layer %d (Bank:%d Mot:%d)", i, ld.bank, ld.mot)
                end
            end
        end
    end
    
    return is_rel, reason, table.concat(strs, " | ")
end

is_player_rapid_firing = function(player_go)
    local layers = get_motion_layers(player_go)
    if not layers then return false end
    local l3 = layers[3]
    if l3 and l3.bank == 100 and (l3.mot == 1040 or (l3.mot >= 1040 and l3.mot <= 1049)) then
        return true
    end
    for i = 0, 8 do
        local ld = layers[i]
        if ld and ld.bank == 100 and (ld.mot == 1040 or (ld.mot >= 1040 and ld.mot <= 1049)) then
            return true
        end
    end
    return false
end

local function get_player_equipment()
    local p = ensure_player()
    if p then
        local ok, pe = pcall(p.call, p, "getComponent(System.Type)", sdk.typeof("app.PlayerEquipment"))
        if ok and pe then return pe end
    end
    
    local cm = sdk.get_managed_singleton("app.CharacterManager")
    if cm then
        local ok_ctx, ctx = pcall(cm.call, cm, "getPlayerContextRef")
        if ok_ctx and ctx then
            local ok_go, go = pcall(ctx.call, ctx, "get_GameObject")
            if ok_go and go then
                local ok_pe, pe = pcall(go.call, go, "getComponent(System.Type)", sdk.typeof("app.PlayerEquipment"))
                if ok_pe and pe then return pe end
            end
        end
    end
    return nil
end

local function get_gun_loaded_ammo_info()
    if state.custom_ammo_active and state.custom_ammo_count ~= nil then
        return state.custom_ammo_count, math.max(state.custom_ammo_count, 15)
    end
    
    local pe = get_player_equipment()
    if not pe then return nil, nil end
    
    -- Method 1: direct PlayerEquipment methods
    local count = nil
    local cap = nil
    pcall(function()
        count = pe:call("getLoadedAmmoCount()")
        cap = pe:call("getLoadedAmmoCapacity()")
    end)
    if count ~= nil and count >= 0 then
        return count, (cap and cap > 0 and cap or 15)
    end
    
    -- Method 2: read from _EquipPanelState
    local equip_panel = pe:get_field("_EquipPanelState")
    if equip_panel then
        local loading_items = equip_panel:get_field("<LoadingItems>k__BackingField")
        if loading_items then
            local len = loading_items:get_size() or (loading_items.call and loading_items:call("get_Length")) or (loading_items.get_field and sdk.to_int64(loading_items:get_field("Length"))) or 0
            for i = 0, len - 1 do
                local item_state = loading_items:get_element(i) or loading_items[i]
                if item_state then
                    local amount_data = item_state:get_field("_AmountData")
                    if amount_data then
                        local stock = amount_data:call("get_Stock()")
                        local c = item_state:get_field("<StockCapacity>k__BackingField") or 0
                        return stock, c
                    end
                end
            end
        end
    end
    return nil, nil
end

local function set_gun_loaded_ammo_raw(count)
    local pe = get_player_equipment()
    if not pe then return false end
    
    local success = false
    
    local function apply_to_loading_items(items)
        if not items then return end
        local len = items:get_size() or (items.call and items:call("get_Length")) or (items.get_field and sdk.to_int64(items:get_field("Length"))) or 0
        for i = 0, len - 1 do
            local item_state = items:get_element(i) or items[i]
            if item_state then
                local amount_data = item_state:get_field("_AmountData")
                if amount_data then
                    amount_data:call("set_Stock(System.Int32)", count)
                    success = true
                end
                item_state:set_field("<StockCapacity>k__BackingField", math.max(count, 100))
                item_state:set_field("<IsEmpty>k__BackingField", (count <= 0))
            end
        end
    end
    
    local equip_panel = pe:get_field("_EquipPanelState")
    if equip_panel then
        apply_to_loading_items(equip_panel:get_field("<LoadingItems>k__BackingField"))
    end
    
    local char_panel = pe:get_field("_CharacterEquipPanelState")
    if char_panel then
        apply_to_loading_items(char_panel:get_field("<LoadingItems>k__BackingField"))
    end
    
    local inv = pe:get_field("_Inventory")
    if inv then
        local panels = inv:call("findPanelStates()")
        if panels then
            local p_len = panels:get_size() or (panels.call and panels:call("get_Length")) or (panels.get_field and sdk.to_int64(panels:get_field("Length"))) or 0
            for pi = 0, p_len - 1 do
                local panel = panels:get_element(pi) or panels[pi]
                if panel then
                    local wid = panel:get_field("<WeaponID>k__BackingField")
                    if wid then
                        apply_to_loading_items(panel:get_field("<LoadingItems>k__BackingField"))
                    end
                end
            end
        end
    end
    
    local cur_wep = pe:call("getEquipWeapon()")
    if cur_wep then
        pcall(function()
            cur_wep:set_field("_AmmoStockCountForReload", count)
            cur_wep:set_field("_AmmoCapacityCountForReload", math.max(count, 100))
        end)
    end
    return success
end

local function set_gun_loaded_ammo(count)
    if not count or count < 0 then return false end
    state.custom_ammo_count = count
    state.custom_ammo_active = (count > 0)
    return set_gun_loaded_ammo_raw(count)
end

get_effective_fire_settings = function(pe_obj)
    local pe = pe_obj or get_player_equipment()
    local base_interval = state.current_vanilla_shot_interval or (pe and pe:get_field("_ShotInterval")) or 0.20
    local base_type = state.current_vanilla_shot_type or (pe and pe:get_field("_EquipShotType")) or 0
    
    if cfg.custom_fire_rate then
        return (cfg.shot_interval or 0.08), (cfg.force_full_auto and 1 or base_type), base_interval
    end
    
    if cfg.dw_double_fire_rate and state.is_dw_toggled then
        local mult = cfg.dw_fire_rate_multiplier or 2.0
        if mult <= 0.01 then mult = 1.0 end
        local double_interval = base_interval / mult
        local shot_type = cfg.force_full_auto and 1 or base_type
        return double_interval, shot_type, base_interval
    end
    
    return base_interval, base_type, base_interval
end

apply_fire_rate_to_all = function(target_interval, target_type)
    local pe = get_player_equipment()
    if pe then
        if target_interval and target_interval > 0 then
            pe:set_field("_ShotInterval", target_interval)
            pe:set_field("_CalcShotInterval", target_interval)
        end
        if target_type ~= nil then
            pe:set_field("_EquipShotType", target_type)
        end
        
        local cur_wep = pe:call("getEquipWeapon()")
        if cur_wep then
            pcall(function()
                local asd = cur_wep:get_field("_AttachShootData")
                if asd then
                    if target_interval and target_interval > 0 then
                        asd:set_field("ShotInterval", target_interval)
                    end
                    if target_type ~= nil then
                        asd:set_field("TypeOfShoot", target_type)
                    end
                end
            end)
        end
    end
end

apply_fire_rate_now = function(pe_obj)
    local pe = pe_obj or get_player_equipment()
    if not pe then return end
    
    local eff_interval, eff_type = get_effective_fire_settings(pe)
    apply_fire_rate_to_all(eff_interval, eff_type)
end

local function is_player_changing_weapon()
    local p = ensure_player()
    if not p then return false end
    local ok_pe, pe = pcall(p.call, p, "getComponent(System.Type)", sdk.typeof("app.PlayerEquipment"))
    if not ok_pe or not pe then
        pcall(function() pe = p:get_Component("app.PlayerEquipment") end)
    end
    if pe then
        local ok_c, is_changing = pcall(pe.get_field, pe, "_isChangeEquipWeapon")
        if ok_c and is_changing == true then
            return true
        end
    end
    return false
end

local function process_dual_wield()
    ensure_player()
    
    -- 1. Check weapon switching state: when switching weapon, turn off dual wield and holster left pistol
    local is_changing_weapon = is_player_changing_weapon()
    if is_changing_weapon then
        if state.is_dw_toggled then
            state.is_dw_toggled = false
            state.is_playing_draw_anim = false
            if cfg.play_draw_anim and not state.is_playing_holster_anim and state.left_wep_go then
                start_holster_animation()
                log.info("[DualWield] Weapon switch detected: started holster animation.")
            else
                state.is_playing_holster_anim = false
                if state.left_wep_go then
                    pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
                end
                log.info("[DualWield] Weapon switch detected: dual wield disabled.")
            end
        end
    end
    
    -- Auto-sync fire rate whenever is_dw_toggled state transitions
    if state.last_dw_toggle_state ~= state.is_dw_toggled then
        state.last_dw_toggle_state = state.is_dw_toggled
        apply_fire_rate_now()
    end
    
    local equipped_raw = get_equipped_weapon_id_string()
    state.detected_raw_weapon = equipped_raw
    
    local is_pistol = is_valid_pistol_name(equipped_raw)
    
    -- If player is NOT holding a dual-wieldable pistol (e.g. rifle, shotgun, arm0000, arm0005, arm0006, unequipped):
    if not is_pistol then
        if state.is_dw_toggled then
            state.is_dw_toggled = false
            if cfg.play_draw_anim and not state.is_playing_holster_anim and state.left_wep_go then
                start_holster_animation()
            end
        end
        
        -- If not playing holster animation, clean up completely
        if not state.is_playing_holster_anim then
            state.current_wep_name = nil
            state.right_wep_go = nil
            state.left_wep_go = nil
            
            -- Hide all cached left weapons immediately
            for _, wep_go in pairs(state.cached_left_weps) do
                pcall(function() wep_go:call("set_DrawSelf", false) end)
            end
            return
        end
    end
    
    -- Holding a valid dual-wield pistol:
    if is_pistol then
        state.current_wep_name = equipped_raw
        
        -- Handle T hotkey toggle (only when not actively switching weapons)
        if not is_changing_weapon then
            init_keyboard()
            check_toggle()
        end
        
        -- Preload in background
        preload_all_dual_wield_weapons()
        
        state.right_wep_go = get_right_weapon(equipped_raw)
    end
    
    local should_show = state.is_dw_toggled or state.is_playing_holster_anim
    local equip_man = sdk.get_managed_singleton("app.EquipmentManager")
    local pt = state.player_go and state.player_go:call("get_Transform")
    local lh = pt and pt:call("getJointByName(System.String)", "L_Arm_Hand")
    
    if should_show and equip_man and pt and lh then
        local active_left = (equipped_raw and state.cached_left_weps[equipped_raw]) or state.left_wep_go
        local is_valid = false
        if active_left then
            local ok_v, v = pcall(active_left.call, active_left, "get_Valid")
            is_valid = ok_v and v
        end
        
        if is_valid then
            state.left_wep_go = active_left
            
            -- Check if currently playing draw animation
            if state.is_playing_draw_anim then
                local anim = state.draw_anim or load_draw_anim()
                local elapsed = (os.clock() - state.draw_anim_start_time) * (cfg.draw_anim_speed or 2.0)
                local frame_idx = math.floor(elapsed * 60)
                local max_t = (anim and anim.frames and anim.frames[#anim.frames] and anim.frames[#anim.frames].t) or 2.333
                
                -- Draw Animation: show weapon at frame 20
                if frame_idx < (cfg.weapon_show_frame or 20) then
                    pcall(function() active_left:call("set_DrawSelf", false) end)
                else
                    pcall(function() active_left:call("set_DrawSelf", true) end)
                    apply_transform()
                end
                
                if elapsed >= max_t then
                    state.is_playing_draw_anim = false
                    log.info("[DualWield] Draw animation finished. Switch to posture sync.")
                end
            elseif state.is_playing_holster_anim then
                local anim = state.draw_anim or load_draw_anim()
                local elapsed = (os.clock() - state.holster_anim_start_time) * (cfg.draw_anim_speed or 2.0)
                local max_t = (anim and anim.frames and anim.frames[#anim.frames] and anim.frames[#anim.frames].t) or 2.333
                local orig_frame_idx = math.floor((max_t - elapsed) * 60)
                
                -- Holster Animation (Reverse): hide weapon when reaching holster at frame 20 (倒数第20帧)
                if orig_frame_idx < (cfg.weapon_show_frame or 20) then
                    pcall(function() active_left:call("set_DrawSelf", false) end)
                else
                    pcall(function() active_left:call("set_DrawSelf", true) end)
                    apply_transform()
                end
                
                if elapsed >= max_t then
                    state.is_playing_holster_anim = false
                    pcall(function() active_left:call("set_DrawSelf", false) end)
                    state.left_wep_go = nil
                    log.info("[DualWield] Holster animation finished. Left weapon hidden.")
                end
            else
                pcall(function() active_left:call("set_DrawSelf", true) end)
                apply_transform()
            end
        else
            -- Proactively create & fetch instance for equipped pistol!
            if is_pistol then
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
                                pcall(function() wep_go:call("set_DrawSelf", not state.is_playing_draw_anim) end)
                                state.cached_left_weps[equipped_raw] = wep_go
                                state.left_wep_go = wep_go
                                apply_transform()
                                log.info("[DualWield] Attached active left pistol: " .. equipped_raw)
                            end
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
        if not should_show or (equipped_raw and fname ~= equipped_raw and not state.is_playing_holster_anim) then
            pcall(function() wep_go:call("set_DrawSelf", false) end)
        end
    end
    
    -- Update reload state live from player animation motion layers
    local is_rel, reason, layer_str = is_player_reloading(state.player_go)
    state.debug_all_active_layers = layer_str
    state.debug_reload_reason = reason
    
    if state.is_reloading and not is_rel then
        -- Reload just finished! Capture left arm bone transforms for silky smooth blend-out transition
        state.reload_blend_start_time = os.clock()
        if state.player_go then
            local pt = state.player_go:call("get_Transform")
            if pt then
                state.reload_end_rot = {}
                local bone_names = {
                    "Arm_Clavicle", "Arm_Upper", "Arm_Lower", "Arm_Hand", "Hand_Palm",
                    "Hand_IndexF_1", "Hand_IndexF_2", "Hand_IndexF_3",
                    "Hand_MiddleF_1", "Hand_MiddleF_2", "Hand_MiddleF_3",
                    "Hand_RingF_1", "Hand_RingF_2", "Hand_RingF_3",
                    "Hand_PinkyF_1", "Hand_PinkyF_2", "Hand_PinkyF_3",
                    "Hand_ThumbF_1", "Hand_ThumbF_2", "Hand_ThumbF_3"
                }
                for _, bname in ipairs(bone_names) do
                    local l_bone = pt:call("getJointByName(System.String)", "L_" .. bname)
                    if l_bone then
                        local lr = l_bone:call("get_LocalRotation")
                        if lr then
                            state.reload_end_rot[bname] = {x = lr.x, y = lr.y, z = lr.z, w = lr.w}
                        end
                    end
                end
                log.info("[DualWield] Reload ended -> captured left arm pose for smooth blend-out.")
            end
        end
    end
    state.is_reloading = is_rel
    if is_rel then
        state.custom_ammo_active = false
    end
    state.is_rapid_fire = is_player_rapid_firing(state.player_go)
    
    -- Update global state flag for other scripts: active during dual wield toggle AND during holster animation, but released during reload
    local is_dw_active_or_holstering = (state.is_dw_toggled or state.is_playing_holster_anim) and not state.is_reloading
    _G.DualWieldActive = is_dw_active_or_holstering
    if is_dw_active_or_holstering and state.player_go then
        disable_left_hand_ik(state.player_go)
    end
end

-- We must run AFTER the game's IK and Motion solvers have finished.
-- LateUpdateBehavior usually contains IK, so we hook the POST-entry of it, or just use a later phase.
re.on_application_entry("LateUpdateBehavior", function()
    process_dual_wield()
    
    if (not state.is_dw_toggled and not state.is_playing_holster_anim) or not state.player_go then return end
    
    -- Play draw animation on left arm with start & end smooth cushioning/transition
    if state.is_playing_draw_anim then
        local anim = state.draw_anim or load_draw_anim()
        local elapsed = (os.clock() - state.draw_anim_start_time) * (cfg.draw_anim_speed or 2.0)
        local max_t = (anim and anim.frames and anim.frames[#anim.frames] and anim.frames[#anim.frames].t) or 2.333
        local sampled_rot = sample_draw_anim(elapsed)
        
        if sampled_rot and state.player_go then
            local pt = state.player_go:call("get_Transform")
            if pt then
                -- Capture initial pose on first frame if not yet captured
                if not state.draw_initial_rot or not next(state.draw_initial_rot) then
                    state.draw_initial_rot = {}
                    for bname, _ in pairs(sampled_rot) do
                        local bone = pt:call("getJointByName(System.String)", bname)
                        if bone then
                            local q = bone:call("get_LocalRotation")
                            if q then state.draw_initial_rot[bname] = {x=q.x, y=q.y, z=q.z, w=q.w} end
                        end
                    end
                end
                
                -- Calculate Start Blend (Ease-In from initial live posture)
                local blend_in_t = cfg.draw_blend_in or 0.25
                local in_weight = (blend_in_t > 0.001) and smooth_ease(elapsed / blend_in_t) or 1.0
                
                -- Calculate End Blend (Ease-Out into target Dual Wield posture)
                local blend_out_t = cfg.draw_blend_out or 0.35
                local out_start_t = math.max(0.0, max_t - blend_out_t)
                local out_weight = (blend_out_t > 0.001 and elapsed > out_start_t) and smooth_ease((elapsed - out_start_t) / blend_out_t) or 0.0
                
                for bname, q_anim in pairs(sampled_rot) do
                    local bone = pt:call("getJointByName(System.String)", bname)
                    if bone then
                        local final_q = q_anim
                        
                        -- Scale Clavicle motion amplitude so it doesn't move too dramatically
                        if bname == "L_Arm_Clavicle" then
                            local rest_clav = (state.draw_initial_rot and state.draw_initial_rot["L_Arm_Clavicle"]) or (anim and anim.frames and anim.frames[1] and anim.frames[1].rot and anim.frames[1].rot["L_Arm_Clavicle"])
                            if rest_clav then
                                local scale = cfg.clavicle_motion_scale or 0.35
                                final_q = quat_slerp(rest_clav, final_q, scale)
                            end
                        end
                        
                        -- 1. Start Transition: Slerp from initial natural pose to animation pose
                        if in_weight < 1.0 and state.draw_initial_rot[bname] then
                            final_q = quat_slerp(state.draw_initial_rot[bname], final_q, in_weight)
                        end
                        
                        -- 2. End Transition: Slerp from animation pose to target dual-wield aim pose
                        if out_weight > 0.001 then
                            local target_dw_q = nil
                            if bname == "L_Arm_Clavicle" then
                                -- Clavicle is NOT mirrored in normal dual-wield; blend back to initial/natural shoulder pose
                                target_dw_q = state.draw_initial_rot["L_Arm_Clavicle"]
                            elseif bname == "L_Arm_Upper" then
                                local r_bone = pt:call("getJointByName(System.String)", "R_Arm_Upper")
                                if r_bone then
                                    local q_R = r_bone:call("get_LocalRotation")
                                    if q_R then
                                        local q_off_L = euler_to_quat(cfg.l_arm_offset_x, cfg.l_arm_offset_y, cfg.l_arm_offset_z)
                                        target_dw_q = qmul({x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, q_off_L)
                                    end
                                end
                            else
                                -- Lower arm, Hand, Palm, and Fingers mirror R_ joints directly
                                local r_bname = "R_" .. bname:sub(3)
                                local r_bone = pt:call("getJointByName(System.String)", r_bname)
                                if r_bone then
                                    local q_R = r_bone:call("get_LocalRotation")
                                    if q_R then
                                        target_dw_q = {x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}
                                    end
                                end
                            end
                            
                            if target_dw_q then
                                final_q = quat_slerp(final_q, target_dw_q, out_weight)
                            end
                        end
                        
                        set_rotation_from_table(bone, final_q)
                    end
                end
            end
        end
        return -- Do not clone right arm while draw animation is still playing!
    end
    
    -- Play holster animation on left arm (Reverse playback with smooth in/out cushioning)
    if state.is_playing_holster_anim then
        local anim = state.draw_anim or load_draw_anim()
        local elapsed = (os.clock() - state.holster_anim_start_time) * (cfg.draw_anim_speed or 2.0)
        local max_t = (anim and anim.frames and anim.frames[#anim.frames] and anim.frames[#anim.frames].t) or 2.333
        local sample_t = math.max(0.0, max_t - elapsed)
        local sampled_rot = sample_draw_anim(sample_t)
        
        if sampled_rot and state.player_go then
            local pt = state.player_go:call("get_Transform")
            if pt then
                -- Calculate Start Blend (Ease-In from dual wield pose at start of holstering)
                local blend_in_t = cfg.holster_blend_in or 0.0
                local in_weight = (blend_in_t > 0.001) and smooth_ease(elapsed / blend_in_t) or 1.0
                
                -- Calculate End Blend (Ease-Out into natural un-overridden rest pose at end of holstering)
                local blend_out_t = cfg.holster_blend_out or 0.35
                local out_start_t = math.max(0.0, max_t - blend_out_t)
                local out_weight = (blend_out_t > 0.001 and elapsed > out_start_t) and smooth_ease((elapsed - out_start_t) / blend_out_t) or 0.0
                
                for bname, q_anim in pairs(sampled_rot) do
                    local bone = pt:call("getJointByName(System.String)", bname)
                    if bone then
                        local final_q = q_anim
                        
                        -- Scale Clavicle motion amplitude so it doesn't move too dramatically
                        if bname == "L_Arm_Clavicle" then
                            local rest_clav = (state.draw_initial_rot and state.draw_initial_rot["L_Arm_Clavicle"]) or (anim and anim.frames and anim.frames[1] and anim.frames[1].rot and anim.frames[1].rot["L_Arm_Clavicle"])
                            if rest_clav then
                                local scale = cfg.clavicle_motion_scale or 0.35
                                final_q = quat_slerp(rest_clav, final_q, scale)
                            end
                        end
                        
                        -- 1. Start Transition: Slerp from holster_initial_rot (aim posture) to reverse anim
                        if in_weight < 1.0 and state.holster_initial_rot[bname] then
                            final_q = quat_slerp(state.holster_initial_rot[bname], final_q, in_weight)
                        end
                        
                        -- 2. End Transition: Slerp from reverse anim to natural rest posture (draw_initial_rot)
                        local rest_q = (state.draw_initial_rot and state.draw_initial_rot[bname]) or (anim and anim.frames and anim.frames[1] and anim.frames[1].rot and anim.frames[1].rot[bname])
                        if out_weight > 0.001 and rest_q then
                            final_q = quat_slerp(final_q, rest_q, out_weight)
                        end
                        
                        set_rotation_from_table(bone, final_q)
                    end
                end
            end
        end
        return -- Do not clone right arm while holstering!
    end
    
    if cfg.sync_weapon_anim and state.right_wep_go and state.left_wep_go then
        pcall(function()
            local rt = state.right_wep_go:call("get_Transform")
            local lt = state.left_wep_go:call("get_Transform")
            if rt and lt then
                local rj = rt:call("get_Joints")
                local lj = lt:call("get_Joints")
                if rj and lj then
                    local rj_arr = rj:get_elements()
                    local lj_arr = lj:get_elements()
                    
                    local w_left = get_recoil_weight(state.left_shot_time, 0.4)
                    local w_right = get_recoil_weight(state.right_shot_time, 0.4)
                    local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                    
                    if not state.steady_wep_joints then
                        state.steady_wep_joints = {}
                    end
                    
                    -- Capture resting transform ONLY when strictly idle (NOT in recoil, NOT reloading, NOT rapid-firing)
                    if not is_in_recoil and not state.is_reloading and not state.is_rapid_fire then
                        for i, src_j in ipairs(rj_arr) do
                            if src_j then
                                local lp = src_j:call("get_LocalPosition")
                                local lr = src_j:call("get_LocalRotation")
                                if lp and lr then
                                    state.steady_wep_joints[i] = {
                                        pos = {x = lp.x, y = lp.y, z = lp.z},
                                        rot = {x = lr.x, y = lr.y, z = lr.z, w = lr.w}
                                    }
                                end
                            end
                        end
                    end
                    
                    for i, src_j in ipairs(rj_arr) do
                        local dst_j = lj_arr[i]
                        if src_j and dst_j then
                            local jname = nil
                            pcall(function() jname = src_j:call("get_Name") end)
                            local is_muzzle = jname and (jname == "vfx_muzzle1" or jname == "vfx_muzzle2" or jname == "vfx_muzzle3")
                            
                            local steady = state.steady_wep_joints[i]
                            
                            if not is_muzzle then
                                if state.is_reloading or state.is_rapid_fire then
                                    -- 【换弹中 / 速射状态】：抑制左手枪动作，保持在静止待机姿态 (steady)
                                    if steady then
                                        set_position_from_table(dst_j, steady.pos)
                                        set_rotation_from_table(dst_j, steady.rot)
                                    end
                                elseif w_left > 0.001 then
                                    -- 【左手开枪】：
                                    -- 1. 左手枪播放动作（从游戏原本给右手枪计算的动作 src_j 复制）
                                    dst_j:call("set_LocalPosition", src_j:call("get_LocalPosition"))
                                    dst_j:call("set_LocalRotation", src_j:call("get_LocalRotation"))
                                    
                                    -- 2. 抑制右手枪动作：将右手枪骨骼固定为静止/待机姿态 (steady)
                                    if steady then
                                        set_position_from_table(src_j, steady.pos)
                                        set_rotation_from_table(src_j, steady.rot)
                                    end
                                elseif w_right > 0.001 then
                                    -- 【右手开枪】：
                                    -- 1. 右手枪自然播放原版开枪动作 (不做干扰)
                                    -- 2. 抑制左手枪动作：将左手枪保持在静止/待机姿态 (steady)
                                    if steady then
                                        set_position_from_table(dst_j, steady.pos)
                                        set_rotation_from_table(dst_j, steady.rot)
                                    else
                                        dst_j:call("set_LocalPosition", src_j:call("get_LocalPosition"))
                                        dst_j:call("set_LocalRotation", src_j:call("get_LocalRotation"))
                                    end
                                else
                                    -- 【平时待机/未开枪】：正常同步
                                    dst_j:call("set_LocalPosition", src_j:call("get_LocalPosition"))
                                    dst_j:call("set_LocalRotation", src_j:call("get_LocalRotation"))
                                end
                            else
                                -- Muzzle redirection for alternating fire (ONLY vfx_muzzle1/2/3):
                                if cfg.alternating_fire and state.is_left_turn then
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
    
    if cfg.sync_arm_posture and not state.is_reloading then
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
            
            local reload_blend_dur = cfg.reload_blend_out or 0.35
            local reload_elapsed = os.clock() - (state.reload_blend_start_time or 0)
            local is_blending_reload = (reload_elapsed < reload_blend_dur) and (state.reload_end_rot ~= nil)
            local reload_t = is_blending_reload and (reload_elapsed / reload_blend_dur) or 1.0
            reload_t = reload_t * reload_t * (3.0 - 2.0 * reload_t) -- smoothstep ease
            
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
                        
                        if is_blending_reload and state.reload_end_rot[bname] then
                            new_q_L = quat_slerp(state.reload_end_rot[bname], new_q_L, reload_t)
                        end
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
                        
                        local target_L = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        if w_left > 0.001 then
                            -- Left shot: Left arm gets full game recoil, Right arm gets smooth soft damping
                            target_L = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                            local soft_R = quat_slerp({x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, w_left * 0.85)
                            set_rotation_from_table(r_bone, soft_R)
                        elseif w_right > 0.001 then
                            -- Right shot: Right arm plays game recoil naturally, Left arm gets smooth soft damping
                            target_L = quat_slerp({x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, w_right * 0.85)
                        end
                        
                        if bname ~= "Arm_Clavicle" then
                            if is_blending_reload and state.reload_end_rot[bname] then
                                target_L = quat_slerp(state.reload_end_rot[bname], target_L, reload_t)
                            end
                            set_rotation_from_table(l_bone, target_L)
                        end
                    else
                        local target_L = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        if is_blending_reload and state.reload_end_rot[bname] then
                            target_L = quat_slerp(state.reload_end_rot[bname], target_L, reload_t)
                        end
                        set_rotation_from_table(l_bone, target_L)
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
        if changed then
            state.is_dw_toggled = new_toggle
            if new_toggle then
                state.is_playing_holster_anim = false
                if cfg.play_draw_anim then
                    start_draw_animation()
                else
                    state.is_playing_draw_anim = false
                end
            else
                state.is_playing_draw_anim = false
                if cfg.play_draw_anim then
                    start_holster_animation()
                else
                    state.is_playing_holster_anim = false
                    if state.left_wep_go then
                        pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
                    end
                end
            end
        end
        
        imgui.spacing()
        local cp, np = imgui.checkbox("Play Draw / Holster Animations", cfg.play_draw_anim)
        if cp then cfg.play_draw_anim = np end
        if cfg.play_draw_anim then
            local cs, ns = imgui.drag_float("Draw/Holster Speed", cfg.draw_anim_speed or 1.5, 0.05, 0.1, 4.0)
            if cs then cfg.draw_anim_speed = ns end
            
            local ccm, ncm = imgui.drag_float("Clavicle (锁骨) 动作幅度缩放", cfg.clavicle_motion_scale or 0.35, 0.02, 0.0, 1.0)
            if ccm then cfg.clavicle_motion_scale = ncm end
            
            imgui.spacing()
            imgui.text("【拔枪平滑时间 (Draw Blend)】")
            local cbi, nbi = imgui.drag_float("拔枪 Start Blend In (s)", cfg.draw_blend_in or 0.25, 0.02, 0.0, 1.0)
            if cbi then cfg.draw_blend_in = nbi end
            local cbo, nbo = imgui.drag_float("拔枪 End Blend Out (s)", cfg.draw_blend_out or 0.35, 0.02, 0.0, 1.0)
            if cbo then cfg.draw_blend_out = nbo end
            
            imgui.spacing()
            imgui.text("【收枪平滑时间 (Holster Blend)】")
            local chbi, nhbi = imgui.drag_float("收枪 Start Blend In (s)", cfg.holster_blend_in or 0.0, 0.02, 0.0, 1.0)
            if chbi then cfg.holster_blend_in = nhbi end
            local chbo, nhbo = imgui.drag_float("收枪 End Blend Out (s)", cfg.holster_blend_out or 0.35, 0.02, 0.0, 1.0)
            if chbo then cfg.holster_blend_out = nhbo end
            
            imgui.spacing()
            imgui.text("【换弹平滑时间 (Reload Blend)】")
            local crbo, nrbo = imgui.drag_float("换弹结束平滑过渡时间 (Reload Blend Out) (s)", cfg.reload_blend_out or 0.35, 0.02, 0.0, 1.0)
            if crbo then cfg.reload_blend_out = nrbo end
            
            imgui.spacing()
            local anim = state.draw_anim or load_draw_anim()
            local total_fr = (anim and anim.frames and #anim.frames) or 61
            if state.is_playing_draw_anim then
                local elapsed = (os.clock() - state.draw_anim_start_time) * (cfg.draw_anim_speed or 1.5)
                local cur_fr = math.min(total_fr - 1, math.floor(elapsed * 60))
                imgui.text_colored(string.format("Drawing Left Weapon... Frame: %d / %d (Show at 20)", cur_fr, total_fr - 1), 0xFF00FFFF)
            elseif state.is_playing_holster_anim then
                local elapsed = (os.clock() - state.holster_anim_start_time) * (cfg.draw_anim_speed or 1.5)
                local max_t = (anim and anim.frames and anim.frames[#anim.frames] and anim.frames[#anim.frames].t) or 1.0
                local cur_fr = math.max(0, math.floor((max_t - elapsed) * 60))
                imgui.text_colored(string.format("Holstering Left Weapon... Frame: %d / %d (Hide at 20)", cur_fr, total_fr - 1), 0xFFFFAA00)
            end
        end
        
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
        
        -- Live probe update during UI frame (does not mutate state.is_reloading)
        local p_ui = ensure_player()
        if p_ui then
            local is_r, r_reason, l_str = is_player_reloading(p_ui)
            state.debug_all_active_layers = l_str
            state.is_rapid_fire = is_player_rapid_firing(p_ui)
        end
        
        local reload_blend_dur = cfg.reload_blend_out or 0.35
        local reload_elapsed = os.clock() - (state.reload_blend_start_time or 0)
        local is_blending_reload = (reload_elapsed < reload_blend_dur) and (state.reload_end_rot ~= nil)
        
        imgui.spacing()
        imgui.separator()
        imgui.text("【Action & Reload Monitor (动作与换弹状态监视)】")
        if state.is_reloading then
            imgui.text_colored(">>> RELOAD ACTIVE (换弹中 - 已释放左手与左手枪) <<<", 0xFF00FF00)
            imgui.text_colored("Trigger: " .. tostring(state.debug_reload_reason or "Active"), 0xFF00FF00)
        elseif is_blending_reload then
            imgui.text_colored(string.format(">>> RELOAD BLENDING OUT (平滑归位中 %.2fs / %.2fs) <<<", reload_elapsed, reload_blend_dur), 0xFF00FFFF)
        else
            imgui.text_colored("--- IDLE / NOT RELOADING (未检测到换弹) ---", 0xFFAAAAAA)
        end
        imgui.text_colored(string.format("Rapid Fire (速射 M1040): %s", state.is_rapid_fire and "ACTIVE [Right Hand Only]" or "Inactive"), state.is_rapid_fire and 0xFF00FF00 or 0xFFAAAAAA)
        imgui.text("Active Layers: " .. tostring(state.debug_all_active_layers or "Searching player..."))
        imgui.separator()
        imgui.spacing()
        
        if imgui.tree_node("【枪械弹药与射速设置 (Gun Ammo & Fire Rate)】") then
            local cur_ammo, cur_cap = get_gun_loaded_ammo_info()
            if cur_ammo ~= nil then
                imgui.text_colored(string.format("当前枪膛内子弹: %d / %d 发", cur_ammo, cur_cap or 0), 0xFF00FF00)
            else
                imgui.text_colored("当前枪膛内子弹: 未检测到手持武器", 0xFFAAAAAA)
            end
            
            local c_ai, n_ai = imgui.drag_int("设置子弹数 (Loaded Ammo)", cfg.custom_ammo_input or 30, 1, 0, 9999)
            if c_ai then cfg.custom_ammo_input = n_ai end
            
            if imgui.button("应用/填充至枪膛 (Set Ammo)") then
                set_gun_loaded_ammo(cfg.custom_ammo_input or 30)
            end
            imgui.same_line()
            if imgui.button("+10 发") then
                local cur = cur_ammo or 0
                set_gun_loaded_ammo(cur + 10)
            end
            imgui.same_line()
            if imgui.button("+30 发") then
                local cur = cur_ammo or 0
                set_gun_loaded_ammo(cur + 30)
            end
            imgui.same_line()
            if imgui.button("填满 100 发") then
                set_gun_loaded_ammo(100)
            end
            imgui.same_line()
            if imgui.button("填满 999 发") then
                set_gun_loaded_ammo(999)
            end
            
            imgui.spacing()
            imgui.separator()
            imgui.text("【射速状态与倍率 (Fire Rate Monitor & Scaling)】")
            
            local eff_interval, eff_type, base_interval = get_effective_fire_settings()
            local base_rpm = (base_interval and base_interval > 0.001) and math.floor(60.0 / base_interval) or 0
            local eff_rpm = (eff_interval and eff_interval > 0.001) and math.floor(60.0 / eff_interval) or 0
            
            imgui.text(string.format("手枪原版单手基准射速: %.3fs/发 (约 %d 发/分)", base_interval or 0.20, base_rpm))
            imgui.text(string.format("当前实际生效射速: %.3fs/发 (约 %d 发/分)", eff_interval or 0.20, eff_rpm))
            
            local c_bi, n_bi = imgui.drag_float("基准单手射速校准 (Base Interval)", state.current_vanilla_shot_interval or 0.20, 0.01, 0.05, 1.0)
            if c_bi then
                state.current_vanilla_shot_interval = n_bi
                apply_fire_rate_now()
            end
            imgui.same_line()
            if imgui.button("重置基准为 0.20s") then
                state.current_vanilla_shot_interval = 0.20
                apply_fire_rate_now()
            end
            
            if state.is_dw_toggled and cfg.dw_double_fire_rate and not cfg.custom_fire_rate then
                imgui.text_colored(string.format(">>> 双持状态已激活: 射速已准确提升为 %.1fx (间隔 %.3fs) <<<", (cfg.dw_fire_rate_multiplier or 2.0), eff_interval or 0.1), 0xFF00FF00)
            elseif state.is_dw_toggled then
                imgui.text_colored(">>> 双持状态已激活 <<<", 0xFF00FF00)
            else
                imgui.text_colored("--- 单手持枪状态: 原版射速 ---", 0xFFAAAAAA)
            end
            
            local cdd, ndd = imgui.checkbox("双持激活时手枪射速自动翻倍 (Double Fire Rate on Dual Wield)", cfg.dw_double_fire_rate)
            if cdd then
                cfg.dw_double_fire_rate = ndd
                apply_fire_rate_now()
            end
            
            if cfg.dw_double_fire_rate then
                local cdm, ndm = imgui.drag_float("双持射速倍率 (Multiplier)", cfg.dw_fire_rate_multiplier or 2.0, 0.1, 1.0, 5.0)
                if cdm then
                    cfg.dw_fire_rate_multiplier = ndm
                    apply_fire_rate_now()
                end
            end
            
            imgui.spacing()
            local cfr, nfr = imgui.checkbox("手动自定义固定射速 (Manual Custom Rate)", cfg.custom_fire_rate)
            if cfr then
                cfg.custom_fire_rate = nfr
                apply_fire_rate_now()
            end
            
            if cfg.custom_fire_rate then
                local csi, nsi = imgui.drag_float("固定射击间隔 (Shot Interval) (s)", cfg.shot_interval or 0.08, 0.005, 0.01, 1.0)
                if csi then
                    cfg.shot_interval = nsi
                    apply_fire_rate_now()
                end
                
                local cfa, nfa = imgui.checkbox("强制手枪全自动 (Force Full Auto)", cfg.force_full_auto)
                if cfa then
                    cfg.force_full_auto = nfa
                    apply_fire_rate_now()
                end
            end
            
            imgui.tree_pop()
        end
        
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
