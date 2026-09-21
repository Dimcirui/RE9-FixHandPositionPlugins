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
    l_arm_offset_x = 0.0,
    l_arm_offset_y = 60.0,
    l_arm_offset_z = 40.0,

    -- Arm_Lower (前臂) rotation offsets in degrees, same semantics as above
    r_arm_lower_offset_x = 0.0,
    r_arm_lower_offset_y = 0.0,
    r_arm_lower_offset_z = 0.0,
    l_arm_lower_offset_x = 25.0,
    l_arm_lower_offset_y = -15.0,
    l_arm_lower_offset_z = -10.0,
    -- Arm_Lower local position offsets (absolute base+delta, no per-frame drift)
    r_arm_lower_pos_x = 0.0,
    r_arm_lower_pos_y = 0.0,
    r_arm_lower_pos_z = 0.0,
    l_arm_lower_pos_x = 0.0,
    l_arm_lower_pos_y = 0.0,
    l_arm_lower_pos_z = 0.0,
    
    sync_weapon_anim = true,
    sync_arm_posture = true,
    action_release_enabled = true,
    release_on_agony       = true,
    release_on_hand_down   = true,
    agony_blend_out        = 0.35,
    alternating_fire = true,
    play_draw_anim        = true,
    draw_anim_speed       = 1.8,
    draw_blend_in         = 0.25,
    draw_blend_out        = 0.35,
    holster_blend_in      = 0.0,
    holster_blend_out     = 0.35,
    reload_blend_out      = 0.35,
    clavicle_motion_scale = 0.35,
    weapon_show_frame     = 20,
    
    -- Ammo & Fire Rate Settings
    -- dw_ammo_mode:
    --   "credit"   = left gun uses a virtual magazine: left-hand shots skip the
    --                game's consume (real mag untouched). Zero crash risk.
    --   "magazine" = EXPERIMENTAL: boost the game's own Inventory.reload count
    --                by the left capacity so a reload fills both guns for real.
    --                Only enable after the reload door has been verified live.
    dw_ammo_mode            = "credit",
    custom_ammo_input       = 30,
    dw_double_fire_rate     = true,
    dw_fire_rate_multiplier = 2.0,
    -- Anti-stutter (approach ported from RealisticRateOfFire.lua):
    dw_catalog_sync         = true,   -- sync catalog ShotData during boost (fixes rate oscillation stutter)
    dw_disable_regrip       = true,   -- disable regrip animation while dual wielding (interrupts shots at high ROF)
    dw_full_auto_anim       = false,  -- OPT-IN: real full-auto trigger while dual wielding.
                                      -- NOTE: this switches _EquipShotType to 1 -- it changes the actual
                                      -- trigger behavior (hold = auto fire) AND the game picks different
                                      -- aim/stance motion sets (arms stay bent). RROF avoids both with a
                                      -- DisableShootState gating system we did not port. Default OFF.
    dw_suppress_recoil      = true,   -- soft-blend the opposite arm/gun toward steady on each shot
                                      -- (now continuous: attack ramp + weighted blend, no hard switches;
                                      --  toggle off to A/B test whether suppression is a stutter source)
    -- RROF "third axe": scale the body's add-on recoil animation layer while
    -- dual wielding. BlendRate = strength on the body, Speed = playback speed.
    -- Restored to 1.0/1.0 when dual wield turns off.
    dw_recoil_anim_override = true,
    dw_recoil_anim_force    = 0.6,    -- BlendRate while dual wielding (0..1)
    dw_recoil_anim_speed    = 1.3,    -- playback speed while dual wielding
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
    current_is_pistol = false,
    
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
    
    -- Catalog fire-rate sync + regrip state
    catalog_saved_intervals = {},
    regrip_disabled_by_us = false,
    regrip_was_enabled = true,

    -- Dual Wield Independent Ammo Tracking
    dw_right_ammo = 15,
    dw_right_cap = 15,
    dw_left_ammo = 0,
    dw_left_max_ammo = 10,
    was_reloading_state = false,
    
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
    
    -- Player Stance & Mental State Driver Tracking
    is_temp_hand_down = false,
    current_mental_state = nil,
    current_mental_sub_state = nil,
    current_mental_flags = nil,
    is_agony = false,
    was_agony_state = false,
    agony_blend_start_time = 0,
    agony_end_rot = nil,
    mental_enum_map = nil,
    
    fire_count = 0,
    is_left_turn = false
}

-- Left Hand Ammo Capacities Table
local LEFT_HAND_AMMO_CAPACITIES = {
    ["arm0007"] = 15,
    ["arm0003"] = 10,
}
local DEFAULT_LEFT_HAND_CAPACITY = 10

local function get_left_hand_capacity(wep_name)
    if not wep_name then return DEFAULT_LEFT_HAND_CAPACITY end
    local clean_name = tostring(wep_name):lower():match("([%a_]+%d+)") or tostring(wep_name):lower()
    return LEFT_HAND_AMMO_CAPACITIES[clean_name] or DEFAULT_LEFT_HAND_CAPACITY
end

-- Right Hand (main gun) Ammo Capacities Table
local RIGHT_HAND_AMMO_CAPACITIES = {
    ["arm0007"] = 15,
    ["arm0003"] = 10,
}

-- Immutable Vanilla Weapon Fire Intervals (Seconds per Shot)
local VANILLA_WEAPON_INTERVALS = {
    ["arm0007"] = 0.750, -- Snapper / Heavy Handgun
    ["arm0003"] = 0.700, -- Silence 9
}
local DEFAULT_VANILLA_HANDGUN_INTERVAL = 0.700

local function get_right_hand_capacity(wep_name, native_cap)
    -- Prefer the gun's own field (respects magazine attachments), but ignore
    -- values inflated to 100 by older versions of this script.
    if native_cap and native_cap > 0 and native_cap <= 30 then return native_cap end
    if wep_name then
        local clean_name = tostring(wep_name):lower():match("([%a_]+%d+)") or tostring(wep_name):lower()
        local cap = RIGHT_HAND_AMMO_CAPACITIES[clean_name]
        if cap then return cap end
    end
    return 15
end

-- Dual-wield-capable pistol check (arm00xx, excluding arm0000/0005/0006).
-- Defined BEFORE the hook blocks: the hooks gate ammo/fire-rate logic on it.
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

-- Action-release conditions (LHandIKForceEnable.lua-style semantics):
--   groups are OR'ed; checks inside a group are AND'ed.
--   check = { layer = N, bank = B, mot = M, _invert = bool }
--     bank nil = wildcard; mot nil = wildcard; mot = "invalid" = invalid id
--     (mot >= 2147483647); _invert = negate the check.
-- When a group matches while dual wielding, the left arm mirroring AND the
-- left gun joint mirroring are released -- exactly like the reload release,
-- including the smooth blend-back when the action ends.
-- Defaults seeded from the IK script's kill conditions (left-hand actions).
-- Extend this table as you discover more animations.
local ACTION_RELEASE_CONDITIONS = {
    { { layer = 3, bank = 5 } },                 -- 治疗针
    { { layer = 0, bank = 10, mot = 22 } },        -- 面对敌人时冲刺 run for enemy
    { { layer = 0, bank = 6 } },                   -- 体技 (IK kill condition)
    { { layer = 3, bank = 0 }, { layer = 3, bank = 0, mot = 0, _invert = true } },                   -- 可能是一些闲置动作
    -- { { layer = 0, bank = 5 } },         -- 从高处跳下来
    { { layer = 0, bank = 10, mot = 22} }, -- 面对敌人时冲刺 run for enemy
}

-- check semantics copied from LHandIKForceEnable.lua match_check()
local function action_check_match(ld, check)
    if not ld then return check._invert == true end
    local match = true
    if check.bank ~= nil and ld.bank ~= check.bank then match = false end
    if check.mot ~= nil then
        if check.mot == "invalid" then
            match = (ld.mot >= 2147483647)
        elseif ld.mot ~= check.mot then
            match = false
        end
    end
    if check._invert then return not match end
    return match
end

-- returns: matched(bool), readable description(string?)
local function get_active_action_release(layers)
    if not layers then return false, nil end
    for gi, group in ipairs(ACTION_RELEASE_CONDITIONS) do
        local group_match = true
        for _, check in ipairs(group) do
            if not action_check_match(layers[check.layer], check) then
                group_match = false
                break
            end
        end
        if group_match then
            local parts = {}
            for _, c in ipairs(group) do
                local inv = c._invert and "NOT " or ""
                table.insert(parts, string.format("%sL%d b:%s m:%s",
                    inv, c.layer or -1,
                    c.bank ~= nil and tostring(c.bank) or "*",
                    c.mot ~= nil and tostring(c.mot) or "*"))
            end
            return true, "#" .. gi .. " (" .. table.concat(parts, " AND ") .. ")"
        end
    end
    return false, nil
end

-- Flight recorder: survives crashes (plain file appends). Used to diagnose
-- the dual-wield ammo system without depending on the live log pipe.
-- RELATIVE path on purpose: REFramework's io.open prefixes paths with its own
-- data directory, so absolute paths silently fail. File lands in
-- <game>\reframework\data\DualWield_debug.log
local DBG_PATH = "DualWield_debug.log"
local function dbg(msg)
    pcall(function()
        local f = io.open(DBG_PATH, "a")
        if f then
            local ok, ts = pcall(os.date, "%Y-%m-%d %H:%M:%S")
            f:write("[" .. (ok and ts or tostring(os.clock())) .. "] " .. tostring(msg) .. "\n")
            f:close()
        end
    end)
end
dbg("=== DualWield.lua loaded (mode=" .. tostring(cfg.dw_ammo_mode) .. ") ===")

-- Persisted per-weapon vanilla fire rates. The in-game _ShotInterval fields
-- are overwritten by this script whenever dual wield / custom rate is active,
-- so after a script reload they can no longer be trusted as "vanilla". We
-- therefore save the true value (captured at equip time) to a file and
-- hydrate from it on load.
local VANILLA_RATES_PATH = "DualWield_vanilla_rates.json"
state.vanilla_rates = {}
pcall(function()
    local data = json.load_file(VANILLA_RATES_PATH)
    if type(data) == "table" then state.vanilla_rates = data end
end)
local function save_vanilla_rates()
    pcall(function() json.save_file(VANILLA_RATES_PATH, state.vanilla_rates) end)
end

