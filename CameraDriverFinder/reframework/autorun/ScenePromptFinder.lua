-- ScenePromptFinder.lua  v4
-- v3: findObjects 要 System.Type, 传字符串抛异常.
-- v4: (a) 按名字反射 via.gui.* 类型定义 (不用实例), 找正确的控件树 API;
--     (b) 试传 RETypeDefinition / runtime_type 给 findObjects.
--
-- 用法: 对准可交互物品(提示显示) -> DUMP JSON -> 告诉我一声

local KW = { "guide","interact","prompt","icon","mark","float","balloon","talk","action","pick","search","examine","ui_","button","text","label","touch","popup","info","world","display","cursol","cursor","guideui","key","touchpad","instruction","target","reticle","crosshair" }
local function hit_kw(s)
    if not s then return false end
    local lo = s:lower()
    for _, k in ipairs(KW) do if lo:find(k, 1, true) then return true end end
    return false
end

local cfg = { snap_a=nil, snap_b=nil, diff=nil, dump_count=0 }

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
local function count(t) local n=0; for _ in pairs(t) do n=n+1 end; return n end

------------------------------------------------------
-- 按名字反射类型定义 (不需要实例)
------------------------------------------------------
local function reflect_td(td, label)
    local r = { label=label, type="?", methods={}, fields={}, properties={} }
    if not td then r.error="nil td"; return r end
    pcall(function() r.type = td:get_full_name() end)
    pcall(function() for _,m in ipairs(td:get_methods()) do local mn; pcall(function() mn=m:get_name() end); if mn then table.insert(r.methods,mn) end end end)
    pcall(function() for _,f in ipairs(td:get_fields()) do local fn; pcall(function() fn=f:get_name() end); if fn then table.insert(r.fields,fn) end end end)
    pcall(function() for _,p in ipairs(td:get_properties()) do local pn; pcall(function() pn=p:get_name() end); if pn then table.insert(r.properties,pn) end end end)
    table.sort(r.methods); table.sort(r.fields); table.sort(r.properties)
    return r
end

local function try_iterate(arr)
    if arr == nil then return nil end
    local n
    for _, m in ipairs({"get_Count","get_Length","get_Size","get_NumElements"}) do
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

------------------------------------------------------
-- 用类型对象调 findObjects
------------------------------------------------------
local function find_objects_typed(gui)
    local base_td = sdk.find_type_definition("via.gui.Control") or sdk.find_type_definition("via.gui.Element") or sdk.find_type_definition("via.gui.Node")
    if not base_td then return nil, "no control type def found", nil end
    local args = { base_td }
    local rt_name
    pcall(function() local rt = base_td:get_runtime_type(); if rt then table.insert(args, rt); rt_name="<runtime_type>" end end)
    for i, arg in ipairs(args) do
        local ok, r = pcall(function() return gui:call("findObjects", arg) end)
        if ok and r ~= nil then return r, "arg#"..i, rt_name end
        _last_err = tostring(r)
    end
    return nil, "failed (last err: "..tostring(_last_err)..")", rt_name
end

local function control_info(c)
    local info = { type="?", name="?", vis=nil, alpha=nil, text=nil, pos={} }
    pcall(function() local td=c:get_type_definition(); if td then info.type=td:get_full_name() end end)
    pcall(function() local n=c:call("get_Name"); if n then info.name=tostring(n) end end)
    pcall(function() local v=c:call("get_Visible"); info.vis=(v==true or v==1) and true or false end)
    pcall(function() local a=c:call("get_Alpha"); if a~=nil then info.alpha=tonumber(a) end end)
    for _,g in ipairs({"get_Text","get_Caption","get_Value","get_MessageText"}) do
        pcall(function() local t=c:call(g); if t and tostring(t)~="" then info.text=tostring(t); info.text_via=g end end)
        if info.text then break end
    end
    for _,g in ipairs({"get_Position","get_LocalPosition","get_WorldPosition","get_AnchorOffset","get_Pivot"}) do
        pcall(function()
            local v=c:call(g)
            if v then
                local x=rawget(v,"x") or v.x; local y=rawget(v,"y") or v.y; local z=rawget(v,"z") or v.z
                info.pos[g]=string.format("(%.1f,%.1f,%.1f)", x or 0, y or 0, z or 0)
            end
        end)
    end
    return info
end

local function enumerate_controls(gui)
    local arr, status = find_objects_typed(gui)
    if not arr then return {}, "findObjects: "..tostring(status) end
    local list, n = try_iterate(arr)
    if not list then return {}, "iterate-fail ("..tostring(status)..")" end
    local out={}
    for _, c in ipairs(list) do table.insert(out, control_info(c)) end
    return out, "ok "..tostring(status).." count="..tostring(n)
end

local function snapshot()
    local out={}
    for _, gui in pairs(_guis) do
        local gname=gui_name(gui)
        if gname:find("Gui_ui",1,true) then
            local list = enumerate_controls(gui)
            local kc={}
            for _, info in ipairs(list) do
                local base="@"..gname.."|"..info.type.."|"..info.name
                kc[base]=(kc[base] or 0)+1
                local a=info.alpha and math.floor(info.alpha*100+0.5) or -1
                out[base.."#"..kc[base]] = string.format("v%d|a%d|t=%s", info.vis and 1 or 0, a, info.text or "")
            end
        end
    end
    return out
