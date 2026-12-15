-- MultiPromptZProbe.lua  v1
-- 诊断: 两个/多个交互提示同时出现时, CameraOffset 的 per-target z 归属为什么只测出一个/乱跳.
-- 用法: 让"两个可交互物品同时出提示"(如门+拾取) -> 勾 Capture -> 等 10s 或点 Dump.
-- dump: reframework/data/CamDriverFind/multi_prompt_z_dump.json
-- 每个 sample 记录:
--   vis_types : 所有可见 typeN (原始, 含自身 z)           -> 判断几个提示容器 / 是否共用
--   targets   : 过滤嵌套后的顶层 target (含自身 z)          -> 每个提示是否各有 target
--   z_elements: 所有 z-bearing 元素 (名字 + 父链 + owner)   -> 归属是否成功 / 父链是否够
-- owner = 该元素归属到的 target 地址; 链上以 * 标 target.
-- 复刻 CameraOffset 的 first_z: 每个 target 归属到的第一个 z 元素.

local cfg = { capture = false, started = 0, samples = 0, max_frames = 360, dur = 10.0, dump_count = 0 }

local _fv = 0
re.on_frame(function() _fv = _fv + 1 end)

local _sampled_fv = -1
local _samples = {}

local ctrl_td, rt
pcall(function() ctrl_td = sdk.find_type_definition("via.gui.Control"); rt = ctrl_td:get_runtime_type() end)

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

local function get_name(c) local n; pcall(function() n = c:call("get_Name") end); return n and tostring(n) or "?" end
local function get_addr(c) local a; pcall(function() a = tostring(c:get_address()) end); return a or tostring(c) end
local function get_vis(c) local v; pcall(function() v = c:call("get_Visible") end); return (v==true or v==1) end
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
local function gui_name(g) local n="?"; pcall(function() local go=g:call("get_GameObject"); if go then n=tostring(go:call("get_Name")) end end); return n end
local function parent_name(c) local p; pcall(function() p = c:call("get_Parent") end); return p and get_name(p) or "?" end

local function probe(gui)
    local sample = { vis_types = {}, targets = {}, z_elements = {} }
    local all = try_iterate(gui:call("findObjects", rt))
    if not all then return sample end

    -- 1) 所有可见 typeN (原始)
    local vis_types = {}
    local vis_list = {}
    for _, c in ipairs(all) do
        local nm = get_name(c)
        if nm:match("^type%d+$") then
            if get_vis(c) then
                local ad = get_addr(c)
                if not vis_types[ad] then vis_types[ad] = c; table.insert(vis_list, c) end
            end
        end
    end
    for _, c in ipairs(vis_list) do
        local g = get_vec(c, "get_GlobalPosition")
        table.insert(sample.vis_types, { addr = get_addr(c), name = get_name(c), parent = parent_name(c), z = g and g.z or nil })
    end

    -- 2) 顶层 target (复刻 CameraOffset 的嵌套过滤)
    local targets = {}
    for ad, c in pairs(vis_types) do
        local nested = false
        local cur = c
        local guard = 0
        while cur and guard < 16 do
            local p
            pcall(function() p = cur:call("get_Parent") end)
            if not p then break end
            local pnm = get_name(p)
            local pad = get_addr(p)
            if pnm:match("^type%d+$") and vis_types[pad] then nested = true; break end
            cur = p
            guard = guard + 1
        end
        if not nested then table.insert(targets, c) end
    end
    local target_set = {}
    for _, t in ipairs(targets) do
        local ta = get_addr(t)
        target_set[ta] = t
        local g = get_vec(t, "get_GlobalPosition")
        table.insert(sample.targets, { addr = ta, name = get_name(t), parent = parent_name(t), own_z = g and g.z or nil, first_z = nil })
    end
    -- 每个 target 归属到的第一个 z (复刻 _target_z)
    local target_z = {}
    for _, c in ipairs(all) do
        local g = get_vec(c, "get_GlobalPosition")
        if g and g.z ~= 0 and g.z > -1 and g.z < 1 then
            local cur = c
            local guard = 0
            while cur and guard < 16 do
                local ca = get_addr(cur)
                local t = target_set[ca]
                if t then
                    if not target_z[ca] then target_z[ca] = g.z end
                    break
                end
                local p; pcall(function() p = cur:call("get_Parent") end)
                cur = p
                guard = guard + 1
            end
        end
    end
    for _, e in ipairs(sample.targets) do e.first_z = target_z[e.addr] end

    -- 3) 所有 z-bearing 元素: 名字 + 父链 + owner
    for _, c in ipairs(all) do
        local g = get_vec(c, "get_GlobalPosition")
        if g and g.z ~= 0 and g.z > -1 and g.z < 1 then
            local chain = {}
            local owner = "none"
            local cur = c
            local guard = 0
            while cur and guard < 16 do
                local ca = get_addr(cur)
                local mark = ""
                if target_set[ca] then
                    mark = "*"
                    if owner == "none" then owner = ca end
                end
                table.insert(chain, get_name(cur) .. mark)
                if owner ~= "none" then break end
                local p; pcall(function() p = cur:call("get_Parent") end)
                cur = p
                guard = guard + 1
            end
            table.insert(sample.z_elements, { addr = get_addr(c), name = get_name(c), z = g.z, owner = owner, chain = chain })
        end
    end

    sample.n_vis_typeN = #vis_list
    sample.n_targets = #targets
    sample.n_z = #sample.z_elements
    return sample
