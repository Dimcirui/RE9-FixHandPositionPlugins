-- CameraBlenderHook.lua  v1
-- Hook app.CameraBlender 的方法, 用前后快照对比定位"哪一步把位置写进相机"
--
-- 思路:
--   每个 hook 方法在 pre 快照 [blender._CameraPosition/_RequestPosition/_RequestRotation
--   + MainCamera.Transform.Position], post 再快照一次。若 post 与 pre 不同,
--   说明该方法改变了对应值 —— 改变 MainCamera Transform 的即为最终写入者。
--   不依赖 hook 的 args 索引, 只用它做时序信号。
--
-- 相机写者链(已确认): Player -> app.PlayerCameraPositionSetting._CameraBlender -> MainCamera

local OUTPUT_DIR = "CamDriverFind/"

local cfg = {
    enabled = true,
    logging = true,          -- hook 是否记录 (关掉则只空转)
    hook_all_filtered = false,
    custom_method = "",
    snapshot_count = 0,
}

------------------------------------------------------
-- 方法名匹配 (用于过滤候选 hook 方法)
------------------------------------------------------
local function is_candidate_method(name)
    local n = name:lower()
    if n == "update" or n == "lateupdate" then return true end
    if n:find("lateupdate") or n:find("update") then return true end
    if n:find("exec") or n:find("apply") or n:find("blend") then return true end
    if n:find("calc") or n:find("step") or n:find("write") then return true end
    return false
end

------------------------------------------------------
-- 缓存
------------------------------------------------------
local _blender_td = sdk.find_type_definition("app.CameraBlender")
local _methods = {}          -- { m=, name=, num_params=, hooked=, enabled=, count=, changed_cam=, changed_field=, last_note= }
local _log_ring = {}         -- 最近 N 条事件
local LOG_MAX = 200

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

local _blender_ref, _blender_go_name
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
    if ok_b and b then
        _blender_ref = b
        _blender_go_name = (pcall(function() return player:get_Name() end) and player:get_Name()) or "Player"
        return b
    end
    return nil
end

------------------------------------------------------
-- 快照
------------------------------------------------------
local function vec3_to_table(v)
    if not v then return nil end
    local ok, x, y, z = pcall(function() return v.x, v.y, v.z end)
    if ok then return { x = x, y = y, z = z } end
    return nil
end

local function quat_to_table(q)
    if not q then return nil end
    local ok, x, y, z, w = pcall(function() return q.x, q.y, q.z, q.w end)
    if ok then return { x = x, y = y, z = z, w = w } end
    return nil
end

local function vec_eq(a, b)
    if a == nil or b == nil then return a == b end
    return a.x == b.x and a.y == b.y and a.z == b.z
end

local function quat_eq(a, b)
    if a == nil or b == nil then return a == b end
    return a.x == b.x and a.y == b.y and a.z == b.z and a.w == b.w
end

local function snap_blender()
    local b = get_blender()
    if not b then return nil end
    local function gf(name)
        local ok, v = pcall(b.get_field, b, name)
        return ok and v or nil
    end
    return {
        cam_pos    = vec3_to_table(gf("_CameraPosition")),
        req_pos    = vec3_to_table(gf("_RequestPosition")),
        cam_rot    = quat_to_table(gf("_CameraRotation")),
        req_rot    = quat_to_table(gf("_RequestRotation")),
        req_fov    = gf("_RequestFOV"),
    }
end

local function snap_camera_pos()
    local t = get_camera_transform()
    if not t then return nil end
    local ok, p = pcall(t.call, t, "get_Position")
    return ok and vec3_to_table(p) or nil
end

local function diff_blender(pre, post)
    if not pre or not post then return nil end
    local d = {}
    if not vec_eq(pre.cam_pos, post.cam_pos) then d.cam_pos = { pre.cam_pos, post.cam_pos } end
    if not vec_eq(pre.req_pos, post.req_pos) then d.req_pos = { pre.req_pos, post.req_pos } end
    if not quat_eq(pre.cam_rot, post.cam_rot) then d.cam_rot = true end
    if not quat_eq(pre.req_rot, post.req_rot) then d.req_rot = true end
    if pre.req_fov ~= post.req_fov then d.req_fov = { pre.req_fov, post.req_fov } end
    return (next(d) and d or nil)
end

------------------------------------------------------
-- 日志环
------------------------------------------------------
local function push_log(entry)
    table.insert(_log_ring, entry)
    while #_log_ring > LOG_MAX do table.remove(_log_ring, 1) end
end

