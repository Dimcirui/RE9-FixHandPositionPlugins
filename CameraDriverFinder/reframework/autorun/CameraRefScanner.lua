-- CameraRefScanner.lua  v1
-- 深度定位 RE9 中驱动 MainCamera 位置的写者
--
-- 三大手段:
--   1. 反向引用查找 —— 遍历 Player / MainCamera / 候选 GO 的所有组件字段,
--      找出哪个字段引用了 MainCamera 的 GameObject / Transform / via.Camera。
--      持有引用者即潜在写者。
--   2. 深度展开 —— 把 app.MotionCameraContainer / via.motion.MotionCamera 等
--      "引用型" 字段递归展开 (上一版快照只能抓标量, 这些组件 fields 显示为 null)。
--   3. 单例探测 —— 候选相机管理器 managed singleton 是否存在 + 字段实时显示。
--
-- 输出: reframework/data/CamDriverFind/ref_scan_XXX.json

local OUTPUT_DIR = "CamDriverFind/"

------------------------------------------------------
-- 已知的值类型 (不递归, 不参与地址比较)
------------------------------------------------------
local VALUE_TYPES = {
    ["System.Boolean"] = true, ["System.Single"] = true, ["System.Double"] = true,
    ["System.Int32"] = true, ["System.Int64"] = true, ["System.UInt32"] = true,
    ["System.UInt64"] = true, ["System.Byte"] = true, ["System.SByte"] = true,
    ["System.Int16"] = true, ["System.UInt16"] = true, ["System.Char"] = true,
    ["System.String"] = true, ["via.vec3"] = true, ["via.vec4"] = true,
    ["via.quat"] = true, ["via.mat4"] = true, ["via.mat3"] = true,
    ["via.Color"] = true, ["via.Rectangle"] = true,
}

local cfg = {
    enabled = true,
    highlight_seconds = 0.5,
    max_deep = 3,
    auto_run_search = true,
    search_interval = 1.0,     -- 自动反向搜索间隔 (秒)
    filter = "",
    snapshot_count = 0,
}

-- 候选相机相关 GameObject 名 (反向搜索会扫描这些)
local CANDIDATE_GO_NAMES = {
    "GameCamera", "PlayerCamera", "CameraController", "CameraManager",
    "MainCameraController", "CameraRig", "CameraSystem", "ViewCamera",
    "SubCamera", "WorkCamera", "FreeCamera",
}

-- 候选相机 managed singleton
local CANDIDATE_SINGLETONS = {
    "app.CameraManager", "app.GameCameraManager", "app.GameCameraController",
    "app.PlayerCameraController", "app.CameraController", "app.MainCameraController",
    "app.CameraSystem", "app.CameraDirector", "app.FreeCameraController",
    "app.SceneCameraController", "app.CameraUpdateManager", "app.GameCamera",
    "app.PlayerCamera", "app.ViewCameraManager", "app.CutsceneCameraController",
}

-- 深度展开的目标组件 (owner -> 类型名列表)
local DEEP_TARGETS = {
    Player = { "app.MotionCameraContainer", "app.PlayerCameraPositionSetting",
               "app.SwitchPlayerView", "app.SoundSpaceReferencePositionSender" },
    MainCamera = { "via.motion.MotionCamera", "via.Camera", "via.Transform",
                   "app.VibrationListener", "app.ComponentStateController" },
}

------------------------------------------------------
-- 缓存
------------------------------------------------------
local _cam_go = nil
local _cam_tform = nil
local _cam_addrs = {}            -- tostring(addr) -> 标签
local _change_cache = {}         -- 变化高亮
local _last_ref_hits = {}
local _last_found_singletons = {}
local _deep_visited = {}         -- 单次展开的环检测 (每帧重置)
local _last_search_t = -999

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

local function get_camera_transform(cam_go)
    cam_go = cam_go or get_camera_go()
    if not cam_go then return nil end
    if _cam_tform then
        local ok = pcall(function() return _cam_tform:get_Position() end)
        if ok then return _cam_tform end
        _cam_tform = nil
    end
    local ok, t = pcall(cam_go.call, cam_go, "get_Transform")
    if ok and t then _cam_tform = t; return t end
    return nil
end

local function for_each_component(go, fn)
    if not go then return end
    local ok_ca, arr = pcall(go.call, go, "get_Components")
    if not ok_ca or not arr then return end
    local ok_el, elements = pcall(arr.get_elements, arr)
    if ok_el and elements then
        for _, comp in ipairs(elements) do if comp then fn(comp) end end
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