-- Forward declarations
local ensure_player
local get_mental_state
local resolve_mental_state_name
local is_player_temp_hand_down
local get_motion_layers
local is_player_reloading
local is_player_rapid_firing
local apply_fire_rate_now
local apply_fire_rate_to_all
local get_effective_fire_settings
local set_gun_loaded_ammo_raw
local set_gun_loaded_ammo
local get_gun_loaded_ammo_info
local sync_dual_ammo_to_game
local on_dual_wield_activated
local on_dual_wield_deactivated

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
    local ok, err = pcall(function()
        -- Check if currently in rapid-fire motion (L3 B100 M1040) or HverD/E 0160 Hold
        local is_rapid = is_player_rapid_firing and is_player_rapid_firing(ensure_player())
        local is_hverd = is_player_in_hverd_hold and is_player_in_hverd_hold(ensure_player())
        state.is_rapid_fire = is_rapid
        state.is_hverd_hold = is_hverd
        
        local fired_left = false
        
        if state.is_dw_toggled and not is_rapid and not is_hverd then
            -- Decide which hand VISUALLY pays for this shot. The actual magazine
            -- math happens in the pe.consumeLoading pre-hook (piggyback only --
            -- calling inventory methods from script context crashes the game).
            if state.dw_left_ammo > 0 and (state.is_left_turn or (state.dw_right_ammo or 0) <= 0) then
                state.shot_hand = "left"
                state.left_shot_time = now
                state.is_left_turn = false
                fired_left = true
            else
                state.shot_hand = "right"
                state.right_shot_time = now
                state.is_left_turn = true
                fired_left = false
            end
        else
            state.shot_hand = "right"
            state.is_left_turn = false
            state.right_shot_time = now
            fired_left = false
        end
        state.custom_ammo_count = (state.dw_right_ammo or 0) + (state.dw_left_ammo or 0)
        if state.is_dw_toggled then
            dbg(string.format("fire: rapid=%s L=%d R=%d hand=%s",
                tostring(is_rapid), state.dw_left_ammo or -1, state.dw_right_ammo or -1,
                tostring(state.shot_hand)))
        end
        
        -- Muzzle flash alignment: ONLY when left gun actually fired!
        if fired_left and state.right_wep_go and state.left_wep_go then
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
    end)
    if not ok then dbg("handle_fire_event ERR: " .. tostring(err)) end
end

pcall(function()
    local pe_type = sdk.find_type_definition("app.PlayerEquipment")
    if not pe_type then dbg("hook setup: no PlayerEquipment type") return end
    local exec_fire = pe_type:get_method("execFire")
    dbg("hook execFire: installed=" .. tostring(exec_fire ~= nil))
    if exec_fire then
        sdk.hook(exec_fire,
            function(args) handle_fire_event() end,
            function(retval) return retval end
        )
    end
    
    -- CORE ammo mechanic (piggyback, no outbound calls):
    -- The game decrements its own magazine via pe.consumeLoading(1) on
    -- every shot. When the LEFT hand pays for a shot, we rewrite the
    -- consume amount to 0 and SKIP -- the real magazine keeps its round,
    -- which is exactly the "+N bullets" the left gun contributes. Once the
    -- left virtual mag is empty, consumes flow through untouched again.
    local consume_method = pe_type:get_method("consumeLoading(System.Int32)") or pe_type:get_method("consumeLoading")
    dbg("hook consumeLoading: installed=" .. tostring(consume_method ~= nil))
    if consume_method then
        sdk.hook(consume_method,
            function(args)
                local action = "pass"
                local ok, err = pcall(function()
                    local n = tonumber(sdk.to_int64(args[3]) or 0) or 0
                    if n > 0 and state.is_dw_toggled and state.shot_hand == "left" and (state.dw_left_ammo or 0) > 0 then
                        local take = math.min(n, state.dw_left_ammo)
                        state.dw_left_ammo = state.dw_left_ammo - take
                        local rest = n - take
                        state.shot_hand = "right"
                        if rest <= 0 then
                            action = "skip"
                            dbg(string.format("consume: LEFT pays, L=%d remaining -> SKIP", state.dw_left_ammo))
                        else
                            args[3] = sdk.to_ptr(rest)
                            dbg(string.format("consume: LEFT pays partial, rest=%d", rest))
                        end
                        return
                    end
                    if n > 0 and state.current_is_pistol then
                        state.dw_right_ammo = math.max(0, (state.dw_right_ammo or 0) - n)
                    end
                    state.shot_hand = "right"
                    if state.is_dw_toggled then
                        dbg(string.format("consume: n=%d hand=right pass, R=%d", n, state.dw_right_ammo or -1))
                    end
                end)
                if not ok then
                    dbg("consume pre ERR: " .. tostring(err))
                    action = "pass"
                end
                if action == "skip" then
                    return sdk.PreHookResult.SKIP_ORIGINAL
                end
                return sdk.PreHookResult.CALL_ORIGINAL
            end,
            function(retval) return retval end
        )
    end
    
    -- RE9 has no setupReload/finishReload (verified against the live TDB).
    -- Real reload flow: startReload() -> execReload() -> endReload(app.WeaponID)
    local end_reload = pe_type:get_method("endReload(app.WeaponID)")
    dbg("hook endReload: installed=" .. tostring(end_reload ~= nil))
        if end_reload then
            sdk.hook(end_reload,
                function(args) return sdk.PreHookResult.CALL_ORIGINAL end,
                function(retval)
                    if perform_dual_reload then perform_dual_reload() end
                    return retval
                end
            )
        end
        
        -- getLoadedAmmoCount/getLoadedAmmoCapacity hooks removed on purpose:
        -- the HUD does not use these getters, and lying to game code only
        -- desynced the reload logic. The game's own values are the truth now.

        local setup_method = pe_type:get_method("setupWeaponEquipParam(app.Arms, System.Boolean)") or pe_type:get_method("setupWeaponEquipParam")
        dbg("hook setupWeaponEquipParam: installed=" .. tostring(setup_method ~= nil))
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
                        -- FRESHNESS GUARD: only trust the field when it differs from the last
                        -- value WE wrote. setupWeaponEquipParam can also fire while our applied
                        -- (accelerated) rate is still in the fields -- e.g. in the window right
                        -- after dual wield is toggled off -- and capturing there poisons the
                        -- baseline (compounding acceleration). If the game itself rewrote the
                        -- field (real equip), the value will differ from our last write.
                        if not state.is_dw_toggled and not cfg.custom_fire_rate then
                            local vi = pe:get_field("_ShotInterval")
                            local vt = pe:get_field("_EquipShotType")
                            local last = state.last_applied_interval
                            local is_fresh = vi ~= nil and vi > 0.001
                                and (last == nil or math.abs(vi - last) > 0.0005)
                            if is_fresh then
                                pcall(function()
                                    local wname = nil
                                    local ok_id, wid = pcall(pe.get_field, pe, "<EquipWeaponID>k__BackingField")
                                    if ok_id and wid then
                                        local ok_s, s = pcall(wid.call, wid, "ToString()")
                                        if ok_s and s then wname = tostring(s):lower() end
                                    end
                                    -- Only dual-wield-capable pistols use the fire-rate
                                    -- system; never baseline other weapon types.
                                    if wname and is_valid_pistol_name(wname) then
                                        state.current_vanilla_shot_interval = vi
                                        state.current_vanilla_shot_type = vt or 0
                                        state.vanilla_interval_weapon = wname
                                        state.vanilla_rates[wname] = vi
                                        save_vanilla_rates()
                                        dbg("vanilla rate captured: " .. wname .. " = " .. tostring(vi))
                                    end
                                end)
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
end)

pcall(function()
    local pg_type = sdk.find_type_definition("app.PlayerGun")
    if pg_type then
        -- Ammo getter hooks removed: these gun-side fields are lazy mirrors of
        -- the inventory panel and are NOT what the HUD/gate read anyway.
        local pg_rel = pg_type:get_method("setupEndReload()")
        dbg("hook PlayerGun.setupEndReload: installed=" .. tostring(pg_rel ~= nil))
        if pg_rel then
            sdk.hook(pg_rel,
                function(args) return sdk.PreHookResult.CALL_ORIGINAL end,
                function(retval)
                    if perform_dual_reload then perform_dual_reload() end
                    return retval
                end
            )
        end
    end
end)

-- (Reload-boost hook moved below, after get_player_equipment is defined.)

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
                dbg("T-toggle: ON")
                state.is_dw_toggled = true
                state.is_playing_holster_anim = false
                if cfg.play_draw_anim then
                    start_draw_animation()
                else
                    state.is_playing_draw_anim = false
                end
                on_dual_wield_activated()
                apply_fire_rate_now()
                dbg("T-toggle: ON complete")
                log.info("[DualWield] Toggled state: ON")
            else
                dbg("T-toggle: OFF (start)")
                state.is_dw_toggled = false
                state.is_playing_draw_anim = false
                if cfg.play_draw_anim then
                    start_holster_animation()
                    dbg("T-toggle: holster anim started")
                else
                    state.is_playing_holster_anim = false
                    if state.left_wep_go then
                        pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
                    end
                end
                on_dual_wield_deactivated()
                dbg("T-toggle: OFF deactivation done")
                apply_fire_rate_now()
                dbg("T-toggle: OFF complete")
                log.info("[DualWield] Toggled state: OFF (Holstering)")
            end
            end
            state.was_key_down = true
        else
            state.was_key_down = false
        end
    end
end

local function get_recoil_weight(shot_time, duration, attack)
    local elapsed = os.clock() - (shot_time or 0)
    if elapsed < 0 or elapsed >= duration then return 0.0 end
    local p = elapsed / duration
    local w = math.cos(p * (math.pi * 0.5))^2
    -- Attack ramp: without this the opposing arm's suppression weight jumps
    -- 0 -> 1 in a single frame at shot time, producing a visible pop (顿挫).
    attack = attack or 0.06
    if attack > 0.001 and elapsed < attack then
        w = w * smooth_ease(elapsed / attack)
    end
    return w
end

local function qmul(a, b)
    return {
        x = a.w*b.x + a.x*b.w + a.y*b.z - a.z*b.y,
        y = a.w*b.y - a.x*b.z + a.y*b.w + a.z*b.x,
        z = a.w*b.z + a.x*b.y - a.y*b.x + a.z*b.w,
        w = a.w*b.w - a.x*b.x - a.y*b.y - a.z*b.z
    }
end

