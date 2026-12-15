-- LHandIKFix_RE4.lua
-- Universal Arm IK Auto-Adapter & Real-Time Position Tuner for Resident Evil 4 Remake
-- Fixes hand offset/detach caused by skeleton modifications / custom character mods
-- Authors: Motokajuu, Antigravity
--
-- Features:
-- 1. Full Real-Time Coordinate Telemetry:
--    Displays Gun Origin (_00), Current Left Hand (L_Hand), and IK Target in both
--    World 3D space and Weapon-Local axes (AxisX 左右, AxisY 上下, AxisZ 前后).
-- 2. Interactive Target & ReachRate Sliders:
--    Allows direct real-time tuning:
--    - Z-Axis: Slide target closer to / further from weapon origin _00 along the barrel.
--    - X-Axis: Slide target left / right across the barrel to eliminate lateral offset.
--    - Y-Axis: Slide target up / down to match the handguard height.
--    - s and r: Fine-tune IK grip strength and blending range.
-- 3. Automatic Mode with Intelligent Axial Sliding:
--    Automatically scales ReachRate and smoothly slides along barrel when arm is too short.
-- 4. Clean Lifecycle Management:
--    Calls IkArmFitUnit:clear() when not aiming or wall-hit to restore native Capcom animations.

local VANILLA_ARM_LENGTH = 0.540660
local VANILLA_BASE_S     = 0.95
local DEFAULT_R          = 0.35

local state = {
    enabled             = false,
    sync_right_hand     = false,
    player_go           = nil,
    body_updater        = nil,
    left_arm_ref        = nil,
    right_arm_ref       = nil,
    arm_unit_ref        = nil,
    solver_list         = nil,

    last_check_time     = 0,
    last_ik_time        = 0,

    -- Telemetry
    char_name           = "None",
    weapon_id           = nil,
    weapon_name         = "None",

    -- Arm length from ArmSolver.get_Reach()
    solver_reach        = 0.0,
    scale_ratio         = 1.0,
    auto_s              = VANILLA_BASE_S,
    auto_r              = DEFAULT_R,
    effective_s         = VANILLA_BASE_S,
    effective_r         = DEFAULT_R,
    applied_s           = VANILLA_BASE_S,
    applied_count       = 0,
    detection_source    = "Waiting...",

    -- Live Memory Readbacks
    live_left_s         = 0.0,
    live_left_r         = 0.0,
    live_right_s        = 0.0,
    live_right_r        = 0.0,

    -- Target Tracking & State
    live_target_dist    = 0.0,
    live_target_ratio   = 0.0,
    live_raw_dist       = 0.0,
    live_raw_ratio      = 0.0,
    live_hand_dist      = 0.0,
    live_hand_ratio     = 0.0,
    foregrip_source     = "None",

    gun_sliding_enabled = true,
    gun_slide_active    = false,
    gun_slide_amount    = 0.0,
    smoothed_slide      = 0.0,
    left_arm_index      = 0,
    right_arm_index     = 1,
    player_context      = nil,
    is_aiming           = false,
    is_gun_wall_hit     = false,
    is_action_cycling   = false,
    was_custom_targeted = false,
    resolve_ik_count    = 0,

    -- Interactive Sliders (Manual Tuning)
    manual_tuning       = false,  -- Checkbox: Enable manual slider tuning
    slider_offset_z     = 30.5,   -- cm along barrel from _00 (0 ~ 80 cm)
    slider_offset_x     = 0.0,    -- cm lateral across barrel (-20 ~ +20 cm)
    slider_offset_y     = -0.3,   -- cm vertical height (-20 ~ +20 cm)
    slider_s            = 1.05,   -- ReachRate s (0.05 ~ 1.50)
    slider_r            = 0.35,   -- ReachRate r (0.05 ~ 0.80)

    -- Coordinate Telemetry for UI
    active_target_pos   = nil,
    temp_vec            = nil,
    telemetry_p00       = nil,    -- Weapon origin _00 (world)
    telemetry_hand      = nil,    -- Left hand L_Hand (world)
    telemetry_target    = nil,    -- Active Target (world)
    telemetry_local_x   = 0.0,    -- cm
    telemetry_local_y   = 0.0,    -- cm
    telemetry_local_z   = 0.0,    -- cm
    telemetry_hand_diff = 0.0,    -- cm between L_Hand and Target
    lateral_discarded   = 0.0,

    -- Original Values Backup & Per-Character Native Storage
    orig_recorded           = false,
    orig_left_s             = nil,
    orig_left_r             = nil,
    orig_right_s            = nil,
    orig_right_r            = nil,
    simple_char_name        = "Leon",
    char_orig_reach_rates   = {
        ["Leon"] = { left_s = 0.95, left_r = 0.35, right_s = 0.95, right_r = 0.35 }
    },

    -- Per-Weapon Offsets Config
    weapon_offsets          = {},
}

