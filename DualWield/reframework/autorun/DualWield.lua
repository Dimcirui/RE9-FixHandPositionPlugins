-- Single-instance guard: REFramework loads the autorun folder RECURSIVELY, so
-- backup copies of this file (e.g. autorun\temp\DualWield.lua) would load as a
-- SECOND fully-armed instance -- double hooks, double left-arm mirroring, and
-- the _G interop exports (_G.DualWieldGetLeftCloneAddrs etc.) getting owned by
-- the wrong instance. First copy loaded wins; later copies disable themselves.
-- (Please keep backups OUTSIDE the autorun\ folder.)
if _G.__DualWield_InstanceActive then
    log.warn("[DualWield] Duplicate copy detected -- this instance disabled.")
    return
end
_G.__DualWield_InstanceActive = true

-- DualWield.lua
-- Final version for RE9 Dual Wielding (arm0007) with Toggle & Weapon Check
-- Optimized: cached types/joints, FRAME_CLOCK, VALID_PISTOL cache, OFFSET_QUATS, ARM_BONES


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
    r_arm_offset_y = 18.0,
    r_arm_offset_z = 6.5,
    l_arm_offset_x = 0.0,
    l_arm_offset_y = 55.0,
    l_arm_offset_z = 40.0,

    -- Arm_Lower (前臂) rotation offsets in degrees, same semantics as above
    r_arm_lower_offset_x = 0.0,
    r_arm_lower_offset_y = -18.0,
    r_arm_lower_offset_z = -6.5,
    l_arm_lower_offset_x = 0.0,
    l_arm_lower_offset_y = 3.5,
    l_arm_lower_offset_z = -6.0,
    -- Arm_Lower local position offsets (absolute base+delta, no per-frame drift)
    r_arm_lower_pos_x = 0.0,
    r_arm_lower_pos_y = 0.0,
    r_arm_lower_pos_z = 0.0,
    l_arm_lower_pos_x = 0.0,
    l_arm_lower_pos_y = 0.0,
    l_arm_lower_pos_z = 0.0,
    dw_offset_blend_in = 0.4,
    dw_offset_blend_out = 0.4,

    -- L_Arm_Hand forward aim (dual-wield aiming)
    -- 读取R_Arm_Hand世界旋转覆盖到L_Arm_Hand世界，带偏转微调与blend缓冲
    l_hand_aim_enabled = true,
    l_hand_aim_x = -90.0,
    l_hand_aim_y = -70.0,
    l_hand_aim_z = -10.0,
    -- FPS 第一人称专用微调（精确平行解算模式，0 = 与右枪严格平行）
    l_hand_aim_fps_x = 0.0,
    l_hand_aim_fps_y = 0.0,
    l_hand_aim_fps_z = 0.0,
    l_hand_aim_blend_in = 0.0,
    l_hand_aim_blend_out = 0.0,
    l_hand_aim_use_world = true, -- false=局部覆盖(防转身自转,推荐), true=世界覆盖(R世界->L世界)
    
    sync_weapon_anim = true,
    sync_arm_posture = true,
    action_release_enabled = true,
    release_on_agony       = true,
    release_on_hand_down   = true,
    agony_blend_out        = 0.35,
    alternating_fire = true,
    play_draw_anim        = true,
    draw_anim_speed       = 1.6,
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
    dw_suppress_recoil      = true,   -- 开启对侧手后坐力抑制 (防止开火时另一只手跟着抖动)
    dw_suppress_strength    = 0.95,    -- 抑制强度 (1.0 = 100% 绝对静止锁定，绝无晃动泄露)
    dw_suppress_duration    = 0.45,   -- 抑制超时保护时间 (秒)
                                      -- (now continuous: attack ramp + weighted blend, no hard switches;
                                      --  toggle off to A/B test whether suppression is a stutter source)
    -- RROF "third axe": scale the body's add-on recoil animation layer while
    -- dual wielding. BlendRate = strength on the body, Speed = playback speed.
    -- Restored to 1.0/1.0 when dual wield turns off.
    dw_recoil_anim_override = true,
    dw_recoil_anim_force    = 1.0,    -- BlendRate while dual wielding (0..1)
    dw_recoil_anim_speed    = 1.3,    -- playback speed while dual wielding
    custom_fire_rate        = false,
    shot_interval           = 0.08,
    force_full_auto         = false
}

-- ===== Performance Caches (no per-frame allocations) =====
local TYPE_CACHE = {}
local function get_type(name)
    local t = TYPE_CACHE[name]
    if not t then
        t = sdk.find_type_definition(name)
        TYPE_CACHE[name] = t
    end
    return t
end

-- Constant bone arrays (reused every frame)
local ARM_BONES = {
    "Arm_Clavicle", "Arm_Upper", "Arm_Lower", "Arm_Hand", "Hand_Palm",
    "Hand_IndexF_1", "Hand_IndexF_2", "Hand_IndexF_3",
    "Hand_MiddleF_1", "Hand_MiddleF_2", "Hand_MiddleF_3",
    "Hand_RingF_1", "Hand_RingF_2", "Hand_RingF_3",
    "Hand_PinkyF_1", "Hand_PinkyF_2", "Hand_PinkyF_3",
    "Hand_ThumbF_1", "Hand_ThumbF_2", "Hand_ThumbF_3"
}
local MUZZLE_BONES = {"vfx_muzzle1", "vfx_muzzle2", "vfx_muzzle3"}

-- Valid pistol cache (populated on first preload)
local VALID_PISTOL_WIDS = nil
local VALID_PISTOL_NAMES = nil

-- Frame clock cache (single os.clock per frame)
local FRAME_CLOCK = 0

-- Reusable Vector3f
local TMP_VEC3 = nil

local state = {
    request_sent = false,
    request_time = 0,
    left_wep_go = nil,
    right_wep_go = nil,
    player_go = nil,
    is_dw_toggled = false,
    was_key_down = false,
    current_is_pistol = false,
    is_first_person = false,
    
    current_wep_name = nil,
    weapon_dw_preference = {},  -- [wep_name] = boolean, remembers DW toggle state per weapon
    weapon_dw_left_ammo = {},   -- [wep_name] = number, saves remaining left-hand ammo per weapon
    last_processed_weapon = nil, -- tracks weapon changes to trigger synchronized draw
    cached_left_weps = {},      -- wep_name -> GameObject
    preload_requested = {},     -- wep_name -> timestamp
    last_preload_time = 0,
    last_scene_addr = nil,
    last_player_addr = nil,
    was_player_dead = false,
    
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
    is_left_turn = false,
    shot_hand = "right",
    pending_consume = nil,

    -- L_Hand aim forward blend state
    l_hand_aim_weight = 0.0,
    l_hand_aim_enter_t = 0,
    l_hand_aim_leave_t = 0,
    dw_offset_weight = 0.0,
    dw_offset_enter_t = 0,
    dw_offset_leave_t = 0,

    -- Joint & steady caches (reused)
    joint_cache = {},
    last_wep_name_for_joints = nil,
    steady_r_upper = nil,
    r_lower_last_anim_r = nil,
    r_lower_last_target_r = nil,
    steady_r_bones = {},
    steady_wep_joints = {},
    reload_end_rot = {}
}

-- Left Hand Ammo Capacities Table
local LEFT_HAND_AMMO_CAPACITIES = {
    ["arm0007"] = 9,
    ["arm0003"] = 10,
    -- ["arm0005"] = 1,
    ["arm0000"] = 15,
    -- ["arm0006"] = 5,
    -- ["arm0400"] = 5,
    -- ["arm0500"] = 40,
}
local DEFAULT_LEFT_HAND_CAPACITY = 10

local function get_left_hand_capacity(wep_name)
    if not wep_name then return DEFAULT_LEFT_HAND_CAPACITY end
    local clean_name = tostring(wep_name):lower():match("([%a_]+%d+)") or tostring(wep_name):lower()
    return LEFT_HAND_AMMO_CAPACITIES[clean_name] or DEFAULT_LEFT_HAND_CAPACITY
end

-- Right Hand (main gun) Ammo Capacities Table
local RIGHT_HAND_AMMO_CAPACITIES = {
    ["arm0007"] = 9,
    ["arm0003"] = 10,
    -- ["arm0005"] = 1,
    ["arm0000"] = 15,
    -- ["arm0006"] = 5,
    -- ["arm0400"] = 5,
    -- ["arm0500"] = 40,
}

