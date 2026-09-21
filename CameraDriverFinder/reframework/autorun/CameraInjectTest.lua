-- CameraInjectTest.lua  v1
-- 注入实验: hook app.CameraBlender:applyCamera 的 pre, 在它读取 _CameraPosition 之前改写,
-- 验证 _CameraPosition 是否就是被施加到相机的源数据, 并拿到精确注入点.
--
-- 结论判读:
--   - Offset 模式下相机明显错位/漂移 => _CameraPosition 是源, applyCamera 读它, 注入点有效
--   - 相机无反应 => set_field 没写进去, 或 applyCamera 不读这个字段(走别的源)

local _blender_td = sdk.find_type_definition("app.CameraBlender")

local cfg = {
    enabled = false,
    injection_point = "lock_scene",   -- "lock_scene"(推荐,不抖) / "apply_post" / "late_post" / "on_frame"
    write_blender_field = false,    -- 写 _CameraPosition (已证无效, 默认关)
    mode = "offset",          -- "offset" or "freeze"
    offset_x = 0.0,
    offset_y = 2.0,           -- 默认抬高 2 米, 肉眼可辨
    offset_z = 0.0,
    also_rotate = false,
    rot_offset_x = 0.0,       -- 欧拉角(度)
    rot_offset_y = 0.0,
    rot_offset_z = 0.0,
    freeze_pos = nil,         -- {x,y,z} freeze 模式目标
    freeze_rot = nil,         -- {x,y,z,w}
}

local _stats = { inject_count = 0, write_ok = 0, write_fail = 0,
                 readback_match = 0, readback_mismatch = 0,
                 last_in = nil, last_out = nil, last_readback = nil,
                 tf_count = 0, tf_write_ok = 0, tf_write_fail = 0,
                 tf_readback_match = 0, tf_readback_mismatch = 0,
                 last_tf_in = nil, last_tf_out = nil, last_tf_readback = nil }
local _apply_method = nil

------------------------------------------------------
-- 场景/对象访问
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

local _blender_ref
local function get_blender()
    if _blender_ref then
        local ok = pcall(function() return _blender_ref:get_field("_CameraPosition") end)
        if ok then return _blender_ref end
        _blender_ref = nil
    end
    local scene = get_scene()
    local player = find_player(scene)
    if not player then return nil end
    local ok_pcs, pcs = pcall(player.call, player, "getComponent(System.Type)", sdk.typeof("app.PlayerCameraPositionSetting"))
    if not ok_pcs or not pcs then return nil end
    local ok_b, b = pcall(pcs.get_field, pcs, "_CameraBlender")
    if ok_b and b then _blender_ref = b; return b end
    return nil
end

------------------------------------------------------
-- 数学
------------------------------------------------------
local function euler_deg_to_quat(rx, ry, rz)
    local cx = math.cos(math.rad(rx) * 0.5); local sx = math.sin(math.rad(rx) * 0.5)
    local cy = math.cos(math.rad(ry) * 0.5); local sy = math.sin(math.rad(ry) * 0.5)
    local cz = math.cos(math.rad(rz) * 0.5); local sz = math.sin(math.rad(rz) * 0.5)
    return {
        w = cx * cy * cz + sx * sy * sz,
        x = sx * cy * cz - cx * sy * sz,
        y = cx * sy * cz + sx * cy * sz,
        z = cx * cy * sz - sx * sy * cz,
    }
end

------------------------------------------------------
-- 相机 Transform 访问
------------------------------------------------------
local _cam_go, _cam_tform
local function get_camera_go()
    if _cam_go then
        local ok = pcall(function() return _cam_go:get_Name() end)
        if not ok then _cam_go = nil; _cam_tform = nil end
    end
    if not _cam_go then
        local cam = sdk.get_primary_camera()
        if not cam then return nil end
        _cam_go = cam:call("get_GameObject")
    end
    return _cam_go
end

local function get_camera_transform()
    local go = get_camera_go()
    if not go then return nil end
    if _cam_tform then
        local ok = pcall(function() return _cam_tform:get_Position() end)
        if ok then return _cam_tform end
        _cam_tform = nil
    end
    local ok, t = pcall(go.call, go, "get_Transform")
    if ok and t then _cam_tform = t; return t end
    return nil
end