local CONFIG_FILE = "LHandIKFix_Offsets.json"
local ORIG_RATES_FILE = "WepJointFix/orig_reach_rates.json"

local function load_config()
    local c = json.load_file(CONFIG_FILE)
    if c then state.weapon_offsets = c end
    local r = json.load_file(ORIG_RATES_FILE)
    if r and type(r) == "table" then
        for k, v in pairs(r) do
            if type(v) == "table" and v.left_s and v.left_s > 0.1 then
                state.char_orig_reach_rates[k] = v
            end
        end
    end
end
local function save_config()
    json.dump_file(CONFIG_FILE, state.weapon_offsets)
end
local function save_orig_rates()
    json.dump_file(ORIG_RATES_FILE, state.char_orig_reach_rates)
end

load_config()



--------------------------------------------------------------------------------
-- Core: Locate IkArmFitUnit, ArmData, and SolverList
--------------------------------------------------------------------------------
local function find_arm_data(go, body_upd)
    local anim_ctrl = nil

    if body_upd then
        pcall(function()
            local field = body_upd:get_type_definition():get_field("<AnimationController>k__BackingField")
            if field then anim_ctrl = field:get_data(body_upd) end
        end)
    end
    if not anim_ctrl and go then
        pcall(function()
            anim_ctrl = go:call("getComponent(System.Type)", sdk.typeof("chainsaw.AnimationController"))
        end)
    end
    if not anim_ctrl then return nil, nil, nil, nil, nil, nil end

    local target_left, target_right, target_unit, solver_list = nil, nil, nil, nil
    local l_idx, r_idx = nil, nil

    pcall(function()
        local orders = anim_ctrl:get_field("_Orders")
        if not orders then return end
        local order_elements = orders:get_elements()
        if not order_elements then return end

        for _, order in ipairs(order_elements) do
            local list = order:get_field("<List>k__BackingField")
            if list then
                local cnt = list:call("get_Count") or 0
                for c = 0, cnt - 1 do
                    local ci = list:call("get_Item(System.Int32)", c)
                    if ci then
                        local cu = ci:get_field("<ControlUnit>k__BackingField")
                        if cu then
                            local td = cu:get_type_definition()
                            if td and (td:get_name() == "IkArmFitUnit" or td:is_a("chainsaw.IkArmFitUnit")) then
                                target_unit = cu
                                local arm_list = cu:get_field("_ArmFitList")
                                if arm_list then
                                    local arm_elements = arm_list:get_elements()
                                    if arm_elements then
                                        for arm_idx, arm in ipairs(arm_elements) do
                                            if arm:get_field("_LeftHand") == true then
                                                target_left = arm
                                                l_idx = arm_idx - 1
                                            else
                                                target_right = arm
                                                r_idx = arm_idx - 1
                                            end
                                        end
                                    end
                                end
                                local slist = cu:get_field("<SolverList>k__BackingField")
                                if slist then solver_list = slist end
                                if target_left or target_right then return end
                            end
                        end
                    end
                end
            end
            if target_left or target_right then return end
        end
    end)

    return target_left, target_right, target_unit, solver_list, l_idx, r_idx
end

local function read_arm_length_from_solver(slist)
    local reach = 0.0
    if not slist then return reach end
    pcall(function()
        local cnt = slist:call("get_Count") or 0
        if cnt > 0 then
            local s0 = slist:call("get_Item(System.Int32)", 0)
            if s0 then
                reach = s0:call("get_Reach") or 0.0
            end
        end
    end)
    return reach
end

local function apply_reach_rate_to_arm(arm_data, final_s, final_r)
    if not arm_data then return end
    pcall(function()
        local rr = arm_data:get_field("_ReachRate")
        if rr then
            rr:set_field("s", final_s)
            rr:set_field("r", final_r)
            pcall(function() rr:call("setMinMax", final_s, final_s + final_r) end)
            arm_data:set_field("_ReachRate", rr)
        end
    end)
