-- CameraDriverFinder.lua  v1
-- 定位 RE9 中驱动主相机位置的组件 (Locate which component drives the primary camera)
--
-- 策略 (Strategy):
--   1. 取 sdk.get_primary_camera() -> GameObject
--   2. 枚举相机 GO 自身组件 / 父级链组件 / Player 上相机相关组件
--   3. 实时显示每个字段值，字段变化时高亮 —— 转动相机时跟着跳的字段即驱动源
--   4. 相机 Position/Rotation/FOV 实时显示并标记变化
--   5. 一键快照到 JSON
--
-- 输出目录: reframework/data/CamDriverFind/

local OUTPUT_DIR = "CamDriverFind/"

local cfg = {
    enabled = true,
    highlight_seconds = 0.5,   -- 字段变化后保持高亮的秒数
    parent_depth = 3,          -- 向上检查父级的层数
    filter = "",               -- 组件/字段名过滤子串 (留空=全部)
    only_changed = false,      -- 仅显示近期变化过的字段
    snapshot_count = 0,
}

------------------------------------------------------
-- 缓存 (Cache)
------------------------------------------------------
local _cam_go_ref = nil       -- 相机 GameObject
local _cam_tform_ref = nil    -- 相机 Transform
local _fov_accessor = nil     -- FOV 反射访问器缓存

-- 字段变化记录:  key(path) -> { str = 上次序列化值, t = 变化时间 }
local _change_cache = {}

------------------------------------------------------
-- 场景/对象访问 (Scene access)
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

local function get_camera_go()
    -- 校验缓存有效性
    if _cam_go_ref then
        local ok = pcall(function() return _cam_go_ref:get_Name() end)
        if not ok then _cam_go_ref = nil; _cam_tform_ref = nil; _fov_accessor = nil end
    end
    if not _cam_go_ref then
        local cam = sdk.get_primary_camera()
        if not cam then return nil end
        _cam_go_ref = cam:call("get_GameObject")
    end
    return _cam_go_ref
end

local function get_camera_transform(cam_go)
    cam_go = cam_go or get_camera_go()
    if not cam_go then return nil end
    if _cam_tform_ref then
        local ok = pcall(function() return _cam_tform_ref:get_Position() end)
        if ok then return _cam_tform_ref end
        _cam_tform_ref = nil
    end
    local ok, t = pcall(cam_go.call, cam_go, "get_Transform")
    if ok and t then _cam_tform_ref = t; return t end
    return nil
end

------------------------------------------------------
-- 数学 (Math)
------------------------------------------------------
local function quat_to_euler_str(q)
    if not q then return "(?)" end
    local sinr_cosp = 2 * (q.w * q.x + q.y * q.z)
    local cosr_cosp = 1 - 2 * (q.x * q.x + q.y * q.y)
    local x = math.atan(sinr_cosp, cosr_cosp)
    local sinp = 2 * (q.w * q.y - q.z * q.x)
    local y = math.abs(sinp) >= 1 and (math.pi / 2 * (sinp > 0 and 1 or -1)) or math.asin(sinp)
    local siny_cosp = 2 * (q.w * q.z + q.x * q.y)
    local cosy_cosp = 1 - 2 * (q.y * q.y + q.z * q.z)
    local z = math.atan(siny_cosp, cosy_cosp)
    return string.format("P %.1f Y %.1f R %.1f", math.deg(x), math.deg(y), math.deg(z))
end

------------------------------------------------------
-- 值序列化 (Value serialization) — 用于显示 + 变化比较
------------------------------------------------------
local function serialize_value(val, type_name)
    if val == nil then return "<nil>" end
    local tv = type(val)
    if tv == "boolean" then return val and "true" or "false" end
    if tv == "number" then
        -- 小数截短显示，但比较用完整值
        if math.abs(val) >= 100 or val == math.floor(val) then
            return string.format("%g", val)
        end
        return string.format("%.4f", val)
    end
    if tv == "string" then return val end
    if tv == "userdata" then
        -- 向量 / 四元数
        if type_name == "via.vec3" or type_name == "System.Numerics.Vector3"
           or type_name == "via.Vector3" then
            local ok, x, y, z = pcall(function() return val.x, val.y, val.z end)
            if ok then return string.format("(%.3f, %.3f, %.3f)", x, y, z) end
        end
        if type_name == "via.quat" or type_name == "via.Quaternion" then
            local ok, x, y, z, w = pcall(function() return val.x, val.y, val.z, val.w end)
            if ok then return string.format("(%.3f, %.3f, %.3f, %.3f)", x, y, z, w) end
        end
        -- GameObject / Transform: 取名字
        local ok_n, n = pcall(function() return val:get_Name() end)
        if ok_n and n then return "<" .. type_name .. " name=" .. n .. ">" end
        local ok_p, p = pcall(function() return val:get_Position() end)
        if ok_p and p then return "<" .. type_name .. " pos=(" .. p.x .. ", " .. p.y .. ", " .. p.z .. ")>" end
        return "<" .. (type_name or "userdata") .. ">"
    end
    return tostring(val)