------------------------------------------------------
-- 写入 _CameraPosition / _CameraRotation
-- 值类型字段 set_field 不可靠 => 用内存直写 (按字段偏移 write_float)
------------------------------------------------------
local _off_pos, _off_rot
local function resolve_offsets()
    if _off_pos then return true end
    if not _blender_td then return false end
    local ok_fp, fp = pcall(_blender_td.get_field, _blender_td, "_CameraPosition")
    local ok_fr, fr = pcall(_blender_td.get_field, _blender_td, "_CameraRotation")
    if not ok_fp or not fp or not ok_fr or not fr then return false end
    local ok_op, op = pcall(fp.get_offset_from_base, fp)
    local ok_or, orn = pcall(fr.get_offset_from_base, fr)
    if not ok_op or not op or not ok_or or not orn then return false end
    _off_pos, _off_rot = op, orn
    return true
end

local function write_position(b, x, y, z)
    if resolve_offsets() then
        local ok1 = pcall(b.write_float, b, _off_pos, x)
        local ok2 = pcall(b.write_float, b, _off_pos + 4, y)
        local ok3 = pcall(b.write_float, b, _off_pos + 8, z)
        return ok1 and ok2 and ok3
    end
    if Vector3f and Vector3f.new then
        return (pcall(b.set_field, b, "_CameraPosition", Vector3f.new(x, y, z)))
    end
    return false
end

local function write_rotation(b, x, y, z, w)
    if resolve_offsets() then
        local ok1 = pcall(b.write_float, b, _off_rot, x)
        local ok2 = pcall(b.write_float, b, _off_rot + 4, y)
        local ok3 = pcall(b.write_float, b, _off_rot + 8, z)
        local ok4 = pcall(b.write_float, b, _off_rot + 12, w)
        return ok1 and ok2 and ok3 and ok4
    end
    if Vector4f and Vector4f.new then
        return (pcall(b.set_field, b, "_CameraRotation", Vector4f.new(x, y, z, w)))
    end
    return false
end

local function read_vec3(b, name)
    local ok, v = pcall(b.get_field, b, name)
    if ok and v then
        local ok2, x, y, z = pcall(function() return v.x, v.y, v.z end)
        if ok2 then return { x = x, y = y, z = z } end
    end
    return nil
end

local function read_quat(b, name)
    local ok, v = pcall(b.get_field, b, name)
    if ok and v then
        local ok2, x, y, z, w = pcall(function() return v.x, v.y, v.z, v.w end)
        if ok2 then return { x = x, y = y, z = z, w = w } end
    end
    return nil
end

------------------------------------------------------
-- 找 applyCamera 并 hook
------------------------------------------------------
local function find_apply_method()
    if not _blender_td then return nil end
    for _, m in ipairs(_blender_td:get_methods()) do
        local ok, n = pcall(m.get_name, m)
        if ok and n == "applyCamera" then return m end
    end
    return nil
end

