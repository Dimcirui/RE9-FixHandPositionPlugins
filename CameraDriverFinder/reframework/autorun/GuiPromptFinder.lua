-- GuiPromptFinder.lua  v2
-- v1 失败原因: get_GameObject 对所有子元素都返回 GUI 根, 去重把子元素全合并了.
-- v2 改为按元素自身地址去重, 探测元素自己的 Name/Text/Position (交互提示有文字, get_Text 一眼认出)

local cfg = {
    capturing      = false,
    text_only      = true,   -- 只抓"有文字"的元素, 快速定位提示文本
    dump_count     = 0,
}

local _seen = {}    -- [addrHex] = { addr=, type=, name=, text=..., pos=..., count=, first_t=, last_t= }
local _order = {}

local TEXT_GETTERS  = { "get_Text", "get_Caption", "get_Value", "get_MessageText", "get_Label", "get_String" }
local POS_GETTERS   = { "get_Position", "get_LocalPosition", "get_WorldPosition", "get_AnchorOffset", "get_Pivot", "get_AnchorPoint" }

local function fmt_vec(v)
    if v == nil then return nil end
    local x = rawget(v, "x") or v.x
    local y = rawget(v, "y") or v.y
    local z = rawget(v, "z") or v.z
    if x == nil and y == nil then return tostring(v) end
    return string.format("(%.2f, %.2f, %.2f)", x or 0, y or 0, z or 0)
end

local function probe(element)
    local info = { type = "?", name = nil, text = nil, pos = {} }

    pcall(function()
        local td = element:get_type_definition()
        if td then info.type = td:get_full_name() end
    end)
    pcall(function()
        local n = element:call("get_Name")
        if n and tostring(n) ~= "" then info.name = tostring(n) end
    end)

    -- 文字 (关键!)
    for _, g in ipairs(TEXT_GETTERS) do
        pcall(function()
            local v = element:call(g)
            if v and tostring(v) ~= "" then
                local s = tostring(v)
                if info.text == nil then info.text = s end
                info.text_via = g
            end
        end)
        if info.text then break end
    end

    -- 位置
    for _, g in ipairs(POS_GETTERS) do
        pcall(function()
            local v = element:call(g)
            local s = fmt_vec(v)
            if s then info.pos[g] = s end
        end)
    end

    return info
end

re.on_pre_gui_draw_element(function(element, context)
    if not cfg.capturing then return true end
    local ok = pcall(function()
        local addr
        pcall(function() addr = element:get_address() end)
        local key = addr and string.format("%X", addr) or tostring(element)

        if _seen[key] then
            _seen[key].count = _seen[key].count + 1
            _seen[key].last_t = os.clock()
            return
        end

        -- 新元素 -> 探测
        local info = probe(element)
        if cfg.text_only and info.text == nil then
            -- 没文字的 (text_only 模式) 不记录, 但也别再探了 -> 用一个临时黑名单省性能
            -- 简单起见: 仍然记录到 seen 但标记 skip, 下次直接跳
            _seen[key] = { skip = true, count = 1, first_t = os.clock(), last_t = os.clock() }
            return
        end

        _seen[key] = {
            addr    = key,
            type    = info.type,
            name    = info.name,
            text    = info.text,
            text_via= info.text_via,
            pos     = info.pos,
            count   = 1,
            first_t = os.clock(),
            last_t  = os.clock(),
        }
        table.insert(_order, key)
    end)
    return true
end)

------------------------------------------------------
-- Dump
------------------------------------------------------
local function dump_seen()
    local out = { timestamp = os.date("%Y-%m-%d %H:%M:%S"), text_only = cfg.text_only, elements = {} }
    for _, key in ipairs(_order) do
        local e = _seen[key]
        if e and not e.skip then
            table.insert(out.elements, {
                addr = e.addr, type = e.type, name = e.name,
                text = e.text, text_via = e.text_via, pos = e.pos,
                count = e.count,
            })
        end
    end
    cfg.dump_count = cfg.dump_count + 1
    local fn = "GuiPromptFinder/gui_text_" .. string.format("%03d", cfg.dump_count) .. ".json"
    json.dump_file(fn, out)
    log.info("[GuiPromptFinder] dumped " .. #out.elements .. " elements -> " .. fn)
end

------------------------------------------------------
-- UI
------------------------------------------------------
re.on_draw_ui(function()
    if not imgui.collapsing_header("GUI Prompt Finder") then return end
    local ok, err = pcall(function()
        local c, v = imgui.checkbox("Capturing", cfg.capturing)
        if c then cfg.capturing = v end
        imgui.same_line()
        local c2, v2 = imgui.checkbox("Text-only", cfg.text_only)
        if c2 then cfg.text_only = v2 end
        imgui.same_line()
        if imgui.button("Clear") then _seen = {}; _order = {} end
        imgui.same_line()
        if imgui.button("Dump JSON") then pcall(dump_seen) end

        local n_shown = 0
        for _, key in ipairs(_order) do if _seen[key] and not _seen[key].skip then n_shown = n_shown + 1 end end
        imgui.text(string.format("text elements: %d   (total seen incl skipped: %d)", n_shown, #_order))
        imgui.text("用法: 勾 Capturing -> 对着可交互物品(让提示出现几秒) -> 取消勾 -> Dump JSON")
        imgui.separator()

        for _, key in ipairs(_order) do
            local e = _seen[key]
            if e and not e.skip then
                local label = string.format("[%s] %s", e.name or "(no name)", e.text or "(no text)")
                imgui.text(label .. "   :: " .. e.type)
                for gk, gv in pairs(e.pos) do
                    imgui.text("    " .. gk .. " = " .. gv)
                end
            end
        end
    end)
    if not ok then imgui.text_colored("UI ERROR: " .. tostring(err), 0xFF0000FF) end
end)

log.info("[GUI Prompt Finder v2] Loaded.")
