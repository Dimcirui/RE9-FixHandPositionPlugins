-- ReticleFinder.lua  v6
-- 目标: Gui_ui2022 = 墙上阻挡准星 (屏幕空间 GUI, ViewType=0).
-- 关键发现 (v5 deep dump):
--   - 根 Transform/矩阵写无效 (ViewType=0, 位置不由 GO Transform 驱动)
--   - 真正锚点 = layout 子 Panel (pos=(761,861,1) 像素), 游戏把世界命中点
--     app.UI2022GuiBehavior._OpenParam.Position 投影成像素写进去
-- 模式:
--   layout px  : 对 layout 像素偏移 (2010 交互提示同款累积安全挪法)   [先试这个]
--   REPROJECT  : 读 _OpenParam.Position, 用当前相机 ViewProj 重投影 -> layout 绝对定位
--                (这就是最终修复方案的原型: 相机偏移后游戏还在用旧投影 -> 重投影即修正)
--   abs px     : layout 绝对设为 Test X/Y (确认完全控制权)
--   HIDE       : layout set_Visible(false)
-- 用法: 贴墙让准星出现 -> LOCKED -> Enable -> 拖.

local cfg = {
    test_enabled = false,
    x = 0, y = 0,
    mode = 0,   -- 0=layout px 1=reproject 2=abs px 3=hide
}

local _root, _root_key, _root_seen
local _layout, _beh
local _beh_type
local _st = {}          -- delta 模式累积安全 { last_set={x,y}, prev_ox, prev_oy }
local _diag = { layout_pos = nil, layout_global = nil, open_pos = nil, fov = nil, reproject = "-", mode_txt = "-" }
local _err = nil

local ctrl_td, rt
pcall(function() ctrl_td = sdk.find_type_definition("via.gui.Control"); rt = ctrl_td and ctrl_td:get_runtime_type() end)

------------------------------------------------------
-- helpers
------------------------------------------------------
local function gui_name(g) local n="?"; pcall(function() local go=g:call("get_GameObject"); if go then n=tostring(go:call("get_Name")) end end); return n end

local function get_vec(c, getter)
    local v
    pcall(function() v = c:call(getter) end)
    if v == nil then return nil end
    local x,y,z
    pcall(function() x = v.x end); pcall(function() y = v.y end); pcall(function() z = v.z end)
    if x == nil then pcall(function() x = v:get_x() end) end
    if y == nil then pcall(function() y = v:get_y() end) end
    if z == nil then pcall(function() z = v:get_z() end) end
    return { x = tonumber(x) or 0, y = tonumber(y) or 0, z = tonumber(z) or 0 }
end

local function elem_key(element)
    local addr
    pcall(function() addr = element:get_address() end)
    return addr and string.format("%X", addr) or tostring(element)
end

------------------------------------------------------
-- 从根解析 layout / behavior / 世界命中点
------------------------------------------------------
local function resolve_parts(root)
    if not _beh_type then _beh_type = sdk.typeof("app.UI2022GuiBehavior") end
    local go; pcall(function() go = root:call("get_GameObject") end)
    if not go then return end
    local beh; pcall(function() beh = go:call("getComponent(System.Type)", _beh_type) end)
    if beh then
        _beh = beh
        local lc; pcall(function() lc = beh:get_field("_LayoutControl") end)
        if lc then _layout = lc end
    end
end

local function get_open_world_pos()
    if not _beh then return nil end
    local op; pcall(function() op = _beh:get_field("_OpenParam") end)
    if not op then return nil end
    local p; pcall(function() p = op:get_field("<Position>k__BackingField") end)
    if not p then pcall(function() p = op:get_field("Position") end) end
    if not p then return nil end
    local x, y, z
    pcall(function() x = tonumber(p.x) end); pcall(function() y = tonumber(p.y) end); pcall(function() z = tonumber(p.z) end)
    if x == nil then pcall(function() x = tonumber(p:get_x()) end) end
    if y == nil then pcall(function() y = tonumber(p:get_y()) end) end
    if z == nil then pcall(function() z = tonumber(p:get_z()) end) end
    if not (x and y and z) then return nil end
    return { x = x, y = y, z = z }
end

