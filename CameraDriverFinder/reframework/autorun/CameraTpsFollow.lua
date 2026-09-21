-- CameraTpsFollow.lua  v2
-- 稳定 TPS 跟随, 取景用"捕获的游戏数据", 用户只调额外偏移.
--
-- 原理:
--   捕获一次: local_offset = inverse(cam_rot) * (cam_pos - player_pos)   (相机本地空间的游戏取景)
--   每帧    : cam_pos = player_pos + cam_rot * local_offset + extra_offset
--   基准全是外部(玩家位置 + 相机旋转=鼠标驱动) => 不抖.
--   取景向量来自游戏(一次捕获) => 不用手调 distance/height.

local CONFIG_FILE = "CamDriverFind/tps_follow.json"

local cfg = {
    enabled = false,
    mode = "capture",        -- "capture" (用捕获的游戏取景) 或 "manual" (手调)
    -- capture 模式
    captured_offset = nil,   -- {x,y,z} 相机本地空间
    auto_recapture = false,  -- 每帧重新捕获(跟踪游戏取景变化, 但读相机位置=>可能轻微反馈; 默认关)
    -- manual 模式
    distance = 2.5,
    height = 0.5,
    target_height = 1.5,
    use_pitch = true,
    -- 共同
    extra_x = 0.0,
    extra_y = 0.0,
    extra_z = 0.0,
    follow_player = true,
    fixed_target = nil,
}

local _stats = { writes = 0, last_cam_pos = nil }

------------------------------------------------------
-- 配置
------------------------------------------------------
local function load_cfg()
    local data = json.load_file(CONFIG_FILE)
    if data then
        for k, v in pairs(data) do if cfg[k] ~= nil and type(v) == type(cfg[k]) then cfg[k] = v end end
    end
end
local function save_cfg() json.dump_file(CONFIG_FILE, cfg) end
load_cfg()

