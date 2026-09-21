-- CameraApplyDissect.lua  v2
-- 定位真正写 MainCamera 的方法 (v1 教训: applyCamera 不调标准 setter, 且 _in_apply 门控会漏)
--
-- 新思路:
--   1. Hook 所有 via.Transform / via.Camera 的 set_* (含 Position/Rotation/Matrix/Scale/Transform)
--   2. 不再用 _in_apply 门控. 每次调用检查 arg 地址是否 == MainCamera
--      (Transform / GameObject / via.Camera 三类地址). 命中 = 写者.
--   3. 命中时完整探 args (0..6): 哪个 idx 是 this(地址匹配), 哪个 idx 是 vec3/quat 值.
--   4. 顺带记录命中时是否在 applyCamera 执行期间 (during_apply 标签, 仅信息)
--
-- 性能: 捕获期间 set_Position 全场景大量调用, 每次 4 个 get_address; 故仅捕获时开启,
--       并在累计命中达到上限后自动停.

local OUTPUT_DIR = "CamDriverFind/"

local _blender_td = sdk.find_type_definition("app.CameraBlender")
local _tform_td   = sdk.find_type_definition("via.Transform")
local _cam_td     = sdk.find_type_definition("via.Camera")

local cfg = {
    enabled = true,
    capture = false,
    match_cap = 30,            -- 累计命中多少次后自动停
    writers_installed = false,
    snapshot_count = 0,
}

local _apply_method = nil
local _in_apply = false          -- 仅用于 during_apply 标签
local _apply_count = 0
local _match_total = 0

local _writers = {}              -- { m=, name=, installed=, count=0, last_probe=nil, during_apply_last=false }
local _writer_log = {}

-- 相机地址集合 (string(addr) -> 标签)
local _cam_addrs = {}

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

local function get_component(go, type_name)
    if not go then return nil end
    local ok, c = pcall(go.call, go, "getComponent(System.Type)", sdk.typeof(type_name))
    if ok and c then return c end
    return nil
end

local function safe_addr(obj)
    if not obj then return nil end
    local ok, a = pcall(obj.get_address, obj)
    if ok and a then return tostring(a) end
    return nil
end

local function refresh_cam_addrs()
    _cam_addrs = {}
    local go = get_camera_go()
    local t = get_camera_transform()
    local cc = get_component(go, "via.Camera")
    local function add(obj, label)
        local a = safe_addr(obj)
        if a then _cam_addrs[a] = label end
    end
    add(go, "MainCamera GO")
    add(t, "MainCamera Transform")
    add(cc, "via.Camera component")
end

------------------------------------------------------
-- 方法收集 (宽口径)
------------------------------------------------------
local function writer_filter_transform(n)
    if n:find("^set_") == nil then return false end
    return n:find("Position") ~= nil or n:find("Rotation") ~= nil
        or n:find("Matrix") ~= nil or n:find("Scale") ~= nil
        or n:find("Transform") ~= nil
end

local function collect_writers()
    _writers = {}
    local function add_from(td, prefix, filter_fn)
        if not td then return end
        local ok, methods = pcall(td.get_methods, td)
        if not ok or not methods then return end
        local seen = {}
        for _, m in ipairs(methods) do
            local ok_n, n = pcall(m.get_name, m)
            if ok_n and n and not seen[n] and filter_fn(n) then
                seen[n] = true
                table.insert(_writers, { m = m, name = prefix .. n, installed = false,
                                         count = 0, last_probe = nil, during_apply_last = false })
            end
        end
    end
    add_from(_tform_td, "via.Transform.", writer_filter_transform)
    add_from(_cam_td, "via.Camera.", function(n) return n:find("^set_") ~= nil end)
end

collect_writers()

-- applyCamera 方法 (仅用于 during_apply 标签)
local function find_apply_method()
    if not _blender_td then return nil end
    for _, m in ipairs(_blender_td:get_methods()) do
        local ok, n = pcall(m.get_name, m)
        if ok and n == "applyCamera" then return m end
    end
    return nil