------------------------------------------------------
-- REPROJECT: 世界点 + GUI 自己的 SceneView 相机 -> 屏幕 px
--   (用 GUI View 的 PrimaryCamera 的 ViewProjMatrix, 与游戏投影同源;
--    相机已被 CameraOffset 在 LockScene 偏移过 -> 结果即"修正后的正确位置")
------------------------------------------------------
local function reproject(root, wp)
    local view; pcall(function() view = root:call("get_View") end)
    if not view then return nil, "no view" end
    local cam; pcall(function() cam = view:call("get_SceneView"):call("get_PrimaryCamera") end)
    if not cam then return nil, "no cam" end
    local vp; pcall(function() vp = cam:call("get_ViewProjMatrix") end)
    if not vp then return nil, "no vp" end
    -- 列主序: vp[col] = vec4
    local c0, c1, c2, c3
    local okm = pcall(function()
        c0 = { x = vp[0].x, y = vp[0].y, z = vp[0].z, w = vp[0].w }
        c1 = { x = vp[1].x, y = vp[1].y, z = vp[1].z, w = vp[1].w }
        c2 = { x = vp[2].x, y = vp[2].y, z = vp[2].z, w = vp[2].w }
        c3 = { x = vp[3].x, y = vp[3].y, z = vp[3].z, w = vp[3].w }
    end)
    if not okm then return nil, "vp read fail" end
    local clip = {
        x = c0.x*wp.x + c1.x*wp.y + c2.x*wp.z + c3.x,
        y = c0.y*wp.x + c1.y*wp.y + c2.y*wp.z + c3.y,
        z = c0.z*wp.x + c1.z*wp.y + c2.z*wp.z + c3.z,
        w = c0.w*wp.x + c1.w*wp.y + c2.w*wp.z + c3.w,
    }
    if math.abs(clip.w) < 1e-9 then return nil, "w~0" end
    if clip.w <= 0 then return nil, "behind" end
    local ndc = { x = clip.x / clip.w, y = clip.y / clip.w }
    -- 屏幕 size: View.ScreenSize, 兜底 imgui
    local W, H
    pcall(function()
        local ss = view:call("get_ScreenSize")
        W = tonumber(ss.x); H = tonumber(ss.y)
    end)
    if not (W and H and W > 1) then
        pcall(function() local io = imgui.get_io(); W = io.DisplaySize.x; H = io.DisplaySize.y end)
    end
    if not (W and H) then return nil, "no size" end
    local fov; pcall(function() fov = cam:call("get_FOV") end)
    _diag.fov = fov and string.format("%.1f", tonumber(fov)) or "?"
    -- GUI 像素坐标: 左上原点, y 向下
    return { x = (ndc.x * 0.5 + 0.5) * W, y = (0.5 - ndc.y * 0.5) * H }, string.format("ndc(%.3f,%.3f) %dx%d", ndc.x, ndc.y, W, H)
end

------------------------------------------------------
-- 应用 (根元素 pre-draw 时; 根先画, 子树随后用新位置)
------------------------------------------------------
local function apply(root)
    if not cfg.test_enabled then return end
    resolve_parts(root)
    if not _layout then return end

    if cfg.mode == 0 then
        -- 像素 delta (累积安全)
        local cur = get_vec(_layout, "get_Position")
        if not cur then return end
        local ox, oy = cfg.x, cfg.y
        local nx, ny
        if _st.last_set then
            if math.abs(cur.x - _st.last_set.x) < 1e-3 and math.abs(cur.y - _st.last_set.y) < 1e-3 then
                nx = cur.x - _st.prev_ox + ox; ny = cur.y - _st.prev_oy + oy
            else
                nx = cur.x + ox; ny = cur.y + oy
            end
        else
            nx = cur.x + ox; ny = cur.y + oy
        end
        pcall(function() _layout:call("set_Position", Vector3f.new(nx, ny, cur.z)) end)
        _st = { last_set = { x = nx, y = ny }, prev_ox = ox, prev_oy = oy }
        _diag.mode_txt = string.format("layout px -> (%.1f, %.1f)", nx, ny)

    elseif cfg.mode == 1 then
        -- 重投影 (绝对)
        local wp = get_open_world_pos()
        if not wp then _diag.reproject = "no open pos"; return end
        local sp, info = reproject(root, wp)
        _diag.reproject = info or "?"
        if not sp then return end
        local cur = get_vec(_layout, "get_Position")
        local z = cur and cur.z or 1.0
        pcall(function() _layout:call("set_Position", Vector3f.new(sp.x, sp.y, z)) end)
        _diag.mode_txt = string.format("reproject -> (%.1f, %.1f)", sp.x, sp.y)

    elseif cfg.mode == 2 then
        local cur = get_vec(_layout, "get_Position")
        local z = cur and cur.z or 1.0
        pcall(function() _layout:call("set_Position", Vector3f.new(cfg.x, cfg.y, z)) end)
        _diag.mode_txt = string.format("abs -> (%.1f, %.1f)", cfg.x, cfg.y)

    else
        pcall(function() _layout:call("set_Visible", false) end)
        _diag.mode_txt = "hidden"
    end