-- Immutable Vanilla Weapon Fire Intervals (Seconds per Shot)
local VANILLA_WEAPON_INTERVALS = {
    ["arm0007"] = 0.750, -- Snapper / Heavy Handgun
    ["arm0003"] = 0.700, -- Silence 9
    -- ["arm0005"] = 1.000, -- Magnum
    ["arm0000"] = 0.600, -- Matild
    -- ["arm0006"] = 0.800, -- Revolver No.2
    -- ["arm0400"] = 1.500,
    -- ["arm0500"] = 0.102,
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
    -- Must start with arm00 or arm0500
    if string.sub(name, 1, 5) ~= "arm00" then
        return false
    end
    -- Exclude arm0005 and arm0006 as requested by user
    if name == "arm0005" or name == "arm0006" then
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
    { { layer = 3, bank = 0 },
      { layer = 3, bank = 0, mot = 0, _invert = true },
      { layer = 3, bank = 0, mot = 5, _invert = true },
      { layer = 3, bank = 0, mot = 6, _invert = true },
      { layer = 3, bank = 0, mot = 7, _invert = true },
    },                   -- 可能是一些闲置动作
    -- { { layer = 0, bank = 5 } },         -- 从高处跳下来
    { { layer = 0, bank = 10, mot = 22} }, -- 面对敌人时冲刺 run for enemy
    { { layer = 0, bank = 10, mot = 602} },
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

local function dbg(msg) end -- debug file logging disabled

-- Vanilla fire-rate baseline cache: in-memory only (no external JSON persistence)
state.vanilla_rates = {}
local function save_vanilla_rates() end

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
local dw_catalog_write_interval -- 前向声明 (装备钩子在定义之前, 闭包捕获需要)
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
                state.pending_consume = "left"
                state.left_shot_time = now
                state.is_left_turn = false
                fired_left = true
            else
                state.shot_hand = "right"
                state.pending_consume = "right"
                state.right_shot_time = now
                state.is_left_turn = true
                fired_left = false
            end
        else
            state.shot_hand = "right"
            state.pending_consume = "right"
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
        
        -- Muzzle flash alignment
        if state.right_wep_go and state.left_wep_go then
            pcall(function()
                local rt = state.right_wep_go:call("get_Transform")
                local lt = state.left_wep_go:call("get_Transform")
                if rt and lt then
                    local m_bones = {"vfx_muzzle1", "vfx_muzzle2", "vfx_muzzle3"}
                    for _, mb in ipairs(m_bones) do
                        local r_muz = rt:call("getJointByName(System.String)", mb)
                        local l_muz = lt:call("getJointByName(System.String)", mb)
                        if r_muz and l_muz then
                            if fired_left then
                                -- Left shot: move the real right gun's muzzle to the left gun's world position
                                local p = l_muz:call("get_Position")
                                local q = l_muz:call("get_Rotation")
                                if p and q then
                                    r_muz:call("set_Position", p)
                                    r_muz:call("set_Rotation", q)
                                end
                            else
                                -- Right shot: restore the real right gun's muzzle to its normal local transform
                                -- (The left gun's joints have never been modified, so they hold the pristine local transform)
                                local lp = l_muz:call("get_LocalPosition")
                                local lq = l_muz:call("get_LocalRotation")
                                if lp and lq then
                                    r_muz:call("set_LocalPosition", lp)
                                    r_muz:call("set_LocalRotation", lq)
                                end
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
                    if n > 0 and state.is_dw_toggled and state.pending_consume == "left" and (state.dw_left_ammo or 0) > 0 then
                        local take = math.min(n, state.dw_left_ammo)
                        state.dw_left_ammo = state.dw_left_ammo - take
                        local rest = n - take
                        state.pending_consume = nil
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
                    state.pending_consume = nil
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
                                        -- POISON GUARD: a script reload while the dual-wield
                                        -- boost was active leaves the CATALOG holding the boosted
                                        -- interval. The game re-publishes that value on equip, and
                                        -- a naive capture here would memorialize the BOOST as
                                        -- "vanilla" forever (fire rate stays fast with no repro).
                                        -- If a static baseline exists and the live value is far
                                        -- FASTER than it, trust the static and heal both the
                                        -- fields and the catalog.
                                        local known = VANILLA_WEAPON_INTERVALS[wname]
                                        local vi_final = vi
                                        if known and vi < known * 0.8 then
                                            log.info(string.format(
                                                "[DualWield] Poisoned capture blocked: %s live=%.4f < static=%.4f (healing to static)",
                                                wname, vi, known))
                                            vi_final = known
                                            pcall(function()
                                                pe:set_field("_ShotInterval", known)
                                                pe:set_field("_CalcShotInterval", known)
                                            end)
                                            dw_catalog_write_interval(wname, known)
                                        end
                                        state.current_vanilla_shot_interval = vi_final
                                        state.current_vanilla_shot_type = vt or 0
                                        state.vanilla_interval_weapon = wname
                                        state.vanilla_rates[wname] = vi_final
                                        save_vanilla_rates()
                                        dbg("vanilla rate captured: " .. wname .. " = " .. tostring(vi_final))
                                    end
                                end)
                            end
                        end
                        
                        -- Only touch the fire-rate fields while dual wielding.
                        -- Writing here on plain equip (single wield) overrode the
                        -- game's own per-weapon value with the static table --
                        -- arm0500's real rate was wrong until a dual-wield toggle
                        -- cycle happened to rewrite it. Single wield = hands off.
                        if state.is_dw_toggled and apply_fire_rate_now then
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

-- Precomputed offset quaternions (updated when cfg changes via UI or at init)
local OFFSET_QUATS = {
    r_arm = nil,
    l_arm = nil,
    r_arm_lower = nil,
    l_arm_lower = nil,
    weapon_fine = nil,
    l_hand_aim = nil,
}
local function update_offset_quats()
    OFFSET_QUATS.r_arm = euler_to_quat(cfg.r_arm_offset_x, cfg.r_arm_offset_y, cfg.r_arm_offset_z)
    OFFSET_QUATS.l_arm = euler_to_quat(cfg.l_arm_offset_x, cfg.l_arm_offset_y, cfg.l_arm_offset_z)
    OFFSET_QUATS.r_arm_lower = euler_to_quat(cfg.r_arm_lower_offset_x, cfg.r_arm_lower_offset_y, cfg.r_arm_lower_offset_z)
    OFFSET_QUATS.l_arm_lower = euler_to_quat(cfg.l_arm_lower_offset_x, cfg.l_arm_lower_offset_y, cfg.l_arm_lower_offset_z)
    OFFSET_QUATS.weapon_fine = euler_to_quat(cfg.off_rot_x, cfg.off_rot_y, cfg.off_rot_z)
    OFFSET_QUATS.l_hand_aim = euler_to_quat(cfg.l_hand_aim_x, cfg.l_hand_aim_y, cfg.l_hand_aim_z)
end
-- init after helpers are defined
update_offset_quats()

-- Embedded draw/holster animation data (originally dual_wield_draw_anim.json).
-- Each frame entry: { t, then one {x,y,z,w} quaternion per bone in DRAW_ANIM_BONES order }
local DRAW_ANIM_BONES = {
    "L_Arm_Clavicle", "L_Arm_Upper", "L_Arm_Lower", "L_Arm_Hand",
    "L_Hand_Palm", "L_Hand_ThumbF_1", "L_Hand_ThumbF_2", "L_Hand_ThumbF_3",
    "L_Hand_IndexF_1", "L_Hand_IndexF_2", "L_Hand_IndexF_3", "L_Hand_MiddleF_1",
    "L_Hand_MiddleF_2", "L_Hand_MiddleF_3", "L_Hand_RingF_1", "L_Hand_RingF_2",
    "L_Hand_RingF_3", "L_Hand_PinkyF_1", "L_Hand_PinkyF_2", "L_Hand_PinkyF_3",
}
local DRAW_ANIM_RAW = {
    {0.0, {0.416839, 0.345249, -0.613547, 0.574986}, {0.168082, -0.049433, -0.566045, 0.805542}, {-0.0, -0.362635, -0.0, 0.931931}, {0.071765, 0.156142, 0.105475, 0.979461}, {-0.206014, -0.040388, -0.106043, 0.971948}, {0.580662, -0.460772, 0.116122, 0.661088}, {2e-06, 3e-06, -0.274345, 0.961631}, {0.0, -1e-06, -0.141035, 0.990005}, {0.039877, -0.070357, -0.007098, 0.996699}, {-1e-06, 4e-06, -0.25347, 0.967343}, {-1e-06, -0.0, -0.138916, 0.990304}, {-0.012094, -0.004374, -0.07605, 0.997021}, {-1e-06, 4e-06, -0.277417, 0.96075}, {-2e-06, -0.0, -0.138059, 0.990424}, {0.038752, 0.130974, -0.063042, 0.98862}, {3e-06, -1.6e-05, -0.271105, 0.96255}, {1e-06, 2e-06, -0.196285, 0.980547}, {0.009471, 0.174343, -0.113656, 0.978058}, {6e-06, -2.1e-05, -0.327124, 0.944981}, {1e-06, -1e-06, -0.144032, 0.989573}},
    {0.0167, {0.418617, 0.341595, -0.609926, 0.579709}, {0.188911, -0.043689, -0.563575, 0.802986}, {-0.0, -0.40837, -0.0, 0.912816}, {0.083197, 0.198178, 0.105675, 0.970895}, {-0.203925, -0.040611, -0.10596, 0.972388}, {0.589857, -0.467765, 0.110542, 0.64888}, {2e-06, 3e-06, -0.275847, 0.961202}, {0.0, -1e-06, -0.133509, 0.991048}, {0.040822, -0.073034, -0.02874, 0.996079}, {-0.0, 4e-06, -0.231077, 0.972936}, {-1e-06, -0.0, -0.123227, 0.992378}, {-0.008976, 0.002521, -0.120707, 0.992644}, {-1e-06, 3e-06, -0.310673, 0.950517}, {-2e-06, -0.0, -0.166011, 0.986124}, {0.043975, 0.13708, -0.099534, 0.984565}, {5e-06, -1.6e-05, -0.300782, 0.953693}, {0.0, 2e-06, -0.2266, 0.973988}, {0.009412, 0.178482, -0.147863, 0.972724}, {7e-06, -2.1e-05, -0.353394, 0.935475}, {1e-06, -1e-06, -0.169071, 0.985604}},
    {0.0333, {0.423114, 0.336247, -0.602803, 0.586976}, {0.221303, -0.041943, -0.550193, 0.804085}, {-0.0, -0.487418, -1e-06, 0.873169}, {0.116339, 0.278542, 0.088994, 0.949189}, {-0.203562, -0.040651, -0.105945, 0.972464}, {0.588663, -0.476835, 0.106141, 0.644079}, {2e-06, 3e-06, -0.27043, 0.96274}, {2e-06, -1e-06, -0.125567, 0.992085}, {0.040235, -0.077427, -0.035438, 0.995555}, {-0.0, 4e-06, -0.214355, 0.976756}, {-2e-06, -0.0, -0.108183, 0.994131}, {-0.008368, 0.00638, -0.139326, 0.990191}, {-1e-06, 3e-06, -0.325825, 0.94543}, {-2e-06, -0.0, -0.18024, 0.983623}, {0.047737, 0.140923, -0.115405, 0.982112}, {5e-06, -1.6e-05, -0.313822, 0.949482}, {1e-06, 2e-06, -0.243202, 0.969976}, {0.010667, 0.18572, -0.160485, 0.96935}, {7e-06, -2e-05, -0.364546, 0.931186}, {1e-06, -1e-06, -0.1832, 0.983076}},
    {0.05, {0.427727, 0.330028, -0.594724, 0.595345}, {0.248882, -0.042745, -0.529858, 0.809618}, {-0.0, -0.565547, -1e-06, 0.824716}, {0.152672, 0.346784, 0.053253, 0.923903}, {-0.204447, -0.040554, -0.105982, 0.972278}, {0.579404, -0.486921, 0.102606, 0.645501}, {2e-06, 3e-06, -0.259782, 0.965667}, {1e-06, -1e-06, -0.117215, 0.993107}, {0.038346, -0.082947, -0.030252, 0.995356}, {-2e-06, 4e-06, -0.202372, 0.979309}, {1e-06, -0.0, -0.094121, 0.995561}, {-0.009253, 0.007643, -0.137392, 0.990444}, {-1e-06, 3e-06, -0.326582, 0.945169}, {-2e-06, -0.0, -0.183099, 0.983094}, {0.050432, 0.142664, -0.11497, 0.981777}, {5e-06, -1.6e-05, -0.313779, 0.949496}, {0.0, 2e-06, -0.248434, 0.968649}, {0.01304, 0.1951, -0.156409, 0.968144}, {7e-06, -2.1e-05, -0.36379, 0.931481}, {1e-06, -1e-06, -0.188055, 0.982158}},
    {0.0667, {0.432383, 0.322748, -0.585609, 0.60493}, {0.272569, -0.052897, -0.502209, 0.818959}, {-0.0, -0.636536, -0.0, 0.771247}, {0.192188, 0.408987, 0.004401, 0.892062}, {-0.206111, -0.040373, -0.106051, 0.971927}, {0.56428, -0.496808, 0.099826, 0.65177}, {2e-06, 3e-06, -0.24559, 0.969374}, {1e-06, -1e-06, -0.108455, 0.994101}, {0.035374, -0.088961, -0.016191, 0.995275}, {0.0, 4e-06, -0.19415, 0.980972}, {-2e-06, -0.0, -0.081376, 0.996683}, {-0.011026, 0.006972, -0.120254, 0.992657}, {-1e-06, 3e-06, -0.316392, 0.948628}, {-2e-06, -0.0, -0.176883, 0.984232}, {0.052227, 0.142761, -0.10241, 0.983058}, {5e-06, -1.6e-05, -0.303975, 0.95268}, {0.0, 2e-06, -0.244521, 0.969644}, {0.01643, 0.205739, -0.140359, 0.96835}, {7e-06, -2.1e-05, -0.354155, 0.935187}, {1e-06, -1e-06, -0.18522, 0.982697}},
    {0.0833, {0.437064, 0.315077, -0.57629, 0.614485}, {0.286733, -0.068115, -0.47474, 0.829317}, {-0.0, -0.690118, -1e-06, 0.723696}, {0.210836, 0.429536, -0.041049, 0.877133}, {-0.20808, -0.040157, -0.106133, 0.971507}, {0.545494, -0.505381, 0.097776, 0.661413}, {3e-06, 2e-06, -0.229555, 0.973296}, {0.0, -1e-06, -0.099293, 0.995058}, {0.031606, -0.09483, 0.003715, 0.994985}, {-0.0, 4e-06, -0.188694, 0.982036}, {-1e-06, -0.0, -0.070285, 0.997527}, {-0.013254, 0.005076, -0.093196, 0.995547}, {-1e-06, 3e-06, -0.298595, 0.95438}, {-2e-06, -0.0, -0.163829, 0.986489}, {0.053182, 0.141821, -0.081851, 0.985068}, {5e-06, -1.6e-05, -0.287679, 0.957727}, {1e-06, 2e-06, -0.233629, 0.972326}, {0.020633, 0.21681, -0.116999, 0.968958}, {6e-06, -2.1e-05, -0.338597, 0.940932}, {1e-06, -1e-06, -0.176245, 0.984346}},
    {0.1, {0.44197, 0.307599, -0.567331, 0.623042}, {0.294998, -0.086847, -0.451177, 0.837779}, {-0.0, -0.728064, -0.0, 0.685509}, {0.181558, 0.422971, -0.093213, 0.882861}, {-0.209885, -0.039961, -0.106207, 0.971119}, {0.52529, -0.511784, 0.096428, 0.67294}, {2e-06, 2e-06, -0.213407, 0.976963}, {0.0, -1e-06, -0.089731, 0.995966}, {0.027432, -0.099951, 0.026442, 0.994263}, {-0.0, 4e-06, -0.184996, 0.982739}, {-1e-06, -0.0, -0.061185, 0.998127}, {-0.015502, 0.002601, -0.061559, 0.99798}, {-1e-06, 4e-06, -0.276556, 0.960998}, {-2e-06, -0.0, -0.146163, 0.989261}, {0.053348, 0.140495, -0.057454, 0.986972}, {4e-06, -1.6e-05, -0.268165, 0.963373}, {1e-06, 2e-06, -0.217892, 0.975973}, {0.025215, 0.22753, -0.09099, 0.969183}, {6e-06, -2.1e-05, -0.320081, 0.94739}, {1e-06, -1e-06, -0.162654, 0.986683}},
    {0.1167, {0.446325, 0.300368, -0.559914, 0.630134}, {0.311906, -0.114796, -0.432529, 0.838126}, {-0.0, -0.754173, -0.0, 0.656676}, {0.132605, 0.419644, -0.12916, 0.888613}, {-0.211049, -0.039833, -0.106255, 0.970866}, {0.505988, -0.515503, 0.095692, 0.684891}, {3e-06, 2e-06, -0.198895, 0.980021}, {0.0, -1e-06, -0.079773, 0.996813}, {0.023363, -0.103779, 0.048991, 0.993118}, {-0.0, 4e-06, -0.182043, 0.983291}, {-1e-06, -0.0, -0.054408, 0.998519}, {-0.017235, 9.3e-05, -0.030719, 0.999379}, {-0.0, 4e-06, -0.253705, 0.967282}, {-2e-06, -0.0, -0.126148, 0.992011}, {0.052815, 0.139414, -0.033406, 0.98826}, {4e-06, -1.6e-05, -0.248788, 0.968558}, {0.0, 2e-06, -0.19948, 0.979902}, {0.029463, 0.237169, -0.066981, 0.968709}, {6e-06, -2.1e-05, -0.301654, 0.953417}, {1e-06, -1e-06, -0.145988, 0.989286}},
    {0.1333, {0.449389, 0.293742, -0.555464, 0.635}, {0.34102, -0.148721, -0.420259, 0.827629}, {-0.0, -0.770686, -0.0, 0.637215}, {0.112032, 0.417219, -0.105258, 0.895711}, {-0.211107, -0.039827, -0.106258, 0.970854}, {0.489942, -0.516337, 0.095391, 0.695883}, {3e-06, 2e-06, -0.187798, 0.982208}, {0.0, -1e-06, -0.069424, 0.997587}, {0.019993, -0.105832, 0.068363, 0.99183}, {-0.0, 4e-06, -0.178823, 0.983881}, {-1e-06, -0.0, -0.050289, 0.998735}, {-0.017796, -0.002018, -0.006086, 0.999821}, {-0.0, 4e-06, -0.233569, 0.97234}, {-2e-06, -0.0, -0.106048, 0.994361}, {0.051727, 0.139134, -0.013936, 0.988823}, {4e-06, -1.6e-05, -0.232957, 0.972487}, {1e-06, 2e-06, -0.180579, 0.983561}, {0.032417, 0.245057, -0.049612, 0.967696}, {5e-06, -2.1e-05, -0.286435, 0.9581}, {1e-06, -1e-06, -0.127803, 0.9918}},
    {0.15, {0.452846, 0.288744, -0.552577, 0.637351}, {0.373254, -0.185916, -0.409783, 0.811292}, {-0.0, -0.783037, -0.0, 0.621975}, {0.105143, 0.425268, -0.058325, 0.897045}, {-0.209589, -0.039993, -0.106195, 0.971183}, {0.479531, -0.514289, 0.095268, 0.704614}, {3e-06, 2e-06, -0.18189, 0.983319}, {0.0, -1e-06, -0.058688, 0.998276}, {0.017956, -0.105684, 0.081588, 0.990884}, {0.0, 4e-06, -0.174308, 0.984691}, {-1e-06, -0.0, -0.049158, 0.998791}, {-0.016437, -0.003345, 0.006952, 0.999835}, {-1e-06, 4e-06, -0.219735, 0.97556}, {-2e-06, -0.0, -0.088179, 0.996105}, {0.050244, 0.140141, -0.003265, 0.988851}, {3e-06, -1.6e-05, -0.224133, 0.974559}, {1e-06, 2e-06, -0.1634, 0.98656}, {0.032963, 0.250552, -0.043482, 0.966564}, {5e-06, -2.1e-05, -0.277588, 0.9607}, {1e-06, -1e-06, -0.109666, 0.993969}},
    {0.1667, {0.456359, 0.285093, -0.550497, 0.638288}, {0.39408, -0.213057, -0.402142, 0.798492}, {-0.0, -0.787167, -0.0, 0.61674}, {0.099139, 0.433431, -0.021119, 0.895468}, {-0.206013, -0.040384, -0.106047, 0.971947}, {0.477113, -0.50934, 0.095022, 0.709864}, {3e-06, 2e-06, -0.182952, 0.983122}, {0.0, -1e-06, -0.04757, 0.998868}, {0.017844, -0.102914, 0.085714, 0.99083}, {0.0, 4e-06, -0.167477, 0.985876}, {-1e-06, -0.0, -0.051349, 0.998681}, {-0.0124, -0.003402, 0.002988, 0.999913}, {-0.0, 4e-06, -0.215806, 0.976436}, {-1e-06, -0.0, -0.074842, 0.997195}, {0.048475, 0.142871, -0.005635, 0.988537}, {4e-06, -1.6e-05, -0.225789, 0.974176}, {0.0, 2e-06, -0.150208, 0.988654}, {0.030008, 0.252959, -0.053194, 0.965547}, {5e-06, -2.1e-05, -0.278298, 0.960495}, {1e-06, -1e-06, -0.09316, 0.995651}},
    {0.1833, {0.461052, 0.279587, -0.547613, 0.63983}, {0.40714, -0.23142, -0.398836, 0.788423}, {-0.0, -0.784834, -0.0, 0.619706}, {0.088126, 0.448293, 0.019375, 0.889321}, {-0.201995, -0.04028, -0.105846, 0.972817}, {0.492304, -0.505599, 0.093239, 0.702363}, {6.6e-05, -7e-06, -0.191513, 0.98149}, {0.000171, 0.000339, -0.04137, 0.999144}, {0.019801, -0.101044, 0.080136, 0.991452}, {-0.0, 4e-06, -0.15926, 0.987237}, {-1e-06, -0.0, -0.056294, 0.998414}, {-0.007063, 0.000984, -0.020471, 0.999765}, {-0.000248, -0.000686, -0.224149, 0.974555}, {0.000191, -0.000308, -0.075094, 0.997176}, {0.048672, 0.147439, -0.030514, 0.987402}, {0.000912, 0.001523, -0.244583, 0.969627}, {0.000217, 0.00108, -0.158494, 0.987359}, {0.024572, 0.249966, -0.083726, 0.964315}, {0.000457, 0.000798, -0.29571, 0.955277}, {0.001207, 0.000873, -0.096683, 0.995314}},
    {0.2, {0.465737, 0.273502, -0.545335, 0.641012}, {0.419308, -0.250326, -0.399389, 0.775891}, {-0.0, -0.778662, -0.0, 0.627443}, {0.069373, 0.479359, 0.071846, 0.871918}, {-0.198699, -0.039603, -0.10565, 0.973544}, {0.525338, -0.50387, 0.091166, 0.679576}, {0.000189, -2.3e-05, -0.206163, 0.978518}, {0.000499, 0.000993, -0.042404, 0.9991}, {0.022934, -0.101989, 0.068559, 0.992155}, {-0.0, 4e-06, -0.151847, 0.988404}, {-1e-06, -0.0, -0.063034, 0.998011}, {-0.002153, 0.010994, -0.057998, 0.998254}, {-0.000727, -0.001983, -0.241454, 0.97041}, {0.000575, -0.000892, -0.088493, 0.996076}, {0.052677, 0.153916, -0.076605, 0.983701}, {0.002502, 0.004566, -0.278744, 0.960351}, {0.000524, 0.003172, -0.192446, 0.981302}, {0.019476, 0.241822, -0.131373, 0.961189}, {0.001246, 0.002411, -0.328635, 0.944453}, {0.003608, 0.002487, -0.125703, 0.992058}},
    {0.2167, {0.470208, 0.266303, -0.543125, 0.642653}, {0.428974, -0.268102, -0.402821, 0.762783}, {-0.0, -0.769653, -0.0, 0.638462}, {0.04275, 0.51316, 0.125441, 0.848}, {-0.195902, -0.038644, -0.105484, 0.974167}, {0.566743, -0.501345, 0.092123, 0.647278}, {0.000341, -3.7e-05, -0.225077, 0.974341}, {0.000893, 0.001804, -0.048525, 0.99882}, {0.027068, -0.104647, 0.049922, 0.992887}, {0.0, 4e-06, -0.144427, 0.989515}, {-1e-06, -0.0, -0.069804, 0.997561}, {0.001485, 0.025202, -0.108352, 0.993792}, {-0.00112, -0.003353, -0.269393, 0.963024}, {0.001083, -0.001589, -0.112313, 0.993671}, {0.059084, 0.162554, -0.136274, 0.975456}, {0.004134, 0.008482, -0.323099, 0.946318}, {0.000646, 0.005785, -0.243803, 0.969807}, {0.01608, 0.230432, -0.189226, 0.954377}, {0.00202, 0.004422, -0.371448, 0.928441}, {0.006076, 0.004008, -0.172253, 0.985026}},
    {0.2333, {0.473942, 0.25811, -0.54084, 0.645175}, {0.435098, -0.282853, -0.407741, 0.751286}, {-0.0, -0.75923, -0.0, 0.650823}, {0.010739, 0.538214, 0.172163, 0.824967}, {-0.193309, -0.037737, -0.105365, 0.974734}, {0.607299, -0.496784, 0.09785, 0.612225}, {0.000487, -4.3e-05, -0.246467, 0.969151}, {0.001252, 0.002588, -0.057439, 0.998345}, {0.032031, -0.107757, 0.023442, 0.993385}, {0.0, 4e-06, -0.136301, 0.990667}, {-1e-06, -0.0, -0.074929, 0.997189}, {0.003108, 0.041911, -0.169771, 0.984587}, {-0.001154, -0.004317, -0.309048, 0.951036}, {0.001617, -0.002219, -0.143211, 0.989688}, {0.066614, 0.173365, -0.201415, 0.961738}, {0.005245, 0.012426, -0.372253, 0.928033}, {0.000406, 0.008302, -0.303606, 0.952761}, {0.015289, 0.217899, -0.250183, 0.943236}, {0.002493, 0.006345, -0.41837, 0.908251}, {0.007667, 0.004635, -0.227565, 0.973722}},
    {0.25, {0.47686, 0.249745, -0.538483, 0.64828}, {0.436482, -0.291516, -0.413473, 0.744004}, {-0.0, -0.749603, -0.0, 0.661888}, {-0.019555, 0.544973, 0.207582, 0.812115}, {-0.190583, -0.037249, -0.10529, 0.975297}, {0.638767, -0.491316, 0.10785, 0.582198}, {0.000587, -3.8e-05, -0.268615, 0.963247}, {0.001479, 0.003131, -0.066704, 0.997767}, {0.037598, -0.109915, -0.011425, 0.993164}, {0.0, 4e-06, -0.12686, 0.991921}, {-1e-06, -0.0, -0.076835, 0.997044}, {0.00238, 0.059141, -0.239888, 0.968994}, {-0.000699, -0.004518, -0.360851, 0.932612}, {0.002039, -0.002604, -0.17727, 0.984157}, {0.074288, 0.185814, -0.263866, 0.943572}, {0.005475, 0.015313, -0.420843, 0.906988}, {-0.000138, 0.010009, -0.362593, 0.931894}, {0.017239, 0.206294, -0.307225, 0.928848}, {0.002514, 0.007615, -0.463697, 0.885958}, {0.007645, 0.003986, -0.282424, 0.959251}},
    {0.2667, {0.479188, 0.242574, -0.536313, 0.65108}, {0.433211, -0.290513, -0.422069, 0.741477}, {-0.0, -0.739293, -0.0, 0.673384}, {-0.040436, 0.532793, 0.231421, 0.812983}, {-0.18718, -0.037668, -0.105214, 0.975948}, {0.66482, -0.492147, 0.110592, 0.550976}, {0.000586, -2.5e-05, -0.28997, 0.957035}, {0.001452, 0.00313, -0.073409, 0.997296}, {0.046422, -0.108017, -0.082873, 0.989601}, {0.0, 4e-06, -0.098856, 0.995102}, {-2e-06, -0.0, -0.060296, 0.998181}, {-0.002819, 0.074407, -0.348841, 0.934219}, {0.000171, -0.003838, -0.449603, 0.89322}, {0.002224, -0.002433, -0.251899, 0.967748}, {0.07634, 0.200983, -0.340137, 0.91547}, {0.00431, 0.015648, -0.48385, 0.875001}, {-0.000879, 0.009938, -0.430682, 0.902449}, {0.016066, 0.198108, -0.377299, 0.904511}, {0.001916, 0.007573, -0.519989, 0.854137}, {0.005969, 0.002633, -0.34371, 0.939053}},
    {0.2833, {0.480797, 0.237312, -0.534549, 0.653279}, {0.427805, -0.284086, -0.432638, 0.741015}, {-0.0, -0.726455, -0.0, 0.687214}, {-0.053799, 0.512741, 0.246367, 0.820674}, {-0.182764, -0.039325, -0.105078, 0.976734}, {0.688583, -0.499899, 0.100446, 0.515621}, {0.000444, -1e-05, -0.308877, 0.951102}, {0.001095, 0.00237, -0.075162, 0.997168}, {0.056806, -0.100299, -0.184961, 0.975962}, {0.0, 4e-06, -0.051795, 0.998658}, {-2e-06, -0.0, -0.025312, 0.99968}, {-0.012103, 0.084907, -0.483322, 0.871231}, {0.000704, -0.002434, -0.559761, 0.82865}, {0.001884, -0.001634, -0.361964, 0.932189}, {0.070431, 0.217755, -0.426356, 0.875124}, {0.0022, 0.012095, -0.556828, 0.830537}, {-0.001251, 0.007445, -0.499856, 0.866076}, {0.009366, 0.194666, -0.459547, 0.866507}, {0.000958, 0.00572, -0.583754, 0.81191}, {0.003537, 0.001214, -0.403441, 0.914998}},
    {0.3, {0.483038, 0.234325, -0.530672, 0.655861}, {0.422605, -0.282268, -0.440196, 0.740241}, {-0.0, -0.712924, -0.0, 0.701241}, {-0.065527, 0.492492, 0.253616, 0.829962}, {-0.177392, -0.042254, -0.104837, 0.977628}, {0.703893, -0.507667, 0.082679, 0.489871}, {0.000154, 1e-06, -0.323448, 0.946246}, {0.00038, 0.000812, -0.070557, 0.997507}, {0.062337, -0.089095, -0.268182, 0.957212}, {0.0, 4e-06, -0.010301, 0.999947}, {-1e-06, -0.0, 0.006906, 0.999976}, {-0.018464, 0.089684, -0.584174, 0.806447}, {0.000357, -0.000731, -0.639704, 0.768621}, {0.000695, -0.000502, -0.444666, 0.895696}, {0.063041, 0.231472, -0.488497, 0.838938}, {0.000481, 0.004192, -0.609808, 0.792538}, {-0.000547, 0.002537, -0.538905, 0.842363}, {0.000976, 0.195698, -0.523661, 0.829145}, {0.000216, 0.001953, -0.62925, 0.777201}, {0.001046, 0.000284, -0.433314, 0.901243}},
    {0.3167, {0.492096, 0.236973, -0.520227, 0.656543}, {0.418217, -0.298172, -0.438376, 0.737574}, {-0.0, -0.701323, -0.0, 0.712844}, {-0.077468, 0.480665, 0.25152, 0.836479}, {-0.17486, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479192}, {2e-06, 3e-06, -0.329219, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063814, -0.083607, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {0.3333, {0.500783, 0.240291, -0.51168, 0.655485}, {0.416948, -0.305707, -0.432098, 0.738911}, {-0.0, -0.710338, -0.0, 0.70386}, {-0.078864, 0.486774, 0.245155, 0.834704}, {-0.17486, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479193}, {2e-06, 3e-06, -0.329219, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.35, {0.506705, 0.242139, -0.506509, 0.654269}, {0.417802, -0.296256, -0.423572, 0.747168}, {-0.0, -0.741334, -0.0, 0.671136}, {-0.072196, 0.508692, 0.2358, 0.824875}, {-0.17486, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479193}, {2e-06, 3e-06, -0.329219, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063815, -0.083607, -0.302765, 0.947244}, {0.0, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552134, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {0.3667, {0.510278, 0.242078, -0.500595, 0.656063}, {0.42314, -0.286233, -0.405598, 0.757967}, {-0.0, -0.780272, -0.0, 0.62544}, {-0.076651, 0.538191, 0.227378, 0.807944}, {-0.17486, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479192}, {2e-06, 3e-06, -0.32922, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.3833, {0.514391, 0.242398, -0.493773, 0.6579}, {0.424782, -0.273329, -0.388895, 0.770462}, {-0.0, -0.819227, -0.0, 0.57347}, {-0.078679, 0.570093, 0.214385, 0.789204}, {-0.17486, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479192}, {1e-06, 3e-06, -0.329219, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {0.0, 4e-06, 0.0077, 0.99997}, {-2e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.51263, 0.823108}, {1e-05, -1.3e-05, -0.630507, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.646871, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {0.4, {0.518797, 0.243301, -0.486343, 0.65964}, {0.422106, -0.263268, -0.372714, 0.783327}, {-0.0, -0.852539, -0.0, 0.522664}, {-0.08274, 0.600968, 0.198486, 0.769802}, {-0.17486, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479192}, {2e-06, 3e-06, -0.329219, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {0.0, 4e-06, 0.0077, 0.99997}, {-2e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.4167, {0.523499, 0.245108, -0.478662, 0.660873}, {0.415749, -0.258806, -0.357724, 0.795113}, {-0.0, -0.877248, -0.0, 0.480037}, {-0.089305, 0.626766, 0.181777, 0.752427}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.709633, -0.5113, 0.073258, 0.479193}, {3e-06, 3e-06, -0.32922, 0.944254}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552134, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {0.4333, {0.528341, 0.247882, -0.471127, 0.6614}, {0.407978, -0.262332, -0.345044, 0.803542}, {-0.0, -0.891924, -0.0, 0.452185}, {-0.09702, 0.643885, 0.167639, 0.7402}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479193}, {3e-06, 3e-06, -0.329219, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083607, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741726}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552134, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.45, {0.533272, 0.251979, -0.464434, 0.660627}, {0.402483, -0.276296, -0.335628, 0.805619}, {-0.0, -0.895486, -0.0, 0.44509}, {-0.102926, 0.649227, 0.160399, 0.736331}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479193}, {2e-06, 3e-06, -0.329219, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063817, -0.083608, -0.302765, 0.947244}, {0.0, 4e-06, 0.0077, 0.99997}, {-3e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552134, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.4667, {0.538405, 0.256828, -0.457302, 0.659571}, {0.391885, -0.295603, -0.328418, 0.806962}, {-0.0, -0.889932, -0.0, 0.456093}, {-0.118265, 0.622983, 0.161891, 0.756107}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.70972, -0.511268, 0.073395, 0.479078}, {2e-06, 3e-06, -0.329111, 0.944291}, {1e-06, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-2e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.4833, {0.543862, 0.261217, -0.448882, 0.659155}, {0.370662, -0.314607, -0.320909, 0.812803}, {-0.0, -0.879322, -0.0, 0.476229}, {-0.153145, 0.553108, 0.172175, 0.800609}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.709951, -0.511185, 0.073757, 0.478769}, {2e-06, 3e-06, -0.328823, 0.944392}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-2e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-1e-06, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.646871, 0.7626}, {-1e-06, 0.0, -0.442444, 0.896796}},
    {0.5, {0.549541, 0.265869, -0.440819, 0.658026}, {0.345067, -0.332697, -0.315722, 0.818878}, {-0.0, -0.865621, -0.0, 0.500699}, {-0.197616, 0.45017, 0.189328, 0.84997}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.710276, -0.511068, 0.074268, 0.478333}, {2e-06, 3e-06, -0.328416, 0.944533}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630507, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.646871, 0.7626}, {1e-06, -1e-06, -0.442443, 0.896796}},
    {0.5167, {0.555389, 0.271063, -0.434586, 0.655136}, {0.320555, -0.349762, -0.312226, 0.823059}, {-0.0, -0.851978, -0.0, 0.523578}, {-0.244093, 0.328769, 0.210392, 0.88773}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.710645, -0.510933, 0.074854, 0.477836}, {2e-06, 3e-06, -0.327949, 0.944695}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.5333, {0.561277, 0.277022, -0.430264, 0.650462}, {0.301838, -0.364822, -0.311659, 0.823812}, {-0.0, -0.842278, -0.0, 0.539044}, {-0.283424, 0.207645, 0.230442, 0.907442}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.711015, -0.510798, 0.07544, 0.477339}, {2e-06, 3e-06, -0.327483, 0.944857}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.55, {0.567353, 0.283327, -0.427067, 0.644555}, {0.283552, -0.385362, -0.311542, 0.820997}, {-0.0, -0.838074, -0.0, 0.545556}, {-0.31527, 0.112722, 0.245389, 0.909771}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.711339, -0.51068, 0.075951, 0.4769}, {2e-06, 3e-06, -0.327078, 0.944997}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.5667, {0.570445, 0.287144, -0.427772, 0.63965}, {0.261205, -0.39337, -0.329458, 0.817612}, {-0.0, -0.840082, -0.0, 0.542459}, {-0.327308, 0.060443, 0.23382, 0.913534}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.711267, -0.510711, 0.075807, 0.476998}, {2e-06, 3e-06, -0.327179, 0.944962}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.5833, {0.573212, 0.288687, -0.427422, 0.636709}, {0.234443, -0.396651, -0.364083, 0.809412}, {-0.0, -0.84366, -0.0, 0.536878}, {-0.316604, 0.058517, 0.193716, 0.926721}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479193}, {2e-06, 3e-06, -0.32922, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442443, 0.896796}},
    {0.6, {0.56921, 0.287253, -0.432967, 0.637201}, {0.203943, -0.385391, -0.423134, 0.794254}, {-0.0, -0.849978, -0.0, 0.526819}, {-0.273404, 0.096456, 0.134871, 0.9475}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.707189, -0.512101, 0.068552, 0.482636}, {2e-06, 3e-06, -0.332672, 0.943043}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.6167, {0.559919, 0.287302, -0.443804, 0.637955}, {0.174479, -0.380205, -0.461602, 0.782257}, {-0.0, -0.856742, -0.0, 0.515745}, {-0.235446, 0.137268, 0.1038, 0.956529}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.70787, -0.511747, 0.067442, 0.482168}, {2e-06, 3e-06, -0.332831, 0.942987}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.6333, {0.542853, 0.283085, -0.460808, 0.642518}, {0.144112, -0.371539, -0.495133, 0.772032}, {-0.0, -0.863776, -0.0, 0.503877}, {-0.19395, 0.177242, 0.090025, 0.960658}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.709973, -0.510811, 0.068373, 0.479934}, {2e-06, 3e-06, -0.331329, 0.943515}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.65, {0.521062, 0.278709, -0.482315, 0.646675}, {0.112281, -0.364857, -0.523219, 0.761915}, {-0.0, -0.869296, -0.0, 0.494291}, {-0.148715, 0.212927, 0.087203, 0.961739}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.71205, -0.510015, 0.070498, 0.477389}, {2e-06, 3e-06, -0.329293, 0.944228}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.6667, {0.496405, 0.275109, -0.50539, 0.649983}, {0.079398, -0.360768, -0.547884, 0.750577}, {-0.0, -0.87102, -0.0, 0.491248}, {-0.101388, 0.237244, 0.089704, 0.961971}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.713423, -0.509309, 0.072574, 0.475777}, {2e-06, 3e-06, -0.327663, 0.944795}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.51263, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.6833, {0.466387, 0.269866, -0.530016, 0.654781}, {0.045587, -0.353343, -0.572452, 0.738491}, {-0.0, -0.870573, -0.0, 0.49204}, {-0.051579, 0.250823, 0.0939, 0.962086}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.712652, -0.509712, 0.073843, 0.476307}, {2e-06, 3e-06, -0.327501, 0.944851}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.7, {0.436145, 0.26283, -0.551447, 0.66076}, {0.012017, -0.349207, -0.594211, 0.724447}, {-0.0, -0.86776, -0.0, 0.496984}, {-0.001945, 0.254015, 0.101314, 0.961877}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.709633, -0.5113, 0.073258, 0.479193}, {2e-06, 3e-06, -0.32922, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552134, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.7167, {0.411919, 0.252836, -0.566603, 0.667351}, {-0.016982, -0.348398, -0.603135, 0.717328}, {-0.0, -0.866556, -1e-06, 0.499079}, {0.038082, 0.243721, 0.124181, 0.961108}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.70879, -0.512618, 0.073274, 0.479032}, {2e-06, 3e-06, -0.329171, 0.94427}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.7333, {0.385962, 0.241264, -0.583367, 0.672687}, {-0.047106, -0.345658, -0.609927, 0.71154}, {-0.0, -0.865328, -0.0, 0.501205}, {0.0802, 0.222419, 0.152978, 0.959529}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.708209, -0.513347, 0.073199, 0.479121}, {2e-06, 3e-06, -0.329263, 0.944238}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552134, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.75, {0.362278, 0.230792, -0.599283, 0.675537}, {-0.074866, -0.342972, -0.615165, 0.70593}, {-0.0, -0.862938, -0.0, 0.50531}, {0.118478, 0.185658, 0.185093, 0.957724}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.708007, -0.513576, 0.073164, 0.479179}, {2e-06, 3e-06, -0.329309, 0.944222}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.7667, {0.339631, 0.219685, -0.614585, 0.677255}, {-0.1021, -0.339833, -0.61739, 0.702081}, {-0.0, -0.861133, -0.0, 0.50838}, {0.147742, 0.140441, 0.219967, 0.953972}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.708101, -0.513398, 0.073183, 0.479229}, {2e-06, 3e-06, -0.329323, 0.944217}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.7833, {0.318926, 0.208612, -0.628706, 0.677861}, {-0.128215, -0.337095, -0.6167, 0.699721}, {-0.0, -0.859962, -0.0, 0.510358}, {0.165224, 0.090538, 0.255731, 0.948212}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.70839, -0.512984, 0.073205, 0.479242}, {2e-06, 3e-06, -0.329305, 0.944224}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.8, {0.301284, 0.198401, -0.640647, 0.677817}, {-0.152385, -0.335147, -0.613791, 0.698367}, {-0.0, -0.859174, -1e-06, 0.511684}, {0.169162, 0.039512, 0.290921, 0.940845}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.708782, -0.512436, 0.073234, 0.479243}, {2e-06, 3e-06, -0.329286, 0.94423}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083607, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {0.8167, {0.287553, 0.189464, -0.649663, 0.677757}, {-0.17331, -0.333696, -0.609299, 0.698115}, {-0.0, -0.858637, -0.0, 0.512585}, {0.159078, -0.009566, 0.325132, 0.932144}, {-0.174861, -0.04375, -0.104703, 0.978032}, {0.709193, -0.511888, 0.073257, 0.479217}, {2e-06, 3e-06, -0.329246, 0.944244}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.8333, {0.277629, 0.182229, -0.655604, 0.678158}, {-0.189717, -0.332226, -0.604112, 0.699058}, {-0.0, -0.858434, -1e-06, 0.512925}, {0.136607, -0.053563, 0.357397, 0.922354}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709532, -0.511464, 0.073269, 0.479166}, {2e-06, 3e-06, -0.329206, 0.944258}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063815, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {0.85, {0.270846, 0.177115, -0.65865, 0.679303}, {-0.201138, -0.330808, -0.59988, 0.700182}, {-0.0, -0.858458, -0.0, 0.512884}, {0.105264, -0.089761, 0.385036, 0.912474}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709633, -0.5113, 0.073258, 0.479193}, {1e-06, 3e-06, -0.329211, 0.944257}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063815, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {0.8667, {0.265759, 0.172228, -0.659464, 0.681774}, {-0.212211, -0.328497, -0.59537, 0.701848}, {-0.0, -0.859328, -0.0, 0.511425}, {0.092705, -0.092486, 0.394026, 0.909723}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709633, -0.5113, 0.073258, 0.479193}, {2e-06, 3e-06, -0.329215, 0.944255}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063815, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.8833, {0.262591, 0.168786, -0.660044, 0.6833}, {-0.221995, -0.327887, -0.587308, 0.705888}, {-0.0, -0.859206, -0.0, 0.51163}, {0.077318, -0.093456, 0.405586, 0.905974}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709633, -0.5113, 0.073258, 0.479193}, {1e-06, 3e-06, -0.32922, 0.944253}, {1e-06, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.9, {0.260074, 0.165922, -0.660437, 0.684583}, {-0.230393, -0.327088, -0.578408, 0.710899}, {-0.0, -0.85806, -0.0, 0.51355}, {0.061827, -0.094609, 0.415985, 0.902321}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479192}, {1e-06, 3e-06, -0.329219, 0.944253}, {1e-06, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.51263, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549406, 0.81206}, {1.3e-05, -1.7e-05, -0.646871, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.9167, {0.258433, 0.163668, -0.659898, 0.686265}, {-0.23695, -0.326046, -0.570837, 0.715328}, {-0.0, -0.8561, -0.0, 0.51681}, {0.047991, -0.096749, 0.42344, 0.899464}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479193}, {0.0, 3e-06, -0.329219, 0.944253}, {1e-06, -1e-06, -0.067528, 0.997717}, {0.063817, -0.083608, -0.302764, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-0.0, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.51263, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.646871, 0.7626}, {1e-06, -1e-06, -0.442443, 0.896796}},
    {0.9333, {0.257544, 0.161851, -0.658786, 0.688096}, {-0.241848, -0.324708, -0.563542, 0.720066}, {-0.0, -0.853799, -0.0, 0.520603}, {0.035191, -0.09872, 0.430115, 0.89667}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479192}, {1e-06, 3e-06, -0.329219, 0.944253}, {1e-06, -1e-06, -0.067528, 0.997717}, {0.063817, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-0.0, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.646871, 0.7626}, {1e-06, -1e-06, -0.442444, 0.896796}},
    {0.95, {0.256606, 0.159957, -0.657714, 0.689913}, {-0.245249, -0.322723, -0.556447, 0.725307}, {-0.0, -0.851596, -0.0, 0.524199}, {0.023348, -0.097996, 0.437649, 0.893485}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479193}, {2e-06, 3e-06, -0.32922, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063815, -0.083607, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-2e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.81206}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {0.9667, {0.255418, 0.158172, -0.657021, 0.691423}, {-0.246758, -0.320955, -0.549731, 0.730681}, {-0.0, -0.849351, -0.0, 0.527828}, {0.013051, -0.096421, 0.444666, 0.890396}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709633, -0.5113, 0.073258, 0.479193}, {2e-06, 3e-06, -0.32922, 0.944253}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.02084, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196725, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {0.9833, {0.25411, 0.156675, -0.65703, 0.692238}, {-0.247504, -0.319316, -0.543605, 0.735712}, {-0.0, -0.848026, -0.0, 0.529954}, {0.004458, -0.093764, 0.448423, 0.888879}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709634, -0.5113, 0.073258, 0.479193}, {2e-06, 3e-06, -0.32922, 0.944254}, {0.0, -1e-06, -0.067528, 0.997717}, {0.063815, -0.083607, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-2e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477808, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {-0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
    {1.0, {0.252638, 0.155373, -0.657579, 0.692548}, {-0.247823, -0.317795, -0.537664, 0.740613}, {-0.0, -0.847351, -0.0, 0.531033}, {-0.002298, -0.091379, 0.449275, 0.888705}, {-0.174862, -0.04375, -0.104703, 0.978032}, {0.709633, -0.5113, 0.073258, 0.479193}, {1e-06, 3e-06, -0.32922, 0.944253}, {1e-06, -1e-06, -0.067528, 0.997717}, {0.063816, -0.083608, -0.302765, 0.947244}, {1e-06, 4e-06, 0.0077, 0.99997}, {-1e-06, -0.0, 0.021186, 0.999776}, {-0.020839, 0.09098, -0.623644, 0.776116}, {-2e-06, 3e-06, -0.670704, 0.741725}, {-1e-06, -1e-06, -0.477809, 0.878464}, {0.059281, 0.237041, -0.512631, 0.823108}, {1e-05, -1.3e-05, -0.630506, 0.776184}, {0.0, 2e-06, -0.552133, 0.833756}, {-0.003285, 0.196726, -0.549407, 0.812059}, {1.3e-05, -1.7e-05, -0.64687, 0.7626}, {2e-06, -1e-06, -0.442444, 0.896796}},
}

local function build_draw_anim()
    local frames = {}
    for i, raw in ipairs(DRAW_ANIM_RAW) do
        local rot = {}
        for b = 1, #DRAW_ANIM_BONES do
            local q = raw[b + 1]
            rot[DRAW_ANIM_BONES[b]] = { x = q[1], y = q[2], z = q[3], w = q[4] }
        end
        frames[#frames + 1] = { frame = i - 1, t = raw[1], rot = rot }
    end
    return {
        fps = 60,
        total_frames = #frames,
        weapon_show_frame = 20,
        bones = DRAW_ANIM_BONES,
        frames = frames,
    }
end

local function load_draw_anim()
    if state.draw_anim then return state.draw_anim end
    state.draw_anim = build_draw_anim()
    return state.draw_anim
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

local function execute_toggle()
    local current_wep = state.current_wep_name or get_equipped_weapon_id_string()
    if not state.is_dw_toggled then
        dbg("T-toggle: ON")
        state.is_dw_toggled = true
        _G.DualWieldActive = true
        if current_wep then
            state.weapon_dw_preference[current_wep] = true
        end
        state.is_playing_holster_anim = false
        if cfg.play_draw_anim then
            start_draw_animation()
        else
            state.is_playing_draw_anim = false
        end
        on_dual_wield_activated()
        apply_fire_rate_now()
        dbg("T-toggle: ON complete")
        log.info("[DualWield] Toggled state: ON for " .. tostring(current_wep))
    else
        dbg("T-toggle: OFF (start)")
        state.is_dw_toggled = false
        if current_wep then
            state.weapon_dw_preference[current_wep] = false
        end
        state.is_playing_draw_anim = false
        if cfg.play_draw_anim then
            start_holster_animation()
            _G.DualWieldActive = true
            dbg("T-toggle: holster anim started")
        else
            state.is_playing_holster_anim = false
            _G.DualWieldActive = false
            if state.left_wep_go then
                pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
            end
        end
        on_dual_wield_deactivated()
        dbg("T-toggle: OFF deactivation done")
        apply_fire_rate_now()
        dbg("T-toggle: OFF complete")
        log.info("[DualWield] Toggled state: OFF for " .. tostring(current_wep) .. " (Holstering)")
    end
end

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
                if state.is_action_release then
                    state.queued_toggle_intent = true
                    log.info("[DualWield] Toggle queued because action release is active")
                else
                    execute_toggle()
                end
            end
            state.was_key_down = true
        else
            state.was_key_down = false
        end
    end
    
    if state.queued_toggle_intent and not state.is_action_release then
        state.queued_toggle_intent = false
        log.info("[DualWield] Executing queued toggle now that action release is clear")
        execute_toggle()
    end
end

local function get_recoil_weight(shot_time, duration, attack)
    local elapsed = (FRAME_CLOCK ~= 0 and FRAME_CLOCK or os.clock()) - (shot_time or 0)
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

-- 检查当前玩家是否正处于开火动画 (Layer 8, Bank 100, Motion 1100)
local function is_firing_motion_active()
    local p = state.player_go or (ensure_player and ensure_player())
    if not p then return false end
    local layers = get_motion_layers and get_motion_layers(p)
    if not layers then return false end
    local l8 = layers[8]
    if l8 and l8.bank == 100 and l8.mot == 1100 and (l8.weight or 0) > 0.05 then
        return true
    end
    return false
end

-- 动作状态驱动的对侧手抑制权重计算：
-- hand: "right" -> 右手开枪，抑制左手 (当当前开枪手是right且mot1100播放时返回1.0)
--       "left"  -> 左手开枪，抑制右手 (当当前开枪手是left且mot1100播放时返回1.0)
-- 结束条件：l8 b100 mot1100播放完毕，或者下一枪开出(shot_hand改变)，抑制立即结束！
local function get_motion_suppress_weight(hand, shot_time)
    if not cfg.dw_suppress_recoil then return 0.0 end
    local cur_hand = state.shot_hand or "right"
    if cur_hand ~= hand then
        -- 不是当前开火手，说明已切换到对侧手开火，旧手的抑制立即结束
        return 0.0
    end
    
    local now = (FRAME_CLOCK ~= 0 and FRAME_CLOCK or os.clock())
    local elapsed = now - (shot_time or 0)
    local duration = cfg.dw_suppress_duration or 0.40
    if elapsed < 0 or elapsed >= duration then
        return 0.0
    end
    
    -- 开枪动作 l8 b100 mot1100 播放期间：100% 绝对抑制
    if is_firing_motion_active() then
        return 1.0
    end
    
    -- 动作播放完毕或未捕获到动作时的平滑余弦保底回落（避免50ms断崖式截断造成对侧手突跳抖动）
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

-- Set bone's WORLD rotation (for L_Arm_Hand forward aim override)
-- Uses get_Rotation/set_Rotation which work in world space
local function set_rotation_world(bone, tq)
    if bone and tq then
        local q = bone:call("get_Rotation")
        if q then
            q.x, q.y, q.z, q.w = tq.x, tq.y, tq.z, tq.w
            bone:call("set_Rotation", q)
        end
    end
end

-- Unit quaternion conjugate (= inverse for unit quaternions)
local function qconj(q)
    return {x = -q.x, y = -q.y, z = -q.z, w = q.w}
end

-- FPS forward-aim solver: returns the L_Arm_Hand LOCAL rotation that makes the
-- left gun's world orientation parallel to the right gun's:
--   L_hand_local = inv(L_Arm_Lower_world) * R_Wep_world(+fps trim) * inv(L_Wep_local)
-- Pure LOCAL writes -> composes cleanly with FixFPSADS's later clavicle world
-- rotation, and never reads back our own world write (no feedback loop).
local function solve_l_hand_local_aim(pt, r_wep_world_q)
    local l_lower = pt:call("getJointByName(System.String)", "L_Arm_Lower")
    if not l_lower then return nil end
    local lower_w = l_lower:call("get_Rotation")
    if not lower_w then return nil end
    local target = {x = r_wep_world_q.x, y = r_wep_world_q.y, z = r_wep_world_q.z, w = r_wep_world_q.w}
    -- FPS trim (0 = strictly parallel to the right gun)
    local ox = cfg.l_hand_aim_fps_x or 0
    local oy = cfg.l_hand_aim_fps_y or 0
    local oz = cfg.l_hand_aim_fps_z or 0
    if ox ~= 0 or oy ~= 0 or oz ~= 0 then
        target = qmul(target, euler_to_quat(ox, oy, oz))
    end
    -- Remove the left gun's own mount local rotation (mirror + fine offset
    -- written by apply_transform) so we solve the HAND, not the gun mount
    if state.left_wep_go then
        local ok_t, wt = pcall(state.left_wep_go.call, state.left_wep_go, "get_Transform")
        if ok_t and wt then
            local ok_q, wq = pcall(wt.call, wt, "get_LocalRotation")
            if ok_q and wq then
                target = qmul(target, qconj({x=wq.x, y=wq.y, z=wq.z, w=wq.w}))
            end
        end
    end
    -- Convert into L_Arm_Hand local space (parent joint = L_Arm_Lower)
    return qmul(qconj({x=lower_w.x, y=lower_w.y, z=lower_w.z, w=lower_w.w}), target)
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
    
    local r_wep = state.joint_cache["R_Wep"]
    if not r_wep then
        r_wep = pt:call("getJointByName(System.String)", "R_Wep")
        if r_wep then state.joint_cache["R_Wep"] = r_wep end
    end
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
    
    if not TMP_VEC3 then TMP_VEC3 = Vector3f.new(0,0,0) end
    TMP_VEC3.x, TMP_VEC3.y, TMP_VEC3.z = px + cfg.off_pos_x, py + cfg.off_pos_y, pz + cfg.off_pos_z
    local final_rot = qmul(base_q, OFFSET_QUATS.weapon_fine)
    
    wt:call("set_LocalPosition", TMP_VEC3)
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
    -- Prefer the authoritative CharacterManager context -- and accept it ONLY
    -- when the playable character is Leon (cp_A000). getPlayerContextRef
    -- returns WHOEVER you are currently playing: without this gate the mod ran
    -- on Grace (cp_A100) too. Grace must never dual wield.
    local cm = sdk.get_managed_singleton("app.CharacterManager")
    if cm then
        local ok, ctx = pcall(cm.call, cm, "getPlayerContextRef")
        if ok and ctx then
            local is_leon = nil
            local ok_leon, v_leon = pcall(ctx.call, ctx, "get_IsCp_A0Character")
            if ok_leon then is_leon = (v_leon == true) end
            if is_leon == nil then
                -- method unavailable: fall back to comparing the GO name
                local ok_go0, go0 = pcall(ctx.call, ctx, "get_GameObject")
                if ok_go0 and go0 then
                    local ok_n, n = pcall(go0.call, go0, "get_Name")
                    if ok_n and n then is_leon = (tostring(n) == "cp_A000") end
                end
            end
            if is_leon == false then
                -- Definitively playing a non-Leon character (Grace/cp_A100)
                state.player_go = nil
                state.player_is_not_leon = true
                return nil
            end
            if is_leon == true then
                local ok_go, go = pcall(ctx.call, ctx, "get_GameObject")
                if ok_go and go then
                    local ok_v, v = pcall(go.call, go, "get_Valid")
                    -- Valid alone is enough: the game hides the player mesh
                    -- (DrawSelf=false) e.g. while the pause menu is open in
                    -- FPS -- that must NOT look like "player gone".
                    if ok_v and v then
                        state.player_go = go
                        state.player_is_not_leon = false
                        return go
                    end
                end
            end
            -- is_leon undetermined: fall through to cache / scene fallback
        end
    end

    -- Cached GO (only ever set from Leon-verified paths)
    if state.player_go then
        local ok_v, v = pcall(state.player_go.call, state.player_go, "get_Valid")
        if ok_v and v then return state.player_go end
    end
    
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    local scene = sdk.call_native_func(sm, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    if not scene then return nil end
    
    -- Leon (cp_A000) only: Grace must never dual wield
    local target_names = {"cp_A000"}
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
    local now = FRAME_CLOCK ~= 0 and FRAME_CLOCK or os.clock()
    if now - (state.last_preload_time or 0) < 1.0 then return end
    state.last_preload_time = now
    
    local equip_man = sdk.get_managed_singleton("app.EquipmentManager")
    if not equip_man or not state.player_go then return end
    local pool = equip_man:get_field("ManagedWeaponPool")
    if not pool then return end
    
    if not VALID_PISTOL_WIDS then
        VALID_PISTOL_WIDS = {}
        VALID_PISTOL_NAMES = {}
        local type_def = get_type("app.WeaponID")
        if type_def then
            local fields = type_def:get_fields()
            if fields then
                for _, f in ipairs(fields) do
                    local fname = f:get_name():lower()
                    if is_valid_pistol_name(fname) then
                        local wid = f:get_data(nil)
                        if wid then
                            VALID_PISTOL_WIDS[#VALID_PISTOL_WIDS+1] = wid
                            VALID_PISTOL_NAMES[#VALID_PISTOL_NAMES+1] = fname
                        end
                    end
                end
            end
        end
    end
    
    local pt = state.player_go:call("get_Transform")
    if not pt then return end
    local lh = pt:call("getJointByName(System.String)", "L_Arm_Hand")
    if not lh then return end
    
    if not VALID_PISTOL_NAMES or #VALID_PISTOL_NAMES==0 then return end
    for i, fname in ipairs(VALID_PISTOL_NAMES) do
        local wid = VALID_PISTOL_WIDS[i]
        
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

local function restore_left_hand_ik(player_go)
    if not player_go then return end
    pcall(function()
        local grip = player_go:call("getComponent(System.Type)", sdk.typeof("app.PlayerGripHandOverWriteDriver"))
        if grip then
            grip:call("requestLeftHandOff(System.Boolean)", false)
            grip:call("requestForceOff(System.Boolean)", false)
            grip:set_field("_RequestLeftHandOff", false)
            grip:set_field("_RequestForceOff", false)
        end
    end)
end

-- ==== Cross-script interop exports (for FixFPSADS / CameraOffset) ====
-- 1) Left-clone addresses: DualWield's mirrored left guns reuse the equipped
--    weapon's GameObject name. FPS camera alignment must never track a clone
--    (it is re-posed every frame here -> self-chasing feedback loop).
_G.DualWieldGetLeftCloneAddrs = function()
    local t = {}
    if state and state.cached_left_weps then
        for _, go in pairs(state.cached_left_weps) do
            local ok, a = pcall(go.get_address, go)
            if ok and a then t[tostring(a)] = true end
        end
    end
    if state and state.left_wep_go then
        local ok, a = pcall(state.left_wep_go.get_address, state.left_wep_go)
        if ok and a then t[tostring(a)] = true end
    end
    return t
end

-- 2) Clavicle-animation window: while the draw/holster animation drives
--    L_Arm_Clavicle (local rotation writes), FixFPSADS must not apply its
--    world-rotation write on that bone (would clobber the anim pose).
_G.DualWieldIsClavicleAnimating = function()
    return (state.is_playing_draw_anim or state.is_playing_holster_anim) and true or false
end

-- 3) HUD info for companion scripts (e.g. the left-gun ammo UI overlay):
--    live dual-wield counters without exposing internal state directly.
_G.DualWieldGetHUDInfo = function()
    return {
        active     = state.is_dw_toggled == true,
        fps        = state.is_first_person == true,
        reloading  = state.is_reloading == true,
        weapon     = state.current_wep_name or state.detected_raw_weapon,
        left_ammo  = state.dw_left_ammo or 0,
        left_max   = state.dw_left_max_ammo or 0,
        right_ammo = state.dw_right_ammo or 0,
        right_max  = state.dw_right_cap or 0,
        next_left  = state.is_left_turn == true,
        aiming     = (state.is_aiming == true),
        last_shot  = math.max(state.left_shot_time or 0, state.right_shot_time or 0),
    }
end


local _cached_layers = nil
local _cached_layers_frame = 0

get_motion_layers = function(player_go)
    if not player_go then return nil end
    if _cached_layers and _cached_layers_frame == FRAME_CLOCK then
        return _cached_layers
    end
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
                bank   = layer:call("get_MotionBankID") or -1,
                mot    = layer:call("get_MotionID") or -1,
                weight = layer:call("get_BlendRate") or 0.0
            }
        end
    end
    _cached_layers = layers
    _cached_layers_frame = FRAME_CLOCK
    return layers
