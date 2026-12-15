-- DiveDodge.lua  v0.2  (main orchestrator)
-- Phase A: hotkey -> forward dive (ballistic arc) -> ground detect -> fake Fall
-- Phase B: during flight - lock motion layers + play leg FK anim (blender export)
--          + procedural Hip pitch from velocity direction (no baked root motion)
--
-- Depends on: DiveBlow.lua (trigger_fall)
-- Panel: "Dive Dodge"

local PLUGIN_NAME = "Dive Dodge"

local PLAYER_NAMES = { "Player", "cp_A000", "cp_A100", "cp_A110", "ch000", "ch0000" }

local cfg = {
    hotkey        = "C",
    speed_h       = 5.3,    -- forward speed (m/s) FALLBACK if move speed unreadable
    speed_mult    = 1.0,    -- dive speed = current move speed * this
    speed_min     = 0.5,    -- clamp: never dive slower than this (m/s)
    speed_max     = 15.0,   -- clamp: never dive faster than this (m/s)
    speed_v0      = 2.0,    -- initial vertical velocity (m/s)
    need_shift    = true,   -- require Shift held to trigger a dive
    need_speed    = 3.2,    -- minimum move speed (m/s) to trigger a dive
    gravity       = 9.8,    -- m/s^2
    min_air_time  = 0.15,   -- ignore ground contact for this long after launch
    cooldown      = 3.0,    -- seconds between dives
    auto_fall     = false,  -- DISABLED: injection reliably causes stuck-
                            -- walking. Revisit only after a clean way to
                            -- reset ActionTrigger is found.
    fall_only_from_move = true, -- SAFETY: only inject Fall when current action
                                -- is Move/Run/Idle (never from Empty/other)
    clear_volatile_after = true, -- clean the VolatileActions set after landing
    -- FK / procedural pose
    anim_file     = "DiveDodge/blender_anim.json",
    use_leg_anim  = true,
    -- v3 exporter writes ABSOLUTE local rotations; written directly.
    -- (anim_order_pre / delta*base compose removed -- was the leg-mirror bug)
    leg_conv      = 1,      -- 1 identity / 2 negX / 3 negY / 4 negZ / 5 conj
    invert_dir    = false,  -- flip dive direction (if diving backwards)
    no_overwrite  = true,   -- CLEAN MODE: never touch OverwritePosition.
                            -- RE9 poisons the CC: set(false) throws and the
                            -- flag stays true -> permanent noclip after dive.
                            -- ccPos follows set_Position anyway, so we skip
                            -- the flag entirely.
    freeze_layers = true,   -- freeze game anim layers during flight.
                            -- Re-enabled: without it the game's animation
                            -- pass overwrites our FK joint writes every frame
                            -- (legs/hip visibly did nothing). Now uses the
                            -- gentle set_StopUpdate freeze (see lock_layers)
                            -- instead of re-writing MotionID every frame,
                            -- which was what wedged the FSM -> slow-walk.
    fly_unfrozen  = { 0, 3, 4, 7, 8 },  -- layers LEFT RUNNING during flight.
                            -- L0 must run too: the aim FSM lives on the body
                            -- pose layer -- freezing it meant the gun could
                            -- never be raised mid-air. FK still overrides
                            -- legs/hip after the anim pass (LateUpdate).
                            -- L3 arm aim add, L4 aim (10/5011), L7 sustained
                            -- aim (100/6001), L8 fire anim (100/1100).
    lean_offset   = 15.0,   -- extra forward lean degrees on top of velocity angle
    pitch_max     = 85.0,   -- clamp pitch (deg)
    pitch_start   = 10.0,   -- pitch at launch moment
    hip_yaw       = 60.0,   -- dive tuck: rotate Hip to tuck torso forward
    hip_axis      = 1,      -- 1=X (confirmed: +X is the forward tuck)
    hip_axis_inv  = false,  -- flip the hip tuck direction
    hip_tuck_time = 0.35,   -- seconds for Hip to ramp from 0 to full tuck
                            -- (smooth transition, not an instant fixed angle)
    hip_yaw_align = true,   -- swing Hip around world-Y to face dive direction
    flat_mode     = true,   -- DEFAULT ON: no vertical movement (pure ground slide).
                            -- If the game stays grounded here, height is what
                            -- triggers the airborne/Fall state -> flat dive
                            -- keeps native aim/fire working.
    flat_time     = 0.3,    -- seconds of ground glide in flat mode
                            -- (fallback; flat_hip_arc overrides this)
    flat_hip_arc  = true,   -- flat mode: simulate the dive arc on the HIP
                            -- joint's local Y instead of moving the root.
                            -- Root stays on the ground (game keeps Idle
                            -- action -> native aim/fire), body does the arc.
                            -- Glide ends when the arc lands back at 0.
    hip_arc_scale = 0.4,    -- scale the arc height applied to the hip (0=off)
    -- flight aim compensation (FixFPSADS pattern): the dive tuck pitches the
    -- pelvis forward in WORLD space, carrying the arms down with it -- the
    -- hands point off the crosshair. The game's aim layers keep driving the
    -- arms, so we only undo the pelvis's world-space rotation at the arm
    -- roots (clavicles): measure the hip's world rotation live vs dive-start,
    -- invert the delta, and COMPOSE it (world-space left-multiply) onto each
    -- clavicle's current world rotation -- stacked, never replaced. Smoothed.
    flight_aim_fix  = true, -- enable world-space clavicle aim compensation
    flight_aim_scale = 1.0, -- how much of the counter to apply (0..1)
    aim_comp_speed  = 60.0, -- nlerp smoothing speed toward the live counter
    -- flight head bend: the head is a descendant of the Hip so it ALREADY
    -- follows the body tuck (the game does NOT level it back). Apply an
    -- ADDITIVE forward nod on top -- distributed across Neck_0/Neck_1/Head_0
    -- (head_bend_shares sums to ~1.0), composed on each bone's current LOCAL
    -- rotation, ramped in with the tuck.
    flight_head_fix  = true,
    head_bend_deg    = 90.0, -- total forward bend (deg) across the 3 bones
    head_fix_scale   = 1.0, -- 0..1 overall strength of the bend
    head_bend_axis   = 2,   -- 1=X 2=Y 3=Z (which axis to bend around, like hip_axis)
    head_bend_inv    = false, -- flip the bend direction
    head_bend_shares = {
        Neck_0 = 0.4, Neck_1 = 0.35, Head_0 = 0.25,
    },
    -- get-up (爬起) full-body anim played after the glide ends
    getup_anim_file = "DiveDodge/getup_anim.json",
    use_getup_anim  = true, -- play full-body get-up anim at glide end
    getup_timeout   = 3.0,  -- fallback duration if the anim can't be read
    getup_conv      = 1,    -- 1 identity / 2 negX / 3 negY / 4 negZ / 5 conj
                            -- (same presets as leg_conv; getup exported from
                            --  ch01.refskel so it may need a different one)
    prone_time      = 1.0,  -- stay PRONE on the floor after the glide before
                            -- getting up (0 = get up immediately)
    prone_pitch     = 60,   -- Hip forward pitch (deg, +X tuck) applied when prone
                            -- so the body lies FLAT on the floor (60 = tuned;
                            -- negative = lying face-up)
    prone_hip_y     = 0.10, -- Hip local height (m) while lying prone -- pelvis
                            -- rests slightly above the floor
    hip_follow      = true, -- mouse/aim only twists the HIP's yaw toward the
                            -- camera (clamped) -- body goes side-on at most,
                            -- the whole character never turns around
    hip_follow_max  = 180.0, -- max hip bank around the dive direction (deg)
    hip_follow_speed= 10.0, -- how fast the follow bank eases (per second)
    hip_follow_cam_off = 180.0, -- camera yaw correction (user-tuned: 180)
    -- arm aim compensation: original proven formula (constant world counter)
    aim_comp_clav_share  = 0.30,
    aim_comp_upper_share = 0.70,
    -- spine crunch (卷腹) when the aim swings past sideways toward the back
    aim_spine_crunch = true,
    crunch_deg   = 90.0,   -- full bend (deg) across the chain at crunch_end
    crunch_start = 0.0,    -- |follow| deg where the crunch begins
    crunch_end   = 180.0,  -- |follow| deg where it reaches full strength
    crunch_inv   = true,   -- flip bend direction (user-tuned: on)
                            -- (crunch is now WORLD-space multi-axis; no
                            --  local axis needed anymore)
    prone_hold_aim  = true, -- while prone, if the player is still AIMING, keep
                            -- lying down and pause the prone timer until the
                            -- aim ends, then start the getup
    getup_hijack    = true, -- HIJACK during getup: freeze ALL anim layers
                            -- (not just the dive-freeze set) + pin the player
                            -- transform so the game can't stand him up or let
                            -- the player move until the anim fully finishes.
    getup_blend     = 0.25, -- seconds at the END of the getup to blend the
                            -- pose back toward the game's live Idle pose so
                            -- releasing into the original animation is smooth.
                            -- (UI: "Getup blend" slider)
    getup_face_dive = true, -- rotate the getup pose so the body faces the
                            -- dive direction. The exported JSON carries a
                            -- baked reference yaw (recording rig orientation);
                            -- this cancels it against the pinned (dive) facing.
    getup_yaw       = 0.0,  -- manual yaw offset (deg) on top of the auto
                            -- dive-facing correction, if it's still off by a
                            -- bit (UI: "Getup yaw" slider)
    -- FULL-BODY dive animation (hands + feet). Replaces the leg-only anim +
    -- procedural pitch when loaded. The export is game-native bone names
    -- (R_Leg_Ankle AND R_Leg_Foot both exist in RE9), mode=absolute, NO root,
    -- and Hip position is just the standing height (0.9667) -- the dive arc
    -- is still simulated by flat_hip_arc, so the anim's pos is ignored.
    dive_anim_file   = "DiveDodge/Dive_anim.json",
    use_dive_anim    = true,   -- primary: full-body anim instead of procedural
    dive_conv        = 1,      -- 1 identity / 2 negX / 3 negY / 4 negZ / 5 conj
    -- when aiming: release the upper body (Spine_0 + spine + neck + head +
    -- arms + hands) to the game's own aim layers, keep only legs/Hip from the
    -- anim. The release/blend-back is smoothed so it never snaps.
    aim_cancel       = true,  -- aiming releases the WHOLE upper body (Spine_0 and
                               -- up: torso/neck/head/arms/hands) to the game's
                               -- own aim animation (真正举枪朝准星+转头), the
                               -- legs/feet stay in the dive pose. Off = whole
                               -- body plays Dive_anim.json with 2b/2c stacked.
    aim_cancel_speed = 8.0,    -- blend speed for the release (higher = snappier)
    -- wall collision during the dive: read the game's OWN front-wall flag
    -- (app.EnvironmentCheckController.get_IsMoveFrontStopWall) instead of a
    -- manual physics cast. When it trips we zero the horizontal velocity and
    -- latch it so the dive never keeps pushing into the wall; vertical keeps
    -- falling/gliding. (castSphere contact coords are NaN on RE9, so reading
    -- the flag the game already computed is both simpler and reliable.)
    wall_clip      = true,     -- prevent diving through walls
}

local LEG_JOINTS = {
    "L_Leg_Upper", "L_Leg_Lower", "L_Leg_Ankle", "L_Leg_Toes",
    "R_Leg_Upper", "R_Leg_Lower", "R_Leg_Ankle", "R_Leg_Toes",
    "Hip", "Spine_0", "Spine_1", "Spine_2",
}

-- Blender export name -> game joint name (feet are called Ankle in RE9)
local BLENDER_TO_GAME = {
    L_Leg_Foot = "L_Leg_Ankle",
    R_Leg_Foot = "R_Leg_Ankle",
}

-- joints released to the game when the player is AIMING. The dive anim owns
-- the whole body when not aiming; when aiming we let the game's own aim
-- layers (L3/L4/L7/L8, left running via fly_unfrozen) drive everything from
-- Spine_0 upward (torso, neck, head, arms, hands) and keep only the legs +
-- Hip from the anim. Blended via state.aim_blend for a smooth handoff.
local UPPER_RELEASE = {
    Spine_0 = true, Spine_1 = true, Spine_2 = true,
    Neck_0 = true, Neck_1 = true, Head_0 = true,
    R_Arm_Clavicle = true, R_Arm_Upper = true, R_Arm_Lower = true, R_Arm_Hand = true,
    L_Arm_Clavicle = true, L_Arm_Upper = true, L_Arm_Lower = true, L_Arm_Hand = true,
}
local function is_upper_release(name)
    if UPPER_RELEASE[name] then return true end
    return name:sub(1, 7) == "R_Hand_" or name:sub(1, 7) == "L_Hand_"
end

local state = {
    enabled   = true,
    phase     = "idle",     -- idle | diving | landed
    player    = nil,
    player_name = "",
    cc        = nil,        -- via.physics.CharacterController
    env_check = nil,        -- app.EnvironmentCheckController (wall flag)
    wall_hit  = false,      -- latched: front wall blocked during this dive
    vel       = { x = 0, y = 0, z = 0 },
    t         = 0,          -- time in current phase
    last_dive = -999,
    status    = "press " .. cfg.hotkey .. " + Shift + WASD to dive",
    -- FK subsystem
    motion    = nil,
    transform = nil,
    joints    = {},         -- name -> joint obj
    base_rot  = {},         -- name -> {x,y,z,w} captured at dive start
    layer_snap = nil,       -- motion layer snapshot for the lock
    anim      = nil,        -- loaded blender anim (rot deltas)
    anim_t    = 0,
    dive      = nil,        -- loaded full-body dive anim (Dive_anim.json)
    dive_t    = 0,
    aim_blend = 0,          -- 0 = full dive anim, 1 = upper body released to game
    fk_active = false,
    getup     = nil,        -- loaded full-body getup anim
    getup_t   = 0,
    prone_t   = 0,          -- seconds lying on the floor before getting up
    hip_hold_world  = nil,  -- hip world rot we set this frame (post-pass rewrite)
    hip_follow_yaw  = 0,    -- clamped camera-follow twist on the Hip's yaw
    dive_root_rot   = nil,  -- root rotation captured at dive start (pinned)
    base_hip_pos = nil,
    predict     = nil,       -- absolute ballistic position written each frame
}