end

re.on_pre_gui_draw_element(function(element, context)
    pcall(function()
        if gui_name(element) ~= "Gui_ui2022" then return end
        _root = element
        local k = elem_key(element)
        if k ~= _root_key then
            _root_key = k
            _layout = nil; _beh = nil; _st = {}
        end
        _root_seen = os.clock()
        _diag.layout_pos = get_vec(_layout or element, "get_Position")
        if _layout then _diag.layout_global = get_vec(_layout, "get_GlobalPosition") end
        _diag.open_pos = get_open_world_pos()
        apply(element)
    end)
    return true
end)

------------------------------------------------------
-- UI
------------------------------------------------------
local function fmt(v, n) if not v then return "-" end return string.format("(%.2f, %.2f, %.2f)", v.x, v.y, v.z) end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Reticle Finder") then return end
    local ok, err = pcall(function()
        local locked = _root ~= nil and (os.clock() - (_root_seen or 0)) < 1.0
        if locked then
            imgui.text_colored("Target: LOCKED Gui_ui2022", 0xFF00FF66)
        else
            imgui.text("Target: 等待... (贴墙让阻挡准星出现)")
        end

        local ce, ve = imgui.checkbox("Enable test##rf", cfg.test_enabled)
        if ce then
            cfg.test_enabled = ve
            _st = {}
            if not ve and _layout then pcall(function() _layout:call("set_Visible", true) end) end
        end
        imgui.text("mode:")
        imgui.same_line()
        if imgui.button(cfg.mode == 0 and "[*layout px*]" or " layout px ") then cfg.mode = 0; _st = {} end
        imgui.same_line()
        if imgui.button(cfg.mode == 1 and "[*REPROJECT*]" or " REPROJECT ") then cfg.mode = 1; _st = {} end
        imgui.same_line()
        if imgui.button(cfg.mode == 2 and "[*abs px*]" or " abs px ") then cfg.mode = 2; _st = {} end
        imgui.same_line()
        if imgui.button(cfg.mode == 3 and "[*HIDE*]" or " HIDE ") then cfg.mode = 3; _st = {} end

        local dx, vx = imgui.slider_float("X##rf", cfg.x, -400, 400, "%.0f")
        if dx then cfg.x = vx; _st = {} end
        local dy, vy = imgui.slider_float("Y##rf", cfg.y, -400, 400, "%.0f")
        if dy then cfg.y = vy; _st = {} end

        imgui.separator()
        imgui.text(string.format("layout pos:    %s", fmt(_diag.layout_pos)))
        imgui.text(string.format("layout global: %s", fmt(_diag.layout_global)))
        imgui.text(string.format("open pos(世界): %s", fmt(_diag.open_pos)))
        imgui.text(string.format("gui cam FOV: %s | reproject: %s", _diag.fov or "-", _diag.reproject))
        imgui.text(string.format("apply: %s", _diag.mode_txt))
        if _err then imgui.text_colored("err: " .. _err, 0xFF0000FF) end
    end)
    if not ok then imgui.text_colored("UI ERR: " .. tostring(err), 0xFF0000FF) end
end)

log.info("[ReticleFinder v6] Loaded. (target layout Panel via _LayoutControl; modes: px/reproject/abs/hide)")