------------------------------------------------------
-- 值序列化
------------------------------------------------------
local function serialize_value(val, type_name)
    if val == nil then return "<nil>" end
    local tv = type(val)
    if tv == "boolean" then return val and "true" or "false" end
    if tv == "number" then
        if math.abs(val) >= 100 or val == math.floor(val) then return string.format("%g", val) end
        return string.format("%.4f", val)
    end
    if tv == "string" then return val end
    if tv == "userdata" then
        if type_name == "via.vec3" or type_name == "via.Vector3"
           or type_name == "System.Numerics.Vector3" then
            local ok, x, y, z = pcall(function() return val.x, val.y, val.z end)
            if ok then return string.format("(%.3f, %.3f, %.3f)", x, y, z) end
        end
        if type_name == "via.quat" or type_name == "via.Quaternion" then
            local ok, x, y, z, w = pcall(function() return val.x, val.y, val.z, val.w end)
            if ok then return string.format("(%.3f, %.3f, %.3f, %.3f)", x, y, z, w) end
        end
        if type_name == "via.vec4" or type_name == "System.Numerics.Vector4" then
            local ok, x, y, z, w = pcall(function() return val.x, val.y, val.z, val.w end)
            if ok then return string.format("(%.3f, %.3f, %.3f, %.3f)", x, y, z, w) end
        end
        local ok_n, n = pcall(function() return val:get_Name() end)
        if ok_n and n then return "<" .. type_name .. " name=" .. n .. ">" end
        local ok_p, p = pcall(function() return val:get_Position() end)
        if ok_p and p then return string.format("<%s pos=(%.2f, %.2f, %.2f)>", type_name, p.x, p.y, p.z) end
        local ok_td, td = pcall(val.get_type_definition, val)
        if ok_td and td then return "<" .. td:get_full_name() .. ">" end
        return "<" .. (type_name or "userdata") .. ">"
    end
    return tostring(val)
end

local function is_ref(ftype, val)
    if type(val) ~= "userdata" then return false end
    if ftype and VALUE_TYPES[ftype] then return false end
    return true
end

------------------------------------------------------
-- 变化高亮
------------------------------------------------------
local function track_change(key, new_str)
    local now = os.clock()
    local rec = _change_cache[key]
    if not rec then
        _change_cache[key] = { str = new_str, t = now }
        return true, true
    end
    if rec.str ~= new_str then
        rec.str = new_str; rec.t = now
        return true, true
    end
    return false, (now - rec.t) < cfg.highlight_seconds
end

------------------------------------------------------
-- 相机地址刷新
------------------------------------------------------
local function refresh_cam_addrs()
    _cam_addrs = {}
    local cam_go = get_camera_go()
    local tform = get_camera_transform(cam_go)
    local cam_comp = get_component(cam_go, "via.Camera")
    local function add(obj, label)
        local a = safe_addr(obj)
        if a then _cam_addrs[a] = label end
    end
    add(cam_go, "MainCamera GameObject")
    add(tform, "MainCamera Transform")
    add(cam_comp, "via.Camera component")
end

------------------------------------------------------
-- 反向引用搜索
------------------------------------------------------
local function scan_component_refs(comp, owner, hits)
    local ok_td, td = pcall(comp.get_type_definition, comp)
    if not ok_td or not td then return end
    local comp_name = td:get_full_name()
    local ok_f, fields = pcall(td.get_fields, td)
    if not ok_f or not fields then return end
    for _, f in ipairs(fields) do
        if not f:is_static() then
            local ok_n, fname = pcall(f.get_name, f)
            if ok_n and fname then
                local ok_ft, ftype = pcall(function() return f:get_type():get_full_name() end)
                ftype = ftype or "?"
                if not VALUE_TYPES[ftype] then
                    local ok_v, val = pcall(f.get_data, f, comp)
                    if ok_v and val and type(val) == "userdata" then
                        local a = safe_addr(val)
                        if a and _cam_addrs[a] then
                            table.insert(hits, {
                                owner = owner, component = comp_name,
                                field = fname, field_type = ftype,
                                refers_to = _cam_addrs[a],
                            })
                        end
                    end
                end
            end
        end
    end
end

local function run_ref_search()
    refresh_cam_addrs()
    local hits = {}
    local scene = get_scene()
    local player = find_player(scene)
    if player then
        local pname = (pcall(function() return player:get_Name() end) and player:get_Name()) or "Player"
        for_each_component(player, function(c) pcall(scan_component_refs, c, pname, hits) end)
    end
    local cam_go = get_camera_go()
    if cam_go then
        for_each_component(cam_go, function(c) pcall(scan_component_refs, c, "MainCamera", hits) end)
    end
    for _, name in ipairs(CANDIDATE_GO_NAMES) do
        local go = scene and scene:call("findGameObject(System.String)", name)
        if go then
            for_each_component(go, function(c) pcall(scan_component_refs, c, name, hits) end)
        end
    end
    _last_ref_hits = hits
    _last_search_t = os.clock()
    return hits