end

is_player_reloading = function(player_go, need_dump)
    local layers = get_motion_layers(player_go)
    if not layers then
        return false, "Motion component not found", "Searching..."
    end
    
    local is_rel = false
    local reason = "None"
    local l3 = layers[3]
    if l3 and l3.bank == 100 and (l3.weight or 0) > 0.05 then
        if l3.mot == 1400 or l3.mot == 1401 or l3.mot == 1200 or l3.mot == 1201 or l3.mot == 1421 or l3.mot == 1420 then
            is_rel = true
            reason = string.format("Layer 3 (Bank:100 Mot:%d W:%.2f)", l3.mot, l3.weight or 0)
        end
    end

    if not need_dump then
        return is_rel, reason, ""
    end

    local strs = {}
    for i = 0, 8 do
        local ld = layers[i]
        if ld then
            table.insert(strs, string.format("L%d[B:%d M:%d W:%.2f]", i, ld.bank, ld.mot, ld.weight or 0))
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

local _cached_layer0_name = nil
local _cached_layer0_frame = 0

-- HverD/E 0160 Hold check: Layer0 motion name is ch0100_Handgun00HverD/E_0160_Hold_Loop
-- Uses MotionNode:get_MotionName() like EMV (via.motion.TreeLayer -> MotionNode), not MotionInfo
local function get_layer0_motion_name(player_go)
    if not player_go then return nil end
    if _cached_layer0_name ~= nil and _cached_layer0_frame == FRAME_CLOCK then
        return _cached_layer0_name
    end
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
    local res = name and tostring(name) or nil
    _cached_layer0_name = res
    _cached_layer0_frame = FRAME_CLOCK
    return res