end

local function read_live_telemetry()
    if state.left_arm_ref then
        pcall(function()
            local rr = state.left_arm_ref:get_field("_ReachRate")
            if rr then
                state.live_left_s = rr:get_field("s") or 0.0
                state.live_left_r = rr:get_field("r") or 0.0
            end
        end)
    end
    if state.right_arm_ref then
        pcall(function()
            local rr = state.right_arm_ref:get_field("_ReachRate")
            if rr then
                state.live_right_s = rr:get_field("s") or 0.0
                state.live_right_r = rr:get_field("r") or 0.0
            end
        end)
    end
    if state.solver_list then
        state.solver_reach = read_arm_length_from_solver(state.solver_list)
    end
end



--------------------------------------------------------------------------------
-- Zero-Lateral Foregrip Extraction & Projection
--------------------------------------------------------------------------------
local function get_weapon_foregrip_clean(player_go, weapon_tf)
    if not player_go or not weapon_tf then
        return nil, nil, nil, nil, 0, 0, 0
    end

    -- 1. Receiver root point: joint _00, root, or weapon_tf position
    local p_00 = nil
    pcall(function()
        local j00 = weapon_tf:call("getJointByName", "_00") or weapon_tf:call("getJointByName", "root")
        if j00 then
            local p = j00:call("get_Position")
            if p and p.x == p.x then p_00 = p end
        end
        if not p_00 then
            local p = weapon_tf:call("get_Position")
            if p and p.x == p.x then p_00 = p end
        end
    end)
    if not p_00 then return nil, nil, nil, nil, 0, 0, 0 end

    -- 2. Weapon local axes (normalized)
    local ux, uy, uz = 0.0, 0.0, 1.0 -- AxisZ (forward barrel)
    local vx, vy, vz = 1.0, 0.0, 0.0 -- AxisX (lateral right)
    local wx, wy, wz = 0.0, 1.0, 0.0 -- AxisY (vertical up)

    pcall(function()
        local az = weapon_tf:call("get_AxisZ")
        if az and az.x == az.x then
            local len = math.sqrt(az.x*az.x + az.y*az.y + az.z*az.z)
            if len > 0.001 then ux, uy, uz = az.x/len, az.y/len, az.z/len end
        end
        local ax = weapon_tf:call("get_AxisX")
        if ax and ax.x == ax.x then
            local len = math.sqrt(ax.x*ax.x + ax.y*ax.y + ax.z*ax.z)
            if len > 0.001 then vx, vy, vz = ax.x/len, ax.y/len, ax.z/len end
        end
        local ay = weapon_tf:call("get_AxisY")
        if ay and ay.x == ay.x then
            local len = math.sqrt(ay.x*ay.x + ay.y*ay.y + ay.z*ay.z)
            if len > 0.001 then wx, wy, wz = ay.x/len, ay.y/len, ay.z/len end
        end
    end)

    -- 3. Find raw grip candidate point
    local p_raw = nil
    local raw_source = "None"

    -- Priority A: Weapon physical barrel joint '_100' (e.g. TMP foregrip)
    pcall(function()
        local j_bone = weapon_tf:call("getJointByName", "_100")
        if j_bone then
            local p = j_bone:call("get_Position")
            if p and p.x == p.x then
                p_raw = p
                raw_source = "Weapon '_100' Joint"
            end
        end
    end)

    -- Priority B: Weapon joint '_101'
    if not p_raw then
        pcall(function()
            local j100 = weapon_tf:call("getJointByName", "_101")
            if j100 then
                local p = j100:call("get_Position")
                if p and p.x == p.x then
                    p_raw = p
                    raw_source = "Weapon '_101' Joint"
                end
            end
        end)
    end

    -- Priority C: Character animation target joint 'L_Wep'
    if not p_raw then
        pcall(function()
            local ptf = player_go:call("get_Transform")
            if ptf then
                local j_lwep = ptf:call("getJointByName", "L_Wep")
                if j_lwep then
                    local p = j_lwep:call("get_Position")
                    if p and p.x == p.x then
                        p_raw = p
                        raw_source = "Player 'L_Wep' Joint"
                    end
                end
            end
        end)
    end

    -- Priority D: Character 'L_Hand'
    if not p_raw then
        pcall(function()
            local ptf = player_go:call("get_Transform")
            if ptf then
                local jh = ptf:call("getJointByName", "L_Hand")
                if jh then
                    local p = jh:call("get_Position")
                    if p and p.x == p.x then
                        p_raw = p
                        raw_source = "Player 'L_Hand' Joint"
                    end
                end
            end
        end)
    end

    if not p_raw then return nil, nil, nil, nil, 0, 0, 0 end

    -- 4. Decompose p_raw relative to receiver p_00 along weapon coordinate frame
    local vrx = p_raw.x - p_00.x
    local vry = p_raw.y - p_00.y
    local vrz = p_raw.z - p_00.z

    local raw_x = vrx * vx + vry * vy + vrz * vz -- Lateral offset
    local raw_y = vrx * wx + vry * wy + vrz * wz -- Vertical offset (grip height)
    local raw_z = vrx * ux + vry * uy + vrz * uz -- Forward offset along barrel

    -- 5. Clean base: strictly zero lateral deviation (AxisX = 0)
    local p_clean_base = {
        x = p_00.x + raw_y * wx + raw_z * ux,
        y = p_00.y + raw_y * wy + raw_z * uy,
        z = p_00.z + raw_y * wz + raw_z * uz,
    }

    state.foregrip_source = raw_source
    state.lateral_discarded = raw_x

    local axes = {
        ux = ux, uy = uy, uz = uz,
        vx = vx, vy = vy, vz = vz,
        wx = wx, wy = wy, wz = wz
    }

    return p_clean_base, p_raw, p_00, axes, raw_x, raw_y, raw_z