end

------------------------------------------------------
-- 单例探测
------------------------------------------------------
local function probe_singletons()
    local found = {}
    for _, name in ipairs(CANDIDATE_SINGLETONS) do
        local ok, sing = pcall(sdk.get_managed_singleton, name)
        if ok and sing then
            table.insert(found, { name = name, obj = sing })
        end
    end
    _last_found_singletons = found
    return found
end

------------------------------------------------------
-- 深度展开 (递归 tree)
------------------------------------------------------
local function draw_obj_fields(obj, key_prefix, depth)
    if depth > cfg.max_deep then return end
    local ok_td, td = pcall(obj.get_type_definition, obj)
    if not ok_td or not td then imgui.text_colored("  (no type def)", 0xFF888888); return end
    local ok_f, fields = pcall(td.get_fields, td)
    if not ok_f or not fields then return end
    for _, f in ipairs(fields) do
        if not f:is_static() then
            local ok_n, fname = pcall(f.get_name, f)
            if ok_n and fname then
                local ok_ft, ftype = pcall(function() return f:get_type():get_full_name() end)
                ftype = ftype or "?"
                local ok_v, val = pcall(f.get_data, f, obj)
                local sval = ok_v and serialize_value(val, ftype) or "<error>"
                local key = key_prefix .. "/" .. fname
                local _, hl = track_change(key, sval)
                local ref = ok_v and is_ref(ftype, val) and depth < cfg.max_deep
                if cfg.filter == "" or fname:lower():find(cfg.filter:lower())
                   or ftype:lower():find(cfg.filter:lower()) then
                    if ref then
                        local addr = safe_addr(val)
                        local cycled = addr and _deep_visited[addr]
                        local node_lbl = string.format("%s : %s = %s##%s", fname, ftype, sval, key)
                        if hl then node_lbl = "* " .. node_lbl end
                        if imgui.tree_node(node_lbl) then
                            if cycled then
                                imgui.text_colored("  (cycle / already shown)", 0xFF888888)
                            else
                                if addr then _deep_visited[addr] = true end
                                draw_obj_fields(val, key, depth + 1)
                            end
                            imgui.tree_pop()
                        end
                    else
                        local lbl = string.format("%s : %s = %s", fname, ftype, sval)
                        if hl then imgui.text_colored(lbl, 0xFF00FF66) else imgui.text(lbl) end
                    end
                end
            end
        end
    end
end

------------------------------------------------------
-- JSON 快照
------------------------------------------------------
local function dump_obj_json(obj, depth, max_depth, visited)
    if not obj then return { __error = "nil" } end
    local ok_td, td = pcall(obj.get_type_definition, obj)
    if not ok_td or not td then return { __error = "no type def" } end
    local out = { __type = td:get_full_name(), fields = {} }
    local ok_f, fields = pcall(td.get_fields, td)
    if not ok_f or not fields then return out end
    for _, f in ipairs(fields) do
        if not f:is_static() then
            local ok_n, fname = pcall(f.get_name, f)
            if ok_n and fname then
                local ok_ft, ftype = pcall(function() return f:get_type():get_full_name() end)
                ftype = ftype or "?"
                local ok_v, val = pcall(f.get_data, f, obj)
                local entry = { type = ftype, value = ok_v and serialize_value(val, ftype) or "<error>" }
                if depth < max_depth and ok_v and is_ref(ftype, val) then
                    local addr = safe_addr(val)
                    if addr then
                        if visited[addr] then
                            entry.cycle = true
                        else
                            visited[addr] = true
                            entry.children = dump_obj_json(val, depth + 1, max_depth, visited)
                        end
                    end
                end
                out.fields[fname] = entry
            end
        end
    end
    return out
end

