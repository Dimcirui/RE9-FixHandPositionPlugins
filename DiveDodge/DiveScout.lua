-- DiveScout.lua  v0.2
-- Recon tool for the shootdodge (Max Payne dive) project.
--
-- Panel: "Dive Scout"
--   1. Live monitor   : player motion layers (bank / motion IDs)
--   2. Recorder       : log layer bank/mot changes -> find existing dodge/knockdown anims
--   3. Snapshot + Lock: record layer states, re-apply every frame (test: state locking)
--   4. Manual play    : force bank/mot on a layer (test: forced playback)
--   5. Motion browser : enumerate valid motions per bank via hasMotion(), preview-play
--   6. Dynamic bank   : register an external .motlist at runtime (ScriptCore technique)
--   7. API dump       : reflection dump of motion/physics types -> JSON for offline analysis
--
-- Outputs (under reframework/data/DiveDodge/):
--   api_dump.json  - methods/fields of curated motion & physics types
--   rec_log.json   - recorded layer changes
--   motscan.json   - enumerated motions per bank

local PLUGIN_NAME = "Dive Scout"

local PLAYER_NAMES = { "Player", "cp_A000", "cp_A100", "cp_A110", "ch000", "ch0000" }

local state = {
    enabled       = true,
    player        = nil,
    player_name   = "",
    layer_count   = 0,
    layers        = {},   -- rebuilt every frame: [i+1] = {bank=, mot=}
    -- snapshot / lock
    snapshot      = nil,  -- [i+1] = {bank=, mot=}
    lock_active   = false,
    -- manual play
    ui_layer      = 0,
    ui_bank       = 0,
    ui_mot        = 0,
    play_hold     = false, -- re-apply manual play every frame
    -- recorder
    rec_active    = false,
    rec_log       = {},
    rec_last      = {},
    rec_t0        = 0,
    -- dynamic bank
    ui_motlist    = "",
    ui_dyn_bank   = 250,
    dyn_status    = "idle",
    -- misc
    last_msg      = "",
    -- motion browser
    banks         = {},    -- list of {bank=, from=}
    scan_bank     = nil,   -- bank currently being scanned
    scan_mot      = 0,     -- next mot id to probe
    scan_max      = 8192,  -- scan upper bound
    scan_hits     = {},    -- [bank] = {mot, mot, ...}
    browser_bank  = nil,   -- selected bank for browsing
    ui_browse_filter = "",
    -- preview play (browser)
    prev_layer    = 0,
    prev_bank     = -1,
    prev_mot      = -1,
    prev_hold_t   = 0,     -- remaining seconds of forced hold (0 = none)
    prev_speed    = 1.0,
    prev_loop     = false,
}

