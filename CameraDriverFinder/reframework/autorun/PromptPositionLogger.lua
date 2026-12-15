-- PromptPositionLogger.lua
-- 实时测量箭头/光圈/按键提示的 GlobalPosition(含深度z) + 相机位置.
-- 操作: 对准物品 -> 看实时值 -> 改相机偏移 -> Capture 记一行 -> 重复 -> Dump JSON
-- 目的: 收集 (相机delta, 三部件屏幕位移, 深度) 数据, 数学建模出每个部件的补偿公式.

local _guis = {}
re.on_pre_gui_draw_element(function(el, ctx)
    pcall(function()
        local a; pcall(function() a = el:get_address() end)
        _guis[a and string.format("%X",a) or tostring(el)] = el
    end)
    return true
end)

local function gui_name(g) local n="?"; pcall(function() local go=g:call("get_GameObject"); if go then n=tostring(go:call("get_Name")) end end); return n end
local function cname(c) local n; pcall(function() n=c:call("get_Name") end); return n and tostring(n) or "?" end
local function cvis(c) local v; pcall(function() local r=c:call("get_Visible"); v=(r==true or r==1) and true or false end); return v end

local function try_iterate(arr)
    if arr == nil then return nil end
    local n
    for _, m in ipairs({"get_Count","get_Length","get_Size"}) do
        pcall(function() n = arr:call(m) end); n = tonumber(n); if n then break end
    end
    if not n then pcall(function() n = tonumber(#arr) end) end
    if not n then return nil end
    local out = {}
    for i = 0, n - 1 do
        local e
        for _, m in ipairs({"get_Item","get_Value","get_Element"}) do
            pcall(function() e = arr:call(m, i) end); if e then break end
        end
        if not e then pcall(function() e = arr[i] end) end
        if e then table.insert(out, e) end
    end
    return out, n
end

local function read_vec(c, getter)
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

local ctrl_td, rt
pcall(function() ctrl_td = sdk.find_type_definition("via.gui.Control"); rt = ctrl_td:get_runtime_type() end)

local function find_ui2010()
    for _, g in pairs(_guis) do if gui_name(g) == "Gui_ui2010" then return g end end
    return nil
end

local function find_components()
    local gui = find_ui2010()
    if not gui or not rt then return nil end
    local list = try_iterate(gui:call("findObjects", rt))
    if not list then return nil end
    local comps = {}
    for _, c in ipairs(list) do
        if cvis(c) then
            local nm = cname(c)
            if (nm == "arrow" or nm == "circle_line" or nm == "bg_btn") and not comps[nm] then
                comps[nm] = c
            end
        end
    end
    return comps
end

local function get_camera_pos()
    local ok, cam = pcall(sdk.get_primary_camera)
    if not ok or not cam then return nil end
    local pos
    pcall(function()
        local go = cam:call("get_GameObject")
        local t = go and go:call("get_Transform")
        pos = t and t:call("get_Position")
    end)
    if not pos then return nil end
    return { x = tonumber(pos.x) or 0, y = tonumber(pos.y) or 0, z = tonumber(pos.z) or 0 }
end

local rows = {}
local dump_count = 0

local function snapshot()
    local comps = find_components()
    local cam = get_camera_pos()
    local row = { n = #rows + 1, t = os.time(), cam = cam }
    for _, key in ipairs({"arrow","circle_line","bg_btn"}) do
        local c = comps and comps[key]
        if c then
            row[key] = {
                global = read_vec(c, "get_GlobalPosition"),
                localp = read_vec(c, "get_Position"),
            }
        end
    end
    table.insert(rows, row)
end

local function dump_rows()
    dump_count = dump_count + 1
    local fn = "GuiPromptFinder/pos_log_" .. string.format("%03d", dump_count) .. ".json"
    json.dump_file(fn, { rows = rows })
    log.info("[PromptPosLogger] dumped "..#rows.." rows -> "..fn)
end

local function fv(v) if not v then return "(nil)" end return string.format("(%.2f, %.2f, %.2f)", v.x, v.y, v.z) end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Prompt Position Logger") then return end
    local ok, err = pcall(function()
        local comps = find_components()
        local cam = get_camera_pos()
        imgui.text("camera pos: "..fv(cam))
        for _, key in ipairs({"arrow","circle_line","bg_btn"}) do
            local c = comps and comps[key]
            if c then
                local g = read_vec(c, "get_GlobalPosition")
                local lp = read_vec(c, "get_Position")
                imgui.text(string.format("%-12s global=%s  local=%s", key, fv(g), fv(lp)))
            else
                imgui.text(string.format("%-12s (not found)", key))
            end
        end

        imgui.separator()
        if imgui.button("Capture") then pcall(snapshot) end
        imgui.same_line()
        if imgui.button("Clear") then rows = {} end
        imgui.same_line()
        if imgui.button("Dump JSON") then pcall(dump_rows) end
        imgui.text(string.format("captured rows: %d", #rows))

        imgui.separator()
        imgui.text("Steps:")
        imgui.text("1. Cam offset 0, face item, Capture (baseline)")
        imgui.text("2. Cam offset X=0.5, Capture")
        imgui.text("3. X=1.0 -> Capture; Y=0.5 -> Capture")
        imgui.text("4. different distance item, repeat")
        imgui.text("5. Dump JSON, tell me")
    end)
    if not ok then imgui.text_colored("UI ERR: "..tostring(err), 0xFF0000FF) end
end)

log.info("[Prompt Position Logger] Loaded.")