local function install_hook()
    if not _apply_method then return false end
    local ok, _ = pcall(sdk.hook, _apply_method,
        function(args)
            if not cfg.enabled or not cfg.write_blender_field then return end
            local b = get_blender()
            if not b then return end
            _stats.inject_count = _stats.inject_count + 1

            local cur_pos = read_vec3(b, "_CameraPosition")
            local cur_rot = read_quat(b, "_CameraRotation")
            _stats.last_in = cur_pos

            local target_pos
            if cfg.mode == "freeze" and cfg.freeze_pos then
                target_pos = cfg.freeze_pos
            else
                -- offset 模式: 在游戏算出的位置上加偏移
                target_pos = {
                    x = (cur_pos and cur_pos.x or 0) + cfg.offset_x,
                    y = (cur_pos and cur_pos.y or 0) + cfg.offset_y,
                    z = (cur_pos and cur_pos.z or 0) + cfg.offset_z,
                }
            end

            local pos_ok = write_position(b, target_pos.x, target_pos.y, target_pos.z)
            if pos_ok then _stats.write_ok = _stats.write_ok + 1 else _stats.write_fail = _stats.write_fail + 1 end

            -- 回读验证: 值是否真的写进去了
            _stats.last_readback = read_vec3(b, "_CameraPosition")
            if _stats.last_readback then
                local dx = math.abs(_stats.last_readback.x - target_pos.x)
                local dy = math.abs(_stats.last_readback.y - target_pos.y)
                local dz = math.abs(_stats.last_readback.z - target_pos.z)
                if dx < 0.001 and dy < 0.001 and dz < 0.001 then
                    _stats.readback_match = _stats.readback_match + 1
                else
                    _stats.readback_mismatch = _stats.readback_mismatch + 1
                end
            end

            if cfg.also_rotate then
                local base = (cfg.mode == "freeze" and cfg.freeze_rot) and cfg.freeze_rot or cur_rot
                if base then
                    local drot = euler_deg_to_quat(cfg.rot_offset_x, cfg.rot_offset_y, cfg.rot_offset_z)
                    -- q_new = drot * base
                    local q = {
                        w = drot.w * base.w - drot.x * base.x - drot.y * base.y - drot.z * base.z,
                        x = drot.w * base.x + drot.x * base.w + drot.y * base.z - drot.z * base.y,
                        y = drot.w * base.y - drot.x * base.z + drot.y * base.w + drot.z * base.x,
                        z = drot.w * base.z + drot.x * base.y - drot.y * base.x + drot.z * base.w,
                    }
                    write_rotation(b, q.x, q.y, q.z, q.w)
                end
            end

            _stats.last_out = target_pos
        end,
        function(r)
            -- POST: 直接覆盖相机 Transform (仅当注入点选 apply_post)
            if not cfg.enabled or cfg.injection_point ~= "apply_post" then return r end
            local t = get_camera_transform()
            if not t then return r end
            _stats.tf_count = _stats.tf_count + 1
            local okp, p = pcall(t.call, t, "get_Position")
            local cur
            if okp and p then cur = { x = p.x, y = p.y, z = p.z } end
            _stats.last_tf_in = cur
            if not cur then return r end
            local target = { x = cur.x + cfg.offset_x, y = cur.y + cfg.offset_y, z = cur.z + cfg.offset_z }
            local wok = false
            if Vector3f and Vector3f.new then
                wok = pcall(t.call, t, "set_Position", Vector3f.new(target.x, target.y, target.z))
            end
            if wok then _stats.tf_write_ok = _stats.tf_write_ok + 1 else _stats.tf_write_fail = _stats.tf_write_fail + 1 end
            local okp2, p2 = pcall(t.call, t, "get_Position")
            if okp2 and p2 then
                _stats.last_tf_readback = { x = p2.x, y = p2.y, z = p2.z }
                local dx = math.abs(p2.x - target.x)
                local dy = math.abs(p2.y - target.y)
                local dz = math.abs(p2.z - target.z)
                if dx < 0.001 and dy < 0.001 and dz < 0.001 then
                    _stats.tf_readback_match = _stats.tf_readback_match + 1
                else
                    _stats.tf_readback_mismatch = _stats.tf_readback_mismatch + 1
                end
            end
            _stats.last_tf_out = target
            return r
        end)
    return ok
end

_apply_method = find_apply_method()
if _apply_method then install_hook() end

------------------------------------------------------
-- lateUpdate POST 注入点 (比 applyCamera POST 更晚, 通常不抖)
------------------------------------------------------
local function find_blender_method(name)
    if not _blender_td then return nil end
    for _, m in ipairs(_blender_td:get_methods()) do
        local ok, n = pcall(m.get_name, m)
        if ok and n == name then return m end
    end
    return nil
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

local function do_transform_override()
    local t = get_camera_transform()
    if not t then return end
    _stats.tf_count = _stats.tf_count + 1
    local cur
    if cfg.mode == "pin" then
        -- 切断反馈: 不读相机自身位置, 用玩家位置作基准
        cur = get_player_pos()
    elseif cfg.mode == "additive" then
        -- 叠加: 基准读游戏算出的 _CameraPosition (跟随逻辑, 不读我们写的 Transform)
        local b = get_blender()
        cur = b and read_vec3(b, "_CameraPosition")
    else
        local okp, p = pcall(t.call, t, "get_Position")
        if not okp or not p then return end
        cur = { x = p.x, y = p.y, z = p.z }
    end
    _stats.last_tf_in = cur
    if not cur then return end
    local target = { x = cur.x + cfg.offset_x, y = cur.y + cfg.offset_y, z = cur.z + cfg.offset_z }
    local wok = false
    if Vector3f and Vector3f.new then
        wok = pcall(t.call, t, "set_Position", Vector3f.new(target.x, target.y, target.z))
    end
    if wok then _stats.tf_write_ok = _stats.tf_write_ok + 1 else _stats.tf_write_fail = _stats.tf_write_fail + 1 end
    local okp2, p2 = pcall(t.call, t, "get_Position")
    if okp2 and p2 then
        _stats.last_tf_readback = { x = p2.x, y = p2.y, z = p2.z }
        if math.abs(p2.x - target.x) < 0.001 and math.abs(p2.y - target.y) < 0.001 and math.abs(p2.z - target.z) < 0.001 then
            _stats.tf_readback_match = _stats.tf_readback_match + 1
        else
            _stats.tf_readback_mismatch = _stats.tf_readback_mismatch + 1
        end
    end
    _stats.last_tf_out = target
