-- DivePose.lua  v0.1
-- FK fake-animation tool for the shootdodge project.
-- Freeze motion layers (state lock) + write joint local rotations every frame.
-- Workflow: Freeze -> sculpt pose with sliders -> Capture Keyframe(s) -> Play sequence.
-- Data: reframework/data/DiveDodge/pose_timeline.json

local PLUGIN_NAME = "Dive Pose"

local PLAYER_NAMES = { "Player", "cp_A000", "cp_A100", "cp_A110", "ch000", "ch0000" }

local DEFAULT_JOINTS = {
    "Hip", "Spine_0", "Spine_1", "Spine_2", "Neck", "Head",
    "L_Arm_Clavicle", "L_Arm_Upper", "L_Arm_Lower", "L_Arm_Hand",
    "R_Arm_Clavicle", "R_Arm_Upper", "R_Arm_Lower", "R_Arm_Hand",
    "L_Leg_Upper", "L_Leg_Lower", "L_Leg_Foot",
    "R_Leg_Upper", "R_Leg_Lower", "R_Leg_Foot",
}

local state = {
    enabled      = true,
    player       = nil,
    player_name  = "",
    motion       = nil,
    transform    = nil,
    -- tracked joints
    joints       = {},   -- [i] = name
    joint_cache  = {},   -- name -> joint (managed object) or false
    -- freeze (layer lock)
    freeze_on    = false,
    snap_layers  = nil,  -- [i+1] = {bank, mot}
    layer_now    = {},   -- live read for display
    -- pose data
    base         = {},   -- name -> {x,y,z,w} captured local rotation
    offsets      = {},   -- name -> {rx,ry,rz} euler deg
    -- timeline
    kfs          = {},   -- { {t=, pose={name->{x,y,z,w}}}, ... } sorted
    playing      = false,
    play_t       = 0.0,
    loop         = false,
    ui_kf_t      = 0.5,
    -- apply timing selector: 1 = pre LateUpdateBehavior, 2 = on_frame
    timing_mode  = 1,
    -- blender anim playback
    anim          = nil,
    anim_playing  = false,
    anim_t        = 0.0,
    anim_speed    = 1.0,
    anim_loop     = false,
    anim_conv     = 1,     -- 1 identity / 2 Z-up->Y-up / 3 Y-up->Z-up
    anim_order_pre = true, -- local = D * base (true) or base * D
    anim_apply_pos = true,
    base_pos      = {},    -- name -> {x,y,z} captured at freeze
    status       = "",
}

for _, n in ipairs(DEFAULT_JOINTS) do
    table.insert(state.joints, n)
    state.offsets[n] = { rx = 0, ry = 0, rz = 0 }
end

------------------------------------------------------
-- Quaternion math (plain tables)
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

local function qslerp(a, b, t)
    local d = a.x*b.x + a.y*b.y + a.z*b.z + a.w*b.w
    local bb = b
    if d < 0 then
        bb = { x = -b.x, y = -b.y, z = -b.z, w = -b.w }
        d = -d
    end
    if d > 0.9995 then
        return qnorm({
            x = a.x + (bb.x - a.x)*t,
            y = a.y + (bb.y - a.y)*t,
            z = a.z + (bb.z - a.z)*t,
            w = a.w + (bb.w - a.w)*t,
        })
    end
    local th = math.acos(math.max(-1, math.min(1, d)))
    local s = math.sqrt(1 - d*d)
    local wa = math.sin((1 - t)*th) / s
    local wb = math.sin(t*th) / s
    return qnorm({
        x = wa*a.x + wb*bb.x,
        y = wa*a.y + wb*bb.y,
        z = wa*a.z + wb*bb.z,
        w = wa*a.w + wb*bb.w,
    })
end

local function euler_to_quat(rx, ry, rz)
    local dx = math.rad(rx) * 0.5
    local dy = math.rad(ry) * 0.5
    local dz = math.rad(rz) * 0.5
    local sx, sy, sz = math.sin(dx), math.sin(dy), math.sin(dz)
    local cx, cy, cz = math.cos(dx), math.cos(dy), math.cos(dz)
    local qx = { x = sx, y = 0, z = 0, w = cx }
    local qy = { x = 0, y = sy, z = 0, w = cy }
    local qz = { x = 0, y = 0, z = sz, w = cz }
    return qmul(qz, qmul(qy, qx))
