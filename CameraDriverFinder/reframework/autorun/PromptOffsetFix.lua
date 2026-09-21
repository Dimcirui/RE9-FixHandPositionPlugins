-- PromptOffsetFix.lua  v0  (实验 + 补偿原型)
-- 验证: 对 Gui_ui2010 的活跃提示基锚点 set_Position, 能不能移动提示的实际绘制位置.
-- 找活跃提示: vis:true 且 GlobalPosition.z>0.5 (被投影的) 且 local≈(0,0,0) (基锚点).
-- 用法: 对准物品 -> Enable -> 把 Test X/Y 拉到 ±200 -> 看 (1)游戏里提示动不动 (2)delta 变不变.

local cfg = {
    enabled = false,
    offset_x = 0,      -- 手动测试偏移 (像素)
    offset_y = 0,
    refresh_every = 30,
}

local _guis = {}
local _frame = 0
local _diag = { count = 0, sample = "?", before = nil, after = nil, local_before = nil, local_after = nil, err = nil }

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

local ctrl_td, rt
pcall(function() ctrl_td = sdk.find_type_definition("via.gui.Control"); rt = ctrl_td:get_runtime_type() end)

local _targets = {}
local _state = {}   -- [addr] = { last_set={x,y,z}, prev_ox=, prev_oy= }  累积安全

local function gui_name(g) local n="?"; pcall(function() local go=g:call("get_GameObject"); if go then n=tostring(go:call("get_Name")) end end); return n end
local function ctrl_name(c) local n; pcall(function() n=c:call("get_Name") end); return n and tostring(n) or "?" end

local function refresh_targets(gui)
    _targets = {}
    local all = try_iterate(gui:call("findObjects", rt))
    if not all then return end
    -- 收集所有活跃 typeN (vis:true)
    local vis_types = {}
    for _, c in ipairs(all) do
        local nm; pcall(function() nm = c:call("get_Name") end)
        nm = nm and tostring(nm) or ""
        if nm:match("^type%d+$") then
            local vis; pcall(function() local v=c:call("get_Visible"); vis = (v==true or v==1) end)
            if vis then
                local ad; pcall(function() ad = tostring(c:get_address()) end)
                vis_types[ad or tostring(c)] = c
            end
        end
    end
    -- 只留最顶层: 向上遍历, 如果有任何祖先也是 vis:true typeN, 则跳过.
    -- 这样嵌套在 arrow/icon_object 里的 type0 不会被 set (只 set 最外层的).
    for ad, c in pairs(vis_types) do
        local nested = false
        local cur = c
        local guard = 0
        while cur and guard < 16 do
            local p
            pcall(function() p = cur:call("get_Parent") end)
            if not p then break end
            local pnm; pcall(function() pnm = p:call("get_Name") end)
            pnm = pnm and tostring(pnm) or ""
            local pad; pcall(function() pad = tostring(p:get_address()) end)
            if pnm:match("^type%d+$") and vis_types[pad or tostring(p)] then
                nested = true
                break
            end
            cur = p
            guard = guard + 1
        end
        if not nested then table.insert(_targets, c) end
    end
end

re.on_pre_gui_draw_element(function(element, context)
    pcall(function()
        local addr; pcall(function() addr = element:get_address() end)
        _guis[addr and string.format("%X",addr) or tostring(element)] = element
    end)
    local ok, err = pcall(function()
        if not rt then return end
        local gname = gui_name(element)
        if gname ~= "Gui_ui2010" then return end
        _frame = _frame + 1
        if _frame % cfg.refresh_every == 0 or #_targets == 0 then
            refresh_targets(element)
        end
        _diag.count = #_targets
        if #_targets == 0 then return end

        local sample = _targets[1]
        _diag.sample = ctrl_name(sample)
        local set_count = 0

        if cfg.enabled then
            local ox, oy = cfg.offset_x, cfg.offset_y
            for _, c in ipairs(_targets) do
                local a = "?"; pcall(function() a = tostring(c:get_address()) end)
                local cur = get_vec(c, "get_Position")
                if cur then
                    local st = _state[a]
                    local nx, ny
                    if st and st.last_set then
                        local dx = math.abs(cur.x - st.last_set.x)
                        local dy = math.abs(cur.y - st.last_set.y)
                        if dx < 1e-3 and dy < 1e-3 then
                            -- 冻结 (我上帧的 set 留着) => 撤销旧偏移再加新偏移
                            nx = cur.x - st.prev_ox + ox
                            ny = cur.y - st.prev_oy + oy
                        else
                            -- 游戏重置/改了 base => 直接加新偏移
                            nx = cur.x + ox
                            ny = cur.y + oy
                        end
                    else
                        nx = cur.x + ox
                        ny = cur.y + oy
                    end
                    local ok2 = pcall(function()
                        c:call("set_Position", Vector3f.new(nx, ny, cur.z))
                    end)
                    if ok2 then
                        set_count = set_count + 1
                        _state[a] = { last_set = { x=nx, y=ny, z=cur.z }, prev_ox = ox, prev_oy = oy }
                    end
                end
            end
        end
        _diag.set_count = set_count
    end)
    if not ok then _diag.err = tostring(err):sub(1, 300) end
    return true
end)