end

------------------------------------------------------
-- 变化高亮 (Change highlight)
-- 返回: changed(bool), is_highlighted(bool)
------------------------------------------------------
local function track_change(key, new_str)
    local now = os.clock()
    local rec = _change_cache[key]
    if not rec then
        _change_cache[key] = { str = new_str, t = now }
        return true, true
    end
    if rec.str ~= new_str then
        rec.str = new_str
        rec.t = now
        return true, true
    end
    return false, (now - rec.t) < cfg.highlight_seconds
end

------------------------------------------------------
-- FOV 反射访问 (Reflective FOV access, from FixFPSADS)
------------------------------------------------------
local function resolve_fov_accessor(cam_comp)
    if _fov_accessor ~= nil then return _fov_accessor end
    _fov_accessor = "NONE"
    local ok, t = pcall(function() return cam_comp:get_type_definition() end)
    if not ok or not t then return _fov_accessor end
    for _, m in ipairs(t:get_methods()) do
        local name = m:get_name()
        if (name:find("Fov") or name:find("FOV")) and name:find("get") then
            _fov_accessor = { type = "method", name = name }
            return _fov_accessor
        end
    end
    for _, f in ipairs(t:get_fields()) do
        local name = f:get_name()
        if name == "FOV" or name == "Fov" or name == "vFOV" then
            _fov_accessor = { type = "field", name = name }
            return _fov_accessor
        end
    end
    return _fov_accessor
end

local function read_fov(cam_comp)
    local acc = resolve_fov_accessor(cam_comp)
    if type(acc) ~= "table" then return nil end
    local ok, val
    if acc.type == "method" then
        ok, val = pcall(cam_comp.call, cam_comp, acc.name)
    else
        ok, val = pcall(cam_comp.get_field, cam_comp, acc.name)
    end
    if ok and type(val) == "number" then
        if val < 5.0 then val = math.deg(val) end
        return val
    end
    return nil
end