end

------------------------------------------------------
-- Scene / player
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
        state.player, state.motion, state.transform = nil, nil, nil
        state.joint_cache = {}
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
            local ok_t, tr = pcall(function() return go:call("get_Transform") end)
            state.transform = ok_t and tr or nil
            local ok_m, mo = pcall(function()
                return go:call("getComponent(System.Type)",
                    sdk.typeof("via.motion.Motion"))
            end)
            state.motion = ok_m and mo or nil
            return go
        end
    end
    return nil
end

local function get_joint(name)
    local cached = state.joint_cache[name]
    if cached ~= nil then
        if cached == false then return nil end
        local ok = pcall(function() return cached:get_address() end)
        if ok then return cached end
        state.joint_cache[name] = nil
    end
    if not state.transform then return nil end
    local ok, j = pcall(function()
        return state.transform:call("getJointByName", name)
    end)
    if ok and j then
        state.joint_cache[name] = j
        return j
    end
    state.joint_cache[name] = false
    return nil
end

------------------------------------------------------
-- Layer lock (freeze)
------------------------------------------------------
local function read_layers()
    local m = state.motion
    if not m then state.layer_now = {} return end
    local ok_c, lc = pcall(function() return m:call("getLayerCount") end)
    if not ok_c or not lc then state.layer_now = {} return end
    local fresh = {}
    for i = 0, lc - 1 do
        local ok, layer = pcall(function() return m:call("getLayer", i) end)
        if ok and layer then
            local okb, bank = pcall(function() return layer:call("get_MotionBankID") end)
            local okm, mot = pcall(function() return layer:call("get_MotionID") end)
            fresh[i + 1] = { bank = (okb and bank) or -1, mot = (okm and mot) or -1 }
        end
    end
    state.layer_now = fresh
end

local function apply_layer_lock()
    local m = state.motion
    if not m or not state.snap_layers then return end
    for i, s in pairs(state.snap_layers) do
        local ok, layer = pcall(function() return m:call("getLayer", i - 1) end)
        if ok and layer then
            pcall(function() layer:call("set_MotionBankID", s.bank) end)
            pcall(function() layer:call("set_MotionID", s.mot) end)
        end
    end
end

local function freeze_start()
    find_player()
    if not state.motion then
        state.status = "no motion component"
        return
    end
    read_layers()
    state.snap_layers = {}
    for i, l in pairs(state.layer_now) do
        state.snap_layers[i] = { bank = l.bank, mot = l.mot }
    end
    -- capture base rotations & positions
    state.base = {}
    state.base_pos = {}
    for _, name in ipairs(state.joints) do
        local j = get_joint(name)
        if j then
            local ok, r = pcall(function() return j:call("get_LocalRotation") end)
            if ok and r then
                state.base[name] = { x = r.x, y = r.y, z = r.z, w = r.w }
            end
            local okp, p = pcall(function() return j:call("get_LocalPosition") end)
            if okp and p then
                state.base_pos[name] = { x = p.x, y = p.y, z = p.z }
            end
        end
    end
    state.freeze_on = true
    local n = 0
    for _ in pairs(state.base) do n = n + 1 end
    state.status = "frozen (" .. #state.snap_layers .. " layers, " .. n .. " joints captured)"
end

local function freeze_stop()
    state.freeze_on = false
    state.snap_layers = nil
    state.playing = false
    state.status = "unfrozen"
end

------------------------------------------------------
-- Pose application
------------------------------------------------------
local function set_joint_quat(name, q)
    local j = get_joint(name)
    if not j then return end
    pcall(function()
        local r = j:call("get_LocalRotation")
        r.x, r.y, r.z, r.w = q.x, q.y, q.z, q.w
        j:call("set_LocalRotation", r)
    end)
end

local function set_joint_pos(name, p)
    local j = get_joint(name)
    if not j then return end
    pcall(function()
        j:call("set_LocalPosition", Vector3f.new(p.x, p.y, p.z))
    end)
end

------------------------------------------------------
-- Blender animation playback
------------------------------------------------------
local ANIM_FILE = "DiveDodge/blender_anim.json"