end

local function diff(a,b)
    local res={}
    if not a or not b then return {"missing snapshot"} end
    for p,av in pairs(a) do
        local bv=b[p]
        if bv==nil then table.insert(res, string.format("[gone] %s%s  was=%s", p, hit_kw(p) and " ★" or "", av))
        elseif bv~=av then table.insert(res, string.format("[chg]  %s%s  %s -> %s", p, hit_kw(p) and " ★" or "", av, bv)) end
    end
    for p,bv in pairs(b) do
        if a[p]==nil then table.insert(res, string.format("[new]  %s%s  =%s", p, hit_kw(p) and " ★" or "", bv)) end
    end
    table.sort(res); return res
end

------------------------------------------------------
-- Dump
------------------------------------------------------
local TYPE_NAMES = { "via.gui.Control","via.gui.Element","via.gui.Panel","via.gui.Text","via.gui.Image","via.gui.Button","via.gui.Toggle","via.gui.Slider","via.gui.Asset","via.gui.Node","via.gui.Object","via.gui.Container","via.gui.ListBox","via.gui.Scrollable" }

local function dump_now()
    local out = { timestamp = os.date("%Y-%m-%d %H:%M:%S") }

    -- (a) 类型索引反射 (核心)
    out.type_index = {}
    for _, name in ipairs(TYPE_NAMES) do
        out.type_index[name] = reflect_td(sdk.find_type_definition(name), name)
    end

    -- (b) RETypeDefinition 自身有没有 get_runtime_type
    local ctrl_td = sdk.find_type_definition("via.gui.Control")
    out.runtime_type_available = false
    if ctrl_td then
        local rt
        pcall(function() rt = ctrl_td:get_runtime_type() end)
        out.runtime_type_available = (rt ~= nil)
    end

    -- (c) GUI 列表
    out.guis = {}
    for key, gui in pairs(_guis) do table.insert(out.guis, { addr=key, name=gui_name(gui) }) end

    -- (d) 找一个真实 GUI 做控件枚举 + findObjects 探测
    local sample
    for _, gui in pairs(_guis) do if gui_name(gui):find("Gui_ui",1,true) then sample=gui; break end end
    out.controls = {}
    out.kw_hits = {}
    if sample then
        out.sample_gui = gui_name(sample)
        for _, gui in pairs(_guis) do
            local gname = gui_name(gui)
            if gname:find("Gui_ui",1,true) then
                local list, status = enumerate_controls(gui)
                table.insert(out.controls, { gui=gname, status=status, count=#list, controls=(#list>0 and list or nil) })
                for _, info in ipairs(list) do
                    local path="@"..gname.."|"..info.type.."|"..info.name
                    local txt=info.text and (" t="..tostring(info.text)) or ""
                    local line=path.."  [v="..tostring(info.vis).." a="..tostring(info.alpha)..txt.."]"
                    if hit_kw(path) or (info.text and hit_kw(info.text)) then table.insert(out.kw_hits, line) end
                end
            end
        end
    else
        out.note = "no Gui_ui* sample (cached GUI roots="..count(_guis).."; move camera to populate)"
    end

    if cfg.diff then out.diff=cfg.diff end
    cfg.dump_count = cfg.dump_count + 1
    local fn = "GuiPromptFinder/scene_dump_"..string.format("%03d", cfg.dump_count)..".json"
    json.dump_file(fn, out)
    log.info("[ScenePromptFinder] dumped -> "..fn)
end

------------------------------------------------------
-- UI
------------------------------------------------------
re.on_draw_ui(function()
    if not imgui.collapsing_header("Scene Prompt Finder") then return end
    local ok, err = pcall(function()
        imgui.text(string.format("cached GUI roots: %d", count(_guis)))
        if imgui.button("Snap A") then cfg.snap_a=snapshot(); cfg.diff=nil end
        imgui.same_line()
        if imgui.button("Snap B") then cfg.snap_b=snapshot(); cfg.diff=nil end
        imgui.same_line()
        if imgui.button("Diff A->B") then cfg.diff=diff(cfg.snap_a, cfg.snap_b) end
        imgui.same_line()
        if imgui.button("Clear") then cfg.snap_a=nil; cfg.snap_b=nil; cfg.diff=nil end
        if imgui.button("DUMP JSON (for analysis)") then pcall(dump_now) end
        if cfg.diff then
            imgui.separator()
            imgui.text(string.format("diff: %d entries", #cfg.diff))
            for _, line in ipairs(cfg.diff) do
                imgui.text_colored(line, line:find("★",1,true) and 0xFF00FF00 or 0xFFCCCCCC)
            end
        end
    end)
    if not ok then imgui.text_colored("UI ERROR: "..tostring(err), 0xFF0000FF) end
end)

log.info("[Scene Prompt Finder v4] Loaded.")