local function take_snapshot()
    refresh_cam_addrs()
    run_ref_search()
    probe_singletons()
    local out = {
        camera_addrs = {}, ref_hits = _last_ref_hits,
        singletons = {}, deep = {},
    }
    for k, v in pairs(_cam_addrs) do out.camera_addrs[k] = v end

    -- 单例深 dump
    for _, s in ipairs(_last_found_singletons) do
        local visited = {}
        local addr = safe_addr(s.obj); if addr then visited[addr] = true end
        out.singletons[s.name] = dump_obj_json(s.obj, 0, 1, visited)
    end

    -- 深度展开目标
    local scene = get_scene()
    local player = find_player(scene)
    local cam_go = get_camera_go()
    for owner, type_names in pairs(DEEP_TARGETS) do
        local go = (owner == "Player") and player or cam_go
        out.deep[owner] = {}
        for _, tn in ipairs(type_names) do
            local comp = get_component(go, tn)
            if comp then
                local visited = {}
                local addr = safe_addr(comp); if addr then visited[addr] = true end
                out.deep[owner][tn] = dump_obj_json(comp, 0, 2, visited)
            end
        end
    end

    cfg.snapshot_count = cfg.snapshot_count + 1
    local fn = OUTPUT_DIR .. "ref_scan_" .. string.format("%03d", cfg.snapshot_count) .. ".json"
    json.dump_file(fn, out)
    log.info("[CamRefScan] snapshot #" .. cfg.snapshot_count .. " -> " .. fn)
end

------------------------------------------------------
-- 主循环: 自动反向搜索 + 单例探测
------------------------------------------------------
re.on_frame(function()
    if not cfg.enabled then return end
    local now = os.clock()
    if cfg.auto_run_search and (now - _last_search_t) >= cfg.search_interval then
        pcall(function()
            refresh_cam_addrs()
            if next(_cam_addrs) then
                run_ref_search()
                probe_singletons()
            end
        end)
    end
end)

------------------------------------------------------
-- UI
------------------------------------------------------
local function matches(s) return cfg.filter == "" or (s and s:lower():find(cfg.filter:lower())) end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Camera Ref Scanner") then return end
    _deep_visited = {}

    local c_en, v_en = imgui.checkbox("Enabled", cfg.enabled)
    if c_en then cfg.enabled = v_en end
    local c_ar, v_ar = imgui.checkbox("Auto search", cfg.auto_run_search)
    if c_ar then cfg.auto_run_search = v_ar end
    local ci, vi = imgui.input_text("Filter (field/type)", cfg.filter, 64)
    if ci then cfg.filter = vi end
    if imgui.button("Search now") then pcall(run_ref_search); pcall(probe_singletons) end
    imgui.same_line()
    if imgui.button("Snapshot JSON") then pcall(take_snapshot) end
    imgui.text("snapshots: " .. cfg.snapshot_count)

    -- 相机地址
    imgui.separator()
    imgui.text("Camera addresses (反向匹配基准):")
    if next(_cam_addrs) then
        for addr, label in pairs(_cam_addrs) do
            imgui.text(string.format("  %s = %s", label, addr))
        end
    else
        imgui.text_colored("  (camera not resolved yet)", 0xFF888888)
    end

    -- 反向引用命中
    imgui.separator()
    imgui.text(string.format("Reverse reference hits: %d", #_last_ref_hits))
    for i, h in ipairs(_last_ref_hits) do
        imgui.text_colored(string.format("  [%d] %s.%s.%s  ->  %s",
            i, h.owner, h.component, h.field, h.refers_to), 0xFF00FF66)
    end
    if #_last_ref_hits == 0 then
        imgui.text_colored("  (no field references the camera yet)", 0xFF888888)
    end

    -- 单例探测
    imgui.separator()
    imgui.text(string.format("Camera singletons found: %d / %d",
        #_last_found_singletons, #CANDIDATE_SINGLETONS))
    for _, s in ipairs(_last_found_singletons) do
        if imgui.tree_node(s.name .. "##sing") then
            local addr = safe_addr(s.obj); if addr then _deep_visited[addr] = true end
            pcall(draw_obj_fields, s.obj, "sing/" .. s.name, 0)
            imgui.tree_pop()
        end
    end
    if #_last_found_singletons == 0 then
        imgui.text_colored("  (none of the candidate names resolved)", 0xFF888888)
    end

    -- 深度展开目标
    imgui.separator()
    imgui.text("Deep expand (引用型字段递归):")
    local scene = get_scene()
    local player = find_player(scene)
    local cam_go = get_camera_go()
    for owner, type_names in pairs(DEEP_TARGETS) do
        local go = (owner == "Player") and player or cam_go
        if go then
            if imgui.tree_node(owner .. " components##dt_" .. owner) then
                for _, tn in ipairs(type_names) do
                    local comp = get_component(go, tn)
                    if comp then
                        if imgui.tree_node(tn .. "##dtcomp_" .. tn) then
                            local addr = safe_addr(comp); if addr then _deep_visited[addr] = true end
                            pcall(draw_obj_fields, comp, "deep/" .. tn, 0)
                            imgui.tree_pop()
                        end
                    end
                end
                imgui.tree_pop()
            end
        else
            imgui.text_colored(owner .. ": <not found>", 0xFF888888)
        end
    end
end)

log.info("[Camera Ref Scanner] Loaded. Auto-searching camera references each second.")
