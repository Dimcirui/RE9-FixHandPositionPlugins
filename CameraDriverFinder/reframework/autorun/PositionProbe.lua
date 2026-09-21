-- PositionProbe.lua  v2  (防崩: 全程 pcall + 必定写 dump + 捕获错误)
-- 决定 GUI 补偿是否可行: 测 Gui_ui2010 容器/可见叶子的位置 getter 能不能读到值.
-- 试 (a)无参 (b)Vector3f out-param 两种调用, 并列出继承链上所有 position 相关方法.

local _guis = {}
re.on_pre_gui_draw_element(function(element, context)
    pcall(function()
        local addr
        pcall(function() addr = element:get_address() end)
        _guis[addr and string.format("%X", addr) or tostring(element)] = element
    end)
    return true
end)

local function gui_name(gui)
    local n = "?"
    pcall(function() local go=gui:call("get_GameObject"); if go then n=tostring(go:call("get_Name")) end end)
    return n
end
local function cname(c) local n; pcall(function() n=c:call("get_Name") end); return n and tostring(n) or "?" end
local function ctype(c) local t="?"; pcall(function() local td=c:get_type_definition(); if td then t=td:get_full_name() end end); return t end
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

local function read_vec(v)
    if v == nil then return nil end
    local x, y, z
    pcall(function() x = v.x end); pcall(function() y = v.y end); pcall(function() z = v.z end)
    if x == nil then pcall(function() x = v:get_x() end) end
    if y == nil then pcall(function() y = v:get_y() end) end
    if z == nil then pcall(function() z = v:get_z() end) end
    if x == nil and y == nil then return tostring(v) end
    return string.format("(%.2f, %.2f, %.2f)", tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0)
end

local function all_inherited_methods(c)
    local out, seen = {}, {}
    local td
    pcall(function() td = c:get_type_definition() end)
    for _ = 1, 30 do
        if not td then break end
        pcall(function()
            for _, m in ipairs(td:get_methods()) do
                local mn; pcall(function() mn = m:get_name() end)
                if mn and not seen[mn] then seen[mn]=true; table.insert(out, mn) end
            end
        end)
        local parent; pcall(function() parent = td:get_parent_type() end)
        if not parent or parent == td then break end
        td = parent
    end
    table.sort(out)
    return out
end

local GETTERS = { "get_GlobalPosition","get_Position","get_LocalPosition","getRelativePosition","get_WorldPosition","get_ScreenPosition" }
local CONTAINERS = { main=true, layout=true, type0=true, type1=true, type2=true, type3=true, type4=true, type5=true, type6=true, type7=true, type8=true }
local LEAVES = { door_text=true, get_item=true, use_item=true, use_sub_weapon=true, use_binoculars=true, bg_btn=true, arrow=true, text=true }

local function probe_control(c)
    local r = { name = cname(c), type = ctype(c), vis = cvis(c), results = {} }
    for _, g in ipairs(GETTERS) do
        local entry = { getter = g }
        pcall(function()
            local v = c:call(g)
            local s = read_vec(v)
            entry.noarg = s
        end)
        pcall(function()
            if Vector3f and Vector3f.new then
                local v0 = Vector3f.new(0, 0, 0)
                c:call(g, v0)
                entry.outparam = read_vec(v0)
            else
                entry.outparam_note = "Vector3f.new unavailable"
            end
        end)
        table.insert(r.results, entry)
    end
    local allm = all_inherited_methods(c)
    r.pos_methods = {}
    for _, mn in ipairs(allm) do
        local lo = mn:lower()
        if lo:find("position") or lo:find("global") or lo:find("local") or lo:find("world") or lo:find("relative") or lo:find("screen") then
            table.insert(r.pos_methods, mn)
        end
    end
    return r
end

local dump_count = 0
local function probe()
    local out = { timestamp = os.date("%Y-%m-%d %H:%M:%S"), targets = {} }

    local ok, err = pcall(function()
        local ctrl_td = sdk.find_type_definition("via.gui.Control")
        local rt
        if ctrl_td then pcall(function() rt = ctrl_td:get_runtime_type() end) end
        if not rt then out.error = "no runtime_type for via.gui.Control"; return end

        out.gui_root_count = 0
        local found_ui2010 = false
        for _, gui in pairs(_guis) do
            out.gui_root_count = out.gui_root_count + 1
            local gname = gui_name(gui)
            if gname == "Gui_ui2010" and not found_ui2010 then
                found_ui2010 = true
                out.ui2010_addr_ok = true
                local ok_fo, res = pcall(function() return gui:call("findObjects", rt) end)
                if not ok_fo then
                    out.find_error = tostring(res):sub(1, 300)
                else
                    local list = try_iterate(res)
                    out.find_count = list and #list or 0
                    if list then
                        for _, c in ipairs(list) do
                            local nm = cname(c)
                            local want = CONTAINERS[nm] or (cvis(c) and LEAVES[nm])
                            if want then
                                local ok2, res2 = pcall(probe_control, c)
                                if ok2 and res2 then table.insert(out.targets, res2) end
                            end
                        end
                    end
                end
            end
        end
        if not found_ui2010 then out.note = "Gui_ui2010 not in cache" end
    end)
    if not ok then out.fatal_error = tostring(err):sub(1, 500) end

    out.target_count = #out.targets
    dump_count = dump_count + 1
    local fn = "GuiPromptFinder/pos_probe_" .. string.format("%03d", dump_count) .. ".json"
    local ok_d, err_d = pcall(json.dump_file, fn, out)
    if not ok_d then out.dump_error = tostring(err_d) end
    log.info("[PositionProbe] "..fn.."  targets="..out.target_count.."  err="..tostring(out.fatal_error or out.find_error or "none"))
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Position Probe") then return end
    local ok, err = pcall(function()
        if imgui.button("PROBE POSITION (look at an item)") then pcall(probe) end
        imgui.text("对准物品 -> PROBE -> 告诉我一声")
    end)
    if not ok then imgui.text_colored("UI ERR: "..tostring(err), 0xFF0000FF) end
end)

log.info("[PositionProbe v2] Loaded.")