------------------------------------------------------
-- 组件字段绘制 (Draw a component's fields)
------------------------------------------------------
local function matches_filter(s)
    if cfg.filter == "" then return true end
    return s and s:lower():find(cfg.filter:lower()) ~= nil
end

local function draw_component_fields(comp, key_prefix)
    local ok_t, t = pcall(function() return comp:get_type_definition() end)
    if not ok_t or not t then
        imgui.text_colored("  (no type definition)", 0xFF888888)
        return
    end
    local ok_f, fields = pcall(t.get_fields, t)
    if not ok_f or not fields then return end
    for _, f in ipairs(fields) do
        if not f:is_static() then
            local ok_n, fname = pcall(f.get_name, f)
            if ok_n and fname and matches_filter(fname) then
                local ok_ft, ftype = pcall(function() return f:get_type():get_full_name() end)
                ftype = ftype or "?"
                local ok_v, val = pcall(f.get_data, f, comp)
                local sval = ok_v and serialize_value(val, ftype) or "<error>"
                local key = key_prefix .. "/" .. fname
                local _, hl = track_change(key, sval)
                local show = (not cfg.only_changed) or hl
                if show then
                    local label = string.format("  %s : %s = %s", fname, ftype, sval)
                    if hl then
                        imgui.text_colored(label, 0xFF00FF66)
                    else
                        imgui.text(label)
                    end
                end
            end
        end
    end
end

local function draw_component_tree(comp, key_prefix)
    local ok_t, t = pcall(function() return comp:get_type_definition() end)
    if not ok_t or not t then return end
    local cname = t:get_full_name()
    if not matches_filter(cname) then return end
    if imgui.tree_node(cname .. "##" .. key_prefix) then
        draw_component_fields(comp, key_prefix)
        imgui.tree_pop()
    end
end

------------------------------------------------------
-- 枚举 GameObject 组件 (Enumerate components)
------------------------------------------------------
local function for_each_component(go, fn)
    local ok_ca, arr = pcall(go.call, go, "get_Components")
    if not ok_ca or not arr then return end
    local ok_el, elements = pcall(arr.get_elements, arr)
    if ok_el and elements then
        for _, comp in ipairs(elements) do
            if comp then fn(comp) end
        end
    else
        local ok_sz, sz = pcall(arr.get_size, arr)
        if ok_sz and sz then
            for i = 0, sz - 1 do
                local ok_e, comp = pcall(arr.get_element, arr, i)
                if ok_e and comp then fn(comp) end
            end
        end
    end
end

------------------------------------------------------
-- 父级链 (Parent chain)
------------------------------------------------------
local function get_parent(go)
    local ok, t = pcall(go.call, go, "get_Transform")
    if not ok or not t then return nil end
    local ok_p, pt = pcall(t.call, t, "get_Parent")
    if not ok_p or not pt then return nil end
    local ok_g, pgo = pcall(pt.call, pt, "get_GameObject")
    if ok_g then return pgo end
    return nil
end

------------------------------------------------------
-- 相机实时状态采样 (Camera live state sampling)
------------------------------------------------------
local _cam_state = {
    pos_str = "(?)", rot_str = "(?)", fov_str = "(?)",
    pos_t = 0, rot_t = 0, fov_t = 0,
}

local function sample_camera_state()
    local cam_go = get_camera_go()
    if not cam_go then
        _cam_state.pos_str, _cam_state.rot_str, _cam_state.fov_str = "(no cam)", "(no cam)", "(no cam)"
        return
    end
    local tform = get_camera_transform(cam_go)
    if tform then
        local ok_p, p = pcall(tform.call, tform, "get_Position")
        if ok_p and p then
            local s = string.format("(%.3f, %.3f, %.3f)", p.x, p.y, p.z)
            if s ~= _cam_state.pos_str then _cam_state.pos_str = s; _cam_state.pos_t = os.clock() end
        end
        local ok_r, r = pcall(tform.call, tform, "get_Rotation")
        if ok_r and r then
            local s = quat_to_euler_str(r)
            if s ~= _cam_state.rot_str then _cam_state.rot_str = s; _cam_state.rot_t = os.clock() end
        end
    end
    -- FOV (via.Camera 组件)
    local cam_comp = cam_go:call("getComponent(System.Type)", sdk.typeof("via.Camera"))
    if cam_comp then
        local fov = read_fov(cam_comp)
        if fov then
            local s = string.format("%.2f", fov)
            if s ~= _cam_state.fov_str then _cam_state.fov_str = s; _cam_state.fov_t = os.clock() end
        end
    end
end

re.on_frame(function()
    if not cfg.enabled then return end
    pcall(sample_camera_state)
end)

------------------------------------------------------
-- 快照 (Snapshot to JSON)
------------------------------------------------------
local function snapshot_component(comp)
    local ok_t, t = pcall(function() return comp:get_type_definition() end)
    if not ok_t or not t then return { __type = "<unknown>" } end
    local out = { __type = t:get_full_name(), fields = {} }
    local ok_f, fields = pcall(t.get_fields, t)
    if not ok_f or not fields then return out end
    for _, f in ipairs(fields) do
        if not f:is_static() then
            local ok_n, fname = pcall(f.get_name, f)
            if ok_n and fname then
                local ok_ft, ftype = pcall(function() return f:get_type():get_full_name() end)
                ftype = ftype or "?"
                local ok_v, val = pcall(f.get_data, f, comp)
                if ok_ft and (ftype == "System.Boolean" or ftype == "System.Single"
                              or ftype == "System.Int32" or ftype == "System.String"
                              or ftype == "via.vec3" or ftype == "via.quat") then
                    out.fields[fname] = { type = ftype, value = ok_v and serialize_value(val, ftype) or "<error>" }
                end
            end
        end
    end
    return out
end

local function dump_go(go, label)
    if not go then return { __error = "GameObject nil" } end
    local ok_n, name = pcall(go.call, go, "get_Name")
    local entry = { name = ok_n and name or "?", components = {} }
    for_each_component(go, function(comp)
        local ok_t, t = pcall(function() return comp:get_type_definition() end)
        if ok_t and t then
            entry.components[t:get_full_name()] = snapshot_component(comp)
        end
    end)
    return entry
end

local function take_snapshot()
    local scene = get_scene()
    local out = {
        camera_state = {
            position = _cam_state.pos_str,
            rotation = _cam_state.rot_str,
            fov = _cam_state.fov_str,
        },
        camera_go = nil,
        parents = {},
        player_camera_components = {},
    }
    local cam_go = get_camera_go()
    if cam_go then
        out.camera_go = dump_go(cam_go, "camera")
        local cur = cam_go
        for i = 1, cfg.parent_depth do
            cur = get_parent(cur)
            if not cur then break end
            out.parents["parent_" .. i] = dump_go(cur, "parent")
        end
    end
    -- Player 上相机相关组件
    local player = find_player(scene)
    if player then
        out.player_name = (pcall(function() return player:get_Name() end) and player:get_Name()) or "?"
        for_each_component(player, function(comp)
            local ok_t, t = pcall(function() return comp:get_type_definition() end)
            if ok_t and t then
                local fn = t:get_full_name()
                if fn:lower():find("camera") or fn:lower():find("view") or fn:lower():find("position") then
                    out.player_camera_components[fn] = snapshot_component(comp)
                end
            end
        end)
    end
    cfg.snapshot_count = cfg.snapshot_count + 1
    local fn = OUTPUT_DIR .. "cam_snap_" .. string.format("%03d", cfg.snapshot_count) .. ".json"
    json.dump_file(fn, out)
    log.info("[CamDriverFind] snapshot #" .. cfg.snapshot_count .. " -> " .. fn)
end

------------------------------------------------------
-- UI
------------------------------------------------------
local function draw_live_state()
    local now = os.clock()
    local function line(label, val, t)
        local recent = (now - t) < cfg.highlight_seconds
        if recent then
            imgui.text_colored(string.format("%-10s %s", label, val), 0xFF00FF66)
        else
            imgui.text(string.format("%-10s %s", label, val))
        end
    end
    line("Position:", _cam_state.pos_str, _cam_state.pos_t)
    line("Rotation:", _cam_state.rot_str, _cam_state.rot_t)
    line("FOV:     ", _cam_state.fov_str, _cam_state.fov_t)
end

local function draw_go_section(title, go, key_prefix)
    if not go then
        imgui.text_colored(title .. ": <not found>", 0xFF888888)
        return
    end
    local ok_n, name = pcall(go.call, go, "get_Name")
    if imgui.tree_node(title .. ": " .. (ok_n and name or "?") .. "##" .. key_prefix) then
        for_each_component(go, function(comp)
            pcall(draw_component_tree, comp, key_prefix)
        end)
        imgui.tree_pop()
    end
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Camera Driver Finder") then return end
    local changed, val = imgui.checkbox("Enabled", cfg.enabled)
    if changed then cfg.enabled = val end

    imgui.text("-- Camera Live State (转动相机时绿色项即为被驱动) --")
    draw_live_state()

    imgui.separator()
    imgui.text("Settings:")
    local cf, vf = imgui.slider_int("Parent depth", cfg.parent_depth, 0, 6)
    if cf then cfg.parent_depth = vf end
    local ch, vh = imgui.slider_float("Highlight (s)", cfg.highlight_seconds, 0.1, 3.0, "%.2f")
    if ch then cfg.highlight_seconds = vh end
    local co, vo = imgui.checkbox("Only show recently-changed fields", cfg.only_changed)
    if co then cfg.only_changed = vo; _change_cache = {} end
    local ci, vi = imgui.input_text("Filter (component/field name)", cfg.filter, 64)
    if ci then cfg.filter = vi end

    imgui.separator()
    if imgui.button("Snapshot to JSON") then
        pcall(take_snapshot)
    end
    imgui.same_line()
    imgui.text("count: " .. cfg.snapshot_count)

    imgui.separator()
    imgui.text("-- Components on Camera GameObject --")
    local cam_go = get_camera_go()
    draw_go_section("Camera GO", cam_go, "camgo")

    imgui.text("-- Parent chain (相机父级，控制器常在此) --")
    if cam_go then
        local cur = cam_go
        for i = 1, cfg.parent_depth do
            cur = get_parent(cur)
            if not cur then break end
            draw_go_section("Parent " .. i, cur, "p" .. i)
        end
    end

    imgui.text("-- Player camera-related components (如 PlayerCameraPositionSetting) --")
    local scene = get_scene()
    local player = find_player(scene)
    if player then
        local shown = false
        for_each_component(player, function(comp)
            local ok_t, t = pcall(function() return comp:get_type_definition() end)
            if ok_t and t then
                local fn = t:get_full_name()
                local low = fn:lower()
                if low:find("camera") or low:find("view") or low:find("position")
                   or low:find("cam") then
                    shown = true
                    pcall(draw_component_tree, comp, "player/" .. fn)
                end
            end
        end)
        if not shown then imgui.text_colored("(no camera-named component on Player)", 0xFF888888) end
    else
        imgui.text_colored("Player not in scene", 0xFF888888)
    end
end)

log.info("[Camera Driver Finder] Loaded. Enable and rotate camera to spot the driver component.")
