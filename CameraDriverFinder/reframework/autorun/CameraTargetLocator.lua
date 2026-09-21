-- CameraTargetLocator.lua  v1
-- 定位"平滑前目标位置"字段: dump PlayerTPSCameraController + blender 的所有 vec3/quat 字段,
-- 实时显示 + 变化计数. 转鼠标时变化最活跃、且不滞后的字段 = 候选目标.

local VALUE_TYPES = {
    ["System.Boolean"]=true, ["System.Single"]=true, ["System.Double"]=true,
    ["System.Int32"]=true, ["System.Int64"]=true, ["System.UInt32"]=true,
    ["System.UInt64"]=true, ["System.Byte"]=true, ["System.Int16"]=true,
    ["System.String"]=true, ["via.vec3"]=true, ["via.vec4"]=true, ["via.quat"]=true,
}

local cfg = {
    enabled = true,
    filter = "pos",        -- 默认只看名字含 pos 的字段; 清空看全部
    depth = 2,
    snapshot_count = 0,
}

local _fields = {}      -- { path=, owner=, field=, ftype=, changes=0, last_val=, last_t=0 }
local _chg_cache = {}   -- path -> {str=, t=}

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

local function safe_addr(obj)
    if not obj then return nil end
    local ok, a = pcall(obj.get_address, obj)
    if ok and a then return tostring(a) end
    return nil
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

local function get_busy_controller()
    local b = get_blender()
    if not b then return nil end
    local ok, c = pcall(b.get_field, b, "<BusyCameraController>k__BackingField")
    if ok and c then return c end
    return nil
end

------------------------------------------------------
-- 递归收集 vec3/quat 字段
------------------------------------------------------
local function is_vec_type(tn)
    return tn == "via.vec3" or tn == "via.vec4" or tn == "via.quat"
end

local function matches_filter(s)
    if cfg.filter == "" then return true end
    return s and s:lower():find(cfg.filter:lower()) ~= nil
end

local function collect_fields(obj, label, depth, visited, out)
    if depth > cfg.depth or not obj then return end
    local addr = safe_addr(obj)
    if addr then
        if visited[addr] then return end
        visited[addr] = true
    end
    local ok_td, td = pcall(obj.get_type_definition, obj)
    if not ok_td or not td then return end
    local ok_f, fields = pcall(td.get_fields, td)
    if not ok_f or not fields then return end
    for _, f in ipairs(fields) do
        local is_static = false
        local ok_s, sv = pcall(f.is_static, f); if ok_s then is_static = sv end
        if not is_static then
            local ok_n, fn = pcall(f.get_name, f)
            local ok_ft, ftype = pcall(function() return f:get_type():get_full_name() end)
            ftype = ftype or "?"
            if ok_n and fn then
                local path = label .. "." .. fn
                if is_vec_type(ftype) then
                    if matches_filter(fn) or matches_filter(label) then
                        table.insert(out, { path = path, owner = obj, field = f, ftype = ftype,
                                            changes = 0, last_val = nil, last_t = 0 })
                    end
                elseif not VALUE_TYPES[ftype] then
                    -- 引用类型: 递归
                    local ok_v, v = pcall(f.get_data, f, obj)
                    if ok_v and v and type(v) == "userdata" then
                        collect_fields(v, path, depth + 1, visited, out)
                    end
                end
            end
        end
    end
end

local function collect_all()
    local out = {}
    local visited = {}
    local b = get_blender()
    if b then
        local baddr = safe_addr(b); if baddr then visited[baddr] = true end
        collect_fields(b, "blender", 0, visited, out)
    end
    local bc = get_busy_controller()
    if bc then
        collect_fields(bc, "ctrl", 0, {}, out)
    end
    -- 按 path 排序
    table.sort(out, function(a, b) return a.path < b.path end)
    _fields = out
end