local function vec_str(v)
    if not v then return "(nil)" end
    if v.w then return string.format("(%.3f,%.3f,%.3f,%.3f)", v.x, v.y, v.z, v.w) end
    return string.format("(%.3f,%.3f,%.3f)", v.x, v.y, v.z)
end

------------------------------------------------------
-- 方法枚举
------------------------------------------------------
local function enumerate_methods()
    _methods = {}
    if not _blender_td then return 0 end
    local ok, methods = pcall(_blender_td.get_methods, _blender_td)
    if not ok or not methods then return 0 end
    local seen = {}
    for _, m in ipairs(methods) do
        local ok_n, n = pcall(m.get_name, m)
        if ok_n and n and not seen[n] then
            seen[n] = true
            local ok_np, np = pcall(m.get_num_params, m)
            local entry = { m = m, name = n, num_params = (ok_np and np or -1),
                            hooked = false, enabled = false, count = 0,
                            changed_cam = false, changed_field = false, last_note = "" }
            table.insert(_methods, entry)
        end
    end
    return #_methods
end

enumerate_methods()

------------------------------------------------------
-- Hook 安装
------------------------------------------------------
local function install_hook(entry)
    if entry.hooked then return true end
    local ok, err = pcall(sdk.hook, entry.m,
        function(args)
            if not cfg.enabled or not cfg.logging or not entry.enabled then return end
            entry._pre_blender = snap_blender()
            entry._pre_cam = snap_camera_pos()
        end,
        function(retval)
            if not cfg.enabled or not cfg.logging or not entry.enabled then return retval end
            local post_b = snap_blender()
            local post_cam = snap_camera_pos()
            entry.count = entry.count + 1
            local db = diff_blender(entry._pre_blender, post_b)
            local cam_changed = not vec_eq(entry._pre_cam, post_cam)
            if db then entry.changed_field = true end
            if cam_changed then entry.changed_cam = true end
            if db or cam_changed then
                local parts = {}
                if db and db.cam_pos then
                    parts[#parts+1] = string.format("_CameraPosition %s->%s",
                        vec_str(db.cam_pos[1]), vec_str(db.cam_pos[2]))
                end
                if db and db.req_pos then
                    parts[#parts+1] = string.format("_RequestPosition %s->%s",
                        vec_str(db.req_pos[1]), vec_str(db.req_pos[2]))
                end
                if db and db.cam_rot then parts[#parts+1] = "_CameraRotation" end
                if db and db.req_rot then parts[#parts+1] = "_RequestRotation" end
                if db and db.req_fov then
                    parts[#parts+1] = string.format("_RequestFOV %s->%s",
                        tostring(db.req_fov[1]), tostring(db.req_fov[2]))
                end
                if cam_changed then
                    parts[#parts+1] = string.format("MainCam.Transform %s->%s",
                        vec_str(entry._pre_cam), vec_str(post_cam))
                end
                entry.last_note = table.concat(parts, "  |  ")
                push_log({
                    t = os.clock(), method = entry.name, count = entry.count,
                    changed_cam = cam_changed, changed_field = (db ~= nil), note = entry.last_note,
                })
            end
            entry._pre_blender = nil
            entry._pre_cam = nil
            return retval
        end)
    if ok then
        entry.hooked = true
        entry.enabled = true
        return true
    else
        entry.last_note = "HOOK ERR: " .. tostring(err)
        return false
    end
end

local function hook_all_filtered()
    for _, e in ipairs(_methods) do
        if is_candidate_method(e.name) then install_hook(e) end
    end
end

local function hook_by_name(name)
    if not name or name == "" then return false end
    for _, e in ipairs(_methods) do
        if e.name == name then install_hook(e); return true end
    end
    return false
end

------------------------------------------------------
-- JSON 快照
------------------------------------------------------
local function dump_blender_state()
    local b = get_blender()
    if not b then return { __error = "blender not resolved" } end
    local function gf(name)
        local ok, v = pcall(b.get_field, b, name)
        return ok and v or nil
    end
    return {
        blender_addr = (pcall(function() return tostring(b:get_address()) end) and tostring(b:get_address())) or "?",
        camera_position = vec_str(vec3_to_table(gf("_CameraPosition"))),
        request_position = vec_str(vec3_to_table(gf("_RequestPosition"))),
        camera_rotation = vec_str(quat_to_table(gf("_CameraRotation"))),
        request_rotation = vec_str(quat_to_table(gf("_RequestRotation"))),
        request_fov = gf("_RequestFOV"),
        maincam_transform = vec_str(snap_camera_pos()),
    }
end

local function take_snapshot()
    local out = {
        timestamp = os.clock(),
        blender_state = dump_blender_state(),
        hooks = {},
        recent_log = _log_ring,
    }
    for _, e in ipairs(_methods) do
        if e.hooked then
            table.insert(out.hooks, {
                name = e.name, count = e.count,
                changed_cam = e.changed_cam, changed_field = e.changed_field,
                last_note = e.last_note,
            })
        end
    end
    cfg.snapshot_count = cfg.snapshot_count + 1
    local fn = OUTPUT_DIR .. "blender_hook_" .. string.format("%03d", cfg.snapshot_count) .. ".json"
    json.dump_file(fn, out)
    log.info("[CamBlenderHook] snapshot #" .. cfg.snapshot_count .. " -> " .. fn)
end

------------------------------------------------------
-- UI
------------------------------------------------------
re.on_draw_ui(function()
    if not imgui.collapsing_header("Camera Blender Hook") then return end

    local c1, v1 = imgui.checkbox("Enabled", cfg.enabled)
    if c1 then cfg.enabled = v1 end
    local c2, v2 = imgui.checkbox("Logging", cfg.logging)
    if c2 then cfg.logging = v2 end
    imgui.same_line()
    if imgui.button("Refresh methods") then enumerate_methods() end
    imgui.same_line()
    if imgui.button("Snapshot JSON") then pcall(take_snapshot) end
    imgui.text(string.format("blender type: %s  | methods: %d | snapshots: %d",
        _blender_td and "found" or "NOT FOUND", #_methods, cfg.snapshot_count))

    -- 实时 blender 状态
    imgui.separator()
    imgui.text("Live blender state:")
    local st = snap_blender()
    local cam = snap_camera_pos()
    if st then
        imgui.text("  _CameraPosition : " .. vec_str(st.cam_pos))
        imgui.text("  _RequestPosition: " .. vec_str(st.req_pos))
        imgui.text("  _CameraRotation : " .. vec_str(st.cam_rot))
        imgui.text("  _RequestRotation: " .. vec_str(st.req_rot))
        imgui.text("  _RequestFOV     : " .. tostring(st.req_fov))
    else
        imgui.text_colored("  (blender not resolved)", 0xFF888888)
    end
    imgui.text("  MainCam.Transform: " .. vec_str(cam))

    -- Hook 操作
    imgui.separator()
    imgui.text("Hook methods (勾选=启用记录, 自动安装 hook):")
    if imgui.button("Hook all (update/lateUpdate/exec/apply/blend/calc...)") then hook_all_filtered() end
    imgui.same_line()
    local cm, cmm = imgui.input_text("##custommethod", cfg.custom_method, 64)
    if cm then cfg.custom_method = cmm end
    imgui.same_line()
    if imgui.button("Hook by name") then hook_by_name(cfg.custom_method) end

    imgui.spacing()
    for _, e in ipairs(_methods) do
        if is_candidate_method(e.name) or e.hooked then
            imgui.push_id(e.name)
            local ch, nv = imgui.checkbox(e.name .. " (params:" .. e.num_params .. ")", e.enabled)
            if ch then
                e.enabled = nv
                if nv and not e.hooked then install_hook(e) end
            end
            imgui.same_line()
            local flags = ""
            if e.hooked then
                flags = flags .. "[hooked "
                if e.changed_cam then flags = flags .. "CAM! " end
                if e.changed_field then flags = flags .. "FLD! " end
                flags = flags .. "x" .. e.count .. "]"
            else
                flags = "[off]"
            end
            if e.changed_cam then
                imgui.text_colored(flags, 0xFF00FF66)
            else
                imgui.text(flags)
            end
            if e.last_note ~= "" then
                imgui.text("    " .. e.last_note)
            end
            imgui.pop_id()
        end
    end

    -- 事件日志
    imgui.separator()
    imgui.text(string.format("Recent events (last %d):", #_log_ring))
    local start = math.max(1, #_log_ring - 30 + 1)
    for i = #_log_ring, start, -1 do
        local ev = _log_ring[i]
        local tag = ev.changed_cam and "[CAM]" or (ev.changed_field and "[fld]" or "[?]")
        local col = ev.changed_cam and 0xFF00FF66 or 0xFFCCCCCC
        imgui.text_colored(string.format("  %.3f %s x%d %s  %s",
            ev.t, tag, ev.count, ev.method, ev.note), col)
    end
end)

log.info("[Camera Blender Hook] Loaded. type=" .. (_blender_td and "app.CameraBlender found" or "NOT FOUND"))