end

--------------------------------------------------------------------------------
-- Restoration & Reset Logic (Cleanly Return to Native Capcom IK & Grip)
--------------------------------------------------------------------------------
local function ensure_original_reach_rates_recorded(char_name)
    char_name = char_name or state.simple_char_name or state.char_name or "Leon"

    -- 1. 若当前角色已保存过真实原生数值，直接载入到当前状态
    local existing = state.char_orig_reach_rates[char_name]
    if existing and existing.left_s and existing.left_s > 0.1 and existing.left_r and existing.left_r > 0.01 then
        state.orig_left_s = existing.left_s
        state.orig_left_r = existing.left_r
        state.orig_right_s = existing.right_s or existing.left_s
        state.orig_right_r = existing.right_r or existing.left_r
        state.orig_recorded = true
        return true
    end

    -- 2. 若尚未保存，在执行任何修改前，从游戏原生组件中抓取真实默认值
    local got_left, got_right = false, false
    local ls, lr, rs, rr = nil, nil, nil, nil

    if state.left_arm_ref then
        pcall(function()
            local r_obj = state.left_arm_ref:get_field("_ReachRate")
            if r_obj then
                local s = r_obj:get_field("s")
                local r = r_obj:get_field("r")
                if s and r and s > 0.1 and r > 0.01 then
                    ls = s
                    lr = r
                    got_left = true
                end
            end
        end)
    end

    if state.right_arm_ref then
        pcall(function()
            local r_obj = state.right_arm_ref:get_field("_ReachRate")
            if r_obj then
                local s = r_obj:get_field("s")
                local r = r_obj:get_field("r")
                if s and r and s > 0.1 and r > 0.01 then
                    rs = s
                    rr = r
                    got_right = true
                end
            end
        end)
    end

    if got_left then
        local entry = {
            left_s  = ls,
            left_r  = lr,
            right_s = rs or ls,
            right_r = rr or lr,
        }
        state.char_orig_reach_rates[char_name] = entry
        save_orig_rates()

        state.orig_left_s = entry.left_s
        state.orig_left_r = entry.left_r
        state.orig_right_s = entry.right_s
        state.orig_right_r = entry.right_r
        state.orig_recorded = true
        return true
    end

    return false
end

local function restore_original_reach_rates()
    local char_name = state.simple_char_name or state.char_name or "Leon"
    local saved = state.char_orig_reach_rates[char_name]

    local left_s = (saved and saved.left_s) or state.orig_left_s
    local left_r = (saved and saved.left_r) or state.orig_left_r
    local right_s = (saved and saved.right_s) or state.orig_right_s
    local right_r = (saved and saved.right_r) or state.orig_right_r

    -- 若依然无记录（未初始化），则安全回退为标准默认值
    if (not left_s) or left_s < 0.1 then left_s = VANILLA_BASE_S end
    if (not left_r) or left_r < 0.01 then left_r = DEFAULT_R end
    if (not right_s) or right_s < 0.1 then right_s = left_s end
    if (not right_r) or right_r < 0.01 then right_r = left_r end

    if state.left_arm_ref then
        apply_reach_rate_to_arm(state.left_arm_ref, left_s, left_r)
    end
    if state.right_arm_ref then
        apply_reach_rate_to_arm(state.right_arm_ref, right_s, right_r)
    end
    read_live_telemetry()