end

local _late_method = find_blender_method("lateUpdate")
if _late_method then
    pcall(sdk.hook, _late_method,
        function(args) end,
        function(r)
            if cfg.enabled and cfg.injection_point == "late_post" then
                pcall(do_transform_override)
            end
            return r
        end)
end

------------------------------------------------------
-- 最新写法: 读 pos + offset 再 set_Position (IronSights 同款, 简单稳定)
local function do_latest_offset()
    local t = get_camera_transform()
    if not t then return end
    _stats.tf_count = _stats.tf_count + 1
    local okp, p = pcall(t.call, t, "get_Position")
    if not okp or not p then return end
    local cur = { x = p.x, y = p.y, z = p.z }
    _stats.last_tf_in = cur
    local target = { x = cur.x + cfg.offset_x, y = cur.y + cfg.offset_y, z = cur.z + cfg.offset_z }
    local wok = false
    if Vector3f and Vector3f.new then
        wok = pcall(t.call, t, "set_Position", Vector3f.new(target.x, target.y, target.z))
    end
    if wok then _stats.tf_write_ok = _stats.tf_write_ok + 1 else _stats.tf_write_fail = _stats.tf_write_fail + 1 end
    local okp2, p2 = pcall(t.call, t, "get_Position")
    if okp2 and p2 then
        _stats.last_tf_readback = { x = p2.x, y = p2.y, z = p2.z }
        if math.abs(p2.x - target.x) < 0.001 and math.abs(p2.y - target.y) < 0.001 and math.abs(p2.z - target.z) < 0.001 then
            _stats.tf_readback_match = _stats.tf_readback_match + 1
        else
            _stats.tf_readback_mismatch = _stats.tf_readback_mismatch + 1
        end
    end
    _stats.last_tf_out = target
end

-- on_frame 注入点 (渲染后, 对当前帧无效; 仅作对比)
re.on_frame(function()
    if not cfg.enabled or cfg.injection_point ~= "on_frame" then return end
    pcall(do_latest_offset)
end)

-- LockScene 注入点 (IronSights 用的; 所有相机更新后, 渲染锁定前 = 最后时机, 不抖)
re.on_pre_application_entry("LockScene", function()
    if not cfg.enabled or cfg.injection_point ~= "lock_scene" then return end
    pcall(do_latest_offset)
end)

------------------------------------------------------
-- UI
------------------------------------------------------
local function v3s(v) if not v then return "(nil)" end return string.format("(%.3f, %.3f, %.3f)", v.x, v.y, v.z) end
local function q4s(v) if not v then return "(nil)" end return string.format("(%.3f, %.3f, %.3f, %.3f)", v.x, v.y, v.z, v.w) end