------------------------------------------------------
-- Core: scene / player / motion
------------------------------------------------------
local function get_scene()
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    return sdk.call_native_func(sm,
        sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
end

local function find_player()
    if state.player then
        local ok = pcall(function() return state.player:get_Name() end)
        if ok then return state.player end
        state.player = nil
    end
    local scene = get_scene()
    if not scene then return nil end
    for _, name in ipairs(PLAYER_NAMES) do
        local ok, go = pcall(function()
            return scene:call("findGameObject(System.String)", name)
        end)
        if ok and go then
            state.player = go
            state.player_name = name
            return go
        end
    end
    return nil
end

local function get_motion(go)
    local ok, motion = pcall(function()
        return go:call("getComponent(System.Type)", sdk.typeof("via.motion.Motion"))
    end)
    if ok and motion then return motion end
    return nil
end

------------------------------------------------------
-- Core: layer read / write
------------------------------------------------------
local function read_layers(motion)
    local ok_lc, lc = pcall(function() return motion:call("getLayerCount") end)
    if not ok_lc or not lc then
        state.layer_count = 0
        state.layers = {}
        return
    end
    state.layer_count = lc
    local fresh = {}
    for i = 0, lc - 1 do
        local ok, layer = pcall(function() return motion:call("getLayer", i) end)
        if ok and layer then
            local okb, bank = pcall(function() return layer:call("get_MotionBankID") end)
            local okm, mot  = pcall(function() return layer:call("get_MotionID") end)
            fresh[i + 1] = {
                bank = (okb and bank) or -1,
                mot  = (okm and mot) or -1,
            }
        end
    end
    state.layers = fresh
end

local function apply_layer_pair(motion, idx0, bank, mot)
    local ok, layer = pcall(function() return motion:call("getLayer", idx0) end)
    if not ok or not layer then return false end
    pcall(function() layer:call("set_MotionBankID", bank) end)
    pcall(function() layer:call("set_MotionID", mot) end)
    return true
end

local function take_snapshot()
    local snap = {}
    for i, l in pairs(state.layers) do
        snap[i] = { bank = l.bank, mot = l.mot }
    end
    state.snapshot = snap
    state.last_msg = "snapshot taken (" .. #snap .. " layers)"
end

------------------------------------------------------
-- Core: motion bank enumeration
------------------------------------------------------
local function read_bank_tbl(motion, getter)
    local ok, tbl = pcall(function() return motion:call(getter) end)
    if not ok or not tbl then return {} end
    local out = {}
    local ok_e, elems = pcall(function() return tbl:get_elements() end)
    if ok_e and elems then
        for _, v in ipairs(elems) do table.insert(out, tonumber(v) or v) end
        return out
    end
    local ok_s, sz = pcall(function() return tbl:get_size() end)
    if ok_s and sz then
        for i = 0, sz - 1 do
            local ok_g, v = pcall(function() return tbl:get_element(i) end)
            if ok_g and v then table.insert(out, tonumber(v) or v) end
        end
    end
    return out
end

local function enumerate_banks(motion)
    local banks = {}
    local seen = {}
    for _, getter in ipairs({ "get_MotionBankIDTbl", "get_MergedMotionBankIDTbl" }) do
        for _, b in ipairs(read_bank_tbl(motion, getter)) do
            if not seen[b] then
                seen[b] = true
                table.insert(banks, { bank = b, from = getter:match("Merged") and "merged" or "base" })
            end
        end
    end
    -- also include banks seen live on layers
    for _, l in pairs(state.layers) do
        if l.bank >= 0 and l.bank < 2147483647 and not seen[l.bank] then
            seen[l.bank] = true
            table.insert(banks, { bank = l.bank, from = "layer" })
        end
    end
    table.sort(banks, function(a, b) return a.bank < b.bank end)
    state.banks = banks
    state.last_msg = "found " .. #banks .. " banks"
end

------------------------------------------------------
-- Core: progressive motion scan (hasMotion probes)
------------------------------------------------------
local SCAN_BATCH = 2000

local function scan_tick(motion)
    if not state.scan_bank then return end
    local hits = state.scan_hits[state.scan_bank]
    local probes = 0
    while state.scan_mot < state.scan_max and probes < SCAN_BATCH do
        local ok, has = pcall(function()
            return motion:call("hasMotion", state.scan_bank, state.scan_mot)
        end)
        if ok and has then table.insert(hits, state.scan_mot) end
        state.scan_mot = state.scan_mot + 1
        probes = probes + 1
    end
    if state.scan_mot >= state.scan_max then
        state.last_msg = string.format("bank %d: %d motions found",
            state.scan_bank, #hits)
        state.scan_bank = nil
        -- persist
        local persist = {}
        for b, list in pairs(state.scan_hits) do persist[tostring(b)] = list end
        json.dump_file("DiveDodge/motscan.json", persist)
    end
end

------------------------------------------------------
-- Core: preview play (browser)
------------------------------------------------------
local function start_preview(motion, layer, bank, mot)
    local ok, lay = pcall(function() return motion:call("getLayer", layer) end)
    if not ok or not lay then
        state.last_msg = "getLayer(" .. layer .. ") failed"
        return
    end
    pcall(function() lay:call("set_PlayReset", true) end)
    pcall(function() lay:call("set_Speed", state.prev_speed) end)
    pcall(function() lay:call("set_MotionBankID", bank) end)
    pcall(function() lay:call("set_MotionID", mot) end)
    state.prev_bank = bank
    state.prev_mot = mot
    state.prev_hold_t = state.prev_loop and math.huge or 3.0
    state.last_msg = string.format("preview L%d bank %d mot %d", layer, bank, mot)
end

local function preview_tick(motion)
    if state.prev_hold_t <= 0 then return end
    pcall(function()
        local lay = motion:call("getLayer", state.prev_layer)
        if lay then lay:call("set_MotionBankID", state.prev_bank) end
    end)
end

local function apply_snapshot(motion)
    if not state.snapshot then return end
    for i, s in pairs(state.snapshot) do
        apply_layer_pair(motion, i - 1, s.bank, s.mot)
    end
end

------------------------------------------------------
-- Core: recorder (log bank/mot changes)
------------------------------------------------------
local function recorder_start()
    state.rec_active = true
    state.rec_log = {}
    state.rec_t0 = os.clock()
    state.rec_last = {}
    for i, l in pairs(state.layers) do
        state.rec_last[i] = { bank = l.bank, mot = l.mot }
    end
end

local function recorder_tick()
    if not state.rec_active then return end
    for i, l in pairs(state.layers) do
        local last = state.rec_last[i]
        if not last or last.bank ~= l.bank or last.mot ~= l.mot then
            state.rec_last[i] = { bank = l.bank, mot = l.mot }
            if #state.rec_log < 4000 then
                table.insert(state.rec_log, {
                    t     = math.floor((os.clock() - state.rec_t0) * 1000),
                    layer = i - 1,
                    bank  = l.bank,
                    mot   = l.mot,
                })
            end
        end
    end
end

------------------------------------------------------
-- Core: dynamic motion bank (technique from ScriptCore)
------------------------------------------------------
local function create_resource(resource_type, resource_path)
    local ok, res = pcall(function()
        return sdk.create_resource(resource_type, resource_path)
    end)
    if not ok or not res then return nil end
    pcall(function() res:add_ref() end)
    local ok_h, holder = pcall(function()
        return res:create_holder(resource_type .. "Holder")
    end)
    if not ok_h or not holder then return res end
    pcall(function() holder:add_ref() end)
    return holder
end

local function register_dynamic_bank(motion, motlist_path, bank_id)
    local ok_bc, bank_count = pcall(function()
        return motion:call("getDynamicMotionBankCount")
    end)
    if not ok_bc or not bank_count then
        return nil, "getDynamicMotionBankCount failed"
    end
    for i = 0, bank_count - 1 do
        local ok, dbank = pcall(function()
            return motion:call("getDynamicMotionBank", i)
        end)
        if ok and dbank then
            local okid, bid = pcall(function() return dbank:call("get_BankID") end)
            if okid and bid == bank_id then
                return nil, "bank id already in use: " .. tostring(bank_id)
            end
        end
    end
    pcall(function() motion:call("setDynamicMotionBankCount", bank_count + 1) end)
    local ok_i, dbank = pcall(function()
        return sdk.create_instance("via.motion.DynamicMotionBank")
    end)
    if not ok_i or not dbank then return nil, "create_instance failed" end
    pcall(function() dbank:add_ref() end)
    local res = create_resource("via.motion.MotionListResource", motlist_path)
    if not res then return nil, "resource create failed: " .. motlist_path end
    pcall(function() dbank:call("set_MotionList", res) end)
    pcall(function() dbank:call("set_OverwriteBankID", true) end)
    pcall(function() dbank:call("set_BankID", bank_id) end)
    pcall(function()
        motion:call("setDynamicMotionBank", bank_count, dbank)
    end)
    return dbank
end

------------------------------------------------------
-- Core: reflection dump
------------------------------------------------------
local DUMP_TYPES = {
    "via.motion.Motion",
    "via.motion.MotionLayer",
    "via.motion.DynamicMotionBank",
    "via.motion.MotionList",
    "via.motion.MotionListResource",
    "via.motion.MotionFsm2",
    "via.physics.CharacterController",
    "app.PlayerThinkDriver",
    "app.PlayerActionDriver",
}

local function dump_type(td)
    local entry = { methods = {}, fields = {} }
    local seen = {}
    local ok_m, methods = pcall(function() return td:get_methods() end)
    if ok_m and methods then
        for _, m in ipairs(methods) do
            local name = m:get_name()
            local np = 0
            local ok_np, n = pcall(function() return m:get_num_params() end)
            if ok_np and n then np = n end
            local sig = string.format("%s(%d)", name, np)
            if not seen[sig] then
                seen[sig] = true
                local rt = "?"
                local ok_rt, r = pcall(function()
                    return m:get_return_type():get_full_name()
                end)
                if ok_rt and r then rt = r end
                table.insert(entry.methods, sig .. " -> " .. rt)
            end
        end
    end
    local ok_f, fields = pcall(function() return td:get_fields() end)
    if ok_f and fields then
        for _, f in ipairs(fields) do
            local ft = "?"
            local ok_ft, t = pcall(function()
                return f:get_type():get_full_name()
            end)
            if ok_ft and t then ft = t end
            table.insert(entry.fields, f:get_name() .. " : " .. ft)
        end
    end
    return entry
end

local function do_api_dump(motion)
    local result = {
        t            = os.clock(),
        player       = state.player_name,
        layer_count  = state.layer_count,
        layer_states = state.layers,
        types        = {},
        dynamic_banks = {},
    }
    -- discover actual layer type at runtime
    local ok, layer = pcall(function() return motion:call("getLayer", 0) end)
    if ok and layer then
        local okn, lname = pcall(function()
            return layer:get_type_definition():get_full_name()
        end)
        if okn and lname then
            local known = false
            for _, t in ipairs(DUMP_TYPES) do if t == lname then known = true end end
            if not known then table.insert(DUMP_TYPES, lname) end
        end
    end
    for _, tn in ipairs(DUMP_TYPES) do
        local td = sdk.find_type_definition(tn)
        if td then
            result.types[tn] = dump_type(td)
        else
            result.types[tn] = { error = "type not found" }
        end
    end
    -- dump current dynamic banks
    local ok_bc, bank_count = pcall(function()
        return motion:call("getDynamicMotionBankCount")
    end)
    if ok_bc and bank_count then
        for i = 0, bank_count - 1 do
            local ok, dbank = pcall(function()
                return motion:call("getDynamicMotionBank", i)
            end)
            if ok and dbank then
                local info = { index = i }
                local okid, bid = pcall(function()
                    return dbank:call("get_BankID")
                end)
                if okid then info.bank_id = bid end
                local okml, ml = pcall(function()
                    return dbank:call("get_MotionList")
                end)
                if okml and ml then
                    local oks, s = pcall(function() return ml:ToString() end)
                    if oks then info.motion_list = s end
                end
                table.insert(result.dynamic_banks, info)
            end
        end
    end
    json.dump_file("DiveDodge/api_dump.json", result)
    state.last_msg = "api_dump.json written (" .. os.clock() .. ")"
end

------------------------------------------------------
-- Main loop
------------------------------------------------------
local last_frame_t = os.clock()

re.on_frame(function()
    if not state.enabled then return end
    pcall(function()
        local now = os.clock()
        local dt = now - last_frame_t
        last_frame_t = now
        if dt > 0 and dt < 1 then
            state.prev_hold_t = state.prev_hold_t - dt
        end

        local go = find_player()
        if not go then return end
        local motion = get_motion(go)
        if not motion then return end
        read_layers(motion)
        recorder_tick()
        scan_tick(motion)
        preview_tick(motion)
        if state.lock_active and state.snapshot then
            apply_snapshot(motion)
        end
        if state.play_hold then
            apply_layer_pair(motion, state.ui_layer, state.ui_bank, state.ui_mot)
        end
    end)
end)

------------------------------------------------------
-- UI helpers
------------------------------------------------------
local function int_input(label, value)
    local ok_c, changed, v = pcall(imgui.input_int, label, value)
    if ok_c and changed then return v end
    return value
end

local function text_input(label, value)
    local ok_c, changed, v = pcall(imgui.input_text, label, value)
    if ok_c and changed then return v end
    return value
end

------------------------------------------------------
-- UI
------------------------------------------------------
re.on_draw_ui(function()
    if not imgui.collapsing_header(PLUGIN_NAME) then return end
    pcall(function()
        local changed, val = imgui.checkbox("Enable", state.enabled)
        if changed then state.enabled = val end

        imgui.separator()
        imgui.text("Player: " .. (state.player and state.player_name or "not found"))
        imgui.text("Layers: " .. state.layer_count)
        imgui.text(state.last_msg)

        -- Layer monitor
        imgui.separator()
        if imgui.tree_node("Layer Monitor") then
            for i, l in pairs(state.layers) do
                imgui.text(string.format("L%-2d  bank %-6d  mot %-11d",
                    i - 1, l.bank, l.mot))
                imgui.same_line()
                if imgui.button("Use##L" .. i) then
                    state.ui_layer = i - 1
                    state.ui_bank = l.bank
                    state.ui_mot = l.mot
                end
            end
            imgui.tree_pop()
        end

        -- Recorder
        imgui.separator()
        if imgui.tree_node("Layer Recorder") then
            if not state.rec_active then
                if imgui.button("Start Recording") then recorder_start() end
            else
                imgui.text_colored("RECORDING...", 0xFF00FF00)
                imgui.same_line()
                if imgui.button("Stop") then state.rec_active = false end
            end
            imgui.text("entries: " .. #state.rec_log)
            if #state.rec_log > 0 then
                if imgui.button("Save rec_log.json") then
                    json.dump_file("DiveDodge/rec_log.json", state.rec_log)
                    state.last_msg = "rec_log.json written (" .. #state.rec_log .. " entries)"
                end
                imgui.same_line()
                if imgui.button("Clear") then state.rec_log = {} end
                -- tail preview
                local n = #state.rec_log
                for k = math.max(1, n - 9), n do
                    local e = state.rec_log[k]
                    imgui.text(string.format("  +%dms  L%d  bank %d  mot %d",
                        e.t, e.layer, e.bank, e.mot))
                end
            end
            imgui.tree_pop()
        end

        -- Snapshot / Lock
        imgui.separator()
        if imgui.tree_node("Snapshot && Lock (state-lock test)") then
            if imgui.button("Take Snapshot") then take_snapshot() end
            imgui.same_line()
            local changed, val = imgui.checkbox("Apply every frame", state.lock_active)
            if changed then state.lock_active = val end
            if state.snapshot then
                imgui.text("snapshot: " .. #state.snapshot .. " layers")
                if imgui.button("Apply once") then
                    local go = find_player()
                    local motion = go and get_motion(go)
                    if motion then apply_snapshot(motion) end
                end
            end
            imgui.tree_pop()
        end

        -- Manual play
        imgui.separator()
        if imgui.tree_node("Manual Play (forced playback test)") then
            state.ui_layer = int_input("Layer##play", state.ui_layer)
            state.ui_bank  = int_input("Bank##play", state.ui_bank)
            state.ui_mot   = int_input("Motion##play", state.ui_mot)
            if imgui.button("Play") then
                local go = find_player()
                local motion = go and get_motion(go)
                if motion then
                    apply_layer_pair(motion, state.ui_layer, state.ui_bank, state.ui_mot)
                    state.last_msg = "played"
                end
            end
            imgui.same_line()
            local changed, val = imgui.checkbox("Hold (apply every frame)", state.play_hold)
            if changed then state.play_hold = val end
            imgui.tree_pop()
        end

        -- Motion browser
        imgui.separator()
        if imgui.tree_node("Motion Browser") then
            local go = find_player()
            local motion = go and get_motion(go)
            if motion then
                if imgui.button("Enumerate Banks") then
                    enumerate_banks(motion)
                end
                imgui.same_line()
                if state.scan_bank then
                    imgui.text_colored(string.format("scanning bank %d: %d/%d (%d hits)",
                        state.scan_bank, state.scan_mot, state.scan_max,
                        #(state.scan_hits[state.scan_bank] or {})), 0xFF00FF00)
                else
                    imgui.text("")
                end

                -- settings row
                state.prev_layer = int_input("Preview Layer##br", state.prev_layer)
                state.scan_max   = int_input("Scan Max##br", state.scan_max)
                local changed_sp, v_sp = imgui.slider_float("Preview Speed", state.prev_speed, 0.1, 2.0)
                if changed_sp then state.prev_speed = v_sp end
                local changed_lp, v_lp = imgui.checkbox("Loop preview (hold until release)", state.prev_loop)
                if changed_lp then state.prev_loop = v_lp end

                -- bank list
                for _, b in ipairs(state.banks) do
                    local hits = state.scan_hits[b.bank]
                    local label = string.format("bank %-4d (%s)%s", b.bank, b.from,
                        hits and ("  [" .. #hits .. " motions]") or "")
                    imgui.text(label)
                    imgui.same_line()
                    if not hits then
                        if imgui.button("Scan##b" .. b.bank) then
                            state.scan_bank = b.bank
                            state.scan_mot = 0
                            state.scan_hits[b.bank] = {}
                        end
                    else
                        if state.browser_bank == b.bank then
                            if imgui.button("Hide##b" .. b.bank) then
                                state.browser_bank = nil
                            end
                        else
                            if imgui.button("Browse##b" .. b.bank) then
                                state.browser_bank = b.bank
                            end
                        end
                        imgui.same_line()
                        if imgui.button("Rescan##b" .. b.bank) then
                            state.scan_bank = b.bank
                            state.scan_mot = 0
                            state.scan_hits[b.bank] = {}
                        end
                    end
                end

                -- motion grid for selected bank
                local hits = state.browser_bank and state.scan_hits[state.browser_bank]
                if hits and #hits > 0 then
                    imgui.separator()
                    if state.prev_hold_t > 0 then
                        imgui.text_colored(string.format("PREVIEWING bank %d mot %d (L%d) - click Release to stop",
                            state.prev_bank, state.prev_mot, state.prev_layer), 0xFF00FFFF)
                        if imgui.button("Release##br") then
                            state.prev_hold_t = 0
                        end
                        -- live telemetry
                        local okp, lay = pcall(function()
                            return motion:call("getLayer", state.prev_layer)
                        end)
                        if okp and lay then
                            local okn, nt = pcall(function() return lay:call("get_NormalizeTime") end)
                            local oke, eof = pcall(function() return lay:call("get_StateEndOfMotion") end)
                            imgui.text(string.format("  normalize %.3f  end=%s",
                                okn and nt or -1, eof and "yes" or "no"))
                        end
                    end
                    state.ui_browse_filter = text_input("Filter (substring)##br", state.ui_browse_filter)
                    local shown = 0
                    for _, mot in ipairs(hits) do
                        local s = tostring(mot)
                        if state.ui_browse_filter == "" or s:find(state.ui_browse_filter, 1, true) then
                            imgui.text(s)
                            imgui.same_line()
                            if imgui.button("Play##m" .. state.browser_bank .. "_" .. mot) then
                                start_preview(motion, state.prev_layer, state.browser_bank, mot)
                            end
                            shown = shown + 1
                            if shown >= 300 then imgui.text("... (too many, use filter)") break end
                        end
                    end
                end
            else
                imgui.text("player not found")
            end
            imgui.tree_pop()
        end

        -- Dynamic bank
        imgui.separator()
        if imgui.tree_node("Dynamic Motion Bank (motlist loader)") then
            state.ui_motlist  = text_input("Path##motlist", state.ui_motlist)
            state.ui_dyn_bank = int_input("Bank ID##dyn", state.ui_dyn_bank)
            if imgui.button("Register") then
                local go = find_player()
                local motion = go and get_motion(go)
                if motion and #state.ui_motlist > 0 then
                    local dbank, err = register_dynamic_bank(
                        motion, state.ui_motlist, state.ui_dyn_bank)
                    state.dyn_status = dbank and "registered" or (err or "failed")
                else
                    state.dyn_status = "no player or empty path"
                end
            end
            imgui.text("status: " .. state.dyn_status)
            imgui.text("hint: path like 'natives/stm/...' relative to game root")
            imgui.tree_pop()
        end

        -- API dump
        imgui.separator()
        if imgui.tree_node("API Dump") then
            if imgui.button("Dump motion/physics API") then
                local go = find_player()
                local motion = go and get_motion(go)
                if motion then do_api_dump(motion) end
            end
            imgui.text("writes reframework/data/DiveDodge/api_dump.json")
            imgui.tree_pop()
        end
    end)
end)

log.info("[DiveScout] Loaded.")