------------------------------------------------------
-- 场景/对象
------------------------------------------------------
local function get_scene()
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    return sdk.call_native_func(sm, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
end

local function find_player(scene)
    if not scene then return nil end
    local p = scene:call("findGameObject(System.String)", "Player")
    if not p then
        for _, name in ipairs({ "cp_A000", "cp_A100", "cp_A110" }) do
            p = scene:call("findGameObject(System.String)", name)
            if p then break end
        end
    end
    return p
end

local function get_player_pos()
    local scene = get_scene()
    local player = find_player(scene)
    if not player then return nil end
    local ok_t, t = pcall(player.call, player, "get_Transform")
    if not ok_t or not t then return nil end
    local ok_p, p = pcall(t.call, t, "get_Position")
    if ok_p and p then return { x = p.x, y = p.y, z = p.z } end
    return nil
end

local _cam_go, _cam_tform
local function get_camera_transform()
    if _cam_go then
        local ok = pcall(function() return _cam_go:get_Name() end)
        if not ok then _cam_go = nil; _cam_tform = nil end
    end
    if not _cam_go then
        local cam = sdk.get_primary_camera()
        if not cam then return nil end
        _cam_go = cam:call("get_GameObject")
    end
    if not _cam_go then return nil end
    if _cam_tform then
        local ok = pcall(function() return _cam_tform:get_Position() end)
        if ok then return _cam_tform end
        _cam_tform = nil
    end
    local ok, t = pcall(_cam_go.call, _cam_go, "get_Transform")
    if ok and t then _cam_tform = t; return t end
    return nil
end

local function get_camera_pos()
    local t = get_camera_transform()
    if not t then return nil end
    local ok, p = pcall(t.call, t, "get_Position")
    if ok and p then return { x = p.x, y = p.y, z = p.z } end
    return nil
end

local function get_camera_rotation()
    local t = get_camera_transform()
    if not t then return nil end
    local ok, r = pcall(t.call, t, "get_Rotation")
    if ok and r then
        local ok2, x, y, z, w = pcall(function() return r.x, r.y, r.z, r.w end)
        if ok2 then return { x = x, y = y, z = z, w = w } end
    end
    return nil
end

------------------------------------------------------
-- 数学
------------------------------------------------------
local function quat_mul_vec3(q, v)
    local qvx, qvy, qvz = q.x, q.y, q.z
    local uvx = qvy * v.z - qvz * v.y
    local uvy = qvz * v.x - qvx * v.z
    local uvz = qvx * v.y - qvy * v.x
    local uuvx = qvy * uvz - qvz * uvy
    local uuvy = qvz * uvx - qvx * uvz
    local uuvz = qvx * uvy - qvy * uvx
    return {
        x = v.x + (uvx * q.w + uuvx) * 2.0,
        y = v.y + (uvy * q.w + uuvy) * 2.0,
        z = v.z + (uvz * q.w + uuvz) * 2.0,
    }
end
local function quat_inv_mul_vec3(q, v)
    return quat_mul_vec3({ x = -q.x, y = -q.y, z = -q.z, w = q.w }, v)
end
local function vlen(x, y, z) return math.sqrt(x * x + y * y + z * z) end

------------------------------------------------------
-- 捕获游戏取景
------------------------------------------------------
local function capture_framing()
    local pp = get_player_pos()
    local cp = get_camera_pos()
    local rot = get_camera_rotation()
    if not pp or not cp or not rot then return false end
    local delta = { x = cp.x - pp.x, y = cp.y - pp.y, z = cp.z - pp.z }
    cfg.captured_offset = quat_inv_mul_vec3(rot, delta)
    return true
end

------------------------------------------------------
-- 核心
------------------------------------------------------
local function apply_follow()
    local t = get_camera_transform()
    if not t then return end
    local rot = get_camera_rotation()
    if not rot then return end

    -- auto-recapture: 跟踪游戏取景变化(会读相机位置, 可能轻微反馈)
    if cfg.mode == "capture" and cfg.auto_recapture then pcall(capture_framing) end

    -- 目标点
    local target
    if cfg.follow_player then
        local pp = get_player_pos()
        if not pp then return end
        target = pp
    else
        target = cfg.fixed_target
        if not target then return end
    end

    local cam_pos
    if cfg.mode == "capture" then
        if not cfg.captured_offset then return end
        local world = quat_mul_vec3(rot, cfg.captured_offset)
        cam_pos = { x = target.x + world.x + cfg.extra_x,
                    y = target.y + world.y + cfg.extra_y,
                    z = target.z + world.z + cfg.extra_z }
    else
        -- manual
        local pp = get_player_pos()
        if not pp then return end
        local tgt = { x = pp.x, y = pp.y + cfg.target_height, z = pp.z }
        local fwd = quat_mul_vec3(rot, { x = 0, y = 0, z = -1 })
        if not cfg.use_pitch then
            local hl = vlen(fwd.x, 0, fwd.z)
            if hl > 0.0001 then fwd.x = fwd.x / hl; fwd.z = fwd.z / hl; fwd.y = 0 end
        end
        cam_pos = { x = tgt.x - fwd.x * cfg.distance + cfg.extra_x,
                    y = tgt.y - fwd.y * cfg.distance + cfg.height + cfg.extra_y,
                    z = tgt.z - fwd.z * cfg.distance + cfg.extra_z }
    end

    if Vector3f and Vector3f.new then
        pcall(t.call, t, "set_Position", Vector3f.new(cam_pos.x, cam_pos.y, cam_pos.z))
        _stats.writes = _stats.writes + 1
        _stats.last_cam_pos = cam_pos
    end
end

------------------------------------------------------
-- hook CameraBlender.lateUpdate POST
------------------------------------------------------
local _late_method = nil
local _blender_td = sdk.find_type_definition("app.CameraBlender")
if _blender_td then
    for _, m in ipairs(_blender_td:get_methods()) do
        local ok, n = pcall(m.get_name, m)
        if ok and n == "lateUpdate" then _late_method = m; break end
    end
end
if _late_method then
    pcall(sdk.hook, _late_method,
        function(args) end,
        function(r)
            if cfg.enabled then pcall(apply_follow) end
            return r
        end)
end

------------------------------------------------------
-- UI
------------------------------------------------------
local function v3s(v) if not v then return "(nil)" end return string.format("(%.3f, %.3f, %.3f)", v.x, v.y, v.z) end

local function draw_body()
    imgui.text("lateUpdate hook: " .. (_late_method and "installed" or "NOT FOUND"))
    local c1, v1 = imgui.checkbox("Enable", cfg.enabled)
    if c1 then
        cfg.enabled = v1
        if v1 and cfg.mode == "capture" and not cfg.captured_offset then pcall(capture_framing) end
    end

    imgui.separator()
    imgui.text("Mode:")
    if imgui.button(cfg.mode == "capture" and "[* Capture (游戏取景) *]" or " Capture ") then cfg.mode = "capture" end
    imgui.same_line()
    if imgui.button(cfg.mode == "manual" and "[* Manual *]" or " Manual ") then cfg.mode = "manual" end

    if cfg.mode == "capture" then
        imgui.text("captured local offset: " .. v3s(cfg.captured_offset))
        if imgui.button("Capture game framing") then pcall(capture_framing); save_cfg() end
        imgui.same_line()
        local ar, var = imgui.checkbox("Auto re-capture (跟踪游戏取景变化)", cfg.auto_recapture)
        if ar then cfg.auto_recapture = var end
        imgui.text("(Enable 时若未捕获会自动捕获一次. 转视角/瞄准后想刷新就再点 Capture.)")
    else
        imgui.text("Manual framing:")
        local dd, vd = imgui.slider_float("Distance", cfg.distance, 0.0, 10.0, "%.2f")
        if dd then cfg.distance = vd end
        local dh, vh = imgui.slider_float("Height", cfg.height, -3.0, 5.0, "%.2f")
        if dh then cfg.height = vh end
        local dt, vt = imgui.slider_float("Target height", cfg.target_height, 0.0, 3.0, "%.2f")
        if dt then cfg.target_height = vt end
        local cp, vp = imgui.checkbox("Use pitch", cfg.use_pitch)
        if cp then cfg.use_pitch = vp end
    end

    imgui.separator()
    imgui.text("Extra offset (你的额外偏移):")
    local ex, vx = imgui.slider_float("Extra X", cfg.extra_x, -5, 5, "%.2f")
    if ex then cfg.extra_x = vx end
    local ey, vy = imgui.slider_float("Extra Y", cfg.extra_y, -5, 5, "%.2f")
    if ey then cfg.extra_y = vy end
    local ez, vz = imgui.slider_float("Extra Z", cfg.extra_z, -5, 5, "%.2f")
    if ez then cfg.extra_z = vz end

    imgui.separator()
    local cf, vf = imgui.checkbox("Follow player", cfg.follow_player)
    if cf then cfg.follow_player = vf end
    if not cfg.follow_player then
        if imgui.button("Capture current player pos as fixed target") then
            local pp = get_player_pos()
            if pp then cfg.fixed_target = pp end
        end
        imgui.text("fixed target: " .. v3s(cfg.fixed_target))
    end

    imgui.separator()
    if imgui.button("Save config") then save_cfg() end
    imgui.text(string.format("writes: %d | last cam_pos: %s", _stats.writes, v3s(_stats.last_cam_pos)))
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Camera TPS Follow") then return end
    local ok, err = pcall(draw_body)
    if not ok then
        imgui.text_colored("UI ERROR: " .. tostring(err), 0xFF0000FF)
    end
end)

log.info("[Camera TPS Follow v2] Loaded. lateUpdate=" .. (_late_method and "found" or "NOT FOUND"))