end
_apply_method = find_apply_method()
if _apply_method then
    pcall(sdk.hook, _apply_method,
        function(args) if cfg.enabled then _in_apply = true end end,
        function(r) _in_apply = false; _apply_count = _apply_count + 1; return r end)
end

------------------------------------------------------
-- arg 探测
------------------------------------------------------
local function quick_match(args)
    -- 仅做地址匹配, 找到 this 索引; 不取值 (省开销)
    for i = 0, 3 do
        local ok, v = pcall(function() return args[i] end)
        if ok and v and type(v) == "userdata" then
            local a = safe_addr(v)
            if a and _cam_addrs[a] then return i, a, _cam_addrs[a] end
        end
    end
    return nil
end

local function probe_args(args)
    local out = { by_index = {}, this_match = false }
    for i = 0, 6 do
        local ok, v = pcall(function() return args[i] end)
        if ok and v ~= nil then
            local e = { idx = i, lua_type = type(v) }
            if type(v) == "userdata" then
                local ok_td, td = pcall(v.get_type_definition, v)
                if ok_td and td then e.type = td:get_full_name() end
                local a = safe_addr(v)
                if a then
                    e.addr = a
                    if _cam_addrs[a] then e.is_camera = true; e.camera_label = _cam_addrs[a]; out.this_match = true end
                end
                local tn = e.type or ""
                if tn == "via.vec3" then
                    local ok2, x, y, z = pcall(function() return v.x, v.y, v.z end)
                    if ok2 then e.vec3 = string.format("(%.3f,%.3f,%.3f)", x, y, z) end
                elseif tn == "via.quat" then
                    local ok2, x, y, z, w = pcall(function() return v.x, v.y, v.z, v.w end)
                    if ok2 then e.quat = string.format("(%.3f,%.3f,%.3f,%.3f)", x, y, z, w) end
                end
            elseif type(v) == "number" then
                e.value = v
            end
            table.insert(out.by_index, e)
        end
    end
    pcall(function()
        local keys = {}
        for k, _ in pairs(args) do keys[#keys + 1] = tostring(k) end
        if #keys > 0 then out.pairs_keys = table.concat(keys, ",") end
    end)
    return out
end

------------------------------------------------------
-- 安装写方法 hook
------------------------------------------------------
local function install_writer_hooks()
    if cfg.writers_installed then return end
    for _, w in ipairs(_writers) do
        local ok, _ = pcall(sdk.hook, w.m,
            function(args)
                if not cfg.enabled or not cfg.capture then return end
                local idx, addr, label = quick_match(args)
                if not idx then return end
                -- 命中: 此方法正在写 MainCamera
                w.count = w.count + 1
                w.during_apply_last = _in_apply
                w.last_t = os.clock()
                local probe = probe_args(args)
                probe.this_idx = idx
                probe.this_label = label
                w.last_probe = probe
                _match_total = _match_total + 1
                table.insert(_writer_log, {
                    t = w.last_t, writer = w.name, this_idx = idx, this_label = label,
                    during_apply = _in_apply, probe = probe,
                })
                while #_writer_log > 100 do table.remove(_writer_log, 1) end
                if _match_total >= cfg.match_cap then cfg.capture = false end
            end,
            function(r) return r end)
        if ok then w.installed = true end
    end
    cfg.writers_installed = true
end

local function set_capture(on)
    if on and not cfg.writers_installed then install_writer_hooks() end
    if on then refresh_cam_addrs() end
    cfg.capture = on
end

------------------------------------------------------
-- 每帧刷新相机地址 (捕获时)
------------------------------------------------------
re.on_frame(function()
    if not cfg.enabled then return end
    if cfg.capture then refresh_cam_addrs() end
end)

------------------------------------------------------
-- JSON 快照
------------------------------------------------------
local function take_snapshot()
    refresh_cam_addrs()
    local out = {
        timestamp = os.clock(),
        apply_count = _apply_count,
        match_total = _match_total,
        cam_addrs = _cam_addrs,
        writers = {},
        recent_writer_log = _writer_log,
    }
    for _, w in ipairs(_writers) do
        if w.count > 0 then
            table.insert(out.writers, {
                name = w.name, count = w.count,
                during_apply_last = w.during_apply_last, last_probe = w.last_probe,
            })
        end
    end
    cfg.snapshot_count = cfg.snapshot_count + 1
    local fn = OUTPUT_DIR .. "apply_dissect_" .. string.format("%03d", cfg.snapshot_count) .. ".json"
    json.dump_file(fn, out)
    log.info("[CamApplyDissect] snapshot #" .. cfg.snapshot_count .. " -> " .. fn)
end

------------------------------------------------------
-- UI
------------------------------------------------------
local function draw_body()
    local c1, v1 = imgui.checkbox("Enabled", cfg.enabled)
    if c1 then cfg.enabled = v1 end

    imgui.text(string.format("applyCamera: %s | apply frames: %d | writers hooked: %d",
        _apply_method and "found" or "NOT FOUND", _apply_count, #_writers))
    imgui.text(string.format("matches (写相机命中): %d / cap %d", _match_total, cfg.match_cap))

    imgui.separator()
    imgui.text("Start -> 转动相机 -> Stop. 命中即写者.")
    if imgui.button(cfg.capture and "Stop capture" or "Start capture") then
        set_capture(not cfg.capture)
    end
    imgui.same_line()
    if imgui.button("Snapshot JSON") then pcall(take_snapshot) end
    imgui.same_line()
    if imgui.button("Reset counters") then
        for _, w in ipairs(_writers) do w.count = 0; w.last_probe = nil end
        _match_total = 0; _writer_log = {}
    end
    imgui.text("capture: " .. (cfg.capture and "ON" or "off"))

    imgui.separator()
    imgui.text("Writers that wrote MainCamera (命中写者):")
    local any_hit = false
    for _, w in ipairs(_writers) do
        if w.count > 0 then
            any_hit = true
            local col = w.during_apply_last and 0xFF00FF66 or 0xFFFFFF66
            imgui.text_colored(string.format("  %s  x%d  %s", w.name, w.count,
                w.during_apply_last and "[in applyCamera]" or "[OUTSIDE applyCamera]"), col)
            if w.last_probe then
                imgui.text(string.format("      this = idx%d (%s)", w.last_probe.this_idx or -1, w.last_probe.this_label or "?"))
                for _, e in ipairs(w.last_probe.by_index) do
                    if e.idx ~= w.last_probe.this_idx then
                        local parts = { string.format("idx%d/%s", e.idx, e.lua_type) }
                        if e.type then parts[#parts + 1] = e.type end
                        if e.vec3 then parts[#parts + 1] = "vec3=" .. e.vec3 end
                        if e.quat then parts[#parts + 1] = "quat=" .. e.quat end
                        if e.value then parts[#parts + 1] = "val=" .. tostring(e.value) end
                        imgui.text("        arg: " .. table.concat(parts, "  "))
                    end
                end
            end
        end
    end
    if not any_hit then
        imgui.text_colored("  (无命中 - Start capture 后转动相机)", 0xFF888888)
    end

    if imgui.tree_node("All hooked writers") then
        for _, w in ipairs(_writers) do
            imgui.text(string.format("  %s  x%d  %s", w.name, w.count,
                w.installed and "[hooked]" or "[not hooked]"))
        end
        imgui.tree_pop()
    end
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Camera Apply Dissect") then return end
    local ok, err = pcall(draw_body)
    if not ok then
        imgui.text_colored("UI ERROR: " .. tostring(err), 0xFF0000FF)
    end
end)

log.info("[Camera Apply Dissect v2] Loaded. applyCamera=" .. (_apply_method and "found" or "NOT FOUND") .. " writers=" .. #_writers)