end

re.on_pre_gui_draw_element(function(element, context)
    local ok = pcall(function()
        if not cfg.capture then return end
        if not rt then return end
        if gui_name(element) ~= "Gui_ui2010" then return end
        if _sampled_fv == _fv then return end
        _sampled_fv = _fv
        local s = probe(element)
        s.fv = _fv
        table.insert(_samples, s)
        cfg.samples = #_samples
    end)
    return true
end)

local function dump()
    cfg.dump_count = cfg.dump_count + 1
    local fn = "CamDriverFind/multi_prompt_z_dump.json"
    json.dump_file(fn, { timestamp = os.date("%Y-%m-%d %H:%M:%S"), samples = _samples })
    log.info("[MultiPromptZProbe] dumped " .. #_samples .. " frames -> " .. fn)
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Multi-Prompt Z Probe") then return end
    local ok, err = pcall(function()
        local c, v = imgui.checkbox("Capture", cfg.capture)
        if c then
            if v and not cfg.capture then
                _samples = {}; cfg.samples = 0; cfg.started = os.clock()
            end
            cfg.capture = v
        end
        if cfg.capture then
            imgui.text(string.format("  capturing... %.1fs / %.0fs (frames %d / %d)",
                os.clock() - cfg.started, cfg.dur, cfg.samples, cfg.max_frames))
            if os.clock() - cfg.started > cfg.dur or cfg.samples >= cfg.max_frames then
                cfg.capture = false
                dump()
            end
        end
        imgui.text(string.format("  captured frames: %d", cfg.samples))
        if imgui.button("Dump JSON") and cfg.samples > 0 then pcall(dump) end
        imgui.text("用法: 让两个交互提示同时出现 -> 勾 Capture -> 等 10s 自动 dump")
        local last = _samples[#_samples]
        if last then
            imgui.text(string.format("  last frame: typeN=%d targets=%d z_elements=%d", last.n_vis_typeN, last.n_targets, last.n_z))
            for _, t in ipairs(last.targets) do
                imgui.text(string.format("    target %s %s | own_z=%s | first_z=%s", t.addr, t.name, t.own_z and string.format("%.4f",t.own_z) or "nil", t.first_z and string.format("%.4f",t.first_z) or "nil"))
            end
        end
    end)
    if not ok then imgui.text_colored("UI ERROR: " .. tostring(err), 0xFF0000FF) end
end)

log.info("[MultiPromptZProbe v1] Loaded.")