end

local function restore_right_arm_original()
    local char_name = state.simple_char_name or state.char_name or "Leon"
    local saved = state.char_orig_reach_rates[char_name]
    local right_s = (saved and saved.right_s) or state.orig_right_s or VANILLA_BASE_S
    local right_r = (saved and saved.right_r) or state.orig_right_r or DEFAULT_R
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
    state.effective_s = nil
    state.effective_r = nil
    state.jwep_l_x = 0.0

    -- 1. 还原左右手卡普空原生 ReachRate
    restore_original_reach_rates()

    -- 2. 清空 IK 单元，完全交还原生动画控制（原汁原味 clear，绝不在非瞄准时 setTarget）
    if state.arm_unit_ref then
        pcall(function() state.arm_unit_ref:call("clear()") end)
    end

    state.was_custom_targeted = false
end

--------------------------------------------------------------------------------
-- Main Solver & Update Cycle
--------------------------------------------------------------------------------
local function apply_all_reach_rates(force_immediate)
    if not state.enabled then return end

    -- 0. 严格门禁：在执行任何修改前，必须确保已安全读取并持久化当前角色的原生原始 s 和 r！
    if not state.orig_recorded then
        ensure_original_reach_rates_recorded(state.simple_char_name or state.char_name)
    end

    -- 1. Delta time calculation
    local now = os.clock()
    local dt = 0.016666
    if state.last_ik_time and state.last_ik_time > 0 then
        local elapsed = now - state.last_ik_time
        dt = math.max(0.001, math.min(0.05, elapsed))
    end
    state.last_ik_time = now

    -- 2. Check context states (Aiming, Wall-Hit, Cycling)
    local is_aiming = false
    local is_wall_hit = false
    local is_cycling = false

    if state.player_context then
        pcall(function()
            local a = state.player_context:call("get_IsAiming()")
            local h = state.player_context:call("get_IsHolding()")
            if a == true or h == true then is_aiming = true end
            if state.player_context:call("get_IsGunWallHit()") == true then is_wall_hit = true end
            if state.player_context:call("get_IsPumpAction()") == true or
               state.player_context:call("get_IsReloading()") == true then
                is_cycling = true
            end
        end)
    end
    state.is_aiming = is_aiming
    state.is_gun_wall_hit = is_wall_hit
    state.is_action_cycling = is_cycling

    -- 3. Calculate Body Mod scale & automatic ReachRate
    local scale = 1.0
    if state.solver_reach > 0.05 then
        scale = VANILLA_ARM_LENGTH / state.solver_reach
    end
    state.scale_ratio = scale
    state.auto_s = math.max(VANILLA_BASE_S, VANILLA_BASE_S * scale)
    state.auto_r = DEFAULT_R

    -- 4. Target position & offset determination
    if state.player_go and state.solver_reach > 0.05 then
        pcall(function()
            local tf = state.player_go:call("get_Transform")
            if not tf then return end
            local j_shoulder = tf:call("getJointByName", "L_UpperArm")
            local j_hand = tf:call("getJointByName", "L_Hand")

            -- Update equipped weapon reference
            if state.player_context then
                local head = state.player_context:call("get_HeadUpdater")
                local equip = head and head:call("get_Equipment")
                if equip then
                    local wid = equip:call("get_EquipWeaponID")
                    if wid then state.weapon_id = tostring(wid) end
                    local arms = equip:call("getEquipWeapon")
                    local wgo = arms and arms:call("get_GameObject")
                    if wgo then
                        if state.weapon_go ~= wgo then
                            state.weapon_go = wgo
                            state.weapon_tf = wgo:call("get_Transform")
                            state.smoothed_slide = 0.0
                            state.gun_slide_amount = 0.0
                            local wn = wgo:call("get_Name")
                            if wn then state.weapon_name = tostring(wn) end
                        elseif not state.weapon_tf then
                            state.weapon_tf = wgo:call("get_Transform")
                        end
                    end
                end
            end

            local p_clean_base, p_raw, p_00, axes, raw_x, raw_y, raw_z = get_weapon_foregrip_clean(state.player_go, state.weapon_tf)

            if p_00 and axes and j_shoulder then
                local p_sh = j_shoulder:call("get_Position")
                local p_hd = j_hand and j_hand:call("get_Position")

                state.telemetry_p00 = p_00
                state.telemetry_hand = p_hd

                if p_sh and p_sh.x == p_sh.x then
                    local target_x, target_y, target_z = 0.0, 0.0, 0.0
                    local off_x, off_y, off_z = 0.0, 0.0, 0.0
                    local s_to_apply = state.auto_s
                    local r_to_apply = state.auto_r

                        -- ==============================================================
                        -- AUTO MODE WITH ADDITIVE USER OFFSETS
                        -- ==============================================================
                        local has_weapon = (state.weapon_name and state.weapon_name ~= "None" and state.weapon_name ~= "") or (state.weapon_tf ~= nil)
                        local should_custom_target = is_aiming and has_weapon and (not is_wall_hit) and (not is_cycling)

                        if should_custom_target and p_clean_base then
                            -- Base reference: clean grip on barrel centerline (X = 0)
                            local dbx = p_clean_base.x - p_sh.x
                            local dby = p_clean_base.y - p_sh.y
                            local dbz = p_clean_base.z - p_sh.z
                            local d_base = math.sqrt(dbx*dbx + dby*dby + dbz*dbz)
                            state.live_raw_dist = d_base
                            state.live_raw_ratio = d_base / state.solver_reach

                            local max_allowed_ratio = 0.95
                            local raw_slide = 0.0

                            -- If hand cannot comfortably reach, slide backward along barrel AxisZ:
                            if state.gun_sliding_enabled and state.live_raw_ratio > max_allowed_ratio then
                                local R_reach = state.solver_reach * 0.92
                                local d_dot_u = dbx * axes.ux + dby * axes.uy + dbz * axes.uz
                                local dist_sq = dbx*dbx + dby*dby + dbz*dbz
                                local disc = d_dot_u * d_dot_u - (dist_sq - R_reach * R_reach)

                                if disc >= 0.0 then
                                    raw_slide = math.max(0.0, d_dot_u - math.sqrt(disc))
                                else
                                    raw_slide = math.max(0.0, d_dot_u)
                                end
                                local max_clamp = math.max(0.0, raw_z - 0.05)
                                raw_slide = math.min(raw_slide, max_clamp)
                            else
                                raw_slide = 0.0
                            end

                            state.gun_slide_amount = raw_slide
                            state.gun_slide_active = (state.gun_sliding_enabled and raw_slide > 0.003)

                            local smooth_speed = 35.0
                            local alpha = math.min(1.0, dt * smooth_speed)
                            if force_immediate or not state.smoothed_slide then
                                state.smoothed_slide = raw_slide
                            else
                                state.smoothed_slide = state.smoothed_slide + (raw_slide - state.smoothed_slide) * alpha
                            end

                            -- Base auto offsets + User manual tuning offsets + joint_wep_fix L_Wep offset
                            local jwep_x = state.jwep_l_x or 0.0
                            off_x = raw_x - jwep_x + (state.tune_x or 0.0) / 100.0
                            off_y = raw_y + (state.tune_y or 0.0) / 100.0
                            off_z = raw_z - state.smoothed_slide + (state.tune_z or 0.0) / 100.0

                            target_x = p_00.x + off_x * axes.vx + off_y * axes.wx + off_z * axes.ux
                            target_y = p_00.y + off_x * axes.vy + off_y * axes.wy + off_z * axes.uy
                            target_z = p_00.z + off_x * axes.vz + off_y * axes.wz + off_z * axes.uz

                            if not state.temp_vec then state.temp_vec = Vector3f.new(0, 0, 0) end
                            state.temp_vec.x = target_x
                            state.temp_vec.y = target_y
                            state.temp_vec.z = target_z
                            state.active_target_pos = state.temp_vec

                            local tdx = target_x - p_sh.x
                            local tdy = target_y - p_sh.y
                            local tdz = target_z - p_sh.z
                            state.live_target_dist = math.sqrt(tdx*tdx + tdy*tdy + tdz*tdz)
                            state.live_target_ratio = state.live_target_dist / state.solver_reach

                            state.telemetry_local_x = off_x * 100.0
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
end

--------------------------------------------------------------------------------
-- Periodic Scan & Setup
--------------------------------------------------------------------------------
local function scan_and_adapt()
    local cm = sdk.get_managed_singleton("chainsaw.CharacterManager")
    if not cm then return end

    local ok_ctx, p_ctx = pcall(cm.call, cm, "getPlayerContextRef")
    if not ok_ctx or not p_ctx then return end
    state.player_context = p_ctx

    local ok_go, go = pcall(function()
        return p_ctx:call("get_BodyGameObject") or p_ctx:call("get_GameObject")
    end)
    if not ok_go or not go then return end

    if state.player_go and go ~= state.player_go then
        state.orig_recorded = false
        state.orig_left_s = nil
        state.orig_left_r = nil
        state.orig_right_s = nil
        state.orig_right_r = nil
    end
    state.player_go = go

    pcall(function() 
        local cn = tostring(go:call("get_Name") or "Player")
        state.char_name = cn
        local map = {
            ["ch0a0z0"] = "Leon", ["ch0_a0z0"] = "Leon", ["ch0a0z0_00"] = "Leon", ["ch0a0z0_base"] = "Leon", ["ch0a0z0_puppet"] = "Leon",
            ["ch2a200"] = "Ada", ["ch2_a200"] = "Ada", ["ch3a8z0"] = "Ada", ["ch2a600"] = "Ada",
            ["ch2a1z0"] = "Ashley", ["ch2_a1z0"] = "Ashley",
            ["ch2a3z0"] = "Luis", ["ch2_a3z0"] = "Luis", ["chi100"] = "Luis",
            ["ch1b7z0"] = "Krauser", ["ch1_b7z0"] = "Krauser", ["chi200"] = "Krauser",
            ["ch1b8z0"] = "Wesker", ["ch1_b8z0"] = "Wesker", ["cha600"] = "Wesker", ["chj000"] = "Wesker",
            ["chi300"] = "Hunk"
        }
        local simple_name = map[cn] or "Leon"
        state.simple_char_name = simple_name
        if state.enabled then
            if not state.jwep_l_x or state.jwep_l_x == 0.0 then
                local cfg = json.load_file("WepJointFix/joint_wep_fix_" .. simple_name .. ".json")
                if cfg and cfg.enabled and cfg.joints and cfg.joints.R_Wep then
                    state.jwep_l_x = cfg.joints.R_Wep.x or 0.0
                end
            end
        else
            state.jwep_l_x = 0.0
        end
    end)
    pcall(function()
        local head = p_ctx:call("get_HeadUpdater")
        local equip = head and head:call("get_Equipment")
        if equip then
            local wid = equip:call("get_EquipWeaponID")
            if wid then
                local new_wid = tostring(wid)
                if state.weapon_id ~= new_wid then
                    state.weapon_id = new_wid
                    -- Load per-weapon config
                    if not state.weapon_offsets[new_wid] then
                        state.weapon_offsets[new_wid] = { x = 0.0, y = 0.0, z = 0.0 }
                    end
                    state.tune_x = state.weapon_offsets[new_wid].x or 0.0
                    state.tune_y = state.weapon_offsets[new_wid].y or 0.0
                    state.tune_z = state.weapon_offsets[new_wid].z or 0.0
                end
            end
            local arms = equip:call("getEquipWeapon")
            if arms then
                local wgo = arms:call("get_GameObject")
                state.weapon_go = wgo
                if wgo then
                    state.weapon_tf = wgo:call("get_Transform")
                    local wn = wgo:call("get_Name")
                    if wn then state.weapon_name = tostring(wn) end
                end
            end
        end
    end)
    pcall(function() state.body_updater = p_ctx:call("get_BodyUpdater") end)

    -- 1. Locate IkArmFitUnit
    local l_arm, r_arm, unit, slist, l_idx, r_idx = find_arm_data(go, state.body_updater)
    if l_arm then state.left_arm_ref = l_arm end
    if r_arm then state.right_arm_ref = r_arm end
    if unit then state.arm_unit_ref = unit end
    if slist then state.solver_list = slist end
    if l_idx then state.left_arm_index = l_idx end
    if r_idx then state.right_arm_index = r_idx end

    -- 2. 检查并安全抓取/载入当前角色的原生未修改 ReachRate (s, r)
    ensure_original_reach_rates_recorded(state.simple_char_name or "Leon")

    -- 3. Read stable arm reach from ArmSolver
    if state.solver_list then
        local reach = read_arm_length_from_solver(state.solver_list)
        if reach > 0.1 then
            state.solver_reach = reach
            state.scale_ratio = VANILLA_ARM_LENGTH / reach
            state.auto_s = math.max(VANILLA_BASE_S, VANILLA_BASE_S * state.scale_ratio)
            state.detection_source = "ArmSolver.get_Reach() (Rest-Pose, Stable)"
        end
    end

    -- 4. Restore right arm if right-hand sync disabled
    if not state.sync_right_hand and state.right_arm_ref and state.orig_recorded then
        restore_right_arm_original()
    end

    -- 5. Apply reach rates
    if state.enabled then
        apply_all_reach_rates()
    else
        read_live_telemetry()
    end
end

--------------------------------------------------------------------------------
-- Hooks: Authoritative IK Solver Interception & Dynamic Target Application
--------------------------------------------------------------------------------
local ik_hook_installed = false
local function ensure_ik_hook()
    if ik_hook_installed then return end
    local td = sdk.find_type_definition("chainsaw.IkArmFitUnit")
    if not td then return end
    local m = td:get_method("resolveIk(System.Int32)") or td:get_method("resolveIk")
    if not m then return end

    sdk.hook(m, function(args)
        local this = sdk.to_managed_object(args[2])
        if not this then return end
        if not state.enabled then
            return
        end

        local ok_addr, this_addr = pcall(this.get_address, this)
        local ok_arm, arm_addr = pcall(function() return state.arm_unit_ref and state.arm_unit_ref:get_address() end)
        if state.arm_unit_ref and ok_addr and ok_arm and this_addr ~= arm_addr then
            return
        end

        local arm_idx = sdk.to_int64(args[3])
        if arm_idx ~= 0 and arm_idx ~= (state.left_arm_index or 0) then
            return
        end

        if state.active_target_pos and (not state.is_gun_wall_hit) and (not state.is_action_cycling) then
            pcall(function()
                this:call("setTarget(System.Int32, via.vec3, System.Boolean)", arm_idx, state.active_target_pos, true)
                state.was_custom_targeted = true
                state.resolve_ik_count = (state.resolve_ik_count or 0) + 1
            end)
        else
            if state.was_custom_targeted then
                pcall(function()
                    this:call("clear()")
                    state.was_custom_targeted = false
                end)
            end
        end
    end, function(retval)
        return retval
    end)
    ik_hook_installed = true
end

ensure_ik_hook()

re.on_frame(function()
    ensure_ik_hook()
    local now = os.clock()
    if now - state.last_check_time >= 0.2 then
        state.last_check_time = now
        scan_and_adapt()
    end
end)

re.on_pre_application_entry("UpdateMotion", function()
    if state.enabled and (state.left_arm_ref or state.right_arm_ref) and state.solver_reach > 0.0 then
        apply_all_reach_rates()
    end
end)

re.on_pre_application_entry("LateUpdateBehavior", function()
    if state.enabled and (state.left_arm_ref or state.right_arm_ref) and state.solver_reach > 0.0 then
        apply_all_reach_rates()
    end
end)

re.on_script_reset(function()
    if state.arm_unit_ref then
        pcall(function() state.arm_unit_ref:call("clear()") end)
    end
    restore_original_reach_rates()
end)

--------------------------------------------------------------------------------
-- UI
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Module Export & Lifecycle Link for WepJointFix
--------------------------------------------------------------------------------
local M = {}

function M.set_character_offset(char_name, offset_x)
    state.char_name = char_name or state.char_name
    if state.enabled then
        state.jwep_l_x = offset_x or 0.0
    else
        state.jwep_l_x = 0.0
    end
end

function M.get_offset()
    return state.jwep_l_x or 0.0
end

function M.set_enabled(val)
    local target = (val == true)
    if state.enabled == target then return end
    state.enabled = target
    if not state.enabled then
        clear_ik_override()
    else
        scan_and_adapt()
        apply_all_reach_rates(true)
    end
end

function M.is_enabled()
    return state.enabled
end

function M.clear_override()
    clear_ik_override()
end

return M