local function draw_body()
    imgui.text("applyCamera: " .. (_apply_method and "found, hook installed" or "NOT FOUND"))
    local c1, v1 = imgui.checkbox("Enable injection", cfg.enabled)
    if c1 then cfg.enabled = v1 end
    imgui.text("Injection point (选 lock_scene 通常不抖):")
    if imgui.button(cfg.injection_point == "lock_scene" and "[* LockScene *]" or " LockScene ") then cfg.injection_point = "lock_scene" end
    imgui.same_line()
    if imgui.button(cfg.injection_point == "apply_post" and "[* applyCamera POST *]" or " applyCamera POST ") then cfg.injection_point = "apply_post" end
    imgui.same_line()
    if imgui.button(cfg.injection_point == "late_post" and "[* lateUpdate POST *]" or " lateUpdate POST ") then cfg.injection_point = "late_post" end
    imgui.same_line()
    if imgui.button(cfg.injection_point == "on_frame" and "[* on_frame *]" or " on_frame ") then cfg.injection_point = "on_frame" end
    local cw, vw = imgui.checkbox("Also write _CameraPosition field (无效, 参考)", cfg.write_blender_field)
    if cw then cfg.write_blender_field = vw end

    imgui.separator()
    imgui.text("Mode:")
    if imgui.button(cfg.mode == "offset" and "[* Offset *]" or "  Offset  ") then cfg.mode = "offset" end
    imgui.same_line()
    if imgui.button(cfg.mode == "freeze" and "[* Freeze *]" or "  Freeze  ") then cfg.mode = "freeze" end
    imgui.same_line()
    if imgui.button(cfg.mode == "pin" and "[* Pin(player) *]" or "  Pin(player)  ") then cfg.mode = "pin" end
    imgui.same_line()
    if imgui.button(cfg.mode == "additive" and "[* Additive *]" or "  Additive  ") then cfg.mode = "additive" end

    if cfg.mode ~= "freeze" then
        local dx, vx = imgui.slider_float("Offset X", cfg.offset_x, -10.0, 10.0, "%.2f")
        if dx then cfg.offset_x = vx end
        local dy, vy = imgui.slider_float("Offset Y", cfg.offset_y, -10.0, 10.0, "%.2f")
        if dy then cfg.offset_y = vy end
        local dz, vz = imgui.slider_float("Offset Z", cfg.offset_z, -10.0, 10.0, "%.2f")
        if dz then cfg.offset_z = vz end
        if cfg.mode == "pin" then
            imgui.text("Pin: 相机 = 玩家位置 + offset. 稳定不抖 => 反馈假设成立")
        elseif cfg.mode == "additive" then
            imgui.text("Additive: 相机 = _CameraPosition + offset. 稳定+保留跟随 => 可做叠加 mod")
        else
            imgui.text("(Offset: 相机 = 当前相机位置 + offset. 抖 = 反馈)")
        end
    else
        imgui.text("Frozen target: " .. v3s(cfg.freeze_pos))
        if imgui.button("Capture current _CameraPosition") then
            local b = get_blender()
            if b then
                cfg.freeze_pos = read_vec3(b, "_CameraPosition")
                cfg.freeze_rot = read_quat(b, "_CameraRotation")
            end
        end
        imgui.same_line()
        if imgui.button("Clear") then cfg.freeze_pos = nil; cfg.freeze_rot = nil end
    end

    local cr, vr = imgui.checkbox("Also rotate", cfg.also_rotate)
    if cr then cfg.also_rotate = vr end
    if cfg.also_rotate then
        local rx, vx = imgui.slider_float("Rot Offset Pitch", cfg.rot_offset_x, -180, 180, "%.1f")
        if rx then cfg.rot_offset_x = vx end
        local ry, vy = imgui.slider_float("Rot Offset Yaw",   cfg.rot_offset_y, -180, 180, "%.1f")
        if ry then cfg.rot_offset_y = vy end
        local rz, vz = imgui.slider_float("Rot Offset Roll",  cfg.rot_offset_z, -180, 180, "%.1f")
        if rz then cfg.rot_offset_z = vz end
    end

    imgui.separator()
    imgui.text("-- blender _CameraPosition (已证不生效, 仅参考) --")
    imgui.text(string.format("inject: %d | write ok: %d fail: %d", _stats.inject_count, _stats.write_ok, _stats.write_fail))
    imgui.text(string.format("readback match: %d | mismatch: %d", _stats.readback_match, _stats.readback_mismatch))

    imgui.separator()
    imgui.text("-- Transform 直写 (主实验) --")
    imgui.text(string.format("tf calls: %d | write ok: %d fail: %d", _stats.tf_count, _stats.tf_write_ok, _stats.tf_write_fail))
    imgui.text(string.format("tf readback match: %d | mismatch: %d", _stats.tf_readback_match, _stats.tf_readback_mismatch))
    imgui.text("tf in : " .. v3s(_stats.last_tf_in))
    imgui.text("tf out: " .. v3s(_stats.last_tf_out))
    imgui.text("tf rdb: " .. v3s(_stats.last_tf_readback))

    imgui.separator()
    imgui.text("判读:")
    imgui.text(" - tf mismatch>0 => set_Position 调用失败/没写进去")
    imgui.text(" - tf match 但相机不动 => 相机在 applyCamera 之后还被重写, 需更晚的注入点")
    imgui.text(" - 相机跟着偏移 => 成功! Transform 层可控")
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Camera Inject Test") then return end
    local ok, err = pcall(draw_body)
    if not ok then
        imgui.text_colored("UI ERROR: " .. tostring(err), 0xFF0000FF)
    end
end)

log.info("[Camera Inject Test] Loaded. applyCamera=" .. (_apply_method and "found" or "NOT FOUND"))