------------------------------------------------------
-- quaternion helpers
------------------------------------------------------
local function qnorm(q)
    local l = math.sqrt(q.x*q.x + q.y*q.y + q.z*q.z + q.w*q.w)
    if l < 1e-9 then return { x = 0, y = 0, z = 0, w = 1 } end
    return { x = q.x/l, y = q.y/l, z = q.z/l, w = q.w/l }
end

local function qmul(a, b)
    return qnorm({
        x = a.w*b.x + a.x*b.w + a.y*b.z - a.z*b.y,
        y = a.w*b.y - a.x*b.z + a.y*b.w + a.z*b.x,
        z = a.w*b.z + a.x*b.y - a.y*b.x + a.z*b.w,
        w = a.w*b.w - a.x*b.x - a.y*b.y - a.z*b.z,
    })
end

local function qinv(q)
    local l = math.sqrt(q.x*q.x + q.y*q.y + q.z*q.z + q.w*q.w)
    if l < 1e-7 then return { x = 0, y = 0, z = 0, w = 1 } end
    return { x = -q.x/l, y = -q.y/l, z = -q.z/l, w = q.w/l }
end

-- rotate vector (vx,vy,vz) by quaternion q (v' = q v q*)
local function quat_rotate(q, vx, vy, vz)
    local tx = 2 * (q.y * vz - q.z * vy)
    local ty = 2 * (q.z * vx - q.x * vz)
    local tz = 2 * (q.x * vy - q.y * vx)
    return vx + q.w * tx + (q.y * tz - q.z * ty),
           vy + q.w * ty + (q.z * tx - q.x * tz),
           vz + q.w * tz + (q.x * ty - q.y * tx)
end

-- quaternion for a rotation of DEG degrees around the (ax,ay,az) axis
local function quat_axis_angle(ax, ay, az, deg)
    local l = math.sqrt(ax * ax + ay * ay + az * az)
    if l < 1e-6 then return { x = 0, y = 0, z = 0, w = 1 } end
    local h = math.rad(deg) * 0.5
    local s = math.sin(h) / l
    return { x = ax * s, y = ay * s, z = az * s, w = math.cos(h) }
end

-- normalized linear interpolation between two quaternions (FixFPSADS-style
-- smoothing for the aim compensation counter)
local function quat_nlerp(q1, q2, t)
    local dot = q1.x*q2.x + q1.y*q2.y + q1.z*q2.z + q1.w*q2.w
    local q2s = dot < 0 and { x = -q2.x, y = -q2.y, z = -q2.z, w = -q2.w }
        or q2
    local nx = q1.x + (q2s.x - q1.x) * t
    local ny = q1.y + (q2s.y - q1.y) * t
    local nz = q1.z + (q2s.z - q1.z) * t
    local nw = q1.w + (q2s.w - q1.w) * t
    return qnorm({ x = nx, y = ny, z = nz, w = nw })
end

local function qslerp(a, b, t)
    local d = a.x*b.x + a.y*b.y + a.z*b.z + a.w*b.w
    local bb = b
    if d < 0 then
        bb = { x = -b.x, y = -b.y, z = -b.z, w = -b.w }
        d = -d
    end
    if d > 0.9995 then
        return qnorm({
            x = a.x + (bb.x - a.x)*t, y = a.y + (bb.y - a.y)*t,
            z = a.z + (bb.z - a.z)*t, w = a.w + (bb.w - a.w)*t,
        })
    end
    local th = math.acos(math.max(-1, math.min(1, d)))
    local s = math.sqrt(1 - d*d)
    local wa = math.sin((1 - t)*th) / s
    local wb = math.sin(t*th) / s
    return qnorm({
        x = wa*a.x + wb*bb.x, y = wa*a.y + wb*bb.y,
        z = wa*a.z + wb*bb.z, w = wa*a.w + wb*bb.w,
    })
end

local function euler_x_quat(deg)
    local d = math.rad(deg) * 0.5
    return { x = math.sin(d), y = 0, z = 0, w = math.cos(d) }
end

local function euler_y_quat(deg)
    local d = math.rad(deg) * 0.5
    return { x = 0, y = math.sin(d), z = 0, w = math.cos(d) }
end

local function euler_z_quat(deg)
    local d = math.rad(deg) * 0.5
    return { x = 0, y = 0, z = math.sin(d), w = math.cos(d) }
end

-- euler quaternion on the given axis (1=X, 2=Y, 3=Z), matching hip_axis
local function euler_axis_quat(axis, deg)
    if axis == 1 then return euler_x_quat(deg) end
    if axis == 3 then return euler_z_quat(deg) end
    return euler_y_quat(deg)
end

------------------------------------------------------
-- player / components
------------------------------------------------------
local function get_scene()
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    return sdk.call_native_func(sm,
        sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
end

local function find_player()
    if state.player then
        local ok = pcall(function() return state.player:get_Name() end)
        if ok then return state.player end
        state.player, state.cc = nil, nil
        state.motion, state.transform = nil, nil
        state.joints = {}
    end
    local scene = get_scene()
    if not scene then return nil end
    for _, name in ipairs(PLAYER_NAMES) do
        local ok, go = pcall(function()
            return scene:call("findGameObject(System.String)", name)
        end)
        if ok and go then
            state.player = go
            state.player_name = name
            local ok_c, cc = pcall(function()
                return go:call("getComponent(System.Type)",
                    sdk.typeof("via.physics.CharacterController"))
            end)
            state.cc = (ok_c and cc) or nil
            local ok_t, tr = pcall(function()
                return go:call("get_Transform")
            end)
            state.transform = (ok_t and tr) or nil
            local ok_m, mo = pcall(function()
                return go:call("getComponent(System.Type)",
                    sdk.typeof("via.motion.Motion"))
            end)
            state.motion = (ok_m and mo) or nil
            local ok_e, ec = pcall(function()
                return go:call("getComponent(System.Type)",
                    sdk.typeof("app.EnvironmentCheckController"))
            end)
            state.env_check = (ok_e and ec) or nil
            return go
        end
    end
    return nil
end

local function cc_call(method, ...)
    local cc = state.cc
    if not cc then return nil end
    local ok, r = pcall(cc.call, cc, method, ...)
    return ok and r or nil
end

------------------------------------------------------
-- keyboard
------------------------------------------------------
local kb_singleton = sdk.get_native_singleton("via.hid.Keyboard")
local kb_typedef = sdk.find_type_definition("via.hid.Keyboard")
local kb_enum = sdk.find_type_definition("via.hid.KeyboardKey")

local key_values = {}
local function resolve_key(name)
    if key_values[name] ~= nil then return key_values[name] end
    if not kb_enum then return nil end
    for _, f in ipairs(kb_enum:get_fields()) do
        if f:is_static() and f:get_name() == name then
            local v = f:get_data(nil)
            key_values[name] = v
            return v
        end
    end
    key_values[name] = false
    return nil
end

local key_dive = resolve_key(cfg.hotkey)
local key_W = resolve_key("W")
local key_A = resolve_key("A")
local key_S = resolve_key("S")
local key_D = resolve_key("D")
local key_Shift = resolve_key("Shift") or resolve_key("LShift")

local function is_key_down(key)
    if not kb_singleton or not key then return false end
    local dev = sdk.call_native_func(kb_singleton, kb_typedef, "get_Device")
    if not dev then return false end
    local ok, r = pcall(dev.call, dev, "isDown", key)
    return ok and r
end

-- movement keys state (W/A/S/D). Returns 4 booleans.
local function move_keys()
    return is_key_down(key_W), is_key_down(key_A),
           is_key_down(key_S), is_key_down(key_D)
end

local key_was_down = false

------------------------------------------------------
-- facing direction: the CHARACTER's actual facing, from the Hip joint's
-- world rotation. NOT the camera -- the camera is only used for the aim
-- compensation (2b/2c), never for where the dive goes.
------------------------------------------------------
local get_joint -- forward declaration (defined in FK section below)

local function get_forward_dir()
    local hip = get_joint("Hip")
    if hip then
        local ok_r, r = pcall(function() return hip:call("get_Rotation") end)
        if ok_r and r then
            local qx, qy, qz, qw = r.x, r.y, r.z, r.w
            -- q * (0,0,1)
            local wx = 2 * (qx*qz + qw*qy)
            local wy = 2 * (qy*qz - qw*qx)
            local wz = 1 - 2 * (qx*qx + qy*qy)
            if math.abs(wx) + math.abs(wz) > 0.01 then
                local len = math.sqrt(wx*wx + wz*wz)
                local x, z = wx / len, wz / len
                if cfg.invert_dir then x, z = -x, -z end
                return { x = x, z = z }
            end
        end
    end
    return { x = 0, z = 1 }
end

local function atan2(y, x)
    -- Lua 5.1/luajit has math.atan2; 5.3+ removed it in favor of
    -- math.atan(y, x). Cover both so a runtime error can't kill the dive.
    if math.atan2 then
        return math.atan2(y, x)
    end
    return math.atan(y, x)
end

-- world yaw (deg) of a joint quaternion's +Z forward, in the same
-- convention get_forward_dir uses for the Hip fallback
local function quat_to_yaw(q)
    local qx, qy, qz, qw = q.x, q.y, q.z, q.w
    local wx = 2 * (qx*qz + qw*qy)
    local wz = 1 - 2 * (qx*qx + qy*qy)
    return atan2(wx, wz) * 180 / math.pi
end

local function wrap_deg(d)
    return (d + 540) % 360 - 180
end

------------------------------------------------------
-- movement: teleport via Transform + CC OverwritePosition
-- (set_LocalOffsetPosition is a PERSISTENT field, not a move call --
--  using it accumulated a permanent offset and wedged the controller)
------------------------------------------------------
local function push_player(dx, dy, dz)
    local go = state.player
    if not go then return false end
    local ok_t, tr = pcall(function() return go:call("get_Transform") end)
    if not ok_t or not tr then return false end
    local ok_p, p = pcall(function() return tr:call("get_Position") end)
    if not ok_p or not p then return false end
    local ok_w = pcall(function()
        tr:call("set_Position", Vector3f.new(p.x + dx, p.y + dy, p.z + dz))
    end)
    return ok_w
end

-- write the player transform to an ABSOLUTE position (overrides whatever the
-- game's own locomotion did this frame -- makes our ballistic trajectory the
-- only position source while diving, so releasing a movement key can't drop
-- the horizontal speed).
local function set_player_pos(x, y, z)
    local go = state.player
    if not go then return false end
    local ok_t, tr = pcall(function() return go:call("get_Transform") end)
    if not ok_t or not tr then return false end
    local ok_w = pcall(function()
        tr:call("set_Position", Vector3f.new(x, y, z))
    end)
    return ok_w
end

-- wall collision during the dive: use the game's OWN wall detection instead
-- of a manual sphere cast. app.EnvironmentCheckController on the player flips
-- get_IsMoveFrontStopWall() true when something blocks the character's front
-- (this is the flag the game itself uses to stop against walls). We can't
-- read the contact coords from it, but we don't need to: once it trips we
-- zero the horizontal velocity and LATCH it (state.wall_hit) so the dive
-- never starts moving through the wall again, while the vertical keeps
-- falling/gliding. Unlike the castSphere approach this needs no per-frame
-- physics query -- we just read the flag the game already computed.
local function wall_blocked()
    local comp = state.env_check
    if not comp then return false end
    local ok, v = pcall(function()
        return comp:call("get_IsMoveFrontStopWall")
    end)
    return ok and v == true
end

local CC_DIAG = "DiveDodge/cc_diag.log"
local diag_t0 = os.clock()

local function cc_diag_log(tag)
    pcall(function()
        local fh = io.open(CC_DIAG, "a")
        if not fh then return end
        local cc = state.cc
        local function get(m)
            if not cc then return "?" end
            local ok, r = pcall(cc.call, cc, m)
            return tostring(ok and r or "ERR")
        end
        local function getv(m)
            if not cc then return "?" end
            local ok, r = pcall(cc.call, cc, m)
            if ok and r then
                return string.format("(%.2f,%.2f,%.2f)", r.x, r.y, r.z)
            end
            return "ERR"
        end
        local line = {
            string.format("%.2f [%s] phase=%s fk=%s", os.clock() - diag_t0, tag,
                tostring(state.phase), tostring(state.fk_active)),
            " overwrite=" .. get("get_OverwritePosition"),
            " localOff=" .. getv("get_LocalOffsetPosition"),
            " ccPos=" .. getv("get_Position"),
            " ground=" .. get("get_Ground"),
            " wall=" .. get("get_Wall"),
            " h=" .. get("get_Height"),
            " r=" .. get("get_Radius"),
            " updFilter=" .. get("get_UpdateFilterInfo"),
        }
        fh:write(table.concat(line) .. "\n")
        fh:close()
    end)
end

local function cc_clear_movement()
    if not state.cc then return end
    cc_diag_log("clear-before")
    -- clean mode never touched OverwritePosition, so nothing to restore.
    -- (set(false) is broken on RE9 -- poisons the CC, keeps the flag true)
    if not cfg.no_overwrite then
        pcall(function() state.cc:call("set_OverwritePosition", false) end)
    end
    pcall(function()
        state.cc:call("set_LocalOffsetPosition", Vector3f.new(0, 0, 0))
    end)
    cc_diag_log("clear-after")
    state.cc_released = true
end

-- after releasing, verify every frame for 3s that it STAYS released
-- (the game may flip OverwritePosition back on; fight for it)
local function cc_release_guard()
    if not state.cc then return end
    -- don't gate on cc_released: fk_stop now always clears, but this is a
    -- last-resort backstop that fights ANY lingering OverwritePosition
    -- regardless of which path released the dive (idempotent, cheap)
    if state.phase ~= "landed" and state.phase ~= "idle" then return end
    state.cc_guard_t = (state.cc_guard_t or 0) + 1
    if state.cc_guard_t > 180 then  -- ~3s at 60fps
        state.cc_released = false
        state.cc_guard_t = 0
        return
    end
    -- clean mode never touched OverwritePosition; only reset LocalOffset
    if not cfg.no_overwrite then
        pcall(function() state.cc:call("set_OverwritePosition", false) end)
    end
    pcall(function()
        state.cc:call("set_LocalOffsetPosition", Vector3f.new(0, 0, 0))
    end)
end

local function panic_reset()
    cc_clear_movement()
    fk_stop()
    state.phase = "idle"
    state.vel = { x = 0, y = 0, z = 0 }
    state.status = "PANIC RESET done (if still stuck: reload save, not level)"
end

------------------------------------------------------
-- FK subsystem: joint access, layer lock, anim sampling
------------------------------------------------------
get_joint = function(name)
    if not state.transform then return nil end
    local cached = state.joints[name]
    if cached ~= nil then
        if cached == false then return nil end
        local ok = pcall(function() return cached:get_address() end)
        if ok then return cached end
        state.joints[name] = nil
    end
    local ok, j = pcall(function()
        return state.transform:call("getJointByName", name)
    end)
    if ok and j then
        state.joints[name] = j
        return j
    end
    state.joints[name] = false
    return nil
end

local function layer_unfrozen(idx0)
    for _, u in ipairs(cfg.fly_unfrozen or {}) do
        if u == idx0 then return true end
    end
    return false
end

local function lock_layers()
    if not cfg.freeze_layers then
        state.layer_snap = nil
        return true
    end
    local m = state.motion
    if not m then return false end
    local ok_c, lc = pcall(function() return m:call("getLayerCount") end)
    if not ok_c or not lc then return false end
    state.layer_snap = {}
    local ok_cnt, cnt = 0, 0
    for i = 0, lc - 1 do
        local ok, layer = pcall(function() return m:call("getLayer", i) end)
        if ok and layer then
            local okb, bank = pcall(function() return layer:call("get_MotionBankID") end)
            local okm, mot = pcall(function() return layer:call("get_MotionID") end)
            state.layer_snap[i + 1] = { bank = bank or -1, mot = mot or -1 }
            -- gentle freeze: stop the layer updating so the game's animation
            -- pass stops overwriting our FK joint writes. Does NOT touch
            -- MotionID -- that was what fought the FSM and wedged the walk.
            -- Aim/fire layers (fly_unfrozen) are left running so the player
            -- can still raise the gun and shoot while airborne.
            if not layer_unfrozen(i) then
                local oks = pcall(function() layer:call("set_StopUpdate", true) end)
                if oks then cnt = cnt + 1 end
            end
        end
    end
    state.freeze_diag = string.format("stopUpdate %d/%d layers (free %d)",
        cnt, lc, #(cfg.fly_unfrozen or {}))
    return true
end

local function apply_layer_lock()
    -- re-assert the freeze every frame (FSM may try to resume layers).
    -- No MotionID writes here -- that was the slow-motion culprit.
    if not cfg.freeze_layers then return end
    local m = state.motion
    if not m or not state.layer_snap then return end
    for i in pairs(state.layer_snap) do
        if not layer_unfrozen(i - 1) then
            local ok, layer = pcall(function() return m:call("getLayer", i - 1) end)
            if ok and layer then
                pcall(function() layer:call("set_StopUpdate", true) end)
            end
        end
    end
end

-- HIJACK freeze: StopUpdate on EVERY layer, even the aim/fire ones that are
-- normally left running. Used during the getup phase so the game can't play
-- its own stand-up anim on any layer while we drive the full body from
-- getup_anim.json. fk_stop() clears it (it unfreezes all snap layers).
local function freeze_all_layers()
    if not cfg.freeze_layers then return end
    local m = state.motion
    if not m or not state.layer_snap then return end
    for i in pairs(state.layer_snap) do
        local ok, layer = pcall(function() return m:call("getLayer", i - 1) end)
        if ok and layer then
            pcall(function() layer:call("set_StopUpdate", true) end)
        end
    end
end

-- pin the player transform so the game can't move him during the getup
-- (standing-up anims and player input would walk him out of the pose).
-- Pins BOTH position and rotation: the game's aim/stand logic would
-- otherwise keep swinging the character (and the hip with it) toward the
-- dive/aim direction -- the JSON must fully own the pose instead.
local function pin_player_transform()
    if not state.getup_pin then return end
    local go = state.player
    if not go then return end
    local ok_t, tr = pcall(function() return go:call("get_Transform") end)
    if not ok_t or not tr then return end
    pcall(function()
        tr:call("set_Position", Vector3f.new(
            state.getup_pin.x, state.getup_pin.y, state.getup_pin.z))
    end)
    if state.getup_pin_r then
        pcall(function()
            tr:call("set_Rotation", Quaternionf.new(
                state.getup_pin_r.x, state.getup_pin_r.y,
                state.getup_pin_r.z, state.getup_pin_r.w))
        end)
    end
end

-- release the freeze: let the game's animation layers resume. This is the
-- opposite of freeze_all_layers() (which we use during the getup hijack).
-- During the getup's blend window we unfreeze so the game starts playing its
-- own Idle again, and we track its LIVE pose as the blend target -- that's
-- the "know the animation after takeoff" handoff.
local function unfreeze_all_layers()
    if not cfg.freeze_layers then return end
    local m = state.motion
    if not m or not state.layer_snap then return end
    for i in pairs(state.layer_snap) do
        local ok, layer = pcall(function() return m:call("getLayer", i - 1) end)
        if ok and layer then
            pcall(function() layer:call("set_StopUpdate", false) end)
        end
    end
end

local function fk_stop()
    -- release the freeze: let the game's animation layers resume
    if cfg.freeze_layers and state.layer_snap and state.motion then
        for i in pairs(state.layer_snap) do
            local ok, layer = pcall(function()
                return state.motion:call("getLayer", i - 1)
            end)
            if ok and layer then
                pcall(function() layer:call("set_StopUpdate", false) end)
            end
        end
    end
    state.fk_active = false
    state.layer_snap = nil
    state.paused = false
    -- ALWAYS release the CC position overwrite here. start_dive set
    -- OverwritePosition=true; if we bail out through an abnormal path
    -- (e.g. find_player fails mid-flight -> direct to idle) and never hit
    -- the landed branch, the flag stayed on forever = permanent noclip.
    cc_clear_movement()
end

local function fk_capture_base()
    state.base_rot = {}
    for _, name in ipairs(LEG_JOINTS) do
        local j = get_joint(name)
        if j then
            local ok, r = pcall(function() return j:call("get_LocalRotation") end)
            if ok and r then
                state.base_rot[name] = { x = r.x, y = r.y, z = r.z, w = r.w }
            end
        end
    end
    local n = 0
    for _ in pairs(state.base_rot) do n = n + 1 end
    state.fk_diag = string.format("captured %d/%d joints", n, #LEG_JOINTS)
    -- capture the Hip's base local position so flat mode can add the
    -- simulated arc height on top of it (root stays grounded)
    local hipj = get_joint("Hip")
    if hipj then
        local okhp, hp = pcall(function() return hipj:call("get_LocalPosition") end)
        if okhp and hp then
            state.base_hip_pos = { x = hp.x, y = hp.y, z = hp.z }
        end
    end
    -- capture a FULL-BODY standing base (all getup anim bones) so the last
    -- getup_blend seconds can ease the pose back toward the standing Idle
    -- before releasing the freeze -- kills the snap back to the game anim.
    state.getup_base_rot = {}
    if state.getup and state.getup.frames and state.getup.frames[1] then
        local ref = state.getup.frames[1].rot
        for bname in pairs(ref) do
            if bname ~= "root" then
                local name = BLENDER_TO_GAME[bname] or bname
                local j = get_joint(name)
                if j then
                    local ok, r = pcall(function() return j:call("get_LocalRotation") end)
                    if ok and r then
                        state.getup_base_rot[bname] =
                            { x = r.x, y = r.y, z = r.z, w = r.w }
                    end
                end
            end
        end
    end
end

local function set_joint_quat(name, q)
    local j = get_joint(name)
    if not j then return false end
    local ok = pcall(function()
        local r = j:call("get_LocalRotation")
        r.x, r.y, r.z, r.w = q.x, q.y, q.z, q.w
        j:call("set_LocalRotation", r)
    end)
    if ok then
        state.fk_writes = (state.fk_writes or 0) + 1
    end
    return ok
end

local function set_joint_pos_y(name, y)
    local j = get_joint(name)
    if not j then return false end
    local ok = pcall(function()
        local p = j:call("get_LocalPosition")
        p.y = y
        j:call("set_LocalPosition", p)
    end)
    return ok
end

local function set_joint_pos(name, x, y, z)
    local j = get_joint(name)
    if not j then return false end
    local ok = pcall(function()
        local p = j:call("get_LocalPosition")
        p.x, p.y, p.z = x, y, z
        j:call("set_LocalPosition", p)
    end)
    return ok
end

local function load_anim_file(path)
    local data = json.load_file(path)
    if not data or not data.frames or #data.frames == 0 then
        return nil
    end
    for _, fr in ipairs(data.frames) do
        local rot = {}
        for name, q in pairs(fr.rot or {}) do
            rot[name] = { x = q[1], y = q[2], z = q[3], w = q[4] }
        end
        fr.rot = rot
        local pos = {}
        for name, p in pairs(fr.pos or {}) do
            pos[name] = { x = p[1], y = p[2], z = p[3] }
        end
        fr.pos = pos
    end
    return data
end

local function load_leg_anim()
    if not cfg.use_leg_anim then
        -- genuinely disable: clear any stale anim from a previous dive so
        -- unchecking the toggle really stops the leg anim
        state.anim = nil
        return false
    end
    state.anim = load_anim_file(cfg.anim_file)
    if not state.anim then
        state.status = "no blender_anim.json (leg anim disabled, procedural only)"
        return false
    end
    return true
end

local function load_getup_anim()
    state.getup = load_anim_file(cfg.getup_anim_file)
    return state.getup ~= nil
end

local function load_dive_anim()
    if not cfg.use_dive_anim then
        state.dive = nil
        return false
    end
    state.dive = load_anim_file(cfg.dive_anim_file)
    if not state.dive then
        state.status = "no Dive_anim.json (dive anim disabled, procedural only)"
        return false
    end
    return true
end

local function sample_anim_data(data, t)
    local fr = data.frames
    local n = #fr
    local function lerp_pos(a, b, f)
        if not a or not b then return nil end
        local out = {}
        for name, pa in pairs(a) do
            local pb = b[name]
            if pb then
                out[name] = {
                    x = pa.x + (pb.x - pa.x) * f,
                    y = pa.y + (pb.y - pa.y) * f,
                    z = pa.z + (pb.z - pa.z) * f,
                }
            end
        end
        return out
    end
    if t <= fr[1].t then return fr[1].rot, fr[1].pos end
    if t >= fr[n].t then return fr[n].rot, fr[n].pos end
    for i = 1, n - 1 do
        if t >= fr[i].t and t <= fr[i + 1].t then
            local span = fr[i + 1].t - fr[i].t
            local f = span > 1e-6 and (t - fr[i].t) / span or 0
            local out = {}
            for name, qa in pairs(fr[i].rot) do
                local qb = fr[i + 1].rot[name]
                if qb then
                    local q = qslerp(qa, qb, f)
                    out[name] = { x = q.x, y = q.y, z = q.z, w = q.w }
                end
            end
            return out, lerp_pos(fr[i].pos, fr[i + 1].pos, f)
        end
    end
    return fr[n].rot, fr[n].pos
end

local function sample_anim(t)
    return sample_anim_data(state.anim, t)
end

-- leg delta conversion presets (fix axis-convention mismatch between
-- the Blender rig export and RE9 joint conventions -- pick what looks right)
local LEG_CONV = {
    { label = "identity", f = function(q) return q end },
    { label = "negate X", f = function(q)
        return { x = -q.x, y = q.y, z = q.z, w = q.w } end },
    { label = "negate Y", f = function(q)
        return { x = q.x, y = -q.y, z = q.z, w = q.w } end },
    { label = "negate Z", f = function(q)
        return { x = q.x, y = q.y, z = -q.z, w = q.w } end },
    { label = "conjugate", f = function(q)
        return { x = -q.x, y = -q.y, z = -q.z, w = q.w } end },
}

-- flat mode: simulated dive-arc height for the Hip joint's local Y.
-- Ballistic up+down first (peak v0*t - .5*g*t^2, lands at t=2v0/g), then
-- continues a free-fall descent so the hip reaches the FLOOR (below its
-- standing height) before the glide releases.
local function flat_arc_h(t)
    local tl = 2 * cfg.speed_v0 / math.max(0.1, cfg.gravity)
    local h
    if t <= tl then
        h = cfg.speed_v0 * t - 0.5 * cfg.gravity * t * t
    else
        -- continue the descent starting at the ballistic landing velocity
        -- (-v0) so position AND velocity stay continuous (no hitch at the
        -- transition). Hip keeps falling below standing height to the floor.
        local dt = t - tl
        h = -cfg.speed_v0 * dt - 0.5 * cfg.gravity * dt * dt
    end
    return h * cfg.hip_arc_scale
end

-- the flat arc is applied to the Hip's LOCAL Y while the root (transform)
-- stays grounded. When the dive transitions to real gravity fall (off a
-- ledge/stairs) predict.y DROPS below launch_y: the ROOT is moving down, so
-- the Hip must follow the root straight down (keep its standing height)
-- instead of stacking the arc on top -- otherwise the body "falls twice"
-- (root drop + arc drop) and looks like it teleports ahead of the transform.
-- Returns the local-Y to use: arc height while grounded, standing height
-- while actually falling.
local function flat_hip_y()
    if not state.base_hip_pos then return nil end
    if state.launch_y and state.predict
        and state.predict.y < state.launch_y - 0.01 then
        -- airborne (real fall): follow the root down, no arc stacking
        return state.base_hip_pos.y
    end
    return state.base_hip_pos.y + flat_arc_h(state.t)
end

-- aiming detection: read PlayerCameraPositionSetting._IsHold on the ACTIVE
-- player, exactly like FixFPSADS. The dump confirms _IsHold IS true mid-flight
-- on cp_A000. The failure before was the player resolution: PLAYER_NAMES
-- lists "Player" first, so find_player() grabbed the template "Player"
-- object (its _IsHold stays false) instead of the live cp_A000. Mirror
-- FixFPSADS's resolution exactly: "Player" is only kept if get_UpdateSelf is
-- true; otherwise scan ONLY the cp_A000/A100/A110 prefabs (never re-including
-- "Player"). Gated by first-person view mode.
local cached_input_bb = nil  -- cached PlayerInputBlackboardUnit (REManagedObject)

local function find_input_bb(pgo)
    if cached_input_bb then
        local ok = pcall(function() return cached_input_bb:get_type_definition() end)
        if ok then return cached_input_bb end
        cached_input_bb = nil
    end
    local comps = nil
    pcall(function() comps = pgo:get_components() end)
    if not comps then pcall(function() comps = pgo:call('get_Components') end) end
    if not comps then return nil end
    local count = 0
    pcall(function() count = comps:get_Count() end)
    if count == 0 then pcall(function() count = comps:get_size() end) end
    for i = 0, count - 1 do
        local comp = nil
        pcall(function() comp = comps:get_Item(i) end)
        if not comp then pcall(function() comp = comps[i] end) end
        if comp then
            local td = comp:get_type_definition()
            if td then
                local fields = nil
                pcall(function() fields = td:get_fields() end)
                if fields then
                    for _, f in ipairs(fields) do
                        local okv, v = pcall(f.get_data, f, comp)
                        if okv and v and type(v) == 'userdata' then
                            local okb, btd = pcall(function() return v:get_type_definition() end)
                            if okb and btd then
                                local okn, bname = pcall(btd.get_full_name, btd)
                                if okn and bname and bname:find('PlayerInputBlackboardUnit', 1, true) then
                                    cached_input_bb = v
                                    return v
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return nil
end

-- resolve the ACTIVE player exactly like FixFPSADS (never re-include "Player"
-- in the fallback scan, or the template object gets picked again).
local function resolve_active_player()
    local scene = get_scene()
    if not scene then return nil end
    local player = nil
    local ok_go, pgo = pcall(function()
        return scene:call('findGameObject(System.String)', 'Player')
    end)
    if ok_go and pgo then
        local ok_us, us = pcall(pgo.call, pgo, 'get_UpdateSelf')
        if ok_us and us == false then
            player = nil  -- inactive template: skip to cp prefabs
        else
            player = pgo
        end
    end
    if not player then
        for _, name in ipairs({ 'cp_A000', 'cp_A100', 'cp_A110' }) do
            local okc, cand = pcall(function()
                return scene:call('findGameObject(System.String)', name)
            end)
            if okc and cand then
                local ok_us, us = pcall(cand.call, cand, 'get_UpdateSelf')
                if not ok_us or us ~= false then
                    player = cand
                    break
                end
            end
        end
    end
    return player
end

-- current locomotion speed (m/s) from app.SoundPlParameter on the active
-- player: _MoveBlackboardUnit.<Speed>. This is the game's own "how fast is
-- the player moving right now" value (dump-confirmed: 0 standing, ~0.14 air
-- drift). Used to scale the dive's horizontal velocity so a walking dive is
-- slow and a sprinting dive is fast.
local function get_move_speed()
    local pgo = resolve_active_player()
    if not pgo then return nil end
    local ok_s, sp = pcall(pgo.call, pgo, 'getComponent(System.Type)',
        sdk.typeof('app.SoundPlParameter'))
    if not (ok_s and sp) then return nil end
    local ok_bb, bb = pcall(sp.get_field, sp, '_MoveBlackboardUnit')
    if not (ok_bb and bb) then return nil end
    local ok_v, v = pcall(bb.get_field, bb, '<Speed>k__BackingField')
    if not ok_v then return nil end
    return tonumber(v)
end

-- current WORLD-SPACE movement direction (unit XZ) from the same
-- _MoveBlackboardUnit.<Direction>. This is the direction the character is
-- actually moving toward right now (the game resolves input+camera into it),
-- so the dive goes where the movement goes and the body/Hip faces it too.
local function get_move_dir()
    local pgo = resolve_active_player()
    if not pgo then return nil end
    local ok_s, sp = pcall(pgo.call, pgo, 'getComponent(System.Type)',
        sdk.typeof('app.SoundPlParameter'))
    if not (ok_s and sp) then return nil end
    local ok_bb, bb = pcall(sp.get_field, sp, '_MoveBlackboardUnit')
    if not (ok_bb and bb) then return nil end
    local ok_v, v = pcall(bb.get_field, bb, '<Direction>k__BackingField')
    if not ok_v then return nil end
    local len = math.sqrt((v.x or 0) ^ 2 + (v.z or 0) ^ 2)
    if len < 0.01 then return nil end
    return { x = v.x / len, z = v.z / len }
end

-- position history: sample the player transform each frame so we can measure
-- the REAL horizontal movement (direction + speed) over the last ~0.2s.
-- Robust: measures actual displacement, independent of which blackboard field
-- the game fills (the MoveBlackboardUnit Direction/Speed fields were stale or
-- in a non-world space and produced backwards/misaligned dives).
local pos_history = {}  -- { { t=os.clock(), x, y, z }, ... }

-- position history uses the ACTIVE player (resolve_active_player), NOT
-- state.player from find_player() -- find_player() can grab the "Player"
-- template object (UpdateSelf=false, never moves) and the history would
-- measure ~0 speed forever. This was why the dive had no real speed.
local function sample_position()
    local pgo = resolve_active_player()
    if not pgo then return end
    local ok_t, tr = pcall(function() return pgo:call("get_Transform") end)
    if not ok_t or not tr then return end
    local ok_p, p = pcall(function() return tr:call("get_Position") end)
    if not ok_p or not p then return end
    local t = os.clock()
    table.insert(pos_history, { t = t, x = p.x, y = p.y, z = p.z })
    while #pos_history > 1 and pos_history[1].t < t - 0.5 do
        table.remove(pos_history, 1)
    end
end

-- horizontal velocity measured over the last ~0.2s of real movement.
-- Returns { x, z (unit dir), speed } or nil if the player wasn't moving.
local function measure_velocity()
    if #pos_history < 2 then return nil end
    local a = pos_history[1]
    local b = pos_history[#pos_history]
    local dt = b.t - a.t
    if dt <= 0 then return nil end
    local vx = (b.x - a.x) / dt
    local vz = (b.z - a.z) / dt
    local spd = math.sqrt(vx * vx + vz * vz)
    if spd < 0.01 then return nil end
    return { x = vx / spd, z = vz / spd, speed = spd }
end

local function check_aiming()
    local st = state.aim_probe or {}
    st.tick = (st.tick or 0) + 1

    -- resolve the active player (FixFPSADS-exact)
    local pgo = resolve_active_player()
    st.player = pgo ~= nil
    st.pname = nil
    if pgo then
        local okn, nm = pcall(function() return pgo:call('get_Name') end)
        if okn and nm then st.pname = tostring(nm) end
    end
    if not pgo then
        st.bp = 'no-player'
        state.aim_probe = st
        return false
    end

    -- view mode: only recorded for diagnostics. NOT a gate -- during the dive
    -- the game sets CurrentViewMode=0 even while the player is holding aim
    -- (dump-confirmed _IsHold=true mid-flight), so gating on fps here was
    -- what kept returning false. Rely on the _IsHold signal alone.
    local cm = sdk.get_managed_singleton('app.CharacterManager')
    if not cm then
        st.bp = 'no-cm'
        state.aim_probe = st
        return false
    end
    local ok_ctx, ctx = pcall(cm.call, cm, 'get_PlayerContextFast')
    st.ctx = ok_ctx and ctx ~= nil
    if not (ok_ctx and ctx) then
        st.bp = 'no-ctx'
        st.ctx_err = tostring(ctx)
        state.aim_probe = st
        return false
    end
    local ok_vm, vm = pcall(ctx.get_field, ctx, '<CurrentViewMode>k__BackingField')
    st.fps = ok_vm and tonumber(vm) == 1
    st.vm_val = tostring(vm)

    -- PRIMARY: PlayerCameraPositionSetting._IsHold (dump-confirmed true in
    -- flight on the active player). FALLBACK: PlayerInputBlackboardUnit.
    -- IsHoldInput (raw input, also true mid-flight).
    local hold1 = false
    local ok_ps, ps = pcall(pgo.call, pgo, 'getComponent(System.Type)',
        sdk.typeof('app.PlayerCameraPositionSetting'))
    st.comp = ok_ps and ps ~= nil
    if not (ok_ps and ps) then
        st.comp_err = tostring(ps)
    else
        local ok_h, h = pcall(ps.get_field, ps, '_IsHold')
        st.hold = ok_h and h == true
        st.hold_err = ok_h and nil or tostring(h)
        hold1 = st.hold == true
    end
    local hold2 = false
    local bb = find_input_bb(pgo)
    st.input = bb ~= nil
    if bb then
        local sf = bb:get_type_definition():get_field('<IsHoldInput>k__BackingField')
        if sf then
            local ok_h, h = pcall(sf.get_data, sf, bb)
            st.inputhold = ok_h and h == true
            st.inputhold_err = ok_h and nil or tostring(h)
            hold2 = st.inputhold == true
        end
    end
    st.bp = nil
    state.aim_probe = st
    return hold1 or hold2
end

-- 2b) flight aim compensation (FixFPSADS pattern): the Hip tuck is a
-- world-space rotation of the pelvis; measuring the hip's world rotation
-- live vs dive-start gives EXACTLY what the dive did to the whole upper
-- body. Compose the INVERSE of that delta onto the arm roots (clavicles)
-- in world space so the hands keep pointing at the crosshair while the
-- body dives. The game's aim layers still own the arms (they run on the
-- unfrozen layers); we only cancel the pelvis rotation on top of their
-- live pose -- stacked, never replaced. Smoothed with nlerp. Used by BOTH
-- the procedural path and the dive-anim path so 举枪朝准星 keeps working
-- during the full-body dive.
-- apply a world-space rotation offset on top of a joint's current world
-- rotation (used to distribute the aim counter along the upper body chain)
local function apply_world_quat_offset(joint, offset_q)
    local ok, w = pcall(function() return joint:call("get_Rotation") end)
    if not (ok and w) then return end
    local n = qmul(offset_q, { x = w.x, y = w.y, z = w.z, w = w.w })
    pcall(function()
        joint:call("set_Rotation", Vector4f.new(n.x, n.y, n.z, n.w))
    end)
end

-- horizontal axis PERPENDICULAR to the aim direction (the "camera right"
-- vector): aim_yaw = dive_yaw + follow. Rotating the arms/torso around it
-- pitches them up/down in the view plane -- pure vertical swing (上下摆),
-- no horizontal component. Shared by the arm swing and the spine crunch.
local function aim_right_axis()
    local y = math.rad((state.dive_yaw or 0) + (state.hip_follow_yaw or 0))
    return math.cos(y), 0, -math.sin(y)
end

-- Spine crunch, WORLD-SPACE multi-axis version (卷腹): ONE world rotation
-- around the aim-perpendicular axis, distributed down the Spine/Neck/Head
-- chain via world offsets. Because the axis lives in world space while the
-- body ROLLS with the aim, the chain bends around a MIX of local axes --
-- a single fixed local axis bent the wrong way once the body rolled past
-- side-on (MCP: the bones don't share one local axis anyway).
local function apply_aim_spine_crunch()
    if not cfg.aim_spine_crunch then return end
    local abs_follow = math.abs(state.hip_follow_yaw or 0)
    local t = (abs_follow - (cfg.crunch_start or 0)) /
        math.max(1, (cfg.crunch_end or 180) - (cfg.crunch_start or 0))
    t = math.max(0, math.min(1, t))
    if t < 0.001 then return end
    local deg = (cfg.crunch_deg or 90.0) * t * (cfg.crunch_inv and -1 or 1)
    local ax, ay, az = aim_right_axis()
    local rotq = quat_axis_angle(ax, ay, az, deg)
    local ident = { x = 0, y = 0, z = 0, w = 1 }
    local shares = cfg.crunch_shares or {
        Spine_0 = 0.30, Spine_1 = 0.20, Spine_2 = 0.15,
        Neck_0  = 0.15, Neck_1  = 0.10, Head_0  = 0.10,
    }
    for sn, s in pairs(shares) do
        local sj = get_joint(sn)
        if sj and s > 0.001 then
            apply_world_quat_offset(sj, qslerp(ident, rotq, s))
        end
    end
end

-- flight aim compensation -- the ORIGINAL proven formula (user-confirmed
-- best): measure the Hip's WORLD rotation delta since dive start and apply
-- its inverse as a world-space counter on the arm chain:
--     counter = inv(hip_now) * hip_world0      (constant, never modulated)
-- The arm swing experiments (aim-angle modulation, yaw-frame fix, single
-- world-axis swing) were all removed -- this is the one that tracked the
-- crosshair best. Distribution: Clavicle 30% + Arm_Upper 70% (Upper
-- inherits the Clavicle's share, 30+70 = the full counter).
local function apply_flight_aim_comp(dt)
    if not (cfg.flight_aim_fix and state.hip_world0) then return end
    local hipj = get_joint("Hip")
    if not hipj then return end
    local ok_hw, hw = pcall(function()
        return hipj:call("get_Rotation")
    end)
    if not (ok_hw and hw) then return end
    local hip_now = { x = hw.x, y = hw.y, z = hw.z, w = hw.w }
    local counter = qmul(qinv(hip_now), state.hip_world0)
    local scale = cfg.flight_aim_scale or 1.0
    if scale < 0.999 then
        counter = quat_nlerp({ x = 0, y = 0, z = 0, w = 1 }, counter, scale)
    end
    -- smooth toward the live counter so it never snaps
    local cur = state.aim_comp_cur or { x = 0, y = 0, z = 0, w = 1 }
    state.aim_comp_cur = quat_nlerp(cur, counter,
        math.min(1.0, (cfg.aim_comp_speed or 12.0) * dt))
    local c = state.aim_comp_cur
    if math.abs(c.x) + math.abs(c.y) + math.abs(c.z) > 1e-4 then
        local ident = { x = 0, y = 0, z = 0, w = 1 }
        local clav_q = qslerp(ident, c, cfg.aim_comp_clav_share or 0.30)
        local upper_q = qslerp(ident, c, cfg.aim_comp_upper_share or 0.70)
        for _, side in ipairs({ "R", "L" }) do
            local cj = get_joint(side .. "_Arm_Clavicle")
            if cj then
                apply_world_quat_offset(cj, clav_q)
            end
            local uj = get_joint(side .. "_Arm_Upper")
            if uj then
                apply_world_quat_offset(uj, upper_q)
            end
        end
    end
end

-- 2c) flight head bend: the head is a descendant of the Hip so it ALREADY
-- follows the body tuck -- the game does NOT level it back (that's why a
-- "missing rotation" approach produces ~0 change). What we want is an
-- ADDITIVE forward nod: bend the neck/head chain forward beyond the body
-- so the head faces down the dive line. Distributed across the 3 bones
-- (share sums to 1), composed ON TOP of each bone's current LOCAL
-- rotation (stacked, never replaced), ramped in with the tuck. Used by
-- BOTH paths so 转头 keeps working during the full-body dive.
local function apply_flight_head_bend()
    if not cfg.flight_head_fix then return end
    local yaw = cfg.hip_axis_inv and -cfg.hip_yaw or cfg.hip_yaw
    local ramp = math.min(1.0, state.t / math.max(0.01, cfg.hip_tuck_time))
    local strength = (cfg.head_fix_scale or 1.0) * ramp
    if strength <= 0.001 then return end
    local shares = cfg.head_bend_shares or {
        Neck_0 = 0.4, Neck_1 = 0.35, Head_0 = 0.25,
    }
    for hn, share in pairs(shares) do
        local hj = get_joint(hn)
        if hj then
            local ok_hl, hl = pcall(function()
                return hj:call("get_LocalRotation")
            end)
            if ok_hl and hl then
                local lq = { x = hl.x, y = hl.y, z = hl.z, w = hl.w }
                local bend = euler_axis_quat(cfg.head_bend_axis or 1,
                    (cfg.head_bend_deg or 30.0) * share * strength
                    * (cfg.head_bend_inv and -1 or 1))
                local newl = qmul(bend, lq)
                local r = hj:call("get_LocalRotation")
                r.x, r.y, r.z, r.w = newl.x, newl.y, newl.z, newl.w
                hj:call("set_LocalRotation", r)
                state.probe_head_miss = state.probe_head_miss or {}
                state.probe_head_miss[hn] =
                    (cfg.head_bend_deg or 30.0) * share * strength
            end
        end
    end
end

-- camera world yaw: sdk.get_primary_camera is the reliable REFramework way
-- (the SceneManager get_MainCamera read returned nil on RE9 -> cam=nil in the
-- diag log). Source for the OPEN-LOOP follow -- never read the Hip back for
-- this: the game's camera-follow twist controller acts on the Hip itself, so
-- feeding hip reads into our own target puts two controllers in one loop
-- and they chase each other -> the top-spin bug.
local function get_camera_yaw()
    local ok, cam = pcall(function() return sdk.get_primary_camera() end)
    if not ok or not cam then return nil end
    local ok_t, tr = pcall(function()
        return cam:call("get_GameObject"):call("get_Transform")
    end)
    if not ok_t or not tr then return nil end
    local ok_r, r = pcall(function() return tr:call("get_Rotation") end)
    if not ok_r or not r then return nil end
    return quat_to_yaw({ x = r.x, y = r.y, z = r.z, w = r.w })
end

local FOLLOW_DIAG = "DiveDodge/follow_diag.log"
local function follow_diag(tag)
    pcall(function()
        local fh = io.open(FOLLOW_DIAG, "a")
        if not fh then return end
        local hip_yaw = nil
        local hj = get_joint("Hip")
        if hj then
            local ok, hr = pcall(function() return hj:call("get_Rotation") end)
            if ok and hr then
                hip_yaw = quat_to_yaw({ x = hr.x, y = hr.y, z = hr.z, w = hr.w })
            end
        end
        fh:write(string.format(
            "%.3f [%s] follow=%.1f cam=%s hip=%s aim=%s\n",
            os.clock(), tag, state.hip_follow_yaw or 0,
            tostring(state.cam_yaw_debug), tostring(hip_yaw),
            tostring(state.aiming_cache)))
        fh:close()
    end)
end

-- OPEN-LOOP clamped camera follow: hip target yaw = camera yaw clamped to
-- hip_follow_max around the DIVE line. The mouse (aiming or just looking
-- around) only twists the Hip side-on -- 整个人不转过来, 只是身子侧过来.
-- Eases toward the target; dives without camera input hold the dive line.
local function update_hip_follow(dt)
    if not cfg.hip_follow then
        state.hip_follow_yaw = 0
        return
    end
    local target = 0
    if state.dive_yaw then
        local cy = get_camera_yaw()
        state.cam_yaw_debug = cy
        if cy then
            local rel = wrap_deg(cy + (cfg.hip_follow_cam_off or 0)
                - state.dive_yaw)
            local m = cfg.hip_follow_max or 90
            if rel > m then rel = m elseif rel < -m then rel = -m end
            target = rel
        end
    end
    local f = state.hip_follow_yaw or 0
    f = f + (target - f) * math.min(1, (cfg.hip_follow_speed or 10) * dt)
    if math.abs(f) < 0.05 then f = 0 end
    state.hip_follow_yaw = f
end

-- (yaw servo removed: extracting yaw from the Hip's pitched + bind-rotated
-- quaternion is unreliable -- it computed ~180-deg errors at the flight->
-- prone handoff and flipped the whole body. Heading authority now lives in
-- the anim write's delta = dive_yaw + follow - root_yaw - baked_ref, which
-- runs every frame in BOTH flight (apply_flight_dive) and prone
-- (apply_flight_pose(0)); the root rotation is pinned so nothing else can
-- turn the whole character.)

-- full-body dive anim playback (Dive_anim.json). Plays the WHOLE animation
-- (legs, spine, neck, head, arms, hands, feet) when not aiming. When aiming,
-- the upper body (Spine_0 and up: torso/neck/head/arms/hands) is released to
-- the game's own aim layers (L3/L4/L7/L8 are left running by fly_unfrozen) so
-- the character plays the native aim/fire anim up top while the legs stay in
-- the dive pose. The release is blended via state.aim_blend (qslerp toward the
-- game's live joint pose) so toggling aim never snaps. Root is NEVER touched.
local function apply_flight_dive(dt)
    state.dive_t = state.dive_t + dt
    local rot, pos = sample_anim_data(state.dive, state.dive_t)
    local conv = LEG_CONV[cfg.dive_conv] or LEG_CONV[1]

    -- aiming with a smooth 0..1 blend (0 = full dive anim, 1 = upper body
    -- fully handed to the game's aim pose). Detection is always run for the
    -- probe/UI diagnostics, but the release only applies when aim_cancel is on.
    local now_aiming = state.aiming_cache or false
    state.probe_aiming = now_aiming
    local aiming = cfg.aim_cancel and now_aiming or false
    local target = aiming and 1 or 0
    local cur = state.aim_blend or 0
    local k = math.min(1.0, (cfg.aim_cancel_speed or 8.0) * dt)
    cur = cur + (target - cur) * k
    if math.abs(target - cur) < 0.001 then cur = target end
    state.aim_blend = cur

    for bname, absq in pairs(rot) do
        -- root is NEVER controlled: no parent so the export carried
        -- world-space rotation, and the game owns the root transform.
        if bname ~= "root" then
            -- export already uses game-native names (Ankle AND Foot both exist)
            local name = bname
            local q = conv.f(absq)
            -- face the dive/movement direction: the exported Hip carries a
            -- baked reference yaw (recording rig orientation). The game ALSO
            -- rotates the root transform during the glide (toward aim/move),
            -- so a static delta against the baked ref double-rotates. Use the
            -- LIVE root world yaw as the reference each frame: world hip yaw
            -- = root_yaw + delta + baked_ref_yaw, so delta = dive_yaw -
            -- root_yaw - baked_ref_yaw keeps the body facing the dive line
            -- no matter what the game does to the root. Hip = pelvis: every-
            -- thing else hangs off it, so rotating it spins the whole body.
            if bname == "Hip" and state.dive_yaw then
                local root_yaw = 0
                if state.transform then
                    local ok_r, r = pcall(function()
                        return state.transform:call("get_Rotation")
                    end)
                    if ok_r and r then
                        root_yaw = quat_to_yaw({ x = r.x, y = r.y, z = r.z, w = r.w })
                    end
                end
                -- body always FACES the dive line here; the camera follow is
                -- a ROLL around the body's own long axis (apply_hip_bank),
                -- not a yaw -- the heading must never change
                local delta = wrap_deg(state.dive_yaw - root_yaw
                    - (state.dive_baked_ref_yaw or 0))
                if math.abs(delta) > 0.5 then
                    q = qmul(euler_y_quat(delta), q)
                end
            end
            if is_upper_release(bname) and cur > 0.001 then
                if cur >= 0.999 then
                    -- fully released: leave it entirely to the game (no write)
                else
                    -- blend toward the game's LIVE local rotation so the
                    -- handoff to the aim anim is smooth (same pattern as the
                    -- getup blend window)
                    local target_q = nil
                    local j = get_joint(name)
                    if j then
                        local ok_l, lr = pcall(function()
                            return j:call("get_LocalRotation")
                        end)
                        if ok_l and lr then
                            target_q = { x = lr.x, y = lr.y, z = lr.z, w = lr.w }
                        end
                    end
                    if not target_q then target_q = state.base_rot[name] end
                    if target_q then
                        q = qslerp(q, target_q, cur)
                    end
                    set_joint_quat(name, q)
                end
            else
                set_joint_quat(name, q)
            end
        end
    end

-- the dive anim's Hip pos is just the standing height (no displacement --
    -- that is simulated in-game), so keep the flat arc on the Hip's local Y.
    if cfg.flat_mode and cfg.flat_hip_arc and state.base_hip_pos then
        local hip_y = flat_hip_y()
        if hip_y then
            hip_y = math.max(0.05, hip_y)
            set_joint_pos_y("Hip", hip_y)
        end
    end

    -- (arm counter / head bend / spine crunch writes moved to the POST-pass
    -- hook below: the game's aim layers L3/L4/L7/L8 evaluate INSIDE
    -- LateUpdateBehavior AFTER this pre hook and overwrite/compose over any
    -- arm writes made here -- that was the aim animation fighting our
    -- script. FixFPSADS writes its clavicle corrections from the POST
    -- entry for exactly this reason.)
end

-- procedural Hip pitch: body follows velocity direction.
-- rising  -> slight forward lean; falling -> pitch forward up to pitch_max
local function apply_flight_pose(dt)
    state.probe_pose = (state.probe_pose or 0) + 1
    apply_layer_lock()

    -- anim time
    if state.anim then
        state.anim_t = state.anim_t + dt
    end

    -- full-body dive anim takes over the whole pose when loaded
    -- (apply_flight_dive advances state.dive_t itself)
    if state.dive then
        apply_flight_dive(dt)
        return
    end

    -- procedural pitch from vertical velocity ratio
    local vh = math.sqrt(state.vel.x * state.vel.x + state.vel.z * state.vel.z)
    local vv = state.vel.y
    local ratio = 0
    if vh > 0.01 then
        ratio = -vv / vh   -- +1 rising straight up, -1 falling straight down
    end
    -- map ratio [-1..1] to pitch [pitch_max .. -pitch_max]
    local pitch = -ratio * cfg.pitch_max + cfg.lean_offset
    pitch = math.max(-cfg.pitch_max, math.min(cfg.pitch_max, pitch))
    -- blend in from pitch_start over the first 0.25s
    local blend = math.min(1.0, state.t / 0.25)
    pitch = cfg.pitch_start + (pitch - cfg.pitch_start) * blend

    -- 1) leg animation: ABSOLUTE local rotations from blender export
    --    (v3 export: mode="absolute"). Written DIRECTLY, no base-pose
    --    composition -- that delta*base compose was the mirrored-leg bug
    if state.anim then
        local rot = sample_anim(state.anim_t)
        local conv = LEG_CONV[cfg.leg_conv] or LEG_CONV[1]
        for bname, absq in pairs(rot) do
            local name = BLENDER_TO_GAME[bname] or bname
            set_joint_quat(name, conv.f(absq))
        end
    else
        -- no anim: just hold base pose for legs
        for name, base in pairs(state.base_rot) do
            set_joint_quat(name, base)
        end
    end

    -- 2) procedural pitch on Hip + spine chain
    local pitch_q = euler_x_quat(pitch)
    local frac = 0.55
    local hip_pitch = euler_x_quat(pitch * frac)
    -- ramp the tuck from 0 up to hip_yaw over hip_tuck_time so the hip
    -- eases into the forward dive pose instead of snapping instantly
    local tuck_frac = math.min(1.0, state.t / math.max(0.01, cfg.hip_tuck_time))
    local yaw = cfg.hip_axis_inv and -cfg.hip_yaw or cfg.hip_yaw
    yaw = yaw * tuck_frac
    local hip_tuck = (cfg.hip_axis == 1) and euler_x_quat(yaw)
        or (cfg.hip_axis == 3) and euler_z_quat(yaw)
        or euler_y_quat(yaw)
    local spine_pitch = euler_x_quat(pitch * (1 - frac) / 3)
    local hip_base = state.base_rot["Hip"]
    if hip_base then
        -- dive tuck: hip rotation applied on top of pitch
        local hip_q = qmul(hip_pitch, hip_base)
        if yaw ~= 0 then
            hip_q = qmul(hip_tuck, hip_q)
        end
        -- horizontal align: swing the hip around world-Y so the body
        -- eases into facing the dive direction (not the camera/snap).
        -- Uses the same ramp as the tuck. Applied on top so the torso
        -- tuck (pitch) and the facing (yaw) both reach the dive line.
        -- Skipped in flat mode: the character is grounded there, the game
        -- faces the body toward the aim by itself (avoids the hip being
        -- forced away from the crosshair = the crooked-left look).
        if cfg.hip_yaw_align and not cfg.flat_mode and state.hip_yaw0 and state.dive_yaw then
            local delta = wrap_deg(state.dive_yaw - state.hip_yaw0)
            local amt = delta * tuck_frac
            if math.abs(amt) > 0.5 then
                hip_q = qmul(euler_y_quat(amt), hip_q)
            end
        end
        set_joint_quat("Hip", hip_q)
    end
    for _, sn in ipairs({ "Spine_0", "Spine_1", "Spine_2" }) do
        local sb = state.base_rot[sn]
        if sb then
            set_joint_quat(sn, qmul(spine_pitch, sb))
        end
    end

    -- 2b) flight aim compensation (FixFPSADS pattern): see shared helper.
    apply_flight_aim_comp(dt)

    -- 2c) flight head bend: see shared helper.
    apply_flight_head_bend()

    -- 3) flat mode: simulate the dive arc on the Hip joint's local Y so
    --    the BODY does the arc while the root stays grounded (game keeps
    --    the Idle action -> aim/fire works the whole glide). After the
    --    ballistic landing the hip keeps descending to the FLOOR, clamped
    --    at ground level (0.05). When the dive falls for real (ledge), the
    --    hip follows the root straight down instead of stacking the arc.
    if cfg.flat_mode and cfg.flat_hip_arc and state.base_hip_pos then
        local hip_y = flat_hip_y()
        if hip_y then
            hip_y = math.max(0.05, hip_y)
            set_joint_pos_y("Hip", hip_y)
        end
    end