-- Full-component quaternion proximity check. The old single-component (x only)
-- comparison produced false positives during aiming (adjacent-frame quaternions
-- barely differ), which pinned the arm to a stale pose.
local function quat_near(a, b, eps)
    return a ~= nil and b ~= nil
        and math.abs(a.x - b.x) < eps
        and math.abs(a.y - b.y) < eps
        and math.abs(a.z - b.z) < eps
        and math.abs(a.w - b.w) < eps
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

-- Blend a joint's current local transform toward a captured steady pose by
-- weight w (0..1). Continuous alternative to hard-pinning joints to steady,
-- which caused a visible snap on every shot.
local function blend_joint_to_steady(joint, steady, w)
    if not joint or not steady or w == nil or w <= 0.001 then return end
    pcall(function()
        local p = joint:call("get_LocalPosition")
        if p then
            joint:call("set_LocalPosition", Vector3f.new(
                p.x + (steady.pos.x - p.x) * w,
                p.y + (steady.pos.y - p.y) * w,
                p.z + (steady.pos.z - p.z) * w))
        end
    end)
    pcall(function()
        local q = joint:call("get_LocalRotation")
        if q then
            set_rotation_from_table(joint, quat_slerp({x=q.x, y=q.y, z=q.z, w=q.w}, steady.rot, w))
        end
    end)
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

-- HverD/E 0160 Hold check: Layer0 motion name is ch0100_Handgun00HverD/E_0160_Hold_Loop
-- Uses MotionNode:get_MotionName() like EMV (via.motion.TreeLayer -> MotionNode), not MotionInfo
local function get_layer0_motion_name(player_go)
    if not player_go then return nil end
    local ok, motion = pcall(player_go.call, player_go, "getComponent(System.Type)", sdk.typeof("via.motion.Motion"))
    if not ok or not motion then return nil end
    local layer = nil
    pcall(function() layer = motion:call("getLayer", 0) end)
    if not layer then return nil end
    local node = nil
    pcall(function() node = layer:call("getMotionNode", 0) end)
    if not node then pcall(function() node = layer:call("get_HighestWeightMotionNode") end) end
    if not node then pcall(function() node = layer:call("get_RawHighestWeightMotionNode") end) end
    if not node then return nil end
    local name = nil
    pcall(function() name = node:call("get_MotionName") end)
    if not name then pcall(function() name = node:call("getMotionName") end) end
    return name and tostring(name) or nil
end

is_player_in_hverd_hold = function(player_go)
    local name = get_layer0_motion_name(player_go)
    if not name then return false end
    local ln = string.lower(name)
    return ln:find("hverd_0160") ~= nil or ln:find("hvere_0160") ~= nil
end


local MENTAL_STATE_NAMES = {
    [0] = "Normal",
    [1] = "Caution",
    [2] = "Warning",
    [3] = "Danger",
    [4] = "Pain / Fear",
    [5] = "Heavy Fear",
    [6] = "Panic",
    [7] = "Critical",
    [8] = "Agony (Heavy Injury)",
}

resolve_mental_state_name = function(state_val)
    if state_val == nil then return "None / Inactive" end
    if not state.mental_enum_map then
        state.mental_enum_map = {}
        pcall(function()
            local possible_types = {
                "app.MentalStateDriver.MainState",
                "app.MentalStateDriver.MentalState",
                "app.MentalStateDriver.State",
                "app.MentalState",
                "app.MentalStateType",
                "app.player.MentalState"
            }
            for _, tname in ipairs(possible_types) do
                local t = sdk.find_type_definition(tname)
                if t then
                    local fields = t:get_fields()
                    if fields then
                        for _, f in ipairs(fields) do
                            if f:is_static() then
                                local val = f:get_data(nil)
                                if type(val) == "number" then
                                    state.mental_enum_map[val] = f:get_name()
                                end
                            end
                        end
                    end
                    break
                end
            end
        end)
    end
    if state.mental_enum_map and state.mental_enum_map[state_val] then
        return state.mental_enum_map[state_val]
    end
    return MENTAL_STATE_NAMES[state_val] or string.format("State_%d", state_val)
end

get_mental_state = function(player_go)
    if not player_go then return nil, nil, nil end
    local md = nil
    local ok_md, res_md = pcall(player_go.call, player_go, "getComponent(System.Type)", sdk.typeof("app.MentalStateDriver"))
    if ok_md and res_md then
        md = res_md
    else
        pcall(function() md = player_go:get_Component("app.MentalStateDriver") end)
    end
    if not md then return nil, nil, nil end
    
    local main_state = nil
    local sub_state = nil
    local state_flags = nil
    
    local ok_main, v_main = pcall(md.get_field, md, "_PrevMain")
    if ok_main and v_main ~= nil then
        main_state = v_main
    else
        pcall(function() main_state = md:call("get_MainState") or md:call("getMainState") or md:call("get_PrevMain") end)
    end
    
    local ok_sub, v_sub = pcall(md.get_field, md, "_PrevSub")
    if ok_sub and v_sub ~= nil then
        sub_state = v_sub
    end
    
    local ok_flags, v_flags = pcall(md.get_field, md, "<StateFlags>k__BackingField")
    if ok_flags and v_flags ~= nil then
        state_flags = v_flags
    end
    
    return main_state, sub_state, state_flags
end


local function is_player_temp_hand_down(player_go)
    if not player_go then return false end
    local psd = nil
    local ok_psd, res_psd = pcall(player_go.call, player_go, "getComponent(System.Type)", sdk.typeof("app.PlayerStanceDriver"))
    if ok_psd and res_psd then
        psd = res_psd
    else
        pcall(function() psd = player_go:get_Component("app.PlayerStanceDriver") end)
    end
    if not psd then return false end
    
    local ok_thd, thd = pcall(psd.get_field, psd, "_TempHandDownFrame")
    if ok_thd and thd ~= nil then
        return (thd == true)
    end
    local ok_c, res_c = pcall(psd.call, psd, "get_TempHandDownFrame")
    if ok_c and res_c ~= nil then
        return (res_c == true)
    end
    return false
end

local function is_player_aiming(player_go)
    if not player_go then return false end
    -- User confirmed: _IsHold on PlayerCameraPositionSetting is the aiming flag
    local ok, cps = pcall(player_go.call, player_go, "getComponent(System.Type)", sdk.typeof("app.PlayerCameraPositionSetting"))
    if ok and cps then
        local v = nil
        pcall(function() v = cps:get_field("_IsHold") end)
        if v ~= nil then return v == true end
        pcall(function() v = cps:get_field("<IsHold>k__BackingField") end)
        if v ~= nil then return v == true end
        local ok2, val = pcall(cps.call, cps, "get_IsHold")
        if ok2 and val ~= nil then return val == true end
        pcall(function() v = cps:get_field("_IsHoldOld") end)
        if v ~= nil then return v == true end
    end
    -- Fallback: HoldDriver (kept for completeness)
    local ok2, hd = pcall(player_go.call, player_go, "getComponent(System.Type)", sdk.typeof("app.PlayerHoldDriver"))
    if ok2 and hd then
        local v = nil
        pcall(function() v = hd:get_field("_IsInternalApplyHoldFront") end)
        if v ~= nil then return v == true end
        pcall(function() v = hd:get_field("_IsApplyHoldFront") end)
        if v ~= nil then return v == true end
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

local function get_native_gun_ammo()
    local pe = get_player_equipment()
    if not pe then return nil, nil end

    -- LIVE truth = the equipped weapon panel's lead loading item amount.
    -- (PlayerGun._AmmoStockCountForReload is a LAZY mirror that only refreshes
    -- on equip/reload events -- reading it mid-mag returns stale values!)
    local panel = nil
    pcall(function() panel = pe:get_field("_EquipPanelState") end)

    if panel then
        local target = nil
        pcall(function() target = panel:call("get_LeadLoadingItem()") end)
        if not target then
            local items = nil
            pcall(function() items = panel:get_field("<LoadingItems>k__BackingField") end)
            if items then
                pcall(function() target = items:get_element(0) end)
            end
        end
        if target then
            local amount_data = nil
            pcall(function() amount_data = target:get_field("_AmountData") end)
            if amount_data then
                local stock = nil
                pcall(function() stock = amount_data:call("get_Stock()") end)
                local cap = nil
                pcall(function() cap = target:call("get_StockCapacity()") end)
                if stock ~= nil and stock >= 0 then
                    return stock, (cap and cap > 0 and cap or 15)
                end
            end
        end
    end

    return nil, nil
end

local function get_gun_loaded_ammo_info()
    if state.is_dw_toggled then
        local total = (state.dw_right_ammo or 0) + (state.dw_left_ammo or 0)
        return total, 30
    end
    return get_native_gun_ammo()
end

local function set_gun_loaded_ammo_raw(count)
    -- Intentionally a no-op: direct store writes are reverted by the inventory
    -- republish job within a frame, and calling mutation methods (consume/
    -- reload) from script context has crashed the game. All ammo changes go
    -- through the game's own pipeline exclusively.
    return false
end

-- ==== Catalog fire-rate sync & regrip disable (ported from ====
-- ==== RealisticRateOfFire.lua)                                ====
-- Editing ONLY the live PlayerEquipment fields lets the game's own
-- recomputes (which read the weapon catalog ShootData) snap the interval
-- back to vanilla mid-burst -- the rate oscillates and firing feels
-- stuttery ("一卡一卡"). RROF solves this by editing the catalog source
-- data directly; we do the same, saving the previous value and restoring
-- it when the boost ends.

local DW_REGRIP_CONDITION_INDICES = { 0, 10 }

local function dw_try_field(obj, name)
    if not obj then return nil end
    local r; pcall(function() r = obj:get_field(name) end); return r
end

local function dw_get_scene()
    local sm = sdk.get_native_singleton("via.SceneManager")
    local t = sm and sdk.find_type_definition("via.SceneManager")
    if not sm or not t then return nil end
    local scene; pcall(function() scene = sdk.call_native_func(sm, t, "get_CurrentScene") end)
    return scene
end