local CONV_PRESETS = {
    { label = "identity",
      s  = { x = 0, y = 0, z = 0, w = 1 },
      pv = function(x, y, z) return x, y, z end },
    { label = "Z-up -> Y-up",
      s  = { x = -0.70710678, y = 0, z = 0, w = 0.70710678 },
      pv = function(x, y, z) return x, -z, y end },
    { label = "Y-up -> Z-up",
      s  = { x = 0.70710678, y = 0, z = 0, w = 0.70710678 },
      pv = function(x, y, z) return x, z, -y end },
}

local function conv_quat(q, preset)
    local s = preset.s
    local si = { x = -s.x, y = -s.y, z = -s.z, w = s.w }
    return qmul(qmul(s, q), si)
end

local function anim_load()
    local data = json.load_file(ANIM_FILE)
    if not data or not data.frames or #data.frames == 0 then
        state.status = "anim file missing/empty: " .. ANIM_FILE
        return false
    end
    -- normalize rot arrays -> tables
    for _, fr in ipairs(data.frames) do
        local rot = {}
        for name, q in pairs(fr.rot or {}) do
            rot[name] = { x = q[1], y = q[2], z = q[3], w = q[4] }
        end
        fr.rot = rot
    end
    state.anim = data
    state.anim_playing = false
    state.anim_t = 0.0
    -- ensure every animated bone is tracked so freeze captures its base
    local known = {}
    for _, n in ipairs(state.joints) do known[n] = true end
    local added = 0
    for name, _ in pairs(data.frames[1].rot or {}) do
        if not known[name] then
            known[name] = true
            table.insert(state.joints, name)
            state.offsets[name] = { rx = 0, ry = 0, rz = 0 }
            added = added + 1
        end
    end
    if added > 0 then state.joint_cache = {} end
    local dur = data.frames[#data.frames].t or 0
    state.status = string.format("anim loaded: %d frames, %.2fs, +%d bones",
        #data.frames, dur, added)
    return true
end

local function anim_sample(t)
    local fr = state.anim.frames
    local n = #fr
    if t <= fr[1].t then return fr[1], fr[1], 0 end
    if t >= fr[n].t then return fr[n], fr[n], 0 end
    for i = 1, n - 1 do
        if t >= fr[i].t and t <= fr[i + 1].t then
            local span = fr[i + 1].t - fr[i].t
            local f = span > 1e-6 and (t - fr[i].t) / span or 0
            return fr[i], fr[i + 1], f
        end
    end
    return fr[n], fr[n], 0
end

local function anim_tick(dt)
    local fr = state.anim.frames
    local dur = fr[#fr].t
    state.anim_t = state.anim_t + dt * state.anim_speed
    if state.anim_t >= dur then
        if state.anim_loop then
            state.anim_t = state.anim_t - dur
        else
            state.anim_t = dur
            state.anim_playing = false
            state.status = "anim finished"
        end
    end
    local a, b, f = anim_sample(state.anim_t)
    local preset = CONV_PRESETS[state.anim_conv] or CONV_PRESETS[1]
    for name, da in pairs(a.rot) do
        local db = b.rot[name]
        local base = state.base[name]
        if base and db then
            local d = qslerp(da, db, f)
            local dc = conv_quat(d, preset)
            local q
            if state.anim_order_pre then
                q = qmul(dc, base)
            else
                q = qmul(base, dc)
            end
            set_joint_quat(name, q)
        end
    end
    if state.anim_apply_pos then
        for name, pa in pairs(a.pos or {}) do
            local pb2 = b.pos and b.pos[name]
            local bp = state.base_pos[name]
            if bp and pb2 then
                local dx = pa[1] + (pb2[1] - pa[1]) * f
                local dy = pa[2] + (pb2[2] - pa[2]) * f
                local dz = pa[3] + (pb2[3] - pa[3]) * f
                local cx, cy, cz = preset.pv(dx, dy, dz)
                set_joint_pos(name, { x = bp.x + cx, y = bp.y + cy, z = bp.z + cz })
            end
        end
    end
end

local function apply_offset_pose()
    for _, name in ipairs(state.joints) do
        local b = state.base[name]
        if b then
            local o = state.offsets[name]
            local q
            if o.rx == 0 and o.ry == 0 and o.rz == 0 then
                q = b
            else
                q = qmul(euler_to_quat(o.rx, o.ry, o.rz), b)
            end
            set_joint_quat(name, q)
        end
    end
end

local function capture_keyframe(t)
    local pose = {}
    for _, name in ipairs(state.joints) do
        local j = get_joint(name)
        if j then
            local ok, r = pcall(function() return j:call("get_LocalRotation") end)
            if ok and r then
                pose[name] = { x = r.x, y = r.y, z = r.z, w = r.w }
            end
        end
    end
    -- replace existing kf at same t
    for i, kf in ipairs(state.kfs) do
        if math.abs(kf.t - t) < 0.01 then
            kf.pose = pose
            state.status = "keyframe @ " .. string.format("%.2f", t) .. " replaced"
            return
        end
    end
    table.insert(state.kfs, { t = t, pose = pose })
    table.sort(state.kfs, function(a, b) return a.t < b.t end)
    state.status = "keyframe @ " .. string.format("%.2f", t) .. " captured (" .. #state.kfs .. " total)"
end

local function capture_kf_from_offsets(t)
    local pose = {}
    for _, name in ipairs(state.joints) do
        local b = state.base[name]
        if b then
            local o = state.offsets[name]
            if o.rx == 0 and o.ry == 0 and o.rz == 0 then
                pose[name] = { x = b.x, y = b.y, z = b.z, w = b.w }
            else
                local q = qmul(euler_to_quat(o.rx, o.ry, o.rz), b)
                pose[name] = { x = q.x, y = q.y, z = q.z, w = q.w }
            end
        end
    end
    for i, kf in ipairs(state.kfs) do
        if math.abs(kf.t - t) < 0.01 then
            kf.pose = pose
            state.status = "keyframe @ " .. string.format("%.2f", t) .. " replaced"
            return
        end
    end
    table.insert(state.kfs, { t = t, pose = pose })
    table.sort(state.kfs, function(a, b) return a.t < b.t end)
    state.status = "keyframe @ " .. string.format("%.2f", t) .. " captured (" .. #state.kfs .. " total)"
end

local function apply_pose(pose)
    for name, q in pairs(pose) do
        set_joint_quat(name, q)
    end
end

local function sequence_duration()
    if #state.kfs == 0 then return 0 end
    return state.kfs[#state.kfs].t
end

local function sequence_tick(dt)
    if #state.kfs == 0 then state.playing = false return end
    state.play_t = state.play_t + dt
    local dur = sequence_duration()
    if state.play_t >= dur then
        if state.loop then
            state.play_t = state.play_t - dur
        else
            apply_pose(state.kfs[#state.kfs].pose)
            state.playing = false
            state.status = "sequence finished"
            return
        end
    end
    local a, b = state.kfs[1], state.kfs[#state.kfs]
    for i = 1, #state.kfs - 1 do
        if state.play_t >= state.kfs[i].t and state.play_t <= state.kfs[i + 1].t then
            a, b = state.kfs[i], state.kfs[i + 1]
            break
        end
    end
    local span = b.t - a.t
    local f = span > 1e-6 and (state.play_t - a.t) / span or 0
    local blended = {}
    for name, qa in pairs(a.pose) do
        local qb = b.pose[name]
        if qb then
            local q = qslerp(qa, qb, f)
            blended[name] = { x = q.x, y = q.y, z = q.z, w = q.w }
        end
    end
    apply_pose(blended)
end

local function pose_apply_pass(dt)
    if not state.freeze_on then return end
    apply_layer_lock()
    if state.anim_playing and state.anim then
        anim_tick(dt)
    elseif state.playing then
        sequence_tick(dt)
    else
        apply_offset_pose()
    end
end

------------------------------------------------------
-- Persistence
------------------------------------------------------
local function save_timeline()
    local data = {
        joints = state.joints,
        offsets = state.offsets,
        kfs = {},
    }
    for i, kf in ipairs(state.kfs) do
        data.kfs[i] = { t = kf.t, pose = kf.pose }
    end
    json.dump_file("DiveDodge/pose_timeline.json", data)
    state.status = "timeline saved (" .. #state.kfs .. " kfs)"
end

local function load_timeline()
    local data = json.load_file("DiveDodge/pose_timeline.json")
    if not data then
        state.status = "no saved timeline"
        return
    end
    state.joints = data.joints or state.joints
    state.offsets = {}
    for _, name in ipairs(state.joints) do
        local o = data.offsets and data.offsets[name]
        state.offsets[name] = o and { rx = o.rx or 0, ry = o.ry or 0, rz = o.rz or 0 }
            or { rx = 0, ry = 0, rz = 0 }
    end
    state.kfs = {}
    for _, kf in ipairs(data.kfs or {}) do
        table.insert(state.kfs, { t = kf.t or 0, pose = kf.pose or {} })
    end
    table.sort(state.kfs, function(a, b) return a.t < b.t end)
    state.joint_cache = {}
    state.status = "timeline loaded (" .. #state.kfs .. " kfs)"
end

------------------------------------------------------
-- Frame loops
------------------------------------------------------
local last_t = os.clock()

local function tick_core()
    if not state.enabled then return end
    local now = os.clock()
    local dt = now - last_t
    last_t = now
    if dt <= 0 or dt >= 1 then dt = 0.016 end
    if not find_player() then return end
    if not state.motion or not state.transform then return end
    if state.timing_mode == 2 then
        pose_apply_pass(dt)
    else
        read_layers()
    end
end

re.on_frame(function()
    pcall(tick_core)
end)

re.on_pre_application_entry("LateUpdateBehavior", function()
    if not state.enabled then return end
    if state.timing_mode ~= 1 then return end
    pcall(function()
        local dt = 0.016
        if not find_player() then return end
        if not state.motion or not state.transform then return end
        pose_apply_pass(dt)
    end)
end)

------------------------------------------------------
-- UI
------------------------------------------------------
local function slider_deg(label, v)
    local ok_c, changed, nv = pcall(imgui.slider_float, label, v, -180.0, 180.0, "%.1f")
    if ok_c and changed then return nv end
    return v
end

re.on_draw_ui(function()
    if not imgui.collapsing_header(PLUGIN_NAME) then return end
    pcall(function()
        local changed, val = imgui.checkbox("Enable", state.enabled)
        if changed then state.enabled = val end

        imgui.text("Player: " .. (state.player and state.player_name or "not found"))
        imgui.text(state.status)

        imgui.separator()
        if not state.freeze_on then
            if imgui.button("FREEZE (lock layers + capture base)") then
                freeze_start()
            end
        else
            imgui.text_colored("FROZEN", 0xFF00FF00)
            imgui.same_line()
            if imgui.button("Unfreeze") then freeze_stop() end
        end

        local changed_tm, v_tm = imgui.combo("Apply Timing", state.timing_mode - 1,
            "pre LateUpdateBehavior\0on_frame\0")
        if changed_tm then state.timing_mode = v_tm + 1 end

        imgui.separator()
        if imgui.tree_node("Pose Editor (euler offsets, deg)") then
            if not state.freeze_on then
                imgui.text_colored("freeze first, otherwise animation overwrites", 0xFF00A5FF)
            end
            for _, name in ipairs(state.joints) do
                local o = state.offsets[name]
                if not o then
                    o = { rx = 0, ry = 0, rz = 0 }
                    state.offsets[name] = o
                end
                local j = state.joint_cache[name]
                local found = (j ~= false and j ~= nil) and "" or "  [missing]"
                if imgui.tree_node(name .. found) then
                    o.rx = slider_deg("X##" .. name, o.rx)
                    o.ry = slider_deg("Y##" .. name, o.ry)
                    o.rz = slider_deg("Z##" .. name, o.rz)
                    if imgui.button("Reset##" .. name) then
                        o.rx, o.ry, o.rz = 0, 0, 0
                    end
                    imgui.tree_pop()
                end
            end
            imgui.tree_pop()
        end

        imgui.separator()
        if imgui.tree_node("Timeline") then
            local ok_c, changed_t, v_t = pcall(imgui.input_float, "Keyframe time (s)", state.ui_kf_t, 0.05)
            if ok_c and changed_t then state.ui_kf_t = math.max(0, v_t) end
            if imgui.button("Capture @t (current pose)") then
                capture_keyframe(state.ui_kf_t)
            end
            imgui.same_line()
            if imgui.button("Capture @t (from sliders)") then
                capture_kf_from_offsets(state.ui_kf_t)
            end
            imgui.same_line()
            if imgui.button("Capture @0") then
                capture_kf_from_offsets(0.0)
            end

            if #state.kfs > 0 then
                if not state.playing then
                    if imgui.button("Play") then
                        if state.freeze_on then
                            state.playing = true
                            state.play_t = 0.0
                        else
                            state.status = "freeze first"
                        end
                    end
                else
                    imgui.text_colored(string.format("PLAYING %.2f / %.2f",
                        state.play_t, sequence_duration()), 0xFF00FFFF)
                    imgui.same_line()
                    if imgui.button("Stop") then
                        state.playing = false
                    end
                end
                local changed_l, v_l = imgui.checkbox("Loop", state.loop)
                if changed_l then state.loop = v_l end
                if imgui.button("Clear all") then state.kfs = {} end
                for i, kf in ipairs(state.kfs) do
                    if i > 60 then imgui.text("... (more hidden)") break end
                    imgui.text(string.format("#%d  t=%.2f  %d joints", i, kf.t, (function()
                        local n = 0; for _ in pairs(kf.pose) do n = n + 1 end; return n
                    end)()))
                    imgui.same_line()
                    if imgui.button("GoTo##k" .. i) then
                        apply_pose(kf.pose)
                    end
                    imgui.same_line()
                    if imgui.button("Del##k" .. i) then
                        table.remove(state.kfs, i)
                        break
                    end
                end
            end
            imgui.tree_pop()
        end

        imgui.separator()
        if imgui.tree_node("Joint Manager") then
            state.ui_new_joint = state.ui_new_joint or ""
            local ok_c, changed_n, v_n = pcall(imgui.input_text, "Add joint by name", state.ui_new_joint)
            if ok_c and changed_n then state.ui_new_joint = v_n end
            if imgui.button("Add") and #state.ui_new_joint > 0 then
                local dup = false
                for _, n in ipairs(state.joints) do if n == state.ui_new_joint then dup = true end end
                if not dup then
                    table.insert(state.joints, state.ui_new_joint)
                    state.offsets[state.ui_new_joint] = { rx = 0, ry = 0, rz = 0 }
                    state.joint_cache = {}
                end
            end
            imgui.tree_pop()
        end

        imgui.separator()
        if imgui.tree_node("Animation Player (Blender export)") then
            if imgui.button("Load blender_anim.json") then
                anim_load()
            end
            if state.anim then
                local fr = state.anim.frames
                local dur = fr[#fr].t
                if not state.anim_playing then
                    if imgui.button("Play Anim") then
                        if state.freeze_on and state.base then
                            state.anim_playing = true
                            state.anim_t = 0.0
                            state.playing = false
                        else
                            state.status = "freeze first (captures base pose)"
                        end
                    end
                else
                    imgui.text_colored(string.format("PLAYING %.2f / %.2f",
                        state.anim_t, dur), 0xFF00FFFF)
                    imgui.same_line()
                    if imgui.button("Stop##anim") then
                        state.anim_playing = false
                    end
                end
                local cl, vl = imgui.checkbox("Loop##anim", state.anim_loop)
                if cl then state.anim_loop = vl end
                local cs, vs = imgui.slider_float("Speed##anim",
                    state.anim_speed, 0.1, 2.0, "%.2f")
                if cs then state.anim_speed = vs end
                local cc, vc = imgui.combo("Coord Conv", state.anim_conv - 1,
                    "identity\0Z-up -> Y-up\0Y-up -> Z-up\0")
                if cc then state.anim_conv = vc + 1 end
                local co, vo = imgui.checkbox("Pre-multiply order##anim",
                    state.anim_order_pre)
                if co then state.anim_order_pre = vo end
                local cp, vp = imgui.checkbox("Apply positions (root/Hip)##anim",
                    state.anim_apply_pos)
                if cp then state.anim_apply_pos = vp end
                local nb = 0
                for _ in pairs(fr[1].rot or {}) do nb = nb + 1 end
                imgui.text(string.format("%d frames, %d bones, %.2fs",
                    #fr, nb, dur))
                imgui.text("Blender frame 0 should match the FREEZE pose")
            end
            imgui.tree_pop()
        end

        imgui.separator()
        if imgui.tree_node("Persistence") then
            if imgui.button("Save timeline") then save_timeline() end
            imgui.same_line()
            if imgui.button("Load timeline") then load_timeline() end
            imgui.tree_pop()
        end
    end)
end)

log.info("[DivePose] Loaded.")