------------------------------------------------------
-- 读值
------------------------------------------------------
local function read_field(entry)
    local ok, v = pcall(entry.field.get_data, entry.field, entry.owner)
    if not ok or not v then return nil end
    if entry.ftype == "via.quat" then
        local ok2, a, b, c, d = pcall(function() return v.x, v.y, v.z, v.w end)
        if ok2 then return string.format("(%.3f,%.3f,%.3f,%.3f)", a, b, c, d) end
    else
        local ok2, a, b, c = pcall(function() return v.x, v.y, v.z end)
        if ok2 then return string.format("(%.3f,%.3f,%.3f)", a, b, c) end
    end
    return nil
end

local function track(path, sval)
    local now = os.clock()
    local rec = _chg_cache[path]
    if not rec then
        _chg_cache[path] = { str = sval, t = now }
        return false, true
    end
    if rec.str ~= sval then
        rec.str = sval; rec.t = now
        return true, true
    end
    return false, (now - rec.t) < 0.4
end

------------------------------------------------------
-- 每帧采样 (用于变化计数)
------------------------------------------------------
re.on_frame(function()
    if not cfg.enabled then return end
    for _, e in ipairs(_fields) do
        local sval = read_field(e)
        if sval then
            local changed = track(e.path, sval)
            if changed then
                e.changes = e.changes + 1
                e.last_val = sval
                e.last_t = os.clock()
            end
        end
    end
end)

------------------------------------------------------
-- JSON 快照
------------------------------------------------------
local function take_snapshot()
    local out = { timestamp = os.clock(), fields = {} }
    for _, e in ipairs(_fields) do
        table.insert(out.fields, { path = e.path, ftype = e.ftype, changes = e.changes, last_val = e.last_val })
    end
    cfg.snapshot_count = cfg.snapshot_count + 1
    local fn = "CamDriverFind/target_loc_" .. string.format("%03d", cfg.snapshot_count) .. ".json"
    json.dump_file(fn, out)
    log.info("[CamTargetLoc] snapshot -> " .. fn)
end

------------------------------------------------------
-- UI
------------------------------------------------------
local function draw_body()
    imgui.text("blender: " .. (get_blender() and "resolved" or "NOT resolved"))
    imgui.text("ctrl: " .. (get_busy_controller() and "resolved" or "NOT resolved"))
    imgui.text(string.format("fields: %d", #_fields))

    local cf, vf = imgui.input_text("Filter (field/path substring)", cfg.filter, 64)
    if cf then cfg.filter = vf; _chg_cache = {} end
    if imgui.button("Collect fields") then collect_all() end
    imgui.same_line()
    if imgui.button("Reset counters") then
        for _, e in ipairs(_fields) do e.changes = 0 end
        _chg_cache = {}
    end
    imgui.same_line()
    if imgui.button("Snapshot JSON") then pcall(take_snapshot) end

    imgui.separator()
    imgui.text("转鼠标/移动 -> changes 大且不滞后的 = 候选目标 (按 changes 降序):")
    -- 复制并按 changes 排序
    local sorted = {}
    for _, e in ipairs(_fields) do table.insert(sorted, e) end
    table.sort(sorted, function(a, b) return a.changes > b.changes end)
    local shown = 0
    for _, e in ipairs(sorted) do
        if shown >= 60 then break end
        shown = shown + 1
        local now = os.clock()
        local recent = (now - e.last_t) < 0.4
        local lbl = string.format("[%4d] %s  %s = %s", e.changes, e.ftype, e.path, e.last_val or "?")
        if recent then
            imgui.text_colored(lbl, 0xFF00FF66)
        elseif e.changes > 0 then
            imgui.text(lbl)
        else
            imgui.text_colored(lbl, 0xFF888888)
        end
    end
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Camera Target Locator") then return end
    local ok, err = pcall(draw_body)
    if not ok then
        imgui.text_colored("UI ERROR: " .. tostring(err), 0xFF0000FF)
    end
end)

log.info("[Camera Target Locator] Loaded.")