local function fmtv(v) if not v then return "(nil)" end return string.format("(%.1f, %.1f, %.3f)", v.x, v.y, v.z) end

-- 找当前活跃提示的三部件 (vis:true 的 arrow / circle_line / bg_btn), 读 global
local function read_three()
    local gui = nil
    for _, g in pairs(_guis) do
        local n = "?"; pcall(function() local go=g:call("get_GameObject"); if go then n=tostring(go:call("get_Name")) end end)
        if n == "Gui_ui2010" then gui = g; break end
    end
    if not gui or not rt then return nil end
    local list = try_iterate(gui:call("findObjects", rt))
    if not list then return nil end
    local out = {}
    for _, c in ipairs(list) do
        local vis; pcall(function() local r=c:call("get_Visible"); vis=(r==true or r==1) end)
        if vis then
            local nm; pcall(function() nm=c:call("get_Name") end); nm = nm and tostring(nm) or ""
            if (nm=="arrow" or nm=="circle_line" or nm=="bg_btn") and not out[nm] then
                out[nm] = c
            end
        end
    end
    return out
end

local function get_addr(c) local ad; pcall(function() ad = tostring(c:get_address()) end); return ad or tostring(c) end

-- 父链, 用 * 标出链上哪些是当前 set 目标
local function parent_chain(c, targets)
    local out = {}
    local guard = 0
    while c and guard < 16 do
        local nm = ctrl_name(c)
        local ad = get_addr(c)
        out[#out+1] = string.format("%s%s", nm, targets[ad] and "*" or "")
        local p
        pcall(function() p = c:call("get_Parent") end)
        c = p
        guard = guard + 1
    end
    return table.concat(out, " > ")
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Prompt Offset Fix (experiment)") then return end
    local ok, err = pcall(function()
        local c,v = imgui.checkbox("Enable##pof", cfg.enabled); if c then cfg.enabled = v end
        local dx, vx = imgui.slider_float("Test X##pof", cfg.offset_x, -400, 400, "%.0f"); if dx then cfg.offset_x = vx end
        local dy, vy = imgui.slider_float("Test Y##pof", cfg.offset_y, -400, 400, "%.0f"); if dy then cfg.offset_y = vy end
        imgui.separator()
        local ta = {}
        for _, c in ipairs(_targets) do ta[get_addr(c)] = true end
        local three = read_three()
        imgui.text("parent chains ( *=set target):")
        for _, key in ipairs({"arrow","circle_line","bg_btn"}) do
            local ctrl = three and three[key]
            if ctrl then
                local g2 = get_vec(ctrl, "get_GlobalPosition")
                imgui.text(string.format("  %-11s %s", key, parent_chain(ctrl, ta)))
                if g2 then imgui.text(string.format("    global %s", fmtv(g2))) end
            else
                imgui.text(string.format("  %-11s (not visible)", key))
            end
        end
        imgui.separator()
        local tnames = {}
        for _, c in ipairs(_targets) do
            local pn = "?"
            pcall(function() local p = c:call("get_Parent"); if p then pn = ctrl_name(p) end end)
            tnames[#tnames+1] = ctrl_name(c).."<-"..pn
        end
        imgui.text(string.format("set targets (%d): %s", #tnames, table.concat(tnames, ", ")))
        imgui.text(string.format("set this frame: %d", _diag.set_count or 0))
        if _diag.err then imgui.text_colored("err: ".._diag.err, 0xFF0000FF) end
    end)
    if not ok then imgui.text_colored("UI ERR: "..tostring(err), 0xFF0000FF) end
end)

log.info("[PromptOffsetFix v0] Loaded.")