end

-- getup pose: play the full-body 爬起 animation at the end of the glide.
-- Runs in the getup phase (late update, after the anim pass) with the game
-- layers still frozen so the game's Idle/stand animations can't overwrite.
local GETUP_DIAG = "DiveDodge/getup_diag.log"

local function getup_log(tag, ...)
    local args = { ... }
    pcall(function()
        local fh = io.open(GETUP_DIAG, "a")
        if not fh then return end
        local parts = {}
        for i = 1, #args do
            parts[i] = tostring(args[i])
        end
        fh:write(string.format("%.3f [%s] phase=%s fk=%s getupT=%.3f anim=%s | %s\n",
            os.clock(), tag, tostring(state.phase),
            tostring(state.fk_active), state.getup_t or 0,
            tostring(state.getup and #state.getup.frames or "nil"),
            table.concat(parts, " ")))
        fh:close()
    end)
end

-- level the prone body with the floor by an INCREMENTAL pitch adjust: read
-- the Hip's CURRENT local rotation (the landing pose = dive anim pose incl.
-- the skeletal bind rotation), decompose its pitch (YXZ, X is the middle axis
-- so asin extraction is singularity-free) and left-multiply ONLY the missing
-- delta to reach cfg.prone_pitch. Replacing the whole rotation (pure
-- Ry*Rx(88)) dropped the bind rotation and made the body face 90-180 deg
-- wrong (head left / head in the ground). Left-multiplying keeps bind, yaw
-- and roll untouched -- same scheme the flight tuck uses (tuck * pose).
-- BANK the body around its own longitudinal (feet->head) axis by the
-- clamped camera follow: the heading NEVER changes (head stays along the
-- dive line, 头在北脚在南), only the chest rolls toward the aim side
-- (面向西, 手和枪指向西). This is a ROLL, not a yaw -- a yaw turned the
-- whole body around the vertical axis (头跑西边, wrong).
local function apply_hip_bank()
    local f = state.hip_follow_yaw or 0
    if math.abs(f) < 0.5 then return end
    local hipj = get_joint("Hip")
    if not hipj then return end
    local ok, hw = pcall(function() return hipj:call("get_Rotation") end)
    if not ok or not hw then return end
    local q = { x = hw.x, y = hw.y, z = hw.z, w = hw.w }
    -- long axis = the Hip's LOCAL +X -- MEASURED on the live rig (feet->head
    -- maps to local (0.976, 0.004, 0.218) while standing): +X is the spine.
    -- (+Y maps to a HORIZONTAL world direction -- rolling around it planted
    -- the character head-first into the ground.)
    local ax, ay, az = quat_rotate(q, 1, 0, 0)
    -- near-vertical long axis (standing upright / fully inverted) -> banking
    -- is meaningless, skip
    if ay > 0.999 or ay < -0.999 then return end
    local rollq = quat_axis_angle(ax, ay, az, f)
    local nq = qmul(rollq, q)
    pcall(function()
        hipj:call("set_Rotation", Vector4f.new(nq.x, nq.y, nq.z, nq.w))
    end)