local dw_type_wcr = nil
local function dw_foreach_catalog_table(fn)
    local scene = dw_get_scene()
    if not scene then return end
    if dw_type_wcr == nil then dw_type_wcr = sdk.typeof("app.WeaponCatalogRegister") end
    if not dw_type_wcr then return end

    local registers = {}
    pcall(function()
        local obj = scene:call("findGameObject(System.String)", "WeaponCatalog")
        if obj then
            local r = obj:call("getComponent(System.Type)", dw_type_wcr)
            if r then registers[#registers + 1] = r end
        end
    end)
    pcall(function()
        local comps = scene:call("findComponents(System.Type)", dw_type_wcr)
        if comps then
            local n = 0; pcall(function() n = comps:call("get_Count") end)
            for i = 0, n - 1 do
                local c; pcall(function() c = comps:call("get_Item", i) end)
                if c then registers[#registers + 1] = c end
            end
        end
    end)

    for _, reg in ipairs(registers) do
        local ud = dw_try_field(reg, "_WeaponEquipParamCatalogUserData")
        if not ud then pcall(function() ud = reg:call("get_WeaponEquipParamCatalogUserData") end) end
        ud = ud or dw_try_field(reg, "_PlayerWeaponParameterUserData")
            or dw_try_field(reg, "_WeaponCatalogUserData")
        local dt = nil
        if ud then
            dt = dw_try_field(ud, "_DataTable") or dw_try_field(ud, "_WeaponEquipParams")
            if not dt then pcall(function() dt = ud:call("get_DataTable") end) end
            if not dt then
                local cd = dw_try_field(ud, "_CatalogData")
                if cd then
                    dt = dw_try_field(cd, "_DataTable") or dw_try_field(cd, "_WeaponEquipParams")
                end
            end
        end
        if dt then fn(dt) end
    end
end

local function dw_normalize_key(value)
    if value == nil then return nil end
    local s = string.lower(tostring(value)):gsub("^%s+", ""):gsub("%s+$", "")
    if s:match("^[%a_]+%d+$") then return s end
    return nil
end

local function dw_entry_id(wd)
    local k = dw_normalize_key(dw_try_field(wd, "_WeaponID"))
    if k then return k end
    k = dw_normalize_key(dw_try_field(wd, "_WeaponCache"))
    if k then return k end
    local wp = dw_try_field(wd, "WeaponParameter") or dw_try_field(wd, "_WeaponParameter")
    if wp then
        return string.lower(tostring(wp)):match("([%a_]+%d+)")
    end
    return nil
end

local function dw_resolve_shoot_data(wd)
    if not wd then return nil end
    local ws = dw_try_field(wd, "_WeaponStructureParam") or dw_try_field(wd, "WeaponStructureParam")
    if not ws then
        local wp = dw_try_field(wd, "WeaponParameter") or dw_try_field(wd, "_WeaponParameter")
        if wp then ws = dw_try_field(wp, "_WeaponStructureParam") or dw_try_field(wp, "WeaponStructureParam") end
    end
    if not ws then return nil end
    local sdl = dw_try_field(ws, "_TypeOfShootData") or dw_try_field(ws, "TypeOfShootData")
    if not sdl then return nil end
    local c = 0; pcall(function() c = sdl:call("get_Count") end)
    if c <= 0 then return nil end
    local sd; pcall(function() sd = sdl:call("get_Item", 0) end)
    return sd
end

local function dw_catalog_write_interval(weapon_id, interval)
    if not weapon_id or not interval or interval <= 0 then return end
    dw_foreach_catalog_table(function(dt)
        local count = 0; pcall(function() count = dt:call("get_Count") end)
        for i = 0, count - 1 do
            local wd; pcall(function() wd = dt:call("get_Item", i) end)
            if wd and dw_entry_id(wd) == weapon_id then
                local sd = dw_resolve_shoot_data(wd)
                if sd then
                    pcall(function() sd:set_field("ShotInterval", interval) end)
                end
            end
        end
    end)
end

local function dw_catalog_boost(weapon_id, boosted_interval)
    if not state.catalog_saved_intervals[weapon_id] then
        -- capture the current catalog value once (restores exactly this later,
        -- even when RROF or a profile has installed its own value)
        local captured = nil
        dw_foreach_catalog_table(function(dt)
            if captured ~= nil then return end
            local count = 0; pcall(function() count = dt:call("get_Count") end)
            for i = 0, count - 1 do
                local wd; pcall(function() wd = dt:call("get_Item", i) end)
                if wd and dw_entry_id(wd) == weapon_id then
                    local sd = dw_resolve_shoot_data(wd)
                    if sd then
                        local v = dw_try_field(sd, "ShotInterval")
                        if v then captured = tonumber(v) end
                    end
                end
                if captured ~= nil then break end
            end
        end)
        if captured == nil then return end
        state.catalog_saved_intervals[weapon_id] = captured
        dbg("catalog interval saved: " .. weapon_id .. " = " .. tostring(captured))
    end
    dw_catalog_write_interval(weapon_id, boosted_interval)
end

local function dw_catalog_restore(weapon_id)
    local saved = state.catalog_saved_intervals[weapon_id]
    if saved == nil then
        -- self-healing after a script reload mid-boost: fall back to the
        -- known vanilla baseline so the catalog never stays boosted
        if weapon_id == state.vanilla_interval_weapon and state.current_vanilla_shot_interval then
            dw_catalog_write_interval(weapon_id, state.current_vanilla_shot_interval)
        end
        return
    end
    dw_catalog_write_interval(weapon_id, saved)
    state.catalog_saved_intervals[weapon_id] = nil
    dbg("catalog interval restored: " .. weapon_id .. " = " .. tostring(saved))
end

local function dw_catalog_restore_all()
    for weapon_id in pairs(state.catalog_saved_intervals) do
        dw_catalog_restore(weapon_id)
    end
end

-- Regrip animation disable (RROF approach): the regrip motion interrupts
-- the fire rhythm at boosted rates of fire -- a large part of the stutter.
local function dw_regrip_walk(fn)
    local cm = sdk.get_managed_singleton("app.CharacterManager")
    if not cm then return false end
    local ok_any = false
    pcall(function()
        local ctx = cm:call("getPlayerContextRef")
        if not ctx then return end
        local updater = ctx:get_field("<Updater>k__BackingField")
        if not updater then return end
        local input_driver = updater:get_field("<InputDriver>k__BackingField")
        if not input_driver then return end
        local reaction = input_driver:get_field("<Reaction>k__BackingField")
        if not reaction then return end
        local container = reaction:get_field("<Container>k__BackingField")
        if not container then return end
        local resident = container:get_field("<ResidentSettings>k__BackingField")
        if not resident then return end
        local settings = resident:get_field("_Settings")
        if not settings then return end
        local len = 0
        pcall(function() len = settings:call("get_Count") or 0 end)
        for _, idx in ipairs(DW_REGRIP_CONDITION_INDICES) do
            if idx < len then
                pcall(function()
                    local setting = settings:call("get_Item", idx)
                    if setting then
                        local condition = setting:get_field("_Condition")
                        if condition and fn(condition) then ok_any = true end
                    end
                end)
            end
        end
    end)
    return ok_any
end

local function dw_set_regrip_enabled(enabled)
    return dw_regrip_walk(function(condition)
        condition:set_field("_IsEnable", enabled)
        return true
    end)
end

local function dw_read_regrip_enabled()
    local val = nil
    dw_regrip_walk(function(condition)
        if val == nil then val = condition:get_field("_IsEnable") end
        return false -- read only
    end)
    return val
end

-- BodyAddCtrl recoil animation layer (RROF "third axe"): the add-on body layer
-- where per-shot recoil motions blend onto the character. Scaling BlendRate /
-- Speed tames how the rapidly-restarting recoil layer looks at boosted ROF.
local function dw_get_body_add_ctrl_layer()
    local p = ensure_player()
    if not p then return nil end
    local driver = nil
    pcall(function() driver = p:call("getComponent(System.Type)", sdk.typeof("app.BodyAddCtrlDriver")) end)
    if not driver then return nil end
    local layer = nil
    pcall(function() layer = driver:get_field("<Layer>k__BackingField") end)
    return layer
end

perform_dual_reload = function()
    local wep_key = state.current_wep_name or state.detected_raw_weapon
    -- pistol gate: reloading other weapon types must not touch the dual-wield counters
    if not is_valid_pistol_name(wep_key) then return end
    local left_cap = get_left_hand_capacity(wep_key)
    
    -- loader capacity from the live panel (PlayerGun CR field is unreliable)
    local _, native_cap = get_native_gun_ammo()
    local right_cap = get_right_hand_capacity(wep_key, native_cap)
    
    state.dw_right_cap = right_cap
    state.dw_right_ammo = right_cap
    state.dw_left_max_ammo = left_cap
    state.dw_left_ammo = left_cap
    if state.is_dw_toggled then
        sync_dual_ammo_to_game()
    end
    log.info(string.format("[DualWield] perform_dual_reload: Right=%d, Left=%d, Total=%d", right_cap, left_cap, right_cap + left_cap))
end

sync_dual_ammo_to_game = function()
    -- Counter-only by design: the game owns the real magazine through its own
    -- inventory pipeline (consumeLoading per shot / Inventory.reload on reload).
    -- Direct writes to the panel stores get reverted within a frame by the
    -- inventory's republish job, so we never touch them.
    state.custom_ammo_count = (state.dw_right_ammo or 0) + (state.dw_left_ammo or 0)
    state.custom_ammo_active = true
end

on_dual_wield_activated = function()
    local native_stock, native_cap = get_native_gun_ammo()
    dbg(string.format("activate: native_stock=%s native_cap=%s", tostring(native_stock), tostring(native_cap)))
    -- native_stock can legitimately be 0 (right gun empty). It must STAY 0:
    -- only a real reload may refill the right gun, not re-toggling dual wield.
    state.dw_right_ammo = math.max(0, native_stock or 0)
    state.dw_right_cap = get_right_hand_capacity(state.current_wep_name or state.detected_raw_weapon, native_cap)
    
    -- remember the player's Inventory instance for the reload-boost hook
    state.player_inv_addr = nil
    local pe = get_player_equipment()
    if pe then
        local inv = pe:get_field("_Inventory")
        if inv then state.player_inv_addr = inv:get_address() end
    end
    
    local wep_key = state.current_wep_name or state.detected_raw_weapon
    local left_cap = get_left_hand_capacity(wep_key)
    state.dw_left_max_ammo = left_cap
    state.dw_left_ammo = left_cap
    state.is_left_turn = false
    
    -- NOTE: the +left_cap bullets enter the game's magazine through the reload
    -- pipeline (reload while dual wielding gets its count boosted by the
    -- Inventory.reload hook above). Toggling alone does not conjure ammo.
    log.info(string.format("[DualWield] Activated: Right=%d (cap %d), Left=%d/%d. Reload to fill both.", state.dw_right_ammo, state.dw_right_cap or 0, state.dw_left_ammo, state.dw_left_max_ammo))
end

on_dual_wield_deactivated = function()
    local right_rem = state.dw_right_ammo or 0
    local left_rem = state.dw_left_ammo or 0
    dbg(string.format("deactivate: right_rem=%d left_rem=%d", right_rem, left_rem))
    -- restore any boosted catalog intervals (RROF-style sync)
    dw_catalog_restore_all()
    state.dw_left_ammo = 0
    state.custom_ammo_count = right_rem
    state.custom_ammo_active = false
    -- No game calls here (calling inventory mutation methods from script
    -- context crashed the game twice). None are needed: left-hand shots were
    -- paid by the virtual mag, so the real magazine already equals the right
    -- gun's remaining ammo. The left gun's unfired bullets vanish with it.
    log.info(string.format("[DualWield] Deactivated: right keeps %d, left's %d unfired bullets are gone.", right_rem, left_rem))
end

local function set_gun_loaded_ammo(count)
    if not count or count < 0 then return false end
    state.custom_ammo_count = count
    state.custom_ammo_active = (count > 0)
    return set_gun_loaded_ammo_raw(count)
end

local function get_equipped_weapon_native_interval(pe_obj)
    local pe = pe_obj or get_player_equipment()
    if not pe then return nil end
    local cur_wep = pe:call("getEquipWeapon()")
    if cur_wep then
        local asd = cur_wep:get_field("_AttachShootData")
        if asd then
            local si = asd:get_field("ShotInterval")
            if si and si > 0.001 then return si end
        end
    end
    local si = pe:get_field("_ShotInterval")
    if si and si > 0.001 then return si end
    return nil
end

get_effective_fire_settings = function(pe_obj)
    local wep_key = state.current_wep_name or state.detected_raw_weapon
    local clean_name = wep_key and tostring(wep_key):lower():match("([%a_]+%d+)") or (wep_key and tostring(wep_key):lower())
    
    local pe = pe_obj or get_player_equipment()
    local native_int = get_equipped_weapon_native_interval(pe)
    
    -- Priority 1: Immutable weapon table (arm0007 = 0.750s, arm0003 = 0.200s)
    -- Priority 2: State captured rate / Persisted rate / Dynamic read
    local base_interval = (clean_name and VANILLA_WEAPON_INTERVALS[clean_name])
        or (clean_name and state.vanilla_rates and state.vanilla_rates[clean_name])
        or state.current_vanilla_shot_interval
        or native_int
        or DEFAULT_VANILLA_HANDGUN_INTERVAL
        
    state.current_vanilla_shot_interval = base_interval
    local base_type = state.current_vanilla_shot_type or (pe and pe:get_field("_EquipShotType")) or 0
    
    if cfg.custom_fire_rate then
        return (cfg.shot_interval or 0.08), (cfg.force_full_auto and 1 or base_type), base_interval
    end
    
    if cfg.dw_double_fire_rate and state.is_dw_toggled then
        local mult = cfg.dw_fire_rate_multiplier or 2.0
        if mult <= 0.01 then mult = 1.0 end
        local double_interval = base_interval / mult
        -- RROF "Smooth Semi-Auto" approach: full-auto ANIMATION pipeline layers
        -- the fire motion continuously instead of restarting it every shot.
        local shot_type = (cfg.force_full_auto or cfg.dw_full_auto_anim) and 1 or base_type
        return double_interval, shot_type, base_interval
    end
    
    return base_interval, base_type, base_interval
end

apply_fire_rate_to_all = function(target_interval, target_type)
    local pe = get_player_equipment()
    if pe then
        -- GUN-TYPE GATE: never touch anything except dual-wield-capable pistols,
        -- and only when the live equipped weapon matches the weapon the captured
        -- vanilla baseline belongs to (prevents cross-weapon contamination).
        local live_wep = nil
        pcall(function()
            local ok_id, wid = pcall(pe.get_field, pe, "<EquipWeaponID>k__BackingField")
            if ok_id and wid then
                local ok_s, s = pcall(wid.call, wid, "ToString()")
                if ok_s and s then live_wep = tostring(s):lower() end
            end
        end)
        if not live_wep or not is_valid_pistol_name(live_wep) then return end
        if state.vanilla_interval_weapon and live_wep ~= state.vanilla_interval_weapon then return end
        if target_interval and target_interval > 0 then
            pe:set_field("_ShotInterval", target_interval)
            pe:set_field("_CalcShotInterval", target_interval)
            pcall(function()
                local excess = pe:get_field("_ExcessShotInterval")
                if type(excess) == "number" and excess > target_interval then
                    pe:set_field("_ExcessShotInterval", target_interval)
                end
            end)
            state.last_applied_interval = target_interval
        end
        if target_type ~= nil then
            pe:set_field("_EquipShotType", target_type)
        end
        -- NOTE: We NEVER overwrite cur_wep:_AttachShootData.ShotInterval!
        -- Mutating _AttachShootData in memory corrupts the master weapon asset
        -- and causes compounding multi-cycle acceleration!

        -- CATALOG SYNC (RROF approach): keep the catalog ShootData in agreement
        -- with the applied rate. The game recomputes its shot interval from
        -- this table; leaving it vanilla made the rate oscillate between
        -- boosted and vanilla mid-burst (the "一卡一卡" stutter).
        if cfg.dw_catalog_sync and live_wep and state.current_vanilla_shot_interval then
            if target_interval and target_interval < state.current_vanilla_shot_interval - 0.0005 then
                dw_catalog_boost(live_wep, target_interval)
            else
                dw_catalog_restore(live_wep)
            end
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
    local player_go = ensure_player()
    
    if not state.logged_type_inspection then
        state.logged_type_inspection = true
        pcall(function()
            local pe = get_player_equipment()
            if pe then
                local td = pe:get_type_definition()
                local methods = td:get_methods()
                local cur_wep = pe:call("getEquipWeapon()")
                local f = io.open("c:\\Users\\Motoka\\RE9-LHandIKForceEnable\\re9_methods.txt", "w")
                if f then
                    f:write("=== PlayerEquipment Methods ===\n")
                    for _, m in ipairs(methods) do
                        f:write(m:get_name() .. "\n")
                    end
                    if cur_wep then
                        local wtd = cur_wep:get_type_definition()
                        f:write("\n=== EquipWeapon Type: " .. wtd:get_full_name() .. " ===\n")
                        for _, m in ipairs(wtd:get_methods()) do
                            f:write(m:get_name() .. "\n")
                        end
                    end
                    f:close()
                end
            end
        end)
    end
    
    -- 1. Check weapon switching state: when switching weapon, turn off dual wield and holster left pistol
    local is_changing_weapon = is_player_changing_weapon()
    if is_changing_weapon then
        if state.is_dw_toggled then
            state.is_dw_toggled = false
            state.is_playing_draw_anim = false
            on_dual_wield_deactivated()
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
    
    -- Reload detection & replenishment
    local is_rel = is_player_reloading(player_go)
    if is_rel then
        state.was_reloading_state = true
    elseif state.was_reloading_state and not is_rel then
        state.was_reloading_state = false
        if perform_dual_reload then perform_dual_reload() end
    end
    
    -- Auto-sync fire rate whenever is_dw_toggled state transitions
    if state.last_dw_toggle_state ~= state.is_dw_toggled then
        state.last_dw_toggle_state = state.is_dw_toggled
        apply_fire_rate_now()
    end
    
    local equipped_raw = get_equipped_weapon_id_string()
    state.detected_raw_weapon = equipped_raw
    
    -- Hydrate the vanilla fire-rate baseline for the current weapon from the
    -- persisted table. Covers script reloads mid-session, where the in-game
    -- fields may still hold rates this script applied earlier.
    if state.current_vanilla_shot_interval == nil and not state.is_dw_toggled
        and is_valid_pistol_name(equipped_raw) then
        local saved = equipped_raw and state.vanilla_rates and state.vanilla_rates[equipped_raw]
        if saved and saved > 0.001 then
            state.current_vanilla_shot_interval = saved
            state.vanilla_interval_weapon = equipped_raw
            dbg("vanilla rate hydrated: " .. tostring(equipped_raw) .. " = " .. tostring(saved))
            -- normalize the (possibly dirty) in-game fields right away
            apply_fire_rate_now()
        end
    end
    
    local is_pistol = is_valid_pistol_name(equipped_raw)
    state.current_is_pistol = is_pistol
    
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
            dw_catalog_restore_all()
            state.current_wep_name = nil
            state.right_wep_go = nil
            state.cached_right_wep_go = nil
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
        
        -- Right weapon resolve: get_right_weapon() only returns the GO while its
        -- DrawSelf is TRUE, so once the game hides the right gun it returns nil.
        -- Keep a cached reference so DrawSelf mirroring keeps working while hidden.
        local rw = get_right_weapon(equipped_raw)
        if rw then
            state.right_wep_go = rw
            state.cached_right_wep_go = rw
        elseif state.cached_right_wep_go then
            local ok_v, v = pcall(state.cached_right_wep_go.call, state.cached_right_wep_go, "get_Valid")
            if ok_v and v then
                state.right_wep_go = state.cached_right_wep_go
            else
                state.cached_right_wep_go = nil
            end
        end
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

    -- Mirror left DrawSelf to right DrawSelf (user request: if right hidden, left hidden; if right shown, left shown; don't cancel dual wield)
    -- Skipped during draw/holster animations (their frame-based show/hide logic owns visibility there)
    if state.left_wep_go and state.right_wep_go and state.is_dw_toggled
        and not state.is_playing_draw_anim and not state.is_playing_holster_anim then
        pcall(function()
            local rd = state.right_wep_go:call("get_DrawSelf") == true
            local ld = state.left_wep_go:call("get_DrawSelf") == true
            if ld ~= rd then
                state.left_wep_go:call("set_DrawSelf", rd)
            end
        end)
    end
    
    -- Update reload state live from player animation motion layers
    local is_rel, reason, layer_str = is_player_reloading(state.player_go)
    state.debug_all_active_layers = layer_str
    state.debug_reload_reason = reason
    
    -- Mental State & Player Stance Tracking (_TempHandDownFrame)
    local m_main, m_sub, m_flags = get_mental_state(state.player_go)
    state.current_mental_state = m_main
    state.current_mental_sub_state = m_sub
    state.current_mental_flags = m_flags
    state.is_agony = (cfg.release_on_agony and m_main == 8)
    state.is_temp_hand_down = (cfg.release_on_hand_down and is_player_temp_hand_down(state.player_go))
    -- Agony exception: if aiming, keep left clone (don't release)
    local is_aiming = is_player_aiming(state.player_go)
    state.is_aiming = is_aiming
    local agony_effective = state.is_agony and not is_aiming
    state.is_agony_effective = agony_effective

    -- Action-release detection (layer conditions, IK-script style).
    -- Only meaningful while the left mirroring is actually running.
    do
        local active, why = false, nil
        if cfg.action_release_enabled and (state.is_dw_toggled or state.is_playing_holster_anim) and state.player_go then
            active, why = get_active_action_release(get_motion_layers(state.player_go))
        end
        if state.is_action_release ~= active then
            dbg("action release -> " .. tostring(active) .. " " .. tostring(why))
        end
        state.is_action_release = active
        state.action_release_reason = why
    end
    
    -- Release just ended (reload OR action release)? Capture left arm pose for
    -- the silky smooth blend-back transition.
    -- Agony only counts when NOT aiming (per user request)
    local is_released_now = is_rel or state.is_action_release or agony_effective or state.is_temp_hand_down
    if state.was_left_released and not is_released_now then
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
                log.info("[DualWield] Release ended -> captured left arm pose for smooth blend-out.")
            end
        end
    end
    -- HverD/E 0160 Hold: treat like rapid-fire (force right-hand only, suppress left clone)
    state.is_hverd_hold = is_player_in_hverd_hold(state.player_go)
    if state.is_hverd_hold then is_released_now = true end
    state.was_left_released = is_released_now
    state.is_reloading = is_rel
    if is_rel then
        state.custom_ammo_active = false
    end
    state.is_rapid_fire = is_player_rapid_firing(state.player_go)
    
    -- Regrip disable while dual wielding (RROF approach): the regrip motion
    -- interrupts the fire rhythm at boosted rates. Restore on dual-off, but
    -- only if WE disabled it and it was originally enabled (RROF-safe).
    if cfg.dw_disable_regrip then
        if state.is_dw_toggled and not state.regrip_disabled_by_us then
            local was_enabled = dw_read_regrip_enabled()
            if dw_set_regrip_enabled(false) then
                state.regrip_disabled_by_us = true
                state.regrip_was_enabled = (was_enabled ~= false)
                dbg("regrip disabled (was_enabled=" .. tostring(state.regrip_was_enabled) .. ")")
            end
        elseif not state.is_dw_toggled and state.regrip_disabled_by_us then
            if state.regrip_was_enabled then
                dw_set_regrip_enabled(true)
            end
            state.regrip_disabled_by_us = false
            dbg("regrip restored")
        end
    elseif state.regrip_disabled_by_us then
        if state.regrip_was_enabled then dw_set_regrip_enabled(true) end
        state.regrip_disabled_by_us = false
    end

    -- Recoil animation layer override (RROF third axe): enforce BlendRate/Speed
    -- on the body's add-on recoil layer while dual wielding; restore once when off.
    if cfg.dw_recoil_anim_override and state.is_dw_toggled then
        local layer = dw_get_body_add_ctrl_layer()
        if layer then
            pcall(function()
                layer:call("set_BlendRate", cfg.dw_recoil_anim_force)
                layer:call("set_Speed", cfg.dw_recoil_anim_speed)
            end)
            state.recoil_layer_custom = true
        end
    elseif state.recoil_layer_custom then
        local layer = dw_get_body_add_ctrl_layer()
        if layer then
            pcall(function()
                layer:call("set_BlendRate", 1.0)
                layer:call("set_Speed", 1.0)
            end)
        end
        state.recoil_layer_custom = false
    end

    -- Update global state flag for other scripts: active during dual wield toggle AND during holster animation,
    -- but released during reload or a matched action-release condition
    local is_dw_active_or_holstering = (state.is_dw_toggled or state.is_playing_holster_anim) and not is_released_now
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
                                        -- match the live-sync target: include the lower-arm
                                        -- rotation offset, or the handoff pops at anim end
                                        if bname == "L_Arm_Lower" and (cfg.l_arm_lower_offset_x ~= 0.0 or cfg.l_arm_lower_offset_y ~= 0.0 or cfg.l_arm_lower_offset_z ~= 0.0) then
                                            target_dw_q = qmul(target_dw_q, euler_to_quat(cfg.l_arm_lower_offset_x, cfg.l_arm_lower_offset_y, cfg.l_arm_lower_offset_z))
                                        end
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
                    
                    -- Capture resting transform ONLY when strictly idle (NOT in recoil, NOT reloading, NOT rapid-firing, NOT HverD hold)
                    if not is_in_recoil and not state.is_reloading and not state.is_rapid_fire and not state.is_hverd_hold then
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
                                if state.is_reloading or state.is_rapid_fire or state.is_hverd_hold or state.is_action_release or state.is_agony_effective or state.is_temp_hand_down then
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
                                    
                                    -- 2. 右手枪按权重平滑混合回静止姿态（不再硬钉死——硬切换是顿挫来源之一）
                                    blend_joint_to_steady(src_j, steady, (cfg.dw_suppress_recoil and w_left or 0.0) * 0.85)
                                elseif w_right > 0.001 then
                                    -- 【右手开枪】：
                                    -- 1. 右手枪自然播放原版开枪动作 (不做干扰)
                                    -- 2. 左手枪按权重平滑混合回静止姿态（同样不再硬钉死）
                                    if steady then
                                        blend_joint_to_steady(dst_j, steady, (cfg.dw_suppress_recoil and w_right or 0.0) * 0.85)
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
    
    if cfg.sync_arm_posture and not state.is_reloading and not state.is_rapid_fire and not state.is_hverd_hold and not state.is_action_release and not state.is_agony_effective and not state.is_temp_hand_down then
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
                        
                        if state.r_upper_last_target_r and quat_near(q_R, state.r_upper_last_target_r, NEAR) then
                            arx, ary, arz, arw = state.r_upper_last_anim_r.x, state.r_upper_last_anim_r.y, state.r_upper_last_anim_r.z, state.r_upper_last_anim_r.w
                        end
                        
                        local true_q_R = {x=arx, y=ary, z=arz, w=arw}
                        
                        if not is_in_recoil then
                            state.steady_r_upper = {x=arx, y=ary, z=arz, w=arw}
                        end
                        local steady_upper = state.steady_r_upper or true_q_R
                        
                        -- Smooth soft cushioning for right arm during left shot
                        -- (sup_* = suppression weights, can be disabled via cfg)
                        local sup_left = cfg.dw_suppress_recoil and w_left or 0.0
                        local sup_right = cfg.dw_suppress_recoil and w_right or 0.0
                        local active_q_R = true_q_R
                        if sup_left > 0.001 then
                            active_q_R = quat_slerp(true_q_R, steady_upper, sup_left * 0.85)
                        end
                        
                        -- Write ONLY while actively transforming (offset set or damping
                        -- active). With the attack-ramped weights the transform converges
                        -- continuously back to the anim value, so stopping the writes at
                        -- the window edge no longer pops. Keeping the write/tracking ON
                        -- every frame broke the anti-feedback invariant and pinned the
                        -- aim pose (the "arm stays bent" bug).
                        local has_r_offset = (cfg.r_arm_offset_x ~= 0.0 or cfg.r_arm_offset_y ~= 0.0 or cfg.r_arm_offset_z ~= 0.0)
                        if has_r_offset or sup_left > 0.001 then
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
                        if sup_right > 0.001 then
                            active_q_L = quat_slerp(true_q_R, steady_upper, sup_right * 0.85)
                        end
                        local q_off_L = euler_to_quat(cfg.l_arm_offset_x, cfg.l_arm_offset_y, cfg.l_arm_offset_z)
                        local new_q_L = qmul(active_q_L, q_off_L)
                        
                        if is_blending_reload and state.reload_end_rot[bname] then
                            new_q_L = quat_slerp(state.reload_end_rot[bname], new_q_L, reload_t)
                        end
                        set_rotation_from_table(l_bone, new_q_L)
                    elseif bname == "Arm_Lower" then
                        local w_left = get_recoil_weight(state.left_shot_time, 0.5)
                        local w_right = get_recoil_weight(state.right_shot_time, 0.5)
                        local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                        
                        if not state.steady_r_bones then state.steady_r_bones = {} end
                        if not is_in_recoil then
                            state.steady_r_bones[bname] = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        end
                        local steady_b = state.steady_r_bones[bname] or {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        
                        -- anti-feedback: if the field still holds the value WE wrote last
                        -- frame, fall back to the stored pre-offset animation value
                        local NEAR = 0.0001
                        local arx, ary, arz, arw = q_R.x, q_R.y, q_R.z, q_R.w
                        if state.r_lower_last_target_r and quat_near(q_R, state.r_lower_last_target_r, NEAR) then
                            arx, ary, arz, arw = state.r_lower_last_anim_r.x, state.r_lower_last_anim_r.y, state.r_lower_last_anim_r.z, state.r_lower_last_anim_r.w
                        end
                        local true_q_R = {x=arx, y=ary, z=arz, w=arw}
                        
                        -- RIGHT lower arm: rotation offset + soft damping during left shots
                        local sup_left = cfg.dw_suppress_recoil and w_left or 0.0
                        local sup_right = cfg.dw_suppress_recoil and w_right or 0.0
                        local active_q_R = true_q_R
                        if sup_left > 0.001 then
                            active_q_R = quat_slerp(true_q_R, steady_b, sup_left * 0.85)
                        end
                        -- Write only while actively transforming (same invariant as
                        -- Arm_Upper above -- always-on tracking pinned the aim pose)
                        local has_r_lower_offset = (cfg.r_arm_lower_offset_x ~= 0.0 or cfg.r_arm_lower_offset_y ~= 0.0 or cfg.r_arm_lower_offset_z ~= 0.0)
                        if has_r_lower_offset or sup_left > 0.001 then
                            local q_off_R = euler_to_quat(cfg.r_arm_lower_offset_x, cfg.r_arm_lower_offset_y, cfg.r_arm_lower_offset_z)
                            local new_q_R = qmul(active_q_R, q_off_R)
                            set_rotation_from_table(r_bone, new_q_R)
                            state.r_lower_last_anim_r = {x=arx, y=ary, z=arz, w=arw}
                            state.r_lower_last_target_r = {x=new_q_R.x, y=new_q_R.y, z=new_q_R.z, w=new_q_R.w}
                        else
                            state.r_lower_last_anim_r = nil
                            state.r_lower_last_target_r = nil
                        end
                        
                        -- LEFT lower arm: mirror right's anim value + offset (+ damping during right shots)
                        local active_q_L = true_q_R
                        if sup_right > 0.001 then
                            active_q_L = quat_slerp(true_q_R, steady_b, sup_right * 0.85)
                        end
                        local q_off_L = euler_to_quat(cfg.l_arm_lower_offset_x, cfg.l_arm_lower_offset_y, cfg.l_arm_lower_offset_z)
                        local new_q_L = qmul(active_q_L, q_off_L)
                        if is_blending_reload and state.reload_end_rot[bname] then
                            new_q_L = quat_slerp(state.reload_end_rot[bname], new_q_L, reload_t)
                        end
                        set_rotation_from_table(l_bone, new_q_L)
                        
                        -- position offsets: absolute base+delta writes (never read back our
                        -- own write, so no drift); restore the base once when zeroed out
                        local has_r_lower_pos = (cfg.r_arm_lower_pos_x ~= 0.0 or cfg.r_arm_lower_pos_y ~= 0.0 or cfg.r_arm_lower_pos_z ~= 0.0)
                        if has_r_lower_pos then
                            if not state.r_lower_base_pos then
                                local p = r_bone:call("get_LocalPosition")
                                if p then state.r_lower_base_pos = {x = p.x, y = p.y, z = p.z} end
                            end
                            if state.r_lower_base_pos then
                                r_bone:call("set_LocalPosition", Vector3f.new(
                                    state.r_lower_base_pos.x + cfg.r_arm_lower_pos_x,
                                    state.r_lower_base_pos.y + cfg.r_arm_lower_pos_y,
                                    state.r_lower_base_pos.z + cfg.r_arm_lower_pos_z))
                            end
                        elseif state.r_lower_base_pos then
                            r_bone:call("set_LocalPosition", Vector3f.new(
                                state.r_lower_base_pos.x, state.r_lower_base_pos.y, state.r_lower_base_pos.z))
                            state.r_lower_base_pos = nil
                        end
                        
                        local has_l_lower_pos = (cfg.l_arm_lower_pos_x ~= 0.0 or cfg.l_arm_lower_pos_y ~= 0.0 or cfg.l_arm_lower_pos_z ~= 0.0)
                        if has_l_lower_pos then
                            if not state.l_lower_base_pos then
                                local p = l_bone:call("get_LocalPosition")
                                if p then state.l_lower_base_pos = {x = p.x, y = p.y, z = p.z} end
                            end
                            if state.l_lower_base_pos then
                                l_bone:call("set_LocalPosition", Vector3f.new(
                                    state.l_lower_base_pos.x + cfg.l_arm_lower_pos_x,
                                    state.l_lower_base_pos.y + cfg.l_arm_lower_pos_y,
                                    state.l_lower_base_pos.z + cfg.l_arm_lower_pos_z))
                            end
                        elseif state.l_lower_base_pos then
                            l_bone:call("set_LocalPosition", Vector3f.new(
                                state.l_lower_base_pos.x, state.l_lower_base_pos.y, state.l_lower_base_pos.z))
                            state.l_lower_base_pos = nil
                        end
                    elseif bname == "Arm_Clavicle" or bname == "Arm_Hand" or bname == "Hand_Palm" then
                        local w_left = get_recoil_weight(state.left_shot_time, 0.5)
                        local w_right = get_recoil_weight(state.right_shot_time, 0.5)
                        local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                        
                        if not state.steady_r_bones then state.steady_r_bones = {} end
                        if not is_in_recoil then
                            state.steady_r_bones[bname] = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        end
                        local steady_b = state.steady_r_bones[bname] or {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        
                        local target_L = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        local sup_left = cfg.dw_suppress_recoil and w_left or 0.0
                        local sup_right = cfg.dw_suppress_recoil and w_right or 0.0
                        if sup_right > 0.001 then
                            -- Right shot: damp the left arm toward steady (weighted, continuous)
                            target_L = quat_slerp({x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, sup_right * 0.85)
                        end
                        -- damp the right arm toward steady on left shots only (conditional write:
                        -- always-writing hand/palm/clavicle interfered with the aim posture)
                        if sup_left > 0.001 then
                            set_rotation_from_table(r_bone, quat_slerp(
                                {x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, sup_left * 0.85))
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
        end)
        if not ok then log.info("Sync Arm Error: " .. tostring(err)) end
    end
end)

-- Reload boost (magazine mode only): rewrites the count argument of the game's
-- OWN Inventory.reload/reloadDirect calls while dual wielding, so one reload
-- fills both guns. Pure argument rewrite -- the game still does everything.
pcall(function()
    local inv_type = sdk.find_type_definition("app.Inventory")
    if not inv_type then return end

    local function bump_reload_args(args)
        if (cfg.dw_ammo_mode or "credit") ~= "magazine" then return end
        if not state.is_dw_toggled then return end
        if not state.player_inv_addr then
            local pe = get_player_equipment()
            if pe then
                local inv = pe:get_field("_Inventory")
                if inv then state.player_inv_addr = inv:get_address() end
            end
        end
        if not state.player_inv_addr then return end
        local this_inv = tonumber(sdk.to_int64(args[2]) or 0) or 0
        if this_inv ~= state.player_inv_addr then return end
        local n = tonumber(sdk.to_int64(args[4]) or 0) or 0
        local left_cap = state.dw_left_max_ammo or get_left_hand_capacity(state.current_wep_name or state.detected_raw_weapon)
        if left_cap <= 0 then return end
        args[4] = sdk.to_ptr(n + left_cap)
        log.info(string.format("[DualWield] Reload boosted by left mag: %d -> %d", n, n + left_cap))
    end

    local m1 = inv_type:get_method("reload(app.Inventory.PanelKey, System.Int32, app.ItemID)")
    dbg("hook Inventory.reload: installed=" .. tostring(m1 ~= nil))
    if m1 then
        sdk.hook(m1,
            function(args)
                bump_reload_args(args)
                return sdk.PreHookResult.CALL_ORIGINAL
            end,
            function(retval) return retval end
        )
    end

    local m2 = inv_type:get_method("reloadDirect(app.Inventory.PanelKey, System.Int32, app.ItemID)")
    dbg("hook Inventory.reloadDirect: installed=" .. tostring(m2 ~= nil))
    if m2 then
        sdk.hook(m2,
            function(args)
                bump_reload_args(args)
                return sdk.PreHookResult.CALL_ORIGINAL
            end,
            function(retval) return retval end
        )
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
            local m_main_ui, m_sub_ui, m_flags_ui = get_mental_state(p_ui)
            state.current_mental_state = m_main_ui
            state.current_mental_sub_state = m_sub_ui
            state.current_mental_flags = m_flags_ui
            state.is_temp_hand_down = (cfg.release_on_hand_down and is_player_temp_hand_down(p_ui))
            state.is_aiming = is_player_aiming(p_ui)
            state.is_agony = (cfg.release_on_agony and m_main_ui == 8)
            state.is_agony_effective = state.is_agony and not state.is_aiming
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
        imgui.text_colored(string.format("HverD/E 0160 Hold (Layer0): %s %s", state.is_hverd_hold and "ACTIVE [Right Hand Only]" or "Inactive", state.is_hverd_hold and ("=> "..(get_layer0_motion_name(p_ui) or "")) or ""), state.is_hverd_hold and 0xFF44FF44 or 0xFFAAAAAA)
        -- Mental State (app.MentalStateDriver) Status Display
        local m_state_val = state.current_mental_state
        local m_name = resolve_mental_state_name(m_state_val)
        if state.is_agony_effective then
            imgui.text_colored(string.format(">>> AGONY ACTIVE [State 8: %s] (濒死重伤 - 已释放左手动画复制与IK) <<<", m_name), 0xFFFF3333)
        elseif state.is_agony and state.is_aiming then
            imgui.text_colored(string.format(">>> AGONY [State 8: %s] BUT AIMING - 保持左手复制 <<<", m_name), 0xFF00FF00)
        elseif state.is_agony or m_state_val == 8 then
            imgui.text_colored(string.format(">>> AGONY ACTIVE [State 8: %s] (濒死重伤 - 已释放左手动画复制与IK) <<<", m_name), 0xFFFF3333)
        else
            imgui.text_colored(string.format("Mental State: %s (ID: %s) [Sub: %s, Flags: %s]", m_name, tostring(m_state_val or "None"), tostring(state.current_mental_sub_state or 0), tostring(state.current_mental_flags or 0)), (m_state_val and m_state_val > 0) and 0xFF00FFFF or 0xFFAAAAAA)
        end
        
        local cag, nag = imgui.checkbox("濒死/剧痛状态 (Agony 8) 自动释放左手动画复制", cfg.release_on_agony)
        if cag then cfg.release_on_agony = nag end
        
        if state.is_temp_hand_down then
            imgui.text_colored(">>> TEMP HAND DOWN ACTIVE (_TempHandDownFrame - 放下/低垂手臂姿态已释放左手) <<<", 0xFFFF8800)
        end
        local chd, nhd = imgui.checkbox("放下手臂/低垂姿态 (_TempHandDownFrame) 自动释放左手动画复制", cfg.release_on_hand_down)
        if chd then cfg.release_on_hand_down = nhd end

        if state.is_action_release then
            imgui.text_colored(">>> ACTION RELEASE (动作释放中 - 左手/左手枪已放开) <<<", 0xFF00FF00)
            imgui.text_colored("Trigger: " .. tostring(state.action_release_reason or "?"), 0xFF00FF00)
        else
            imgui.text_colored("--- Action Release (动作释放): Inactive ---", 0xFFAAAAAA)
        end
        if imgui.tree_node("Action Release Conditions (动作释放条件表)") then
            local c_ar, n_ar = imgui.checkbox("启用动作释放 (Action Release Enabled)", cfg.action_release_enabled)
            if c_ar then cfg.action_release_enabled = n_ar end
            imgui.text("语义: 组间 OR, 组内 AND; b=Bank m=Mot, *=通配, NOT=反向, invalid=无效动作ID")
            for gi, group in ipairs(ACTION_RELEASE_CONDITIONS) do
                local parts = {}
                for _, c in ipairs(group) do
                    local inv = c._invert and "NOT " or ""
                    table.insert(parts, string.format("%sL%d b:%s m:%s",
                        inv, c.layer or -1,
                        c.bank ~= nil and tostring(c.bank) or "*",
                        c.mot ~= nil and tostring(c.mot) or "*"))
                end
                imgui.bullet_text("#" .. gi .. ": " .. table.concat(parts, " AND "))
            end
            imgui.tree_pop()
        end
        imgui.text("Active Layers: " .. tostring(state.debug_all_active_layers or "Searching player..."))
        imgui.separator()
        imgui.spacing()
        
        if imgui.tree_node("【枪械弹药与射速设置 (Gun Ammo & Fire Rate)】") then
            local cur_ammo, cur_cap = get_gun_loaded_ammo_info()
            local wep_key = state.current_wep_name or state.detected_raw_weapon
            local left_cap = get_left_hand_capacity(wep_key)
            
            imgui.text_colored(string.format("右手主手枪子弹: %d 发", state.dw_right_ammo or (cur_ammo or 0)), 0xFF00FF00)
            if state.is_dw_toggled then
                imgui.text_colored(string.format("左手副手枪子弹: %d / %d 发 (型号: %s)", state.dw_left_ammo or 0, left_cap, tostring(wep_key or "Handgun")), (state.dw_left_ammo and state.dw_left_ammo > 0) and 0xFF00FFFF or 0xFF8888FF)
                imgui.text_colored(string.format("双持合并总子弹: %d 发", (state.dw_right_ammo or 0) + (state.dw_left_ammo or 0)), 0xFFFFFF00)
                
                if imgui.button("手动装满左右手子弹 (Manual Full Reload)") then
                    if perform_dual_reload then perform_dual_reload() end
                end
                imgui.same_line()
                if imgui.button("清空左右手子弹 (Test Empty 0)") then
                    -- counters only; the real magazine empties by firing/reload
                    state.dw_right_ammo = 0
                    state.dw_left_ammo = 0
                end
                
                if (state.dw_left_ammo or 0) <= 0 and (state.dw_right_ammo or 0) > 0 then
                    imgui.text_colored(">>> 左手已打空: 仅右手开火 (按 T 重新拔枪或换弹可装满左手) <<<", 0xFF00AAFF)
                elseif (state.dw_right_ammo or 0) <= 0 and (state.dw_left_ammo or 0) > 0 then
                    imgui.text_colored(">>> 右手已打空: 仅左手开火 (需换弹补充右手) <<<", 0xFFFFAA00)
                elseif (state.dw_right_ammo or 0) <= 0 and (state.dw_left_ammo or 0) <= 0 then
                    imgui.text_colored(">>> 左右手均已打空: 请换弹 <<<", 0xFFFF0000)
                end
            else
                imgui.text_colored(string.format("单手持枪子弹: %d 发 (左手副枪未拔出)", state.dw_right_ammo or (cur_ammo or 0)), 0xFFAAAAAA)
            end
            
            imgui.spacing()
            local c_ai, n_ai = imgui.drag_int("手动调整右手子弹 (Right Ammo)", state.dw_right_ammo or 15, 1, 0, 999)
            if c_ai then
                state.dw_right_ammo = n_ai
                if state.is_dw_toggled then
                    sync_dual_ammo_to_game()
                else
                    set_gun_loaded_ammo(n_ai)
                end
            end
            
            if state.is_dw_toggled then
                local c_li, n_li = imgui.drag_int("手动调整左手子弹 (Left Ammo)", state.dw_left_ammo or 0, 1, 0, left_cap)
                if c_li then
                    state.dw_left_ammo = n_li
                    sync_dual_ammo_to_game()
                end
            end
            
            imgui.spacing()
            imgui.separator()
            imgui.text("【射速状态与倍率 (Fire Rate Monitor & Scaling)】")
            
            local eff_interval, eff_type, base_interval = get_effective_fire_settings()
            local base_rpm = (base_interval and base_interval > 0.001) and math.floor(60.0 / base_interval) or 0
            local eff_rpm = (eff_interval and eff_interval > 0.001) and math.floor(60.0 / eff_interval) or 0
            
            imgui.text(string.format("手枪原版单手基准射速: %.3fs/发 (约 %d 发/分)", base_interval or 0.20, base_rpm))
            imgui.text(string.format("当前实际生效射速: %.3fs/发 (约 %d 发/分)", eff_interval or 0.20, eff_rpm))
            
            local c_bi, n_bi = imgui.drag_float("基准单手射速微调 (Base Interval)", state.current_vanilla_shot_interval or base_interval or 0.20, 0.01, 0.05, 2.0)
            if c_bi then
                state.current_vanilla_shot_interval = n_bi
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

            imgui.spacing()
            local ccs, ncs = imgui.checkbox("目录数据同步-防卡顿 (Catalog Sync, RROF-style)", cfg.dw_catalog_sync)
            if ccs then
                cfg.dw_catalog_sync = ncs
                apply_fire_rate_now()
            end
            if imgui.is_item_hovered() then
                imgui.set_tooltip("把加速射速同步写入武器目录源数据，防止游戏重算时射速回跳（卡顿感的来源）")
            end
            local crg, nrg = imgui.checkbox("双持时禁用重握动画 (Disable Regrip, RROF-style)", cfg.dw_disable_regrip)
            if crg then cfg.dw_disable_regrip = nrg end
            if imgui.is_item_hovered() then
                imgui.set_tooltip("重握动画会在高射速下打断射击节奏（RealisticRateOfFire 同款处理）")
            end
            local cfa, nfa = imgui.checkbox("双持时全自动扳机 (Full-Auto Trigger) [慎用]", cfg.dw_full_auto_anim)
            if cfa then
                cfg.dw_full_auto_anim = nfa
                apply_fire_rate_now()
            end
            if imgui.is_item_hovered() then
                imgui.set_tooltip("真实切换为全自动扳机：摁住连发，且游戏会改用弯臂持枪姿态集（瞄准时手伸不直）。默认关闭")
            end
            local csr2, nsr2 = imgui.checkbox("射击时软抑制另一只手 (Suppress Opposite Hand)", cfg.dw_suppress_recoil)
            if csr2 then cfg.dw_suppress_recoil = nsr2 end
            if imgui.is_item_hovered() then
                imgui.set_tooltip("另一只手臂/枪在射击时平滑混合回静止姿态。已改为渐入+连续混合（无硬切换）；关闭可对比测试抑制是否为顿挫来源")
            end
            imgui.spacing()
            local cra, nra = imgui.checkbox("后坐动画层调节-第三板斧 (Recoil Anim Layer)", cfg.dw_recoil_anim_override)
            if cra then cfg.dw_recoil_anim_override = nra end
            if imgui.is_item_hovered() then
                imgui.set_tooltip("RROF 第三板斧：双持期间调节身体附加后坐动画层的混合强度与播放速度，让高频重启的后坐动画更利落。关闭双持自动恢复 1.0/1.0")
            end
            if cfg.dw_recoil_anim_override then
                local cf, nf = imgui.drag_float("后坐动画混合强度 (Blend Force)", cfg.dw_recoil_anim_force, 0.01, 0.0, 1.0)
                if cf then cfg.dw_recoil_anim_force = nf end
                local cs2, ns2 = imgui.drag_float("后坐动画播放速度 (Play Speed)", cfg.dw_recoil_anim_speed, 0.05, 0.1, 5.0)
                if cs2 then cfg.dw_recoil_anim_speed = ns2 end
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

            imgui.spacing()
            if imgui.tree_node("Arm_Lower Offsets (前臂 偏转/偏移)") then
                imgui.text("右手前臂旋转 Right Lower Rotation (deg)")
                local rlx, nlx = imgui.drag_float("R Lower Rot X", cfg.r_arm_lower_offset_x, 0.5, -180.0, 180.0)
                if rlx then cfg.r_arm_lower_offset_x = nlx end
                local rly, nly = imgui.drag_float("R Lower Rot Y", cfg.r_arm_lower_offset_y, 0.5, -180.0, 180.0)
                if rly then cfg.r_arm_lower_offset_y = nly end
                local rlz, nlz2 = imgui.drag_float("R Lower Rot Z", cfg.r_arm_lower_offset_z, 0.5, -180.0, 180.0)
                if rlz then cfg.r_arm_lower_offset_z = nlz2 end

                imgui.text("左手前臂旋转 Left Lower Rotation (deg)")
                local llx, nlx2 = imgui.drag_float("L Lower Rot X", cfg.l_arm_lower_offset_x, 0.5, -180.0, 180.0)
                if llx then cfg.l_arm_lower_offset_x = nlx2 end
                local lly, nly2 = imgui.drag_float("L Lower Rot Y", cfg.l_arm_lower_offset_y, 0.5, -180.0, 180.0)
                if lly then cfg.l_arm_lower_offset_y = nly2 end
                local llz, nlz3 = imgui.drag_float("L Lower Rot Z", cfg.l_arm_lower_offset_z, 0.5, -180.0, 180.0)
                if llz then cfg.l_arm_lower_offset_z = nlz3 end

                imgui.spacing()
                imgui.text("右手前臂位置 Right Lower Position")
                local rpx, npx = imgui.drag_float("R Lower Pos X", cfg.r_arm_lower_pos_x, 0.1, -50.0, 50.0)
                if rpx then cfg.r_arm_lower_pos_x = npx end
                local rpy, npy = imgui.drag_float("R Lower Pos Y", cfg.r_arm_lower_pos_y, 0.1, -50.0, 50.0)
                if rpy then cfg.r_arm_lower_pos_y = npy end
                local rpz, npz = imgui.drag_float("R Lower Pos Z", cfg.r_arm_lower_pos_z, 0.1, -50.0, 50.0)
                if rpz then cfg.r_arm_lower_pos_z = npz end

                imgui.text("左手前臂位置 Left Lower Position")
                local lpx, npx2 = imgui.drag_float("L Lower Pos X", cfg.l_arm_lower_pos_x, 0.1, -50.0, 50.0)
                if lpx then cfg.l_arm_lower_pos_x = npx2 end
                local lpy, npy2 = imgui.drag_float("L Lower Pos Y", cfg.l_arm_lower_pos_y, 0.1, -50.0, 50.0)
                if lpy then cfg.l_arm_lower_pos_y = npy2 end
                local lpz, npz2 = imgui.drag_float("L Lower Pos Z", cfg.l_arm_lower_pos_z, 0.1, -50.0, 50.0)
                if lpz then cfg.l_arm_lower_pos_z = npz2 end

                imgui.tree_pop()
            end

            imgui.tree_pop()
        end
        
        imgui.tree_pop()
    end
end)