end

is_player_in_hverd_hold = function(player_go)
    local name = get_layer0_motion_name(player_go)
    if not name then return false end
    local ln = string.lower(name)
    return ln:find("hverd") ~= nil or ln:find("hvere") ~= nil
end


local MENTAL_STATE_NAMES = {
    [0]   = "None",
    [1]   = "Calm",
    [2]   = "Vigilance",
    [4]   = "Pressure",
    [8]   = "Agony",
    [16]  = "Panic",
    [32]  = "Hide",
    [64]  = "Tired",
    [128] = "Wheeze",
    [256] = "Scared",
    [512] = "Sick",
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

local _cps_typeof = nil
local _cached_aim_p_addr = nil
local _cached_aim_cps = nil

local function is_player_aiming(player_go)
    if not player_go then return false end
    if not _cps_typeof then _cps_typeof = sdk.typeof("app.PlayerCameraPositionSetting") end
    
    local p_addr = player_go:get_address()
    local cps = _cached_aim_cps
    if not cps or _cached_aim_p_addr ~= p_addr then
        _cached_aim_p_addr = p_addr
        local ok, c = pcall(player_go.call, player_go, "getComponent(System.Type)", _cps_typeof)
        if ok and c then
            _cached_aim_cps = c
            cps = c
        else
            _cached_aim_cps = nil
            cps = nil
        end
    end
    
    if cps then
        local v = cps:get_field("_IsHold")
        if v ~= nil then return v == true end
        v = cps:get_field("<IsHold>k__BackingField")
        if v ~= nil then return v == true end
        local ok2, val = pcall(cps.call, cps, "get_IsHold")
        if ok2 and val ~= nil then return val == true end
        v = cps:get_field("_IsHoldOld")
        if v ~= nil then return v == true end
    end
    return false
end

-- FPS/TPS view detection (same source as FixFPSADS): CurrentViewMode 1 = first
-- person. In first person the FPS scripts (FixFPSADS / CameraOffset) drive both
-- clavicles in WORLD space AFTER this script runs -- DualWield must not do
-- world-space overrides on the left arm there (feedback loop -> arm flies/spins).
local function is_first_person_view()
    local cm = sdk.get_managed_singleton("app.CharacterManager")
    if not cm then return false end
    local ctx = nil
    pcall(function() ctx = cm:call("get_PlayerContextFast") end)
    if not ctx then pcall(function() ctx = cm:call("getPlayerContextRef") end) end
    if not ctx then return false end
    local ok_vm, view_mode = pcall(ctx.get_field, ctx, "<CurrentViewMode>k__BackingField")
    return (ok_vm and tonumber(view_mode) == 1)
end

-- Collect the via.render.Mesh components of a GameObject AND its whole
-- transform subtree (weapon meshes usually live on CHILD GameObjects, not the
-- weapon root!). Mesh type matched by full name, derived mesh types via
-- get_MaterialNum -- same probe as EyeThroughHair.
local LEFT_GUN_MESH_CACHE = {}   -- weapon GO address -> mesh comp list (or {} when none)

-- via.Array -> Lua list. Primary: get_elements (standard REFramework);
-- fallback: get_Count/get_Item walk (EyeThroughHair's proven pattern).
local function comps_to_list(arr)
    local ok_el, list = pcall(arr.call, arr, "get_elements")
    if ok_el and type(list) == "table" then return list end
    local out = {}
    local n = nil
    pcall(function() n = arr:call("get_Count") end)
    if type(n) ~= "number" then pcall(function() n = arr:call("get_size") end) end
    if type(n) ~= "number" then pcall(function() n = arr:call("get_Length") end) end
    if type(n) == "number" then
        for i = 0, n - 1 do
            local e = nil
            pcall(function() e = arr:call("get_Item", i) end)
            if not e then pcall(function() e = arr:call("get_element", i) end) end
            if e then out[#out + 1] = e end
        end
    end
    return out
end

local function collect_mesh_comps_from_subtree(root_t, out)
    local stack = { root_t }
    local visited = 0
    while #stack > 0 and visited < 256 do
        local t = table.remove(stack)
        visited = visited + 1
        local ok_g, child_go = pcall(t.call, t, "get_GameObject")
        if ok_g and child_go then
            local ok_arr, arr = pcall(child_go.call, child_go, "get_Components")
            if ok_arr and arr then
                for _, comp in ipairs(comps_to_list(arr)) do
                    local ok_td, td = pcall(comp.get_type_definition, comp)
                    if ok_td and td then
                        local is_mesh = false
                        local ok_fn, fn = pcall(td.get_full_name, td)
                        if ok_fn and fn == "via.render.Mesh" then
                            is_mesh = true
                        else
                            local ok_m, m = pcall(td.get_method, td, "get_MaterialNum")
                            if ok_m and m then is_mesh = true end
                        end
                        if is_mesh then out[#out + 1] = comp end
                    end
                end
            end
        end
        local c = nil
        pcall(function() c = t:call("get_Child") end)
        while c do
            stack[#stack + 1] = c
            local nc = nil
            pcall(function() nc = c:call("get_Next") end)
            c = nc
        end
    end
end

local function get_left_gun_meshes(go)
    local ok_a, addr = pcall(go.get_address, go)
    if not ok_a or not addr then return nil end
    local key = tostring(addr)
    if LEFT_GUN_MESH_CACHE[key] ~= nil then return LEFT_GUN_MESH_CACHE[key] end
    local ok_t, root_t = pcall(go.call, go, "get_Transform")
    local comps = {}
    if ok_t and root_t then
        collect_mesh_comps_from_subtree(root_t, comps)
    end
    LEFT_GUN_MESH_CACHE[key] = comps
    log.info(string.format("[DualWield] Left gun %s: found %d mesh comps (subtree scan)",
        tostring(go:call("get_Name")), #comps))
    return comps
end

-- FPS render-layer fix: in first person the left gun gets clipped by the
-- body/arm depth (renders behind the player). Turning the gun mesh's
-- IgnoreDepth ON fixes it. On FPS exit it is turned back OFF.
-- ONLY the LEFT guns (the cached clones + active left gun) are touched --
-- never the right-hand weapon!
local LEFT_GUN_DEPTH_ERR = {}   -- gun addr -> true once its error was logged

local function set_left_guns_ignore_depth(enabled)
    -- set_IgnoreDepth takes a strict boolean -- normalize defensively
    local want = (enabled == true)
    local seen = {}
    local targets = {}
    if state.left_wep_go then targets[#targets + 1] = state.left_wep_go end
    for _, go in pairs(state.cached_left_weps or {}) do targets[#targets + 1] = go end
    local total, failed = 0, 0
    for _, go in ipairs(targets) do
        local ok_a, addr = pcall(go.get_address, go)
        local key = (ok_a and addr) and tostring(addr) or tostring(go)
        if not seen[key] then
            seen[key] = true
            local comps = get_left_gun_meshes(go)
            if comps then
                for _, comp in ipairs(comps) do
                    total = total + 1
                    local ok, err = pcall(comp.call, comp, "set_IgnoreDepth", want)
                    if not ok then
                        failed = failed + 1
                        if not LEFT_GUN_DEPTH_ERR[key] then
                            LEFT_GUN_DEPTH_ERR[key] = true
                            log.error("[DualWield] set_IgnoreDepth FAILED on " .. key .. ": " .. tostring(err))
                        end
                    else
                        -- readback verify: did the flag actually flip?
                        local ok_g, cur = pcall(comp.call, comp, "get_IgnoreDepth")
                        if ok_g and cur ~= want then
                            failed = failed + 1
                            if not LEFT_GUN_DEPTH_ERR[key] then
                                LEFT_GUN_DEPTH_ERR[key] = true
                                log.error(string.format(
                                    "[DualWield] IgnoreDepth readback MISMATCH on %s: wanted %s got %s",
                                    key, tostring(want), tostring(cur)))
                            end
                        end
                    end
                end
            end
        end
    end
    state.left_gun_mesh_count = total
    state.left_gun_depth_failed = failed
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

local dw_type_wcr = nil
local WCR_CACHE = nil
local WCR_SCENE_ADDR = nil
local function dw_get_wcr()
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    local t = get_type("via.SceneManager")
    if not t then return nil end
    local scene; pcall(function() scene = sdk.call_native_func(sm, t, "get_CurrentScene") end)
    if not scene then return nil end
    local addr = scene:get_address()
    if WCR_CACHE and WCR_SCENE_ADDR == addr then return WCR_CACHE end
    if dw_type_wcr == nil then dw_type_wcr = sdk.typeof("app.WeaponCatalogRegister") end
    if not dw_type_wcr then return nil end
    local obj = scene:call("findGameObject(System.String)", "WeaponCatalog")
    if obj then
        local r = obj:call("getComponent(System.Type)", dw_type_wcr)
        if r then WCR_CACHE = r; WCR_SCENE_ADDR = addr; return r end
    end
    local comps = scene:call("findComponents(System.Type)", dw_type_wcr)
    if comps then
        local n = 0; pcall(function() n = comps:call("get_Count") end)
        for i = 0, n - 1 do
            local c; pcall(function() c = comps:call("get_Item", i) end)
            if c then WCR_CACHE = c; WCR_SCENE_ADDR = addr; return c end
        end
    end
    return nil
end
local function dw_foreach_catalog_table(fn)
    local reg = dw_get_wcr()
    if not reg then return end
    local ud = dw_try_field(reg, "_WeaponEquipParamCatalogUserData")
    if not ud then pcall(function() ud = reg:call("get_WeaponEquipParamCatalogUserData") end) end
    ud = ud or dw_try_field(reg, "_PlayerWeaponParameterUserData") or dw_try_field(reg, "_WeaponCatalogUserData")
    local dt = nil
    if ud then
        dt = dw_try_field(ud, "_DataTable") or dw_try_field(ud, "_WeaponEquipParams")
        if not dt then pcall(function() dt = ud:call("get_DataTable") end) end
        if not dt then
            local cd = dw_try_field(ud, "_CatalogData")
            if cd then dt = dw_try_field(cd, "_DataTable") or dw_try_field(cd, "_WeaponEquipParams") end
        end
    end
    if dt then fn(dt) end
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

dw_catalog_write_interval = function(weapon_id, interval)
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

local function dw_catalog_read_interval(weapon_id)
    local val = nil
    dw_foreach_catalog_table(function(dt)
        if val ~= nil then return end
        local count = 0; pcall(function() count = dt:call("get_Count") end)
        for i = 0, count - 1 do
            local wd; pcall(function() wd = dt:call("get_Item", i) end)
            if wd and dw_entry_id(wd) == weapon_id then
                local sd = dw_resolve_shoot_data(wd)
                if sd then
                    local v = dw_try_field(sd, "ShotInterval")
                    if v then val = tonumber(v) end
                end
            end
            if val ~= nil then break end
        end
    end)
    return val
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
        if math.abs(captured - boosted_interval) <= 0.0005 then
            -- catalog already holds the boosted value (stale poison from a dead
            -- script state): don't memorialize it as "vanilla" -- leave the
            -- slot empty so restore self-heals to the vanilla baseline.
            return
        end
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

on_dual_wield_activated = function(wep_key_override)
    -- wep_key_override: optional; when provided, ammo stash is looked up by this key
    -- instead of current_wep_name (used during weapon-switch before current_wep_name updates).
    -- Snapshot the trigger type BEFORE any boosted write, so deactivation
    -- restores exactly what was there (never a stale cross-weapon value).
    do
        local pe = get_player_equipment()
        if pe then
            local ok_t, vt = pcall(pe.get_field, pe, "_EquipShotType")
            if ok_t and vt ~= nil then state.vanilla_shot_type_at_activation = vt end
        end
    end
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
    
    -- Use override key if provided (weapon switch before current_wep_name is updated)
    -- otherwise fall back to the normal state fields.
    local wep_key = wep_key_override or state.current_wep_name or state.detected_raw_weapon
    local left_cap = get_left_hand_capacity(wep_key)
    state.dw_left_max_ammo = left_cap
    -- Restore stashed ammo from last time this weapon was held (if any and valid)
    local stashed = wep_key and state.weapon_dw_left_ammo[wep_key]
    if stashed and stashed > 0 and stashed <= left_cap then
        state.dw_left_ammo = stashed
        log.info(string.format("[DualWield] Activated: Right=%d (cap %d), Left=%d/%d (restored stash). Reload to fill both.", state.dw_right_ammo, state.dw_right_cap or 0, state.dw_left_ammo, left_cap))
    else
        state.dw_left_ammo = left_cap
        log.info(string.format("[DualWield] Activated: Right=%d (cap %d), Left=%d/%d. Reload to fill both.", state.dw_right_ammo, state.dw_right_cap or 0, state.dw_left_ammo, left_cap))
    end
    state.is_left_turn = false
end

on_dual_wield_deactivated = function()
    local right_rem = state.dw_right_ammo or 0
    local left_rem = state.dw_left_ammo or 0
    dbg(string.format("deactivate: right_rem=%d left_rem=%d", right_rem, left_rem))
    -- Save remaining left-hand ammo for this weapon so we can restore it when switching back
    local wep_key = state.current_wep_name or state.detected_raw_weapon
    if wep_key and left_rem > 0 then
        state.weapon_dw_left_ammo[wep_key] = left_rem
        dbg(string.format("deactivate: stashed L=%d for %s", left_rem, wep_key))
    end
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

local function reset_dual_wield_runtime_state()
    log.info("[DualWield] reset_dual_wield_runtime_state() executed: wiping runtime state & all weapon DW preferences.")
    state.is_dw_toggled = false
    state.is_playing_draw_anim = false
    state.is_playing_holster_anim = false
    state.was_key_down = false
    state.current_wep_name = nil
    state.last_processed_weapon = nil
    state.detected_raw_weapon = nil
    state.current_is_pistol = false
    state.is_reloading = false
    state.was_reloading_state = false
    state.is_action_release = false
    state.action_release_reason = nil
    state.is_hverd_hold = false
    state.is_agony_effective = false
    state.recoil_layer_custom = false
    state.custom_ammo_count = nil
    state.custom_ammo_active = false
    state.left_wep_go = nil
    state.right_wep_go = nil
    state.cached_right_wep_go = nil
    state.joint_cache = {}
    for _, wep_go in pairs(state.cached_left_weps or {}) do
        pcall(function() wep_go:call("set_DrawSelf", false) end)
    end
    state.cached_left_weps = {}
    state.preload_requested = {}
    state.weapon_dw_preference = {}
    state.weapon_dw_left_ammo = {}
    if state.regrip_disabled_by_us and state.regrip_was_enabled then
        dw_set_regrip_enabled(true)
    end
    state.regrip_disabled_by_us = false
    _G.DualWieldActive = false
    dw_catalog_restore_all()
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
    
    -- Priority 1: LIVE rate captured from a real equip event (freshest truth;
    -- the static table can be stale vs. game updates / attachments)
    -- Priority 2: Static weapon table -> captured state -> dynamic read
    local base_interval = (clean_name and state.vanilla_rates and state.vanilla_rates[clean_name])
        or (clean_name and VANILLA_WEAPON_INTERVALS[clean_name])
        or state.current_vanilla_shot_interval
        or native_int
        or DEFAULT_VANILLA_HANDGUN_INTERVAL
        
    state.current_vanilla_shot_interval = base_interval
    local base_type
    if state.is_dw_toggled then
        base_type = state.current_vanilla_shot_type or (pe and pe:get_field("_EquipShotType")) or 0
    else
        -- restoring after dual wield: prefer the trigger type captured at
        -- activation over a possibly stale cross-weapon capture
        base_type = state.vanilla_shot_type_at_activation
            or state.current_vanilla_shot_type
            or (pe and pe:get_field("_EquipShotType")) or 0
    end
    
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

local function check_if_in_cg()
    local gui_mgr = sdk.get_managed_singleton(sdk.game_namespace("GuiManager"))
    if gui_mgr then
        if not gui_field_canDemoSkip then
            local fields = gui_mgr:get_type_definition():get_fields()
            for _, f in ipairs(fields) do
                if f:get_name():find("canDemoSkip") then
                    gui_field_canDemoSkip = f
                    break
                end
            end
        end
        if gui_field_canDemoSkip then
            return gui_field_canDemoSkip:get_data(gui_mgr) == true
        end
    end
    return false
end

-- Pause / inventory menu open? (same detection pattern as FixFPSADS).
-- While paused the game may hide the player mesh -- that must never be
-- treated as "player gone" by the dual-wield logic.
local _cached_gui_mgr = nil
local _PAUSE_GETTERS = {"get_PauseMenu", "get_Inventory", "get_Map", "get_ItemBox", "get_PhotoMode"}

local function is_pause_menu_open()
    if not _cached_gui_mgr then
        _cached_gui_mgr = sdk.get_managed_singleton("app.GuiManager") or sdk.get_managed_singleton(sdk.game_namespace("GuiManager"))
    end
    local gui_mgr = _cached_gui_mgr
    if not gui_mgr then return false end

    -- 1. Direct engine pause booleans: 0-frame delay, immediate detection on frame 0 of ESC / pause
    local ok1, is_hud_paused = pcall(gui_mgr.call, gui_mgr, "get_IsHudPaused")
    if ok1 and is_hud_paused == true then return true end

    local ok2, is_gui_paused = pcall(gui_mgr.call, gui_mgr, "get_ActiveGuiWithPause")
    if ok2 and is_gui_paused == true then return true end

    -- 2. Inspect active UI bridges (PauseMenu, Inventory, Map, ItemBox, PhotoMode)
    for _, getter in ipairs(_PAUSE_GETTERS) do
        local menu = nil
        pcall(function() menu = gui_mgr:call(getter) end)
        if not menu then
            pcall(function() menu = gui_mgr:get_field("<" .. getter:sub(5) .. ">k__BackingField") end)
        end
        if menu then
            local active = false
            pcall(function() active = menu:call("get_Active") end)
            if active == true then 
                return true 
            end
        end
    end
    return false
end

-- Numeric cache comparison: 0 string allocations and 0 garbage collection pressure
local _c_r_ox, _c_r_oy, _c_r_oz = nil, nil, nil
local _c_l_ox, _c_l_oy, _c_l_oz = nil, nil, nil
local _c_rl_ox, _c_rl_oy, _c_rl_oz = nil, nil, nil
local _c_ll_ox, _c_ll_oy, _c_ll_oz = nil, nil, nil
local _c_off_rx, _c_off_ry, _c_off_rz = nil, nil, nil

local function _maybe_update_offset()
    if _c_r_ox ~= cfg.r_arm_offset_x or _c_r_oy ~= cfg.r_arm_offset_y or _c_r_oz ~= cfg.r_arm_offset_z
    or _c_l_ox ~= cfg.l_arm_offset_x or _c_l_oy ~= cfg.l_arm_offset_y or _c_l_oz ~= cfg.l_arm_offset_z
    or _c_rl_ox ~= cfg.r_arm_lower_offset_x or _c_rl_oy ~= cfg.r_arm_lower_offset_y or _c_rl_oz ~= cfg.r_arm_lower_offset_z
    or _c_ll_ox ~= cfg.l_arm_lower_offset_x or _c_ll_oy ~= cfg.l_arm_lower_offset_y or _c_ll_oz ~= cfg.l_arm_lower_offset_z
    or _c_off_rx ~= cfg.off_rot_x or _c_off_ry ~= cfg.off_rot_y or _c_off_rz ~= cfg.off_rot_z then
        _c_r_ox, _c_r_oy, _c_r_oz = cfg.r_arm_offset_x, cfg.r_arm_offset_y, cfg.r_arm_offset_z
        _c_l_ox, _c_l_oy, _c_l_oz = cfg.l_arm_offset_x, cfg.l_arm_offset_y, cfg.l_arm_offset_z
        _c_rl_ox, _c_rl_oy, _c_rl_oz = cfg.r_arm_lower_offset_x, cfg.r_arm_lower_offset_y, cfg.r_arm_lower_offset_z
        _c_ll_ox, _c_ll_oy, _c_ll_oz = cfg.l_arm_lower_offset_x, cfg.l_arm_lower_offset_y, cfg.l_arm_lower_offset_z
        _c_off_rx, _c_off_ry, _c_off_rz = cfg.off_rot_x, cfg.off_rot_y, cfg.off_rot_z
        update_offset_quats()
    end
end
local function process_dual_wield()
    if is_pause_menu_open() then return end
    FRAME_CLOCK = os.clock()

    -- 1. Scene Change / Map Transition Detection
    local sm = sdk.get_native_singleton("via.SceneManager")
    if sm then
        local scn = sdk.call_native_func(sm, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
        if scn then
            local s_addr = scn:get_address()
            if state.last_scene_addr and state.last_scene_addr ~= s_addr then
                log.info(string.format("[DualWield] Scene changed/reloaded (0x%X -> 0x%X), wiping DW state & memory!", state.last_scene_addr, s_addr))
                reset_dual_wield_runtime_state()
            end
            state.last_scene_addr = s_addr
        end
    end

    -- 2. Player Death / Game Over Detection
    local is_dead = false
    local pm = sdk.get_managed_singleton("app.PlayerManager")
    if pm then
        pcall(function()
            if pm:call("get_IsDead") == true or pm:call("get_IsGameOver") == true then
                is_dead = true
            else
                local hp = pm:call("get_CurrentHP")
                if hp and type(hp) == "number" and hp <= 0 then
                    is_dead = true
                end
            end
        end)
    end
    if is_dead then
        if not state.was_player_dead then
            state.was_player_dead = true
            log.info("[DualWield] Player death/GameOver detected, wiping DW state & memory!")
            reset_dual_wield_runtime_state()
        end
        return
    else
        state.was_player_dead = false
    end

    local player_go = ensure_player()
    if not player_go then
        -- Pause menu / inventory: the game hides the player mesh there. Never
        -- treat that as "player gone" -- a full reset here used to silently
        -- cancel dual wield (left gun hidden + left arm reverted to the
        -- tucked-away FPS pose) after every pause.
        if is_pause_menu_open() then return end
        -- Definitively playing a non-Leon character (Grace / cp_A100):
        -- full stop immediately, no grace period.
        if state.player_is_not_leon then
            reset_dual_wield_runtime_state()
            state.player_go = nil
            return
        end
        -- Grace period for brief losses (transitions); only a sustained loss
        -- (scene change) triggers the full reset.
        state.player_missing_since = state.player_missing_since or FRAME_CLOCK
        if FRAME_CLOCK - state.player_missing_since > 2.0 then
            reset_dual_wield_runtime_state()
            state.player_go = nil
        end
        return
    end

    -- 3. Player GameObject Instance Change Detection (Checkpoint reload / Save load)
    local p_addr = player_go:get_address()
    if state.last_player_addr and state.last_player_addr ~= p_addr then
        log.info(string.format("[DualWield] Player GameObject instance changed (0x%X -> 0x%X), wiping DW state & memory!", state.last_player_addr, p_addr))
        reset_dual_wield_runtime_state()
    end
    state.last_player_addr = p_addr

    state.player_missing_since = nil
    state.player_is_not_leon = false
    state.player_go = player_go
    -- Watchdog: draw/holster animations must never run forever (left gun lost
    -- mid-holster, scene change, ...). A stuck flag keeps the left-arm
    -- mirroring alive, keeps _G.DualWieldActive true (other scripts react to
    -- it), and tells FixFPSADS to skip L_Arm_Clavicle alignment indefinitely.
    local anim_budget = 8.0
    if state.is_playing_holster_anim and (FRAME_CLOCK - (state.holster_anim_start_time or 0)) > anim_budget then
        state.is_playing_holster_anim = false
        if state.left_wep_go then
            pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
        end
        state.left_wep_go = nil
        if not state.is_dw_toggled then
            _G.DualWieldActive = false
        end
        log.info("[DualWield] Holster anim watchdog: force-finished.")
    end
    if state.is_playing_draw_anim and (FRAME_CLOCK - (state.draw_anim_start_time or 0)) > anim_budget then
        state.is_playing_draw_anim = false
        log.info("[DualWield] Draw anim watchdog: force-finished.")
    end
    local equipped_raw = get_equipped_weapon_id_string()
    if state.last_wep_name_for_joints ~= equipped_raw then
        state.joint_cache = {}
        state.last_wep_name_for_joints = equipped_raw
    end

    if check_if_in_cg() then
        if state.is_dw_toggled or state.is_playing_draw_anim or state.is_playing_holster_anim or state.left_wep_go or state.right_wep_go or state.current_wep_name then
            state.is_dw_toggled = false
            state.is_playing_draw_anim = false
            state.is_playing_holster_anim = false
            state.was_key_down = false
            if state.left_wep_go then
                pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
            end
            if state.right_wep_go then
                pcall(function() state.right_wep_go:call("set_DrawSelf", false) end)
            end
            state.left_wep_go = nil
            state.right_wep_go = nil
            state.cached_right_wep_go = nil
            on_dual_wield_deactivated()
            _G.DualWieldActive = false
        end
        return
    end
    
    -- (dev method-dump removed)
    
    -- 1. Weapon switch & per-weapon dual wield memory handling:
    local is_changing_weapon = is_player_changing_weapon()

    if equipped_raw and equipped_raw ~= "" then
        if state.last_processed_weapon == nil then
            -- Initial frame on startup/reload: record the equipped weapon without triggering a switch event
            state.last_processed_weapon = equipped_raw
        elseif state.last_processed_weapon ~= equipped_raw then
            -- Weapon switch initiated!
            local old_wep = state.last_processed_weapon
            local new_wep = equipped_raw
            state.last_processed_weapon = new_wep

            -- Hide previous weapon's left clone if switching between different weapons
            if old_wep and old_wep ~= new_wep and state.cached_left_weps[old_wep] then
                pcall(function() state.cached_left_weps[old_wep]:call("set_DrawSelf", false) end)
            end

            local is_new_pistol = is_valid_pistol_name(new_wep)
            local wants_dw = is_new_pistol and (state.weapon_dw_preference[new_wep] == true)

            if wants_dw then
                -- New weapon was remembered as dual wield:
                -- Immediately trigger left hand draw animation so both hands draw synchronously!
                log.info(string.format("[DualWield] Switched to %s (DW remembered): triggering synchronous draw!", new_wep))
                -- Stash old weapon's remaining left ammo by its own key BEFORE activation
                local old_left_rem = state.dw_left_ammo or 0
                if old_wep and old_left_rem > 0 then
                    state.weapon_dw_left_ammo[old_wep] = old_left_rem
                    dbg(string.format("weapon switch: stashed L=%d for %s", old_left_rem, old_wep))
                end
                -- FIRE-RATE HYGIENE on DW-continuing switch: the OLD weapon's catalog
                -- boost belongs to the gun being HOLSTERED -- restore it NOW. Skipping
                -- this left the old gun's catalog ShotInterval boosted while holstered;
                -- switching back to it later kept the boosted rate (射速残留).
                dw_catalog_restore_all()
                state.last_applied_interval = nil
                -- Update weapon identity fields so fire-rate functions use the new weapon's data:
                -- * vanilla_interval_weapon: unblocks the cross-weapon guard in apply_fire_rate_to_all
                -- * current_vanilla_shot_interval = nil: forces re-read from new weapon's table entry
                -- * current_wep_name: fixes get_effective_fire_settings wep_key lookup
                state.vanilla_interval_weapon = new_wep
                state.current_vanilla_shot_interval = nil
                state.current_wep_name = new_wep
                state.is_dw_toggled = true
                state.is_playing_holster_anim = false
                _G.DualWieldActive = true
                if cfg.play_draw_anim then
                    start_draw_animation()
                else
                    state.is_playing_draw_anim = false
                end
                on_dual_wield_activated(new_wep)
                apply_fire_rate_now()
            else
                -- New weapon was NOT dual wielded (e.g. arm0000, rifle, shotgun):
                -- Stash old weapon's remaining left ammo before cancelling
                local old_left_rem = state.dw_left_ammo or 0
                if old_wep and state.is_dw_toggled and old_left_rem > 0 then
                    state.weapon_dw_left_ammo[old_wep] = old_left_rem
                    dbg(string.format("weapon switch cancel: stashed L=%d for %s", old_left_rem, old_wep))
                end
                _G.DualWieldActive = false
                if state.is_dw_toggled or state.is_playing_draw_anim or state.left_wep_go then
                    log.info(string.format("[DualWield] Switched to %s (single-wield): cancelling dual wield.", new_wep))
                    state.is_dw_toggled = false
                    state.is_playing_draw_anim = false
                    state.is_playing_holster_anim = false
                    if state.left_wep_go then
                        pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
                    end
                    for _, wep_go in pairs(state.cached_left_weps or {}) do
                        pcall(function() wep_go:call("set_DrawSelf", false) end)
                    end
                    state.left_wep_go = nil
                    on_dual_wield_deactivated()
                    apply_fire_rate_now()
                    -- clear cross-weapon gate residue so later applies are not
                    -- blocked/computed against the holstered weapon's baseline
                    state.vanilla_interval_weapon = nil
                    state.current_vanilla_shot_interval = nil
                end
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
    
    state.detected_raw_weapon = equipped_raw
    
    -- Hydrate the vanilla fire-rate baseline for the current weapon from the
    -- persisted table. Covers script reloads mid-session, where the in-game
    -- fields may still hold rates this script applied earlier.
    if state.current_vanilla_shot_interval == nil and not state.is_dw_toggled
        and is_valid_pistol_name(equipped_raw) then
        local saved = (equipped_raw and state.vanilla_rates and state.vanilla_rates[equipped_raw])
            or (equipped_raw and VANILLA_WEAPON_INTERVALS[equipped_raw])
        if saved and saved > 0.001 then
            state.current_vanilla_shot_interval = saved
            state.vanilla_interval_weapon = equipped_raw
            dbg("vanilla rate hydrated: " .. tostring(equipped_raw) .. " = " .. tostring(saved))
            -- One-shot catalog heal (no field writes!): a script reload during a
            -- dual-wield boost can leave the catalog ShotInterval poisoned, and
            -- the game recomputes its fire rate from it even in single wield.
            local cat_val = dw_catalog_read_interval(equipped_raw)
            -- Heal ONLY in the boost direction (catalog FASTER than baseline).
            -- Healing on ANY mismatch used to rewrite legitimately-faster real rates
            -- with the (possibly stale) static baseline -- a slow-motion corruption
            -- source. cat_val == nil means the catalog walk failed: never write blind.
            if cat_val ~= nil and cat_val < saved - 0.0005 then
                dw_catalog_write_interval(equipped_raw, saved)
                log.info(string.format("[DualWield] Catalog heal (boost residue): %s %.4f -> %.4f",
                    equipped_raw, cat_val, saved))
            end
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
            _G.DualWieldActive = false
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
                local elapsed = (FRAME_CLOCK - state.draw_anim_start_time) * (cfg.draw_anim_speed or 2.0)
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
                local elapsed = (FRAME_CLOCK - state.holster_anim_start_time) * (cfg.draw_anim_speed or 2.0)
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
                    _G.DualWieldActive = false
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
    
    local is_left_drawn = false
    if state.left_wep_go then
        pcall(function()
            is_left_drawn = (state.left_wep_go:call("get_DrawSelf") == true)
        end)
    end
    state.is_left_gun_drawn = is_left_drawn
    
    -- Update reload state live from player animation motion layers
    local is_rel, reason, layer_str = is_player_reloading(state.player_go)
    state.debug_all_active_layers = layer_str
    state.debug_reload_reason = reason
    
    -- Mental State & Player Stance Tracking (_TempHandDownFrame)
    local m_main, m_sub, m_flags = get_mental_state(state.player_go)
    state.current_mental_state = m_main
    state.current_mental_sub_state = m_sub
    state.current_mental_flags = m_flags
    state.is_agony = (cfg.release_on_agony and (m_main == 8 or m_main == 512))
    state.is_temp_hand_down = (cfg.release_on_hand_down and is_player_temp_hand_down(state.player_go))
    state.is_first_person = is_first_person_view()
    -- FPS 渲染层修复: 第一人称 -> 左手枪 Mesh.IgnoreDepth = ON (防止被身体/
    -- 手臂深度裁掉); 退出第一人称 -> OFF。持续生效以覆盖换枪/对象池回收;
    -- 只碰左手枪, 右手枪绝不动。
    local cur_left_addr = state.left_wep_go and state.left_wep_go:get_address() or nil
    local view_changed = (state.is_first_person ~= state.was_left_gun_ignore_fps)
    if view_changed then
        state.was_left_gun_ignore_fps = state.is_first_person
        log.info("[DualWield] " .. (state.is_first_person
            and "FPS: left gun IgnoreDepth ON"
            or "FPS exit: left gun IgnoreDepth OFF"))
    end
    if view_changed or cur_left_addr ~= state.last_depth_left_addr or state.need_gun_depth_refresh then
        state.last_depth_left_addr = cur_left_addr
        state.need_gun_depth_refresh = false
        if state.left_wep_go or next(state.cached_left_weps or {}) then
            set_left_guns_ignore_depth(state.is_first_person)
        end
    end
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
        state.reload_blend_start_time = FRAME_CLOCK
        if state.player_go then
            local pt = state.player_go:call("get_Transform")
            if pt then
                -- reuse table, clear first
                for k in pairs(state.reload_end_rot) do state.reload_end_rot[k]=nil end
                for _, bname in ipairs(ARM_BONES) do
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
    local is_dw_for_lhand_plugin = (state.is_dw_toggled or state.is_playing_holster_anim) and is_valid_pistol_name(state.current_wep_name or state.detected_raw_weapon)
    _G.DualWieldActive = is_dw_for_lhand_plugin or false
    -- Left hand IK: keep released continuously while dual wield is on (per user request);
    -- the aiming-gated restores for R_Wep drift are handled in the right-side suppression blocks, not here
    -- if is_dw_active_or_holstering and state.player_go then
    --     disable_left_hand_ik(state.player_go)
    -- elseif not state.is_reloading and is_dw_active_or_holstering and state.player_go then
    --     disable_left_hand_ik(state.player_go)
    -- elseif state.is_reloading and state.player_go then
    --     restore_left_hand_ik(state.player_go)
    -- end

    restore_left_hand_ik(state.player_go)

    if is_dw_active_or_holstering and state.is_aiming and state.player_go then
        disable_left_hand_ik(state.player_go)
    end

    if state.is_first_person and is_dw_active_or_holstering and state.player_go then
        disable_left_hand_ik(state.player_go)
    end

    -- if state.left_ik_disabled_for_aim and not state.is_aiming and state.player_go then
    --     state.left_ik_disabled_for_aim = false
    --     restore_left_hand_ik(state.player_go)
    -- end

    if state.is_reloading and state.player_go then
        _G.DualWieldActive = false
    end
    

end

-- We must run AFTER the game's IK and Motion solvers have finished.
-- LateUpdateBehavior usually contains IK, so we hook the POST-entry of it, or just use a later phase.
re.on_application_entry("LateUpdateBehavior", function()
    -- Pause hold: while the ESC pause menu / inventory / photo mode is open the animation
    -- engine is FROZEN. Our read -> offset -> write loop would then feed on
    -- its own frozen output and compound the offsets (both arms visibly shift
    -- by an extra chunk). Do nothing instead -- bail out on line 1 before any processing.
    if is_pause_menu_open() then return end
    FRAME_CLOCK = os.clock()
    _maybe_update_offset()
    process_dual_wield()
    do
      local bi=cfg.dw_offset_blend_in or 0.25
      local bo=cfg.dw_offset_blend_out or 0.25
      if state.is_dw_toggled then
        if (state.dw_offset_enter_t or 0)==0 then state.dw_offset_enter_t=FRAME_CLOCK state.dw_offset_leave_t=0 end
        local tt=(FRAME_CLOCK-state.dw_offset_enter_t)/(bi>0.001 and bi or 0.25)
        state.dw_offset_weight=smooth_ease(math.min(1.0, math.max(0.0,tt)))
      else
        if (state.dw_offset_enter_t or 0)~=0 and (state.dw_offset_leave_t or 0)==0 then state.dw_offset_leave_t=FRAME_CLOCK end
        if (state.dw_offset_leave_t or 0)~=0 then
          local tt=(FRAME_CLOCK-state.dw_offset_leave_t)/(bo>0.001 and bo or 0.25)
          local w=1.0-smooth_ease(math.min(1.0, math.max(0.0,tt)))
          if w<=0.001 then w=0.0; state.dw_offset_enter_t=0; state.dw_offset_leave_t=0 end
          state.dw_offset_weight=w
        else
          state.dw_offset_weight=0.0
        end
      end
    end
    state.dick = 1
    if ((not state.is_dw_toggled and not state.is_playing_holster_anim and (state.dw_offset_weight or 0)<=0.001) or not state.player_go) then 
        state.dick = state.dick + 1
        return 
    end
    
    -- Play draw animation on left arm with start & end smooth cushioning/transition
    if state.is_playing_draw_anim then
        local anim = state.draw_anim or load_draw_anim()
        local elapsed = (FRAME_CLOCK - state.draw_anim_start_time) * (cfg.draw_anim_speed or 2.0)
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
                        
                        -- 2. End Transition: Slerp from animation pose
                        if out_weight > 0.001 then
                            if state.was_left_released then
                                -- 拔枪动画控制左手 -> 放开控制左手动画 (Sick 512 / Agony 8 / 双手下垂 / 换弹等状态):
                                -- 需要下垂过渡：逐渐减少动画覆盖权重，让手臂顺滑落回自然下垂姿态（手腕与手指保持握枪）
                                local rest_q = (state.draw_initial_rot and state.draw_initial_rot[bname])
                                    or (anim and anim.frames and anim.frames[1] and anim.frames[1].rot and anim.frames[1].rot[bname])
                                if rest_q then
                                    if bname == "L_Arm_Clavicle" or bname == "L_Arm_Upper" or bname == "L_Arm_Lower" then
                                        final_q = quat_slerp(final_q, rest_q, out_weight)
                                    end
                                end
                            else
                                -- 拔枪动画控制左手 -> 控制左手动画 (正常双持状态):
                                -- 不需要下垂过渡，直接平滑衔接至双持目标姿态
                                local target_dw_q = nil
                                if bname == "L_Arm_Clavicle" then
                                    -- Clavicle is NOT mirrored in normal dual-wield; blend back to initial/natural shoulder pose
                                    target_dw_q = state.draw_initial_rot and state.draw_initial_rot["L_Arm_Clavicle"]
                                elseif bname == "L_Arm_Upper" then
                                    local r_bone = pt:call("getJointByName(System.String)", "R_Arm_Upper")
                                    if r_bone then
                                        local q_R = r_bone:call("get_LocalRotation")
                                        if q_R then
                                            local q_off_L = OFFSET_QUATS.l_arm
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
                                            if bname == "L_Arm_Lower" and (cfg.l_arm_lower_offset_x ~= 0.0 or cfg.l_arm_lower_offset_y ~= 0.0 or cfg.l_arm_lower_offset_z ~= 0.0) then
                                                target_dw_q = qmul(target_dw_q, OFFSET_QUATS.l_arm_lower)
                                            end
                                        end
                                    end
                                end
                                
                                if target_dw_q then
                                    final_q = quat_slerp(final_q, target_dw_q, out_weight)
                                end
                            end
                        end
                        
                        set_rotation_from_table(bone, final_q)
                    end
                end
            end
        end
        -- draw anim handled, continue to right offset blend
    end
    
    -- Play holster animation on left arm (Reverse playback with smooth in/out cushioning)
    if state.is_playing_holster_anim then
        local anim = state.draw_anim or load_draw_anim()
        local elapsed = (FRAME_CLOCK - state.holster_anim_start_time) * (cfg.draw_anim_speed or 2.0)
        local max_t = (anim and anim.frames and anim.frames[#anim.frames] and anim.frames[#anim.frames].t) or 2.333
        local sample_t = math.max(0.0, max_t - elapsed)
        local sampled_rot = sample_draw_anim(sample_t)
        
        if sampled_rot and state.player_go then
            local pt = state.player_go:call("get_Transform")
            if pt then
                -- Calculate Start Blend (Ease-In from dual wield pose at start of holstering)
                local blend_in_t = cfg.holster_blend_in or 0.20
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
        -- holster handled, continue to right offset blend
    end
    
    if cfg.sync_weapon_anim and state.right_wep_go and state.left_wep_go then
        pcall(function()
            local rt = state.right_wep_go:call("get_Transform")
            local lt = state.left_wep_go:call("get_Transform")
            if rt and lt then
                local rw_addr = state.right_wep_go:get_address()
                local lw_addr = state.left_wep_go:get_address()
                
                -- Cache weapon joints array and muzzle metadata once per weapon equip (eliminates per-frame get_Name calls)
                if not state.cached_wep_joints or state.cached_rw_addr ~= rw_addr or state.cached_lw_addr ~= lw_addr then
                    state.cached_rw_addr = rw_addr
                    state.cached_lw_addr = lw_addr
                    state.cached_wep_joints = {}
                    local rj = rt:call("get_Joints")
                    local lj = lt:call("get_Joints")
                    if rj and lj then
                        local rj_arr = rj:get_elements()
                        local lj_arr = lj:get_elements()
                        for i, src_j in ipairs(rj_arr) do
                            local dst_j = lj_arr[i]
                            if src_j and dst_j then
                                local jname = nil
                                pcall(function() jname = src_j:call("get_Name") end)
                                local is_muz = (jname == "vfx_muzzle1" or jname == "vfx_muzzle2" or jname == "vfx_muzzle3")
                                state.cached_wep_joints[#state.cached_wep_joints + 1] = {
                                    src = src_j,
                                    dst = dst_j,
                                    is_muzzle = is_muz,
                                    idx = i
                                }
                            end
                        end
                    end
                end
                
                local wep_pairs = state.cached_wep_joints
                if wep_pairs and #wep_pairs > 0 then
                    local w_left = get_motion_suppress_weight("left", state.left_shot_time)
                    local w_right = get_motion_suppress_weight("right", state.right_shot_time)
                    local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                    
                    if not state.steady_wep_joints then
                        state.steady_wep_joints = {}
                    end
                    
                    -- Capture resting transform ONLY when strictly idle (NOT in recoil, NOT reloading, NOT rapid-firing, NOT HverD hold)
                    if not is_in_recoil and not state.is_reloading and not state.is_rapid_fire and not state.is_hverd_hold then
                        for _, item in ipairs(wep_pairs) do
                            local src_j = item.src
                            local lp = src_j:call("get_LocalPosition")
                            local lr = src_j:call("get_LocalRotation")
                            if lp and lr then
                                state.steady_wep_joints[item.idx] = {
                                    pos = {x = lp.x, y = lp.y, z = lp.z},
                                    rot = {x = lr.x, y = lr.y, z = lr.z, w = lr.w}
                                }
                            end
                        end
                    end
                    
                    local sup_mult = cfg.dw_suppress_strength or 1.0
                    for _, item in ipairs(wep_pairs) do
                        local src_j = item.src
                        local dst_j = item.dst
                        local is_muzzle = item.is_muzzle
                        local steady = state.steady_wep_joints[item.idx]
                        
                        if not is_muzzle then
                            if state.is_reloading or state.is_rapid_fire or state.is_hverd_hold or state.is_action_release or state.is_agony_effective or state.is_temp_hand_down then
                                if steady then
                                    set_position_from_table(dst_j, steady.pos)
                                    set_rotation_from_table(dst_j, steady.rot)
                                end
                            elseif w_left > 0.001 then
                                dst_j:call("set_LocalPosition", src_j:call("get_LocalPosition"))
                                dst_j:call("set_LocalRotation", src_j:call("get_LocalRotation"))
                                if steady and cfg.dw_suppress_recoil then
                                    blend_joint_to_steady(src_j, steady, math.min(w_left * sup_mult, 1.0))
                                end
                            elseif w_right > 0.001 then
                                if steady and cfg.dw_suppress_recoil then
                                    blend_joint_to_steady(dst_j, steady, math.min(w_right * sup_mult, 1.0))
                                else
                                    dst_j:call("set_LocalPosition", src_j:call("get_LocalPosition"))
                                    dst_j:call("set_LocalRotation", src_j:call("get_LocalRotation"))
                                end
                            else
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
        end)
    end
    
    if cfg.sync_arm_posture then
        local left_gun_drawn = false
        if state.left_wep_go then
            pcall(function()
                left_gun_drawn = (state.left_wep_go:call("get_DrawSelf") == true)
            end)
        end
        state.is_left_gun_drawn = left_gun_drawn
        local is_arm_released = state.is_reloading or state.is_rapid_fire or state.is_hverd_hold or state.is_action_release or state.is_agony_effective or state.is_temp_hand_down or not left_gun_drawn
        local ok, err = pcall(function()
            local pt = state.player_go:call("get_Transform")
            local bone_names = ARM_BONES
            
            local reload_blend_dur = cfg.reload_blend_out or 0.35
            local reload_elapsed = FRAME_CLOCK - (state.reload_blend_start_time or 0)
            local is_blending_reload = (reload_elapsed < reload_blend_dur) and (state.reload_end_rot ~= nil)
            local reload_t = is_blending_reload and (reload_elapsed / reload_blend_dur) or 1.0
            reload_t = reload_t * reload_t * (3.0 - 2.0 * reload_t) -- smoothstep ease

            -- L_Arm_Hand forward aim blend (dual-wield aiming)
            -- NOTE: the aim override also runs in first person -- but the FPS
            -- branch in the Arm_Hand case below solves a LOCAL rotation
            -- (parallel to the right gun) instead of the world-space override.
            -- World writes there fight FixFPSADS's clavicle world rotation and
            -- diverge (hand/gun used to orbit the camera).
            local l_hand_aim_w = 0.0
            if cfg.l_hand_aim_enabled and state.is_dw_toggled and not is_arm_released then
                local bi = cfg.l_hand_aim_blend_in or 0.25
                local bo = cfg.l_hand_aim_blend_out or 0.3
                if state.is_aiming then
                    if (state.l_hand_aim_enter_t or 0) == 0 then
                        state.l_hand_aim_enter_t = FRAME_CLOCK
                        state.l_hand_aim_leave_t = 0
                    end
                    local t = (FRAME_CLOCK - state.l_hand_aim_enter_t) / (bi > 0.001 and bi or 0.25)
                    l_hand_aim_w = smooth_ease(math.min(1.0, math.max(0.0, t)))
                else
                    if (state.l_hand_aim_enter_t or 0) ~= 0 and (state.l_hand_aim_leave_t or 0) == 0 then
                        state.l_hand_aim_leave_t = FRAME_CLOCK
                    end
                    if (state.l_hand_aim_leave_t or 0) ~= 0 then
                        local t = (FRAME_CLOCK - state.l_hand_aim_leave_t) / (bo > 0.001 and bo or 0.3)
                        l_hand_aim_w = 1.0 - smooth_ease(math.min(1.0, math.max(0.0, t)))
                        if l_hand_aim_w <= 0.001 then
                            l_hand_aim_w = 0.0
                            state.l_hand_aim_enter_t = 0
                            state.l_hand_aim_leave_t = 0
                        end
                    else
                        l_hand_aim_w = 0.0
                    end
                end
            else
                l_hand_aim_w = 0.0
                state.l_hand_aim_enter_t = 0
                state.l_hand_aim_leave_t = 0
            end
            state.l_hand_aim_weight = l_hand_aim_w
            
            local pt_addr = pt:get_address()
            if not state.cached_arm_bones or state.cached_arm_bones_pt ~= pt_addr then
                state.cached_arm_bones_pt = pt_addr
                state.cached_arm_bones = {}
                for _, bn in ipairs(bone_names) do
                    local rb = pt:call("getJointByName(System.String)", "R_" .. bn)
                    local lb = pt:call("getJointByName(System.String)", "L_" .. bn)
                    if rb and lb then
                        state.cached_arm_bones[#state.cached_arm_bones + 1] = {
                            bname = bn,
                            r_bone = rb,
                            l_bone = lb
                        }
                    end
                end
            end

            for _, bone_pair in ipairs(state.cached_arm_bones) do
                local bname = bone_pair.bname
                local r_bone = bone_pair.r_bone
                local l_bone = bone_pair.l_bone
                if r_bone and l_bone then
                    local q_R = r_bone:call("get_LocalRotation")
                    
                    if is_arm_released and (bname == "Arm_Upper" or bname == "Arm_Lower" or bname == "Arm_Hand" or bname == "Arm_Clavicle") then
                        -- 释放左手手臂动画控制 (Sick / Agony / 双手下垂 / 换弹等状态):
                        -- 锁骨、大臂、小臂和手腕交给游戏原生动画驱动，不进行姿态覆写
                    elseif bname == "Arm_Upper" then
                        local w_left = get_motion_suppress_weight("left", state.left_shot_time)
                        local w_right = get_motion_suppress_weight("right", state.right_shot_time)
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
                        
                        local sup_mult = cfg.dw_suppress_strength or 1.0
                        local sup_left = (cfg.dw_suppress_recoil and w_left or 0.0) * sup_mult
                        local sup_right = (cfg.dw_suppress_recoil and w_right or 0.0) * sup_mult
                        
                        -- 右手大臂：左手开枪时压制右手回静止姿态
                        local active_q_R = true_q_R
                        if sup_left > 0.001 then
                            active_q_R = quat_slerp(true_q_R, steady_upper, math.min(sup_left, 1.0))
                        end
                        
                        local has_r_offset = (cfg.r_arm_offset_x ~= 0.0 or cfg.r_arm_offset_y ~= 0.0 or cfg.r_arm_offset_z ~= 0.0)
                        if has_r_offset or sup_left > 0.001 then
                            local q_off_R_raw = OFFSET_QUATS.r_arm
                            local q_off_R = quat_slerp({x=0,y=0,z=0,w=1}, q_off_R_raw, state.dw_offset_weight)
                            local new_q_R = qmul(active_q_R, q_off_R)
                            
                            set_rotation_from_table(r_bone, new_q_R)
                            state.r_upper_last_anim_r = {x=arx, y=ary, z=arz, w=arw}
                            state.r_upper_last_target_r = {x=new_q_R.x, y=new_q_R.y, z=new_q_R.z, w=new_q_R.w}
                        else
                            state.r_upper_last_anim_r = nil
                            state.r_upper_last_target_r = nil
                        end
                        
                        -- 左手大臂：右手开枪时100%压制回静止姿态；左手开枪时获得完整后坐力
                        local active_q_L = true_q_R
                        if sup_right > 0.001 then
                            active_q_L = quat_slerp(true_q_R, steady_upper, math.min(sup_right, 1.0))
                        end
                        local q_off_L = OFFSET_QUATS.l_arm
                        local new_q_L = qmul(active_q_L, q_off_L)
                        
                        if is_blending_reload and state.reload_end_rot[bname] then
                            new_q_L = quat_slerp(state.reload_end_rot[bname], new_q_L, reload_t)
                        end
                        if not (state.is_playing_draw_anim or state.is_playing_holster_anim) then set_rotation_from_table(l_bone, new_q_L) end
                    elseif bname == "Arm_Lower" then
                        local w_left = get_motion_suppress_weight("left", state.left_shot_time)
                        local w_right = get_motion_suppress_weight("right", state.right_shot_time)
                        local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                        
                        if not state.steady_r_bones then state.steady_r_bones = {} end
                        if not is_in_recoil then
                            state.steady_r_bones[bname] = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        end
                        local steady_b = state.steady_r_bones[bname] or {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        
                        local NEAR = 0.0001
                        local arx, ary, arz, arw = q_R.x, q_R.y, q_R.z, q_R.w
                        if state.r_lower_last_target_r and quat_near(q_R, state.r_lower_last_target_r, NEAR) then
                            arx, ary, arz, arw = state.r_lower_last_anim_r.x, state.r_lower_last_anim_r.y, state.r_lower_last_anim_r.z, state.r_lower_last_anim_r.w
                        end
                        local true_q_R = {x=arx, y=ary, z=arz, w=arw}
                        
                        local sup_mult = cfg.dw_suppress_strength or 1.0
                        local sup_left = (cfg.dw_suppress_recoil and w_left or 0.0) * sup_mult
                        local sup_right = (cfg.dw_suppress_recoil and w_right or 0.0) * sup_mult
                        
                        local active_q_R = true_q_R
                        if sup_left > 0.001 then
                            active_q_R = quat_slerp(true_q_R, steady_b, math.min(sup_left, 1.0))
                        end
                        
                        local has_r_lower_offset = (cfg.r_arm_lower_offset_x ~= 0.0 or cfg.r_arm_lower_offset_y ~= 0.0 or cfg.r_arm_lower_offset_z ~= 0.0)
                        if has_r_lower_offset or sup_left > 0.001 then
                            local q_off_R_raw2 = OFFSET_QUATS.r_arm_lower
                            local q_off_R = quat_slerp({x=0,y=0,z=0,w=1}, q_off_R_raw2, state.dw_offset_weight)
                            local new_q_R = qmul(active_q_R, q_off_R)
                            set_rotation_from_table(r_bone, new_q_R)
                            state.r_lower_last_anim_r = {x=arx, y=ary, z=arz, w=arw}
                            state.r_lower_last_target_r = {x=new_q_R.x, y=new_q_R.y, z=new_q_R.z, w=new_q_R.w}
                        else
                            state.r_lower_last_anim_r = nil
                            state.r_lower_last_target_r = nil
                        end
                        
                        -- LEFT lower arm: 右手开枪时100%抑制回静止；左手开枪时获得完整后坐力
                        local active_q_L = true_q_R
                        if sup_right > 0.001 then
                            active_q_L = quat_slerp(true_q_R, steady_b, math.min(sup_right, 1.0))
                        end
                        local q_off_L = OFFSET_QUATS.l_arm_lower
                        local new_q_L = qmul(active_q_L, q_off_L)
                        if is_blending_reload and state.reload_end_rot[bname] then
                            new_q_L = quat_slerp(state.reload_end_rot[bname], new_q_L, reload_t)
                        end
                        if not (state.is_playing_draw_anim or state.is_playing_holster_anim) then set_rotation_from_table(l_bone, new_q_L) end
                        
                        -- position offsets: absolute base+delta writes (never read back our
                        -- own write, so no drift); restore the base once when zeroed out
                        local has_r_lower_pos = (cfg.r_arm_lower_pos_x ~= 0.0 or cfg.r_arm_lower_pos_y ~= 0.0 or cfg.r_arm_lower_pos_z ~= 0.0)
                        if has_r_lower_pos or (state.r_lower_base_pos and state.dw_offset_weight>0.001) then
                            if not state.r_lower_base_pos then
                                local p = r_bone:call("get_LocalPosition")
                                if p then state.r_lower_base_pos = {x = p.x, y = p.y, z = p.z} end
                            end
                            if state.r_lower_base_pos then
                                local w = state.dw_offset_weight or 0
                                r_bone:call("set_LocalPosition", Vector3f.new(
                                    state.r_lower_base_pos.x + cfg.r_arm_lower_pos_x * w,
                                    state.r_lower_base_pos.y + cfg.r_arm_lower_pos_y * w,
                                    state.r_lower_base_pos.z + cfg.r_arm_lower_pos_z * w))
                            end
                        elseif state.r_lower_base_pos then
                            r_bone:call("set_LocalPosition", Vector3f.new(
                                state.r_lower_base_pos.x, state.r_lower_base_pos.y, state.r_lower_base_pos.z))
                            state.r_lower_base_pos = nil
                        end
                        
                        local has_l_lower_pos = (cfg.l_arm_lower_pos_x ~= 0.0 or cfg.l_arm_lower_pos_y ~= 0.0 or cfg.l_arm_lower_pos_z ~= 0.0)
                        if has_l_lower_pos or (state.l_lower_base_pos and state.dw_offset_weight>0.001) then
                            if not state.l_lower_base_pos then
                                local p = l_bone:call("get_LocalPosition")
                                if p then state.l_lower_base_pos = {x = p.x, y = p.y, z = p.z} end
                            end
                            if state.l_lower_base_pos then
                                local w = state.dw_offset_weight or 0
                                l_bone:call("set_LocalPosition", Vector3f.new(
                                    state.l_lower_base_pos.x + cfg.l_arm_lower_pos_x * w,
                                    state.l_lower_base_pos.y + cfg.l_arm_lower_pos_y * w,
                                    state.l_lower_base_pos.z + cfg.l_arm_lower_pos_z * w))
                            end
                        elseif state.l_lower_base_pos then
                            l_bone:call("set_LocalPosition", Vector3f.new(
                                state.l_lower_base_pos.x, state.l_lower_base_pos.y, state.l_lower_base_pos.z))
                            state.l_lower_base_pos = nil
                        end
                                        elseif bname == "Arm_Hand" then
                        local w_left = get_motion_suppress_weight("left", state.left_shot_time)
                        local w_right = get_motion_suppress_weight("right", state.right_shot_time)
                        local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                        if not state.steady_r_bones then state.steady_r_bones = {} end
                        if not is_in_recoil then
                            state.steady_r_bones[bname] = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        end
                        local steady_b = state.steady_r_bones[bname] or {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        local target_L = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        
                        local sup_mult = cfg.dw_suppress_strength or 1.0
                        local sup_left = (cfg.dw_suppress_recoil and w_left or 0.0) * sup_mult
                        local sup_right = (cfg.dw_suppress_recoil and w_right or 0.0) * sup_mult
                        
                        -- 对侧手静止抑制
                        if sup_right > 0.001 then
                            target_L = quat_slerp({x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, math.min(sup_right, 1.0))
                        end
                        if sup_left > 0.001 then
                            set_rotation_from_table(r_bone, quat_slerp(
                                {x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, math.min(sup_left, 1.0)))
                        end
                        if is_blending_reload and state.reload_end_rot[bname] then
                            target_L = quat_slerp(state.reload_end_rot[bname], target_L, reload_t)
                        end
                        
                        if l_hand_aim_w > 0.001 then
                            local ox = cfg.l_hand_aim_x or 0
                            local oy = cfg.l_hand_aim_y or 0
                            local oz = cfg.l_hand_aim_z or 0
                            local off_q = (ox ~= 0 or oy ~= 0 or oz ~= 0) and euler_to_quat(ox, oy, oz) or nil
                            local src_joint = pt:call("getJointByName(System.String)", "R_Wep") or r_bone
                            local cur_w_rot_raw = src_joint:call("get_Rotation")
                            
                            if not is_in_recoil and cur_w_rot_raw then
                                state.steady_r_wep_world = {x=cur_w_rot_raw.x, y=cur_w_rot_raw.y, z=cur_w_rot_raw.z, w=cur_w_rot_raw.w}
                            end
                            local cur_w_rot = cur_w_rot_raw and {x=cur_w_rot_raw.x, y=cur_w_rot_raw.y, z=cur_w_rot_raw.z, w=cur_w_rot_raw.w} or nil
                            if cur_w_rot and sup_right > 0.001 and state.steady_r_wep_world then
                                cur_w_rot = quat_slerp(cur_w_rot, state.steady_r_wep_world, math.min(sup_right, 1.0))
                            end
                            
                            local cur_l_rot = src_joint:call("get_LocalRotation")
                            
                            if state.is_first_person then
                                local solved = nil
                                if cur_w_rot then
                                    solved = solve_l_hand_local_aim(pt, cur_w_rot)
                                end
                                if solved then
                                    local final_q = solved
                                    if l_hand_aim_w < 0.999 then
                                        local cur = l_bone:call("get_LocalRotation")
                                        if cur then
                                            final_q = quat_slerp({x=cur.x, y=cur.y, z=cur.z, w=cur.w}, solved, l_hand_aim_w)
                                        end
                                    end
                                    set_rotation_from_table(l_bone, final_q)
                                else
                                    set_rotation_from_table(l_bone, target_L)
                                end
                            elseif cfg.l_hand_aim_use_world then
                                set_rotation_from_table(l_bone, target_L)
                                local r_world = cur_w_rot or (r_bone and r_bone:call("get_Rotation"))
                                if r_world then
                                    local fwd = {x=r_world.x, y=r_world.y, z=r_world.z, w=r_world.w}
                                    if off_q then fwd = qmul(fwd, off_q) end
                                    
                                    local l_lower = pt:call("getJointByName(System.String)", "L_Arm_Lower")
                                    local lower_w = l_lower and l_lower:call("get_Rotation")
                                    
                                    if w_left <= 0.001 then
                                        -- 平稳瞄准/未在左手开火时：
                                        -- 实时记录以左小臂(L_Arm_Lower)为父基准的本地坐标（保持手掌指向世界目标 fwd）
                                        if lower_w then
                                            local inv_lower = qconj({x=lower_w.x, y=lower_w.y, z=lower_w.z, w=lower_w.w})
                                            state.l_hand_aim_local = qmul(inv_lower, fwd)
                                        end
                                        if l_hand_aim_w >= 0.999 then
                                            set_rotation_world(l_bone, fwd)
                                        else
                                            local cur_world = l_bone:call("get_Rotation")
                                            if cur_world then
                                                local cur_t = {x=cur_world.x, y=cur_world.y, z=cur_world.z, w=cur_world.w}
                                                local blended = quat_slerp(cur_t, fwd, l_hand_aim_w)
                                                set_rotation_world(l_bone, blended)
                                            else
                                                set_rotation_world(l_bone, fwd)
                                            end
                                        end
                                    else
                                        -- 左手开枪期间：
                                        -- 暂时切为相对于左小臂的本地坐标，小臂的后坐跳动自然带动左手跳动；转身时100%跟随身体转动
                                        local local_aim = state.l_hand_aim_local
                                        if local_aim then
                                            set_rotation_from_table(l_bone, local_aim)
                                            -- 尾部平滑过渡回世界朝向（避免后坐力结束瞬间突变）
                                            if w_left < 0.99 then
                                                local cur_world = l_bone:call("get_Rotation")
                                                if cur_world then
                                                    local blended = quat_slerp(fwd, {x=cur_world.x, y=cur_world.y, z=cur_world.z, w=cur_world.w}, w_left)
                                                    set_rotation_world(l_bone, blended)
                                                end
                                            end
                                        else
                                            set_rotation_world(l_bone, fwd)
                                        end
                                    end
                                else
                                    set_rotation_from_table(l_bone, target_L)
                                end
                            else
                                local src_q = cur_l_rot or {x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}
                                local fwd_local = {x=src_q.x, y=src_q.y, z=src_q.z, w=src_q.w}
                                if off_q then fwd_local = qmul(fwd_local, off_q) end
                                local final_L = quat_slerp(target_L, fwd_local, l_hand_aim_w)
                                set_rotation_from_table(l_bone, final_L)
                            end
                        else
                            set_rotation_from_table(l_bone, target_L)
                        end
elseif bname == "Arm_Clavicle" or bname == "Hand_Palm" then
                        local w_left = get_motion_suppress_weight("left", state.left_shot_time)
                        local w_right = get_motion_suppress_weight("right", state.right_shot_time)
                        local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                        if not state.steady_r_bones then state.steady_r_bones = {} end
                        if not is_in_recoil and not is_arm_released then
                            state.steady_r_bones[bname] = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        end
                        local steady_b = state.steady_r_bones[bname] or {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        local target_L = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        if is_arm_released then
                            target_L = steady_b
                        else
                            local sup_mult = cfg.dw_suppress_strength or 1.0
                            local sup_left = (cfg.dw_suppress_recoil and w_left or 0.0) * sup_mult
                            local sup_right = (cfg.dw_suppress_recoil and w_right or 0.0) * sup_mult
                            if sup_right > 0.001 then
                                target_L = quat_slerp({x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, math.min(sup_right, 1.0))
                            end
                            if sup_left > 0.001 then
                                set_rotation_from_table(r_bone, quat_slerp(
                                    {x=q_R.x, y=q_R.y, z=q_R.z, w=q_R.w}, steady_b, math.min(sup_left, 1.0)))
                            end
                            if is_blending_reload and state.reload_end_rot[bname] then
                                target_L = quat_slerp(state.reload_end_rot[bname], target_L, reload_t)
                            end
                        end
                        if bname ~= "Arm_Clavicle" then
                            if not (state.is_playing_draw_anim or state.is_playing_holster_anim) and left_gun_drawn then
                                set_rotation_from_table(l_bone, target_L)
                            end
                        end
                    else
                        -- 15根手指骨骼 (Hand_IndexF_1..3, Thumb, Middle, Ring, Pinky):
                        -- 释放左手手臂动画控制时，绝不放开手指控制，始终保持握枪姿态
                        local w_left = get_motion_suppress_weight("left", state.left_shot_time)
                        local w_right = get_motion_suppress_weight("right", state.right_shot_time)
                        local is_in_recoil = (w_left > 0.001) or (w_right > 0.001)
                        if not state.steady_r_bones then state.steady_r_bones = {} end
                        if not is_in_recoil and not is_arm_released then
                            state.steady_r_bones[bname] = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        end
                        local steady_b = state.steady_r_bones[bname] or {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        local target_L = {x = q_R.x, y = q_R.y, z = q_R.z, w = q_R.w}
                        if is_arm_released then
                            target_L = steady_b
                        else
                            if is_blending_reload and state.reload_end_rot[bname] then
                                target_L = quat_slerp(state.reload_end_rot[bname], target_L, reload_t)
                            end
                        end
                        if not (state.is_playing_draw_anim or state.is_playing_holster_anim) and left_gun_drawn then
                            set_rotation_from_table(l_bone, target_L)
                        end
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
        imgui.text(state.is_dw_toggled and "Dual Wield: Toggled ON" or "Dual Wield: Toggled OFF")
        imgui.text(state.is_playing_holster_anim and "Dual Wield: Holstering..." or "Dual Wield: Not Holstering")
        imgui.text(_G.DualWieldActive and "Dual Wield: ON" or "Dual Wield: OFF")
        imgui.text(state.player_go and "Player GO: Found" or "Player GO: Not Found")
        imgui.text(check_if_in_cg() and "In CG: Yes" or "In CG: No")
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
            local cur_wep = state.current_wep_name or state.detected_raw_weapon or get_equipped_weapon_id_string()
            if cur_wep and is_pistol then
                state.weapon_dw_preference[cur_wep] = new_toggle
            end
            if new_toggle then
                _G.DualWieldActive = true
                state.is_playing_holster_anim = false
                if cfg.play_draw_anim then
                    start_draw_animation()
                else
                    state.is_playing_draw_anim = false
                end
                on_dual_wield_activated()
                apply_fire_rate_now()
            else
                state.is_playing_draw_anim = false
                if cfg.play_draw_anim then
                    start_holster_animation()
                    _G.DualWieldActive = true
                else
                    state.is_playing_holster_anim = false
                    _G.DualWieldActive = false
                    if state.left_wep_go then
                        pcall(function() state.left_wep_go:call("set_DrawSelf", false) end)
                    end
                end
                on_dual_wield_deactivated()
                apply_fire_rate_now()
            end
        end
        
        if imgui.button("Reset All Dual Wield Memory (清空所有武器双持记忆)") then
            state.weapon_dw_preference = {}
            log.info("[DualWield] Manual reset: all weapon DW preferences wiped.")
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
                local elapsed = (FRAME_CLOCK - state.draw_anim_start_time) * (cfg.draw_anim_speed or 1.5)
                local cur_fr = math.min(total_fr - 1, math.floor(elapsed * 60))
                imgui.text_colored(string.format("Drawing Left Weapon... Frame: %d / %d (Show at 20)", cur_fr, total_fr - 1), 0xFF00FFFF)
            elseif state.is_playing_holster_anim then
                local elapsed = (FRAME_CLOCK - state.holster_anim_start_time) * (cfg.draw_anim_speed or 1.5)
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
            local is_r, r_reason, l_str = is_player_reloading(p_ui, true)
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
            do
                local cat_now = dw_catalog_read_interval(tostring(state.current_wep_name or state.detected_raw_weapon or ""))
                imgui.text(string.format("目录 ShotInterval: %s | 认定基线: %s | 基线所属枪: %s",
                    cat_now ~= nil and string.format("%.3f", cat_now) or "?",
                    state.current_vanilla_shot_interval ~= nil and string.format("%.3f", state.current_vanilla_shot_interval) or "?",
                    tostring(state.vanilla_interval_weapon or "?")))
                if cat_now ~= nil and state.current_vanilla_shot_interval ~= nil
                    and cat_now < state.current_vanilla_shot_interval - 0.0005 and not state.is_dw_toggled then
                    imgui.text_colored("!!! 目录里残留加速值 (未双持却更快) -- 下次装备该枪会自动修复 !!!", 0xFF00AAAA)
                end
            end
            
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
            local csr2, nsr2 = imgui.checkbox("开火抑制对侧手 (Suppress Opposite Hand)", cfg.dw_suppress_recoil)
            if csr2 then cfg.dw_suppress_recoil = nsr2 end
            if cfg.dw_suppress_recoil then
                local css, nss = imgui.drag_float("抑制强度 (Strength)", cfg.dw_suppress_strength or 1.0, 0.05, 0.0, 1.0)
                if css then cfg.dw_suppress_strength = nss end
                local csd, nsd = imgui.drag_float("超时保底时间 (Timeout s)", cfg.dw_suppress_duration or 0.45, 0.01, 0.1, 1.0)
                if csd then cfg.dw_suppress_duration = nsd end
            end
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

        if imgui.tree_node("L_Hand Forward Aim (Dual Wield Aiming)") then
            local ce, ne = imgui.checkbox("Enable L_Hand forward when aiming", cfg.l_hand_aim_enabled)
            if ce then cfg.l_hand_aim_enabled = ne end
            local cx, nx = imgui.drag_float("Forward offset X", cfg.l_hand_aim_x, 0.5, -180, 180)
            if cx then cfg.l_hand_aim_x = nx end
            local cy, ny = imgui.drag_float("Forward offset Y", cfg.l_hand_aim_y, 0.5, -180, 180)
            if cy then cfg.l_hand_aim_y = ny end
            local cz, nz = imgui.drag_float("Forward offset Z", cfg.l_hand_aim_z, 0.5, -180, 180)
            if cz then cfg.l_hand_aim_z = nz end
            local bi, nbi = imgui.drag_float("Blend in (s)", cfg.l_hand_aim_blend_in, 0.02, 0.0, 1.0)
            if bi then cfg.l_hand_aim_blend_in = nbi end
            local bo, nbo = imgui.drag_float("Blend out (s)", cfg.l_hand_aim_blend_out, 0.02, 0.0, 1.0)
            if bo then cfg.l_hand_aim_blend_out = nbo end
            local cw, nw = imgui.checkbox("使用世界覆盖 (true= R世界->L世界, 转身易自转)", cfg.l_hand_aim_use_world)
            if cw then cfg.l_hand_aim_use_world = nw end
            if imgui.is_item_hovered() then imgui.set_tooltip("false=局部覆盖 R局部->L局部+偏转(防转身自转,推荐)") end
            imgui.text(state.is_first_person and "视角: 第一人称 (L_Hand = FPS平行解算, 局部写入)" or "视角: 第三人称")
            imgui.text(string.format("左手枪 IgnoreDepth: %s (mesh数: %d, 失败: %s)",
                state.is_first_person and "ON" or "OFF",
                state.left_gun_mesh_count or 0,
                state.left_gun_depth_failed ~= nil and tostring(state.left_gun_depth_failed) or "?"))
            imgui.text(string.format("Offset weight: %.2f", state.dw_offset_weight or 0))
            imgui.text(string.format("Aim weight: %.2f %s | 模式:%s", state.l_hand_aim_weight or 0, state.is_aiming and "[AIMING]" or "[idle]", cfg.l_hand_aim_use_world and "世界" or "局部"))
            imgui.spacing()
            imgui.text("FPS 第一人称微调 (精确平行解算; 0 = 与右枪严格平行)")
            local ffx, nfx = imgui.drag_float("FPS Trim X", cfg.l_hand_aim_fps_x, 0.5, -180, 180)
            if ffx then cfg.l_hand_aim_fps_x = nfx end
            local ffy, nfy = imgui.drag_float("FPS Trim Y", cfg.l_hand_aim_fps_y, 0.5, -180, 180)
            if ffy then cfg.l_hand_aim_fps_y = nfy end
            local ffz, nfz = imgui.drag_float("FPS Trim Z", cfg.l_hand_aim_fps_z, 0.5, -180, 180)
            if ffz then cfg.l_hand_aim_fps_z = nfz end
            imgui.tree_pop()
        end
        
        imgui.tree_pop()
    end
end)

-- re.on_draw_ui(function()
--     if imgui.tree_node("手枪双持") then
--         imgui.text("按 T 键切换双持状态 (Toggle Dual Wield)")
--         imgui.tree_pop()
--     end
-- end)