end

local function prone_flatten_hip()
    local j = get_joint("Hip")
    if not j then return end
    local ok, lr = pcall(function() return j:call("get_LocalRotation") end)
    if not ok or not lr then return end
    local q = { x = lr.x, y = lr.y, z = lr.z, w = lr.w }
    -- current pitch around local X (YXZ: sin(p) = 2*(w*x - y*z))
    local sinp = 2 * (q.w * q.x - q.y * q.z)
    if sinp > 1 then sinp = 1 elseif sinp < -1 then sinp = -1 end
    local pitch_cur = math.asin(sinp) * 180 / math.pi
    local dp = (cfg.prone_pitch or 88) - pitch_cur
    if math.abs(dp) < 0.5 then return end -- already level
    local nq = qmul(euler_x_quat(dp), q)
    pcall(function()
        local lr2 = j:call("get_LocalRotation")
        lr2.x, lr2.y, lr2.z, lr2.w = nq.x, nq.y, nq.z, nq.w
        j:call("set_LocalRotation", lr2)
    end)
end

-- PRONE phase: the player just landed and lies on the floor. Freeze only the
-- NON-aim layers (like flight -- keep the aim layers running so the player can
-- still aim/release aim while lying down) + pin the transform so he can't be
-- walked away. The body keeps the LAST flight pose (the landing / lying-down
-- pose) -- we do NOT write anything here, so the pose is the actual prone
-- position the dive ended in, not the getup anim's first frame (which is
-- already the START of standing up). Wait prone_time seconds -- paused while
-- the player is still AIMING (prone_hold_aim) -- then hand off to getup.
local function apply_prone_pose(dt)
    -- freeze only the non-aim layers: aim layers must stay live so the player
    -- can enter/cancel aim while prone (freeze_all_layers here froze the aim
    -- layer too -> _IsHold stuck true -> could never cancel aim, animation
    -- froze, and the pose looked like a squat instead of lying down)
    apply_layer_lock()
    pin_player_transform()

    -- the landing pose keeps the dive's forward tuck on the Hip (body tilted
    -- head-down). Flatten the Hip to level so the prone body lies parallel
    -- to the floor, facing the dive line.
    prone_flatten_hip()
    -- rest the pelvis at the prone height (slightly above the floor)
    set_joint_pos_y("Hip", cfg.prone_hip_y or 0.10)

    -- roll the flattened body around its long axis toward the aim side
    -- (heading stays on the dive line)
    apply_hip_bank()

    -- remember the FINAL hip world rotation we set this frame. The post-pass
    -- hook (after the game's anim evaluation) writes it back absolutely --
    -- no inverse-multiplication games: with the root pinned the game's
    -- camera-follow controller pushes the Hip EVERY frame, and multiplying
    -- inverses left a non-commutative residue that accumulated into the
    -- top-spin. An absolute write-back has zero residue by construction.
    do
        local hipj = get_joint("Hip")
        if hipj then
            local ok_w, w2 = pcall(function()
                return hipj:call("get_Rotation")
            end)
            if ok_w and w2 then
                state.hip_hold_world =
                    { x = w2.x, y = w2.y, z = w2.z, w = w2.w }
            end
        end
    end

    if cfg.prone_hold_aim and state.aiming_cache then
        -- still aiming: don't advance the timer, stay prone
        state.status = "PRONE (aiming...)"
        return
    end

    state.prone_t = state.prone_t + dt
    if state.prone_t >= (cfg.prone_time or 0) then
        -- prone over: start the getup
        state.phase = "getup"
        state.getup_t = 0
        state.hip_hold_world = nil
        state.status = "PRONE done -> getup"
        getup_log("prone->getup", "prone_t=" .. string.format("%.2f",
            state.prone_t))
    else
        state.status = "PRONE " .. string.format("%.1f/%.1fs",
            state.prone_t, cfg.prone_time or 0)
    end
end

local function apply_getup_pose(dt)
    state.getup_t = state.getup_t + dt
    getup_log("tick")

    local anim = state.getup
    local fr = anim and anim.frames or nil
    local dur = fr and fr[#fr].t or cfg.getup_timeout

    -- blend factor: during the last getup_blend seconds, ease the pose toward
    -- the game's LIVE Idle pose so releasing into the original animation is
    -- a smooth handoff instead of a snap. To read a live pose we must let the
    -- game's layers advance, so we UNFREEZE during the window (and keep the
    -- transform pinned so the character can't move/walk away).
    local remain = math.max(0, dur - state.getup_t)
    local blend = cfg.getup_blend > 0
        and math.min(1, remain / cfg.getup_blend) or 0

    if cfg.getup_hijack then
        if blend < 1 then
            -- blend-out window: let the game's own anim resume so we can
            -- track its actual pose; we still pin the transform.
            unfreeze_all_layers()
        else
            freeze_all_layers()
        end
        pin_player_transform()
    else
        apply_layer_lock()
    end

    if anim then
        local rot, pos = sample_anim_data(anim, state.getup_t)
        local conv = LEG_CONV[cfg.getup_conv] or LEG_CONV[1]
        local nw = 0
        for bname, absq in pairs(rot) do
            -- root is never played: it has no parent so the export carried
            -- world-space rotation, and the game owns the root transform
            -- (rotation pinned during the getup). Everything else is local.
            if bname ~= "root" then
                local name = BLENDER_TO_GAME[bname] or bname
                local q = conv.f(absq)
                -- face the dive direction: the exported Hip carries a baked
                -- reference yaw (recording rig orientation); cancel it so the
                -- body faces where we pinned it (the dive/aim direction).
                -- The root transform is pinned during the getup, but the game
                -- can still swing the root toward aim/move -- so compute the
                -- delta LIVE against the CURRENT root world yaw each frame,
                -- exactly like the flight phase. Hip = pelvis, everything
                -- hangs off it, so rotating it spins the whole body.
                if bname == "Hip" and state.dive_yaw
                    and state.getup_baked_ref_yaw then
                    local root_yaw = 0
                    if state.transform then
                        local ok_r, r = pcall(function()
                            return state.transform:call("get_Rotation")
                        end)
                        if ok_r and r then
                            root_yaw = quat_to_yaw({ x = r.x, y = r.y, z = r.z, w = r.w })
                        end
                    end
                    local delta = wrap_deg(state.dive_yaw - root_yaw
                        - state.getup_baked_ref_yaw) + (cfg.getup_yaw or 0)
                    if math.abs(delta) > 0.5 then
                        q = qmul(euler_y_quat(delta), q)
                    end
                end
                -- blend window: slerp toward the game's live joint rotation
                if blend < 1 then
                    local target = nil
                    local j = get_joint(name)
                    if j then
                        local ok, lr = pcall(function()
                            return j:call("get_LocalRotation")
                        end)
                        if ok and lr then
                            target = { x = lr.x, y = lr.y, z = lr.z, w = lr.w }
                        end
                    end
                    if not target then
                        target = state.getup_base_rot[bname]
                    end
                    if target then
                        q = qslerp(q, target, 1 - blend)
                    end
                end
                if set_joint_quat(name, q) then nw = nw + 1 end
            end
        end
        -- apply the exported Hip position (displacement of the rise).
        -- pos is the bone's ABSOLUTE local position (same "absolute"
        -- convention as the rotations, rest pose = the Blender rest offset).
        -- Write it directly -- adding base_hip_pos would double the standing
        -- height and float the character. If the file predates pos export,
        -- fall back to a procedural rise over the anim duration. During the
        -- blend window the Hip position also eases back to the live pose.
        if pos and pos["Hip"] then
            local p = pos["Hip"]
            if blend < 1 then
                local target = nil
                local hj = get_joint("Hip")
                if hj then
                    local ok, hp = pcall(function()
                        return hj:call("get_LocalPosition")
                    end)
                    if ok and hp then
                        target = { x = hp.x, y = hp.y, z = hp.z }
                    end
                end
                if not target then target = state.base_hip_pos end
                if target then
                    local f = 1 - blend
                    p = { x = p.x + (target.x - p.x) * f,
                          y = p.y + (target.y - p.y) * f,
                          z = p.z + (target.z - p.z) * f }
                end
            end
            set_joint_pos("Hip", p.x, p.y, p.z)
        elseif state.base_hip_pos then
            local prog = math.min(1.0, state.getup_t / math.max(0.01, dur))
            local hip_y = 0.05 + (state.base_hip_pos.y - 0.05) * prog
            set_joint_pos_y("Hip", hip_y)
        end
        getup_log("wrote", "bones=" .. tostring(nw),
            "blend=" .. string.format("%.3f", blend),
            "posHip=" .. tostring(pos and pos["Hip"] and
                string.format("(%.3f,%.3f,%.3f)", pos["Hip"].x,
                    pos["Hip"].y, pos["Hip"].z) or "none"))
    else
        -- no getup anim: fall back to the procedural hip rise so the
        -- character still visibly stands up over the getup duration
        if state.base_hip_pos then
            local dur = cfg.getup_timeout
            local prog = math.min(1.0, state.getup_t / math.max(0.01, dur))
            local hip_y = 0.05 + (state.base_hip_pos.y - 0.05) * prog
            set_joint_pos_y("Hip", hip_y)
        end
    end

    -- getup done: release layers, CC, back to idle
    local fr = anim and anim.frames or nil
    local dur = fr and fr[#fr].t or cfg.getup_timeout
    if state.getup_t >= dur or state.getup_t >= cfg.getup_timeout then
        getup_log("release", "dur=" .. tostring(dur))
        state.phase = "idle"
        state.getup_pin = nil
        fk_stop()
        cc_clear_movement()
        state.status = "GETUP done -> ready"
    end
end

local function fk_start()
    if not lock_layers() then
        state.status = "layer lock failed (no motion)"
        return false
    end
    load_getup_anim()
    fk_capture_base()
    load_leg_anim()
    load_dive_anim()
    state.anim_t = 0
    state.getup_t = 0
    state.dive_t = 0
    state.aim_blend = 0
    state.fk_active = true
    return true
end

------------------------------------------------------
-- the dive state machine
------------------------------------------------------
local function start_dive()
    if state.phase ~= "idle" then return end
    local now = os.clock()
    if now - state.last_dive < cfg.cooldown then
        state.status = "cooldown"
        return
    end
    find_player()
    if not state.cc then
        state.status = "no CharacterController"
        return
    end

    -- dive direction = the CHARACTER's actual MOVEMENT direction, measured
    -- from position history over the last ~0.2s. This is the real world-space
    -- heading the player is moving toward (running forward = forward dive,
    -- strafing = sideways dive). Fallback: the Hip's world facing, then the
    -- MoveBlackboardUnit Direction. The body/Hip is rotated to this heading
    -- too so 飞扑方向 and 面向 both follow the movement.
    local mv = measure_velocity()
    local fwd
    if mv then
        fwd = { x = mv.x, z = mv.z }
    else
        fwd = get_move_dir() or get_forward_dir()
    end
    state.last_dir = fwd
    state.dive_yaw = atan2(fwd.x, fwd.z) * 180 / math.pi
    -- baked reference: the Hip yaw the Dive_anim.json was recorded at. Applied
    -- LIVE per frame against the CURRENT root world yaw (see apply_flight_dive)
    -- so the body faces the movement direction no matter how the game spins
    -- the root during the glide.
    state.dive_baked_ref_yaw = 0
    if state.dive and state.dive.frames and state.dive.frames[1]
        and state.dive.frames[1].rot then
        local conv = LEG_CONV[cfg.dive_conv] or LEG_CONV[1]
        local refq = state.dive.frames[1].rot["Hip"]
        if refq then
            state.dive_baked_ref_yaw = quat_to_yaw(conv.f(refq)) or 0
        end
    end
    state.hip_yaw0 = nil
    state.hip_world0 = nil
    local hip0 = get_joint("Hip")
    if hip0 then
        local ok_r, r = pcall(function() return hip0:call("get_Rotation") end)
        if ok_r and r then
            state.hip_yaw0 = quat_to_yaw(r)
            state.hip_world0 = { x = r.x, y = r.y, z = r.z, w = r.w }
        end
    end
    state.aim_comp_cur = { x = 0, y = 0, z = 0, w = 1 }
    state.dive_t = 0
    state.aim_blend = 0
    state.paused = false
    state.hip_follow_yaw = 0
    state.hip_hold_world = nil
    -- capture the root rotation: the dive pins it every frame so the game's
    -- camera-follow controller can't turn the WHOLE character (only the Hip
    -- twists, clamped by the follow in the anim write + the post-pass rewrite)
    state.dive_root_rot = nil
    if state.transform then
        local ok_rr, rr = pcall(function()
            return state.transform:call("get_Rotation")
        end)
        if ok_rr and rr then
            state.dive_root_rot = { x = rr.x, y = rr.y, z = rr.z, w = rr.w }
        end
    end
    state.pause_hold = 0
    -- horizontal speed = the player's REAL measured movement speed + a flat
    -- +2.5 m/s boost (no speed gate, no multiplier). Walking = slightly fast,
    -- sprinting = sprint+boost. Fallback to MoveBlackboardUnit Speed, then
    -- speed_h + the boost.
    local BOOST = 2.5
    local ms = mv and mv.speed or get_move_speed()
    local spd = (ms or cfg.speed_h) + BOOST
    spd = math.max(cfg.speed_min or 0.0, math.min(cfg.speed_max or 15.0, spd))
    state.move_speed_read = ms
    state.vel = {
        x = fwd.x * spd,
        y = cfg.speed_v0,
        z = fwd.z * spd,
    }
    state.t = 0
    state.last_dive = now
    -- record ground level for the anti-clip floor, AND the absolute launch
    -- position so we can write a pure ballistic trajectory each frame (the
    -- game's own WASD locomotion still runs during the glide; holding a move
    -- key the game pushes the character and releasing it kills the horizontal
    -- speed. Writing our own absolute position overrides that entirely -- the
    -- dive becomes a real projectile independent of held keys.)
    state.launch_y = nil
    state.predict = nil
    state.wall_hit = false
    if state.transform then
        local ok_p, p = pcall(function()
            return state.transform:call("get_Position")
        end)
        if ok_p and p then
            state.launch_y = p.y
            state.predict = { x = p.x, y = p.y, z = p.z }
        end
    end
    -- tell the physics controller we own the position now.
    -- OverwritePosition(true) on RE9 poisons the CC: set(false) afterwards
    -- throws (pcall-swallowed) and the flag stays true -> permanent noclip.
    -- Clean mode skips it entirely (ccPos follows our set_Position anyway).
    if not cfg.no_overwrite then
        if state.cc then
            pcall(function() state.cc:call("set_OverwritePosition", true) end)
            cc_diag_log("dive-set-true")
        end
    end
    -- FK flight pose
    if fk_start() then
        state.phase = "diving"
        state.status = "DIVING!"
    else
        -- dive anyway without FK
        state.phase = "diving"
        state.status = "DIVING! (no FK)"
    end
end

-- safe wrapper: surface start_dive errors to the UI instead of letting
-- on_frame's pcall swallow them (which looked like "button does nothing")
local function start_dive_safe()
    local ok, err = pcall(start_dive)
    if not ok then
        state.status = "ERROR: " .. tostring(err)
        state.last_error = tostring(err)
    end
end

-- HASHES known actions (murmur3 utf16le seed FFFFFFFF)
local KNOWN_ACTIONS = {
    [0xCA03487C] = "Idle",
    [0x343FE603] = "Move",
    [0x3280D156] = "Run",
    [0xEB17F249] = "Fall",
}

local function trigger_fall_safe()
    if not (DiveBlow and DiveBlow.trigger_fall) then
        return false, "DiveBlow not loaded"
    end
    if not cfg.fall_only_from_move then
        return DiveBlow.trigger_fall()
    end
    -- read current action hash first; only fire from a safe locomotion state
    local drv = state.player
    if not drv then return false, "no player" end
    local ok_c, comp = pcall(function()
        return drv:call("getComponent(System.Type)",
            sdk.typeof("app.PlayerActionDriver"))
    end)
    if not ok_c or not comp then return false, "no ActionDriver" end
    local ok_core, core = pcall(function()
        return comp:call("get_ActionBlackboardUnitCore")
    end)
    if not ok_core or not core then return false, "no core" end
    local ok_u, unit = pcall(function()
        return core:call("get_ActionStateCore"):call("get_Unit")
    end)
    if not ok_u or not unit then return false, "no unit" end
    local ok_av, av = pcall(function()
        local f = unit:get_type_definition():get_field("<Action>k__BackingField")
        return f and f:get_data(unit)
    end)
    if not ok_av or not av then return false, "no action value" end
    local cur
    local ok_h, hv = pcall(function()
        local f = av:get_type_definition():get_field("_Hash")
        return f and f:get_data(av)
    end)
    if ok_h and type(hv) == "number" then cur = hv end
    local name = cur and KNOWN_ACTIONS[cur] or nil
    if not name then
        return false, string.format("unsafe source action 0x%X - aborted", cur or -1)
    end
    return DiveBlow.trigger_fall()
end

local function dive_tick(dt)
    if state.phase ~= "diving" then return end
    -- pause detection: if the game's motion frame stops advancing (pause
    -- menu), freeze our integration too -- character hangs mid-air instead
    -- of flying on and clipping through the paused world
    -- NOTE: only checked in idle. During flight fk_active is set and we
    -- hold no layer lock, so a game layer's PlayMotionFrame can legitimately
    -- stall (airborne loops) -- misdetected as "paused", killed the FK pose.
    if state.phase == "idle" then
        local mf = nil
        if state.motion then
            local ok_l, layer = pcall(function()
                return state.motion:call("getLayer", 0)
            end)
            if ok_l and layer then
                local ok_f, f = pcall(function()
                    return layer:call("get_PlayMotionFrame")
                end)
                if ok_f and type(f) == "number" then mf = f end
            end
        end
        if mf ~= nil and state.last_motion_frame == mf then
            state.pause_hold = (state.pause_hold or 0) + 1
        else
            state.pause_hold = 0
        end
        state.last_motion_frame = mf
        if (state.pause_hold or 0) > 8 then
            state.paused = true
            return  -- frozen: no time, no integration, no anim advance
        end
        -- NOT paused this frame (only valid while we can actually read the
        -- motion frame -- i.e. when we are NOT holding the layer lock that
        -- freezes it). Clear the latch so a stale "paused" from an earlier
        -- menu visit can't kill the FK pose on a later dive.
        state.paused = false
    end
    state.t = state.t + dt
    if not find_player() or not state.cc then
        state.phase = "idle"
        fk_stop()
        return
    end

    -- FK pose applied in LateUpdateBehavior hook (not here -- gets
    -- overwritten by the game's animation pass if written in on_frame)

-- ground contact sampled BEFORE velocity integration so flat mode can
    -- decide whether we're still grounded (flat slide) or airborne over a
    -- ledge (real gravity fall).
    local on_ground_now = cc_call("get_Ground")

    -- integrate velocity
    state.vel.y = state.vel.y - cfg.gravity * dt
    local dy = state.vel.y * dt
    if cfg.flat_mode and on_ground_now then
        -- flat ground slide: no vertical motion while the CC is grounded.
        -- When get_Ground goes false (stairs / ledges) we stop zeroing the
        -- vertical velocity and the dive falls with real gravity until the
        -- ground catches it again.
        state.vel.y = 0
        dy = 0
    end
    -- anti-clip floor: never teleport below the ground. Gate on the CC's OWN
    -- ground contact (get_Ground) instead of the launch height -- on stairs /
    -- ledges the floor is BELOW the launch point, so comparing predict.y to
    -- launch_y made the dive "land" in mid-air. Only clamp when actually
    -- grounded (also covers pause-menu flight: time passes for us but the
    -- game's physics doesn't move the floor -> fell through the map before).
    if state.launch_y and (state.vel.y + 0) < 0 and on_ground_now then
        local py = state.predict and state.predict.y or nil
        if not py then
            local ok_p, p = pcall(function()
                return state.transform:call("get_Position")
            end)
            if ok_p and p then py = p.y end
        end
        if py and py + dy < state.launch_y - 0.15 then
            dy = math.max(dy, state.launch_y - 0.15 - py)
            if state.predict then
                state.predict.y = py + dy
            end
            -- treat floor contact as landed
            state.phase = "landed"
            fk_stop()
            cc_clear_movement()
            state.status = "LANDED (floor clamp)"
            if cfg.auto_fall then
                local ok, msg = trigger_fall_safe()
                state.fall_injected = ok
                state.fall_phase = 1
                state.status = ok and "LANDED -> Fall (clamp)"
                    or ("LANDED, fall aborted: " .. tostring(msg))
            end
            return
        end
    end
    -- integrate the ABSOLUTE ballistic position here; the LateUpdateBehavior
    -- hook writes it to the transform. Writing our own position (not adding a
    -- delta to the game-moved one) makes our velocity the ONLY horizontal
    -- driver -- the game's WASD locomotion can't add speed while a key is
    -- held nor kill it on release. True projectile motion.
    if state.predict then
        state.predict.x = state.predict.x + state.vel.x * dt
        state.predict.y = state.predict.y + dy
        state.predict.z = state.predict.z + state.vel.z * dt
    end

    -- ground check (ignore first frames = launch). In flat mode the player
    -- stays grounded the whole glide (game keeps Idle action -> native
    -- aim/fire works), so we end the glide on a TIMER instead of on the
    -- first ground contact.
    if cfg.flat_mode then
        -- flat mode: root stays grounded. End the glide when the simulated
        -- HIP reaches the floor (base standing height + arc <= ground).
        -- flat_time is the fallback if the hip arc is off.
        -- CRITICAL: the arc is a TIME simulation -- on stairs/ledges it can
        -- hit "0" while the player is still airborne (transform stays at the
        -- launch height in flat mode). So only end the glide when we are
        -- ALSO actually grounded (CC get_Ground) -- otherwise keep flying
        -- until the real landing. Without this the dive "lands" in mid-air.
        local end_hit = false
        if cfg.flat_hip_arc and state.base_hip_pos then
            end_hit = (state.base_hip_pos.y + flat_arc_h(state.t)) <= 0.05
        else
            end_hit = state.t >= cfg.flat_time
        end
        if end_hit and not on_ground_now then
            end_hit = false
        end
        if end_hit then
            -- glide over: stay PRONE on the floor for prone_time seconds
            -- (paused while aiming if prone_hold_aim), then enter the full-body
            -- getup phase. The getup anim plays while layers stay frozen,
            -- then releases back to idle.
            if cfg.use_getup_anim then
                state.phase = (cfg.prone_time or 0) > 0 and "prone" or "getup"
                state.prone_t = 0
                state.getup_t = 0
                state.hip_hold_world = nil
                state.status = (cfg.prone_time or 0) > 0 and "GLIDE END -> prone" or "GLIDE END -> getup"
                getup_log("enter", "use_getup=true",
                    "loaded=" .. tostring(state.getup ~= nil),
                    "pin_capture=" .. tostring(state.transform ~= nil))
                -- HIJACK: remember where the player stopped so we can pin him
                -- there for the whole prone/getup anim (no player control, no
                -- game stand-up override). fk_stop() at the end releases it.
                state.getup_pin = nil
                state.getup_pin_r = nil
                if state.transform then
                    local ok_p, p = pcall(function()
                        return state.transform:call("get_Position")
                    end)
                    if ok_p and p then
                        state.getup_pin = { x = p.x, y = p.y, z = p.z }
                    end
                    local ok_r, r = pcall(function()
                        return state.transform:call("get_Rotation")
                    end)
                    if ok_r and r then
                        state.getup_pin_r = {
                            x = r.x, y = r.y, z = r.z, w = r.w,
                        }
                    end
                end
                -- keep the layer freeze (fk_active stays on); apply_getup_pose
                -- drives the whole body from getup_anim.json and releases
                -- when it finishes.
                -- facing: the exported Hip carries a baked reference yaw (the
                -- recording rig's forward). To make the body face the dive
                -- direction, compute the delta LIVE each frame against the
                -- CURRENT root world yaw (exactly like the flight phase) so
                -- whatever the game did to the root during the glide, the
                -- getup body still faces the dive line. Hip = pelvis,
                -- everything hangs off it, so rotating it spins the whole body.
                state.getup_baked_ref_yaw = nil
                if cfg.getup_face_dive then
                    local gconv = LEG_CONV[cfg.getup_conv] or LEG_CONV[1]
                    local lf = state.getup and state.getup.frames
                        and state.getup.frames[#state.getup.frames]
                    local refq = lf and lf.rot and lf.rot["Hip"]
                    if refq then
                        state.getup_baked_ref_yaw = quat_to_yaw(gconv.f(refq)) or 0
                        getup_log("yaw", string.format("baked_ref=%.1f target=%.1f",
                            state.getup_baked_ref_yaw, state.dive_yaw or 0))
                    end
                end
            else
                state.phase = "landed"
                state.status = "GLIDE END (hip on floor)"
                fk_stop()
                cc_clear_movement()
            end
        end
    else
        local on_ground = on_ground_now
        if state.t > cfg.min_air_time and on_ground then
            state.phase = "landed"
            state.status = "LANDED"
            -- ORDER MATTERS: release layer lock FIRST (Fall needs free motion
            -- layers to play its knockdown anim -- holding the lock 0.35s was
            -- blocking it, character just stood there), THEN inject Fall
            fk_stop()
            cc_clear_movement()
            if cfg.auto_fall then
                local ok, msg = trigger_fall_safe()
                state.fall_injected = ok
                state.fall_phase = 1
                state.status = ok and "LANDED -> Fall" or ("LANDED, fall aborted: " .. tostring(msg))
            end
        end
    end
    -- safety: max flight time 4s (never fly forever)
    if state.t > 4.0 then
        state.phase = "landed"
        fk_stop()
        cc_clear_movement()
        state.status = "flight timeout - force landed"
    end
end

-- read the player's current action hash (nil = unavailable)
local function read_current_action_hash()
    local drv = state.player
    if not drv then return nil end
    local ok_c, comp = pcall(function()
        return drv:call("getComponent(System.Type)",
            sdk.typeof("app.PlayerActionDriver"))
    end)
    if not ok_c or not comp then return nil end
    local ok_u, unit = pcall(function()
        return comp:call("get_ActionBlackboardUnitCore")
            :call("get_ActionStateCore"):call("get_Unit")
    end)
    if not ok_u or not unit then return nil end
    local ok_av, av = pcall(function()
        local f = unit:get_type_definition():get_field("<Action>k__BackingField")
        return f and f:get_data(unit)
    end)
    if not ok_av or not av then return nil end
    local ok_h, hv = pcall(function()
        local f = av:get_type_definition():get_field("_Hash")
        return f and f:get_data(av)
    end)
    if ok_h and type(hv) == "number" then return hv end
    return nil
end

local function landed_tick(dt)
    if state.phase ~= "landed" then return end
    state.t = state.t + dt
    -- two-phase recovery watch:
    --   phase 1: wait until FSM actually ENTERS Fall (was: FSM was still
    --            showing Run right after injection -> restore ran instantly)
    --   phase 2: wait until FSM LEAVES Fall (getup done) -> restore flags
    if state.fall_injected then
        local h = read_current_action_hash()
        if state.fall_phase == 1 then
            if h == DiveBlow.HASH.Fall then
                state.fall_phase = 2
                state.status = "Fall playing..."
            elseif state.t > 2.0 then
                -- never entered Fall -- give up waiting, restore now
                state.fall_injected = false
                if DiveBlow and DiveBlow.restore_after_fall then
                    DiveBlow.restore_after_fall()
                end
                state.status = "Fall never started -> restored"
            end
        elseif state.fall_phase == 2 then
            if h ~= DiveBlow.HASH.Fall then
                state.fall_injected = false
                if DiveBlow and DiveBlow.restore_after_fall then
                    DiveBlow.restore_after_fall()
                end
                state.status = "Fall ended -> flags restored"
            elseif state.t > 8.0 then
                state.fall_injected = false
                if DiveBlow and DiveBlow.restore_after_fall then
                    DiveBlow.restore_after_fall()
                end
                state.status = "Fall timeout -> force restored"
            end
        end
    end
    -- wait for recovery: after 2.5s go back to idle regardless
    if state.t > 2.5 then
        state.phase = "idle"
        state.status = "recovered / ready (press " .. cfg.hotkey .. " + Shift + WASD)"
    end
end

-- aiming detection: read _IsHold at the SAME timing FixFPSADS uses
-- (on_application_entry = AFTER the game's LateUpdateBehavior). _IsHold on
-- PlayerCameraPositionSetting is written by the game during its LateUpdate;
-- reading it in our pre-LateUpdateBehavior pose hook returns the stale/false
-- value from before the game updated it. So: detect here, cache the result,
-- and let the pose hook consume the cache next frame.
re.on_application_entry("LateUpdateBehavior", function()
    if not state.enabled then return end
    if not state.fk_active then return end
    if state.paused then return end
    pcall(function()
        state.aiming_cache = check_aiming()
    end)
end)

-- FK pose application: MUST run after the animation system evaluates
-- (re.on_frame writes get overwritten by the game's LateUpdate pass --
-- same lesson as EyeFixUtility). Use pre-LateUpdateBehavior entry.
re.on_pre_application_entry("LateUpdateBehavior", function()
    if not state.enabled then return end
    if not state.fk_active then return end
    if state.paused then return end -- pause menu: hold pose, no advance
    state.probe_hook = (state.probe_hook or 0) + 1
    local ok, err = pcall(function()
        local dt = 0.016
        if state.phase == "diving" then
            state.probe_diving = (state.probe_diving or 0) + 1
            update_hip_follow(dt)
            follow_diag("dive")
            apply_flight_pose(dt)
            -- bank the body around its long axis toward the camera side
            -- (heading stays on the dive line, the chest rolls)
            apply_hip_bank()
            -- remember the final hip world rotation for the post-pass rewrite
            do
                local hipj = get_joint("Hip")
                if hipj then
                    local ok_w, w2 = pcall(function()
                        return hipj:call("get_Rotation")
                    end)
                    if ok_w and w2 then
                        state.hip_hold_world =
                            { x = w2.x, y = w2.y, z = w2.z, w = w2.w }
                    end
                end
            end
            -- PIN the root rotation: the game's camera-follow controller
            -- rotates the root during the glide (that's the "whole body
            -- turns"). Pinned -> only the Hip can ever twist, and the anim
            -- write's delta (dive_yaw + follow) owns that.
            if state.dive_root_rot and state.transform then
                pcall(function()
                    state.transform:call("set_Rotation", Quaternionf.new(
                        state.dive_root_rot.x, state.dive_root_rot.y,
                        state.dive_root_rot.z, state.dive_root_rot.w))
                end)
            end
        elseif state.phase == "prone" then
            -- keep the LAST flight pose on the body (dt=0: no time advance)
            -- so the character stays lying in the landing pose while prone.
            -- apply_flight_pose also re-asserts the layer freeze every frame.
            update_hip_follow(dt)
            follow_diag("prone")
            apply_flight_pose(0)
            apply_prone_pose(dt)
        elseif state.phase == "getup" then
            state.probe_getup = (state.probe_getup or 0) + 1
            apply_getup_pose(dt)
        end
        -- write our ABSOLUTE ballistic position here, AFTER the game's own WASD
        -- movement pass, so our projectile position wins the position race
        -- and holding/releasing keys can't add or kill the horizontal speed.
        -- Only during the dive phase -- the getup phase pins its own spot.
        if state.phase == "diving" and state.predict then
            -- wall block via the game's OWN front-wall flag: once it trips we
            -- zero the horizontal velocity and LATCH it (state.wall_hit) so
            -- the dive can never start pushing through the wall again. The
            -- vertical keeps falling/gliding (predict.y still integrates).
            if cfg.wall_clip then
                if wall_blocked() then
                    state.wall_hit = true
                    state.vel.x = 0
                    state.vel.z = 0
                    state.status = "WALL: horizontal stopped"
                elseif state.wall_hit then
                    state.vel.x = 0
                    state.vel.z = 0
                    state.status = "WALL: held"
                end
            end
            set_player_pos(state.predict.x, state.predict.y, state.predict.z)
        end
    end)
    if not ok then
        state.probe_err = tostring(err)
    end
end)

-- POST-anim-pass LAST-WORD writes: the game's animation/aim evaluation runs
-- inside LateUpdateBehavior, AFTER our pre hook. It twists the Hip (camera
-- follow) AND drives the arm chain through the aim layers (L3 arm-aim-add /
-- L4 aim / L7 sustained aim / L8 fire are left running on purpose) --
-- anything we write to those joints pre-pass gets composed over. So:
-- 1) rewrite the hip's world rotation to EXACTLY what we wrote this frame
--    (absolute set, no inverse multiplication -> zero residue);
-- 2) THEN apply the arm counter / head bend / spine crunch, after the
--    game's aim pose is in place -- FixFPSADS writes its (proven) clavicle
--    corrections from this exact entry point; our pre-pass arm writes were
--    being overwritten by the aim animation, which is why they never held.
re.on_application_entry("LateUpdateBehavior", function()
    if not state.enabled or state.paused or not state.fk_active then return end
    if state.phase ~= "diving" and state.phase ~= "prone" then return end
    local t = state.hip_hold_world
    if t then
        local hipj = get_joint("Hip")
        if hipj then
            pcall(function()
                hipj:call("set_Rotation", Vector4f.new(t.x, t.y, t.z, t.w))
            end)
        end
    end
    -- aim compensations AFTER the game's aim pass (last word)
    if state.aiming_cache then
        apply_flight_aim_comp(0.016)
        apply_flight_head_bend()
        apply_aim_spine_crunch()
    end
end)

------------------------------------------------------
-- main loop
------------------------------------------------------
local last_t = os.clock()

re.on_frame(function()
    if not state.enabled then return end
    pcall(function()
        local now = os.clock()
        local dt = now - last_t
        last_t = now
        if dt <= 0 or dt >= 1 then dt = 0.016 end

        -- sample the player position every frame for real movement measurement
        find_player()
        sample_position()

        -- trigger: hotkey edge + Shift held + at least one movement key (W/A/S/D)
        -- + minimum move speed. Opposing pairs cancel: A+D (left+right) or
        -- W+S (forward+back) held together means the player is fighting the
        -- stick -> no dive. Diagonal combos (A+W, S+D, ...) are valid.
        local kd = is_key_down(key_dive)
        if kd and not key_was_down then
            local w, a, s, d = move_keys()
            local any_move = w or a or s or d
            local cancel = (a and d) or (w and s)
            if any_move and not cancel then
                if not cfg.need_shift or is_key_down(key_Shift) then
                    -- no speed gate: Shift + movement + C always dives
                    start_dive_safe()
                else
                    state.status = "dive needs Shift + a movement key"
                end
            else
                state.status = "dive needs a movement key (opposing pairs cancel)"
            end
        end
        key_was_down = kd

        dive_tick(dt)
        landed_tick(dt)
        cc_release_guard()
    end)
end)

------------------------------------------------------
-- UI
------------------------------------------------------
re.on_draw_ui(function()
    if not imgui.collapsing_header(PLUGIN_NAME) then return end
    pcall(function()
        local changed, val = imgui.checkbox("Enable", state.enabled)
        if changed then state.enabled = val end

        imgui.text("phase: " .. state.phase)
        imgui.text(state.status)

        local c, v
        imgui.separator()
        -- flight
        c, v = imgui.slider_float("Glide time (s)", cfg.flat_time, 0.3, 2.0, "%.2f")
        if c then cfg.flat_time = v end
        c, v = imgui.slider_float("Cooldown", cfg.cooldown, 0.0, 10.0, "%.1f")
        if c then cfg.cooldown = v end

        imgui.separator()
        -- arm aim compensation (original constant counter, Clav/Upper split)
        c, v = imgui.slider_float("Clavicle share", cfg.aim_comp_clav_share, 0.0, 1.0, "%.2f")
        if c then cfg.aim_comp_clav_share = v end
        c, v = imgui.slider_float("Upper arm share", cfg.aim_comp_upper_share, 0.0, 1.0, "%.2f")
        if c then cfg.aim_comp_upper_share = v end

        imgui.separator()
        -- spine crunch (aim backward)
        c, v = imgui.checkbox("Spine crunch (aim backward)", cfg.aim_spine_crunch)
        if c then cfg.aim_spine_crunch = v end
        c, v = imgui.slider_float("Crunch degrees", cfg.crunch_deg, 0.0, 120.0, "%.0f")
        if c then cfg.crunch_deg = v end
        c, v = imgui.slider_float("Crunch start (deg)", cfg.crunch_start, 0.0, 180.0, "%.0f")
        if c then cfg.crunch_start = v end
        c, v = imgui.slider_float("Crunch end (deg)", cfg.crunch_end, 0.0, 180.0, "%.0f")
        if c then cfg.crunch_end = v end
        c, v = imgui.checkbox("Crunch inv", cfg.crunch_inv)
        if c then cfg.crunch_inv = v end

        imgui.separator()
        -- prone
        c, v = imgui.slider_float("Prone time (s)", cfg.prone_time, 0.0, 5.0, "%.2f")
        if c then cfg.prone_time = v end
        c, v = imgui.slider_float("Prone pitch (deg)", cfg.prone_pitch, -180.0, 180.0, "%.0f")
        if c then cfg.prone_pitch = v end
        c, v = imgui.slider_float("Prone hip height (m)", cfg.prone_hip_y, 0.0, 1.0, "%.2f")
        if c then cfg.prone_hip_y = v end
        c, v = imgui.checkbox("Hip yaw follows aim (clamped)", cfg.hip_follow)
        if c then cfg.hip_follow = v end
        c, v = imgui.slider_float("Yaw follow limit (deg)", cfg.hip_follow_max, 0.0, 180.0, "%.0f")
        if c then cfg.hip_follow_max = v end
        c, v = imgui.slider_float("Cam yaw offset (deg)", cfg.hip_follow_cam_off, -180.0, 180.0, "%.0f")
        if c then cfg.hip_follow_cam_off = v end
        c, v = imgui.checkbox("Hold prone while aiming", cfg.prone_hold_aim)
        if c then cfg.prone_hold_aim = v end

        imgui.separator()
        -- getup
        c, v = imgui.slider_float("Getup blend (s)", cfg.getup_blend, 0.0, 1.0, "%.2f")
        if c then cfg.getup_blend = v end
        c, v = imgui.slider_float("Getup yaw (deg)", cfg.getup_yaw, -180.0, 180.0, "%.0f")
        if c then cfg.getup_yaw = v end

        imgui.separator()
        if imgui.button("PANIC RESET") then panic_reset() end
        imgui.same_line()
        if imgui.button("DIVE NOW") then start_dive_safe() end
        imgui.text("or press " .. cfg.hotkey .. " while holding Shift + W/A/S/D")
        if state.last_error then
            imgui.text_colored("last error: " .. state.last_error, 0xFF5050FF)
        end
    end)
end)

log.info("[DiveDodge] Loaded. " .. cfg.hotkey .. " = dive!")
