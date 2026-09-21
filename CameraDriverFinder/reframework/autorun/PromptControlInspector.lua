-- PromptControlInspector.lua  v1
-- 为"GUI 控件补偿修法"做最后一次聚焦诊断:
--  - 下钻 Gui_ui2010 提示候选控件的子树 (getChildren), 找到真正的 Text (get_Message)
--  - 读位置 getter 的值 (get_GlobalPosition 等), 检测可用的 set_ 方法
--  - 记录父链 + 类型分布
-- 用法: 对准一个可交互物品(让提示出现) -> INSPECT -> 告诉我一声

local KW = { "door_text","get_item","use_item","use_sub_weapon","use_binoculars","alart","icon_object",
             "circle_line","bg_btn","arrow","spot","hold","unable","text","label","num","item_icon" }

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

local POS_GETTERS = { "get_GlobalPosition","get_Position","getRelativePosition","get_WorldPosition",
                      "get_LocalPosition","get_ScreenPosition","get_AnchorOffset","get_Pivot" }

local function fmt_vec(v)
    if v == nil then return nil end
    local x = rawget(v,"x") or v.x
    local y = rawget(v,"y") or v.y
    local z = rawget(v,"z") or v.z
    if x == nil and y == nil then return tostring(v) end
    return string.format("(%.2f,%.2f,%.2f)", tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0)
end

-- 遍历未知集合 -> lua 列表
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

local function ctrl_name(c)
    local n
    pcall(function() n = c:call("get_Name") end)
    return n and tostring(n) or "?"
end
local function ctrl_type(c)
    local t = "?"
    pcall(function() local td=c:get_type_definition(); if td then t=td:get_full_name() end end)
    return t
end
local function hit_kw(name)
    if not name then return false end
    local lo = name:lower()
    for _, k in ipairs(KW) do if lo:find(k, 1, true) then return true end end
    return false
end

-- 收集类型层级里所有 set_*Position*/set_*Global*/set_*World* 方法
local function find_pos_setters(c)
    local out = {}
    local td
    pcall(function() td = c:get_type_definition() end)
    local seen = {}
    for _ = 1, 20 do
        if not td then break end
        pcall(function()
            for _, m in ipairs(td:get_methods()) do
                local mn; pcall(function() mn = m:get_name() end)
                if mn and (mn:find("^set_.*Position") or mn:find("^set_.*Global") or mn:find("^set_.*World") or mn == "set_Position" or mn == "set_GlobalPosition") and not seen[mn] then
                    seen[mn] = true; table.insert(out, mn)
                end
            end
        end)
        local parent
        pcall(function() parent = td:get_parent_type() end)
        if not parent or parent == td then break end
        td = parent
    end
    table.sort(out)
    return out
end

-- 读位置 getter 的值
local function probe_pos(c)
    local out = {}
    for _, g in ipairs(POS_GETTERS) do
        pcall(function()
            local v = c:call(g)
            local s = fmt_vec(v)
            if s then out[g] = s end
        end)
    end
    return out
end

-- 读 Text 的 Message
local function probe_message(c)
    local msg
    pcall(function() local v = c:call("get_Message"); if v and tostring(v) ~= "" then msg = tostring(v) end end)
    if not msg then pcall(function() local v = c:call("get_Text"); if v and tostring(v) ~= "" then msg = tostring(v) end end) end
    return msg
end

-- 父链
local function parent_chain(c)
    local chain = {}
    local cur = c
    for _ = 1, 12 do
        local p
        pcall(function() p = cur:call("get_Parent") end)
        if not p then break end
        table.insert(chain, ctrl_name(p) .. ":" .. ctrl_type(p))
        cur = p
    end
    return chain
end

-- 下钻子树 (getChildren), 记录后代里的 Text (message) 和结构
local function walk_descendants(c, depth, out)
    if depth > 6 then return end
    local children
    pcall(function() children = c:call("getChildren") end)
    local list = try_iterate(children)
    if not list then return end
    for _, ch in ipairs(list) do
        local tname = ctrl_type(ch)
        local cname = ctrl_name(ch)
        local entry = { name = cname, type = tname, depth = depth }
        local msg = probe_message(ch)
        if msg then entry.message = msg end
        local pos = probe_pos(ch)
        if next(pos) then entry.pos = pos end
        table.insert(out, entry)
        walk_descendants(ch, depth + 1, out)
    end
end

------------------------------------------------------
-- Dump
------------------------------------------------------
local dump_count = 0
local function inspect()
    local out = { timestamp = os.date("%Y-%m-%d %H:%M:%S"), guis = {} }

    local ctrl_td = sdk.find_type_definition("via.gui.Control")
    local rt
    if ctrl_td then pcall(function() rt = ctrl_td:get_runtime_type() end) end
    if not rt then out.error = "no runtime_type for via.gui.Control"; return out end

    for _, gui in pairs(_guis) do
        local gname = gui_name(gui)
        if gname == "Gui_ui2010" then   -- 提示 GUI
            local g = { gui = gname, type_distribution = {}, candidates = {} }
            local arr = gui:call("findObjects", rt)
            local list = try_iterate(arr)
            if list then
                -- 类型分布
                for _, c in ipairs(list) do
                    local t = ctrl_type(c)
                    g.type_distribution[t] = (g.type_distribution[t] or 0) + 1
                end
                -- 候选: 名字命中关键词的
                for _, c in ipairs(list) do
                    local cn = ctrl_name(c)
                    if hit_kw(cn) then
                        local vis
                        pcall(function() local v=c:call("get_Visible"); vis = (v==true or v==1) and true or false end)
                        local cand = {
                            name = cn, type = ctrl_type(c), vis = vis,
                            pos = probe_pos(c),
                            setters = find_pos_setters(c),
                            parents = parent_chain(c),
                            descendants = {},
                        }
                        walk_descendants(c, 1, cand.descendants)
                        table.insert(g.candidates, cand)
                    end
                end
            end
            table.insert(out.guis, g)
        end
    end

    dump_count = dump_count + 1
    local fn = "GuiPromptFinder/prompt_ctrl_" .. string.format("%03d", dump_count) .. ".json"
    json.dump_file(fn, out)
    log.info("[PromptControlInspector] dumped -> " .. fn)
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Prompt Control Inspector") then return end
    local ok, err = pcall(function()
        if imgui.button("INSPECT (look at an item first)") then pcall(inspect) end
        imgui.text("对准可交互物品(提示出现) -> 点 INSPECT -> 告诉我一声")
    end)
    if not ok then imgui.text_colored("UI ERROR: "..tostring(err), 0xFF0000FF) end
end)

log.info("[Prompt Control Inspector] Loaded.")
