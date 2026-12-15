-- DiveBlow.lua  v0.1
-- Capture & replay the knockdown action trigger.
-- Finding: being launched by an enemy = app.PlayerActionDriver.onActionTrigger(singleton obj).
-- The same object address recurs for every knockdown -> we can capture it,
-- keep it alive (add_ref), and REPLAY the call whenever we want.
--
-- Panel: "Dive Blow"
--   1. Auto-hook onActionTrigger, capture the arg object + owner
--   2. Live list of captured triggers (address, time, suspected kind)
--   3. "Replay" button: call onActionTrigger(owner, captured_arg) again
--   4. "Auto-fire on key" : hotkey replay for quick testing
--
-- Log file: DiveDodge/blow_events.log

local PLUGIN_NAME = "Dive Blow"
local LOG_FILE = "DiveDodge/blow_events.log"

local PLAYER_NAMES = { "Player", "cp_A000", "cp_A100", "cp_A110", "ch000", "ch0000" }

local state = {
    enabled    = true,
    player     = nil,
    player_name = "",
    -- captured calls: {t=, owner=, arg=, addr=, replaying=}
    captures   = {},
    cap_limit  = 12,
    hook_installed = false,
    auto_key   = false,
    status     = "",
    last_replay_msg = "",
}

-- forward declaration (defined later; used by hook + poll + UI)
local snapshot_action_state
local get_action_driver

------------------------------------------------------
-- log
------------------------------------------------------
local t0 = os.clock()

local function push_log(text)
    pcall(function()
        local fh = io.open(LOG_FILE, "a")
        if fh then
            fh:write(string.format("%.2f\t%s\n", os.clock() - t0, text))
            fh:close()
        end
    end)
end

------------------------------------------------------
-- player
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

------------------------------------------------------
-- hook installation
------------------------------------------------------
local function obj_addr(obj)
    local ok, a = pcall(function() return obj:get_address() end)
    if ok and a then return string.format("%X", a) end
    return "?"
end

local function describe_obj(obj)
    if not obj then return "nil" end
    local parts = {}
    local ok_td, td = pcall(function() return obj:get_type_definition() end)
    if ok_td and td then
        local okn, fn = pcall(function() return td:get_full_name() end)
        local name = okn and fn or "?"
        -- scalar field preview
        local ok_f, fields = pcall(function() return td:get_fields() end)
        if ok_f and fields then
            local shown = 0
            for _, f in ipairs(fields) do
                if shown >= 5 then break end
                if not f:is_static() then
                    local okv, v = pcall(function() return f:get_data(obj) end)
                    if okv then
                        local tv = type(v)
                        if tv == "number" or tv == "boolean" then
                            table.insert(parts, f:get_name() .. "=" .. tostring(v))
                            shown = shown + 1
                        elseif tv == "string" and #v < 20 then
                            table.insert(parts, f:get_name() .. "=\"" .. v .. "\"")
                            shown = shown + 1
                        end
                    end
                end
            end
        end
        return "<" .. name .. "@" .. obj_addr(obj) .. ">"
            .. (#parts > 0 and (" {" .. table.concat(parts, ", ") .. "}") or "")
    end
    return tostring(obj)
end

local function install_hook()
    if state.hook_installed then return end
    local td = sdk.find_type_definition("app.PlayerActionDriver")
    if not td then
        state.status = "PlayerActionDriver type not found"
        return
    end
    local mref = td:get_method("onActionTrigger(app.CharacterActionBlackboardUnit)")
    if not mref then
        -- fallback: plain name
        mref = td:get_method("onActionTrigger")
    end
    if not mref then
        state.status = "onActionTrigger method not found"
        return
    end
    local ok = pcall(function()
        sdk.hook(mref,
            function(args)
                -- auto-snapshot the action state at the moment of a trigger
                snapshot_action_state("hooked")
            end,
            function(retval)
                return retval
            end)
    end)
    state.hook_installed = ok
    state.status = ok and "hook installed" or "hook FAILED"
    push_log("HOOK install " .. (ok and "ok" or "failed"))
end

------------------------------------------------------
-- replay
------------------------------------------------------
local function replay_capture(cap)
    if not cap or not cap.owner or not cap.arg then return false end
    local ok_owner = pcall(function() return cap.owner:get_address() end)
    local ok_arg = pcall(function() return cap.arg:get_address() end)
    if not ok_owner or not ok_arg then
        state.last_replay_msg = "capture dead (stale refs)"
        push_log("REPLAY FAIL stale refs")
        return false
    end
    local drv_td = sdk.find_type_definition("app.PlayerActionDriver")
    local mref = drv_td and drv_td:get_method("onActionTrigger(app.CharacterActionBlackboardUnit)")
        or (drv_td and drv_td:get_method("onActionTrigger"))
    if not mref then
        state.last_replay_msg = "method not found"
        return false
    end
    local ok, err = pcall(function()
        cap.owner:call("onActionTrigger", cap.arg)
    end)
    state.last_replay_msg = ok and "replayed!" or ("error: " .. tostring(err))
    push_log("REPLAY " .. (ok and "ok" .. describe_obj(cap.arg)
        or "FAIL " .. tostring(err)))
    return ok
end

------------------------------------------------------
-- hotkey replay (F8)
------------------------------------------------------
local kb_singleton = sdk.get_native_singleton("via.hid.Keyboard")
local kb_typedef = sdk.find_type_definition("via.hid.Keyboard")
local key_f8 = nil
do
    local t = sdk.find_type_definition("via.hid.KeyboardKey")
    if t then
        for _, f in ipairs(t:get_fields()) do
            if f:is_static() and f:get_name() == "F8" then
                key_f8 = f:get_data(nil); break
            end
        end
    end
end

local function is_f8()
    if not kb_singleton or not key_f8 then return false end
    local dev = sdk.call_native_func(kb_singleton, kb_typedef, "get_Device")
    if not dev then return false end
    local ok, r = pcall(dev.call, dev, "isDown", key_f8)
    return ok and r
end

local f8_was_down = false

-- forward declarations for the frame loop
local poll_tick

local function frame_loop()
    if not state.enabled then return end
    pcall(function()
        find_player()
        -- deferred hook install (game objects must exist)
        if not state.hook_installed then
            state.install_wait = (state.install_wait or 0) + 1
            if state.install_wait > 60 then install_hook() end
        end
        -- hotkey replay
        if state.auto_key then
            local f8 = is_f8()
            if f8_was_down and not f8 then
                local cap = state.captures[#state.captures]
                if cap then replay_capture(cap) end
            end
            f8_was_down = f8
        end
    end)
    -- polling monitor (isolated pcall so earlier failures can't block it)
    if poll_tick then
        pcall(poll_tick)
    end
end

------------------------------------------------------
-- Polling action-state monitor (hook timing is unreliable;
-- poll like the IK layer monitor does)
------------------------------------------------------
local poll = {
    active    = false,
    last_key  = nil,
    interval  = 0.05,
    last_time = 0,
    changes   = 0,
}

-- field-data helper (get_field is reflection lookup, NOT value read;
-- value read = td:get_field(name):get_data(obj))
local function field_val(obj, field_name)
    local ok_td, td = pcall(function() return obj:get_type_definition() end)
    if not ok_td or not td then return nil end
    local ok_f, f = pcall(function() return td:get_field(field_name) end)
    if not ok_f or not f then return nil end
    local ok_v, v = pcall(function() return f:get_data(obj) end)
    if not ok_v then return nil end
    return v
end

local function read_action_state_summary()
    local drv = get_action_driver()
    if not drv then return nil, "no driver" end
    local ok_core, core = pcall(function()
        return drv:call("get_ActionBlackboardUnitCore")
    end)
    if not ok_core or not core then return nil, "no core ("
        .. tostring(ok_core) .. "/" .. tostring(core) .. ")" end
    local ok_st, st = pcall(function()
        return core:call("get_ActionStateCore")
    end)
    if not ok_st or not st then return nil, "no ActionStateCore ("
        .. tostring(ok_st) .. ")" end
    local ok_u, unit = pcall(function() return st:call("get_Unit") end)
    if not ok_u or not unit then return nil, "no unit ("
        .. tostring(ok_u) .. ")" end

    -- Action : NameHash (struct wrapping a hash number)
    local action_hash = "?"
    local av = field_val(unit, "<Action>k__BackingField")
    if av ~= nil then
        if type(av) == "number" then
            action_hash = string.format("hash=%X", av)
        else
            -- struct: probe its numeric fields
            local ok_td2, td2 = pcall(function() return av:get_type_definition() end)
            if ok_td2 and td2 then
                local okf, flds = pcall(function() return td2:get_fields() end)
                if okf and flds then
                    for _, f in ipairs(flds) do
                        if not f:is_static() then
                            local okv, v = pcall(function() return f:get_data(av) end)
                            if okv and type(v) == "number" then
                                action_hash = string.format("%s=%X(%d)",
                                    f:get_name(), v, v)
                            end
                        end
                    end
                end
            end
        end
    end

    -- Category enum: value__ or direct number
    local cat = "?"
    local cv = field_val(unit, "<Category>k__BackingField")
    if cv ~= nil then
        if type(cv) == "number" then
            cat = tostring(cv)
        elseif type(cv) == "userdata" then
            local okv2, v2 = pcall(function() return cv.value__ end)
            cat = okv2 and tostring(v2) or tostring(cv)
        else
            cat = tostring(cv)
        end
    end

    local prio = "?"
    local pv = field_val(unit, "_Priority")
    if pv ~= nil then prio = tostring(pv) end

    return action_hash .. " cat=" .. cat .. " prio=" .. prio
end

local function poll_tick_impl()
    if not poll.active then return end
    local now = os.clock()
    if now - poll.last_time < poll.interval then return end
    poll.last_time = now

    -- step-by-step diagnostics (runs once every 2s)
    poll.diag_wait = (poll.diag_wait or 0) + poll.interval
    if poll.diag_wait >= 2.0 then
        poll.diag_wait = 0
        local diag = {}
        local drv = get_action_driver()
        diag[#diag+1] = drv and "drv ok" or "NO drv"
        if drv then
            local ok_c, core = pcall(function()
                return drv:call("get_ActionBlackboardUnitCore")
            end)
            diag[#diag+1] = (ok_c and core) and "core ok" or ("core FAIL:" .. tostring(core))
            if ok_c and core then
                local ok_s, st = pcall(function()
                    return core:call("get_ActionStateCore")
                end)
                diag[#diag+1] = (ok_s and st) and "st ok" or ("st FAIL:" .. tostring(st))
                if ok_s and st then
                    local ok_u, unit = pcall(function()
                        return st:call("get_Unit")
                    end)
                    diag[#diag+1] = (ok_u and unit) and "unit ok" or ("unit FAIL:" .. tostring(unit))
                end
            end
        end
        poll.diag = table.concat(diag, " | ")
    end

    local summary, err = read_action_state_summary()
    if not summary then
        if poll.last_err ~= err then
            poll.last_err = err
            push_log("POLL-ERR " .. tostring(err))
        end
        return
    end
    poll.last_err = nil
    if summary ~= poll.last_key then
        poll.last_key = summary
        poll.changes = poll.changes + 1
        push_log("POLL action -> " .. tostring(summary))
        if poll.changes <= 40 then
            snapshot_action_state("poll" .. poll.changes)
        end
    end
end
poll_tick = poll_tick_impl
local type_info_cache = nil

local function dump_type_info(tn)
    local td = sdk.find_type_definition(tn)
    if not td then return { error = "type not found" } end
    local out = { name = tn, fields = {}, methods = {} }
    local ok_f, fields = pcall(function() return td:get_fields() end)
    if ok_f and fields then
        for _, f in ipairs(fields) do
            if not f:is_static() then
                local ft = "?"
                pcall(function()
                    ft = f:get_type():get_full_name()
                end)
                table.insert(out.fields, f:get_name() .. " : " .. ft)
            end
        end
    end
    local ok_m, methods = pcall(function() return td:get_methods() end)
    if ok_m and methods then
        local seen = {}
        for _, m in ipairs(methods) do
            local n = m:get_name()
            if not seen[n] then
                seen[n] = true
                table.insert(out.methods, n)
            end
        end
    end
    return out
end

local function explore_blackboard()
    local names = {
        "app.CharacterActionBlackboardUnit",
        "app.CharacterActionBlackboardUnit.Core",
        "app.PlayerActionBlackboardUnit.Core",
        "app.character.ActionCategory",
        "app.CharacterActionStateInfo",
        "app.CharacterActionStateInfo.Core",
        "app.ActionRequester",
        "app.ActionRequester.Core",
    }
    local result = {}
    for _, tn in ipairs(names) do
        result[tn] = dump_type_info(tn)
    end
    json.dump_file("DiveDodge/blackboard_types.json", result)
    state.status = "blackboard types dumped"
    push_log("EXPLORE blackboard types -> blackboard_types.json")
end

------------------------------------------------------
-- Volatile action trigger (the "fake knockdown" weapon)
------------------------------------------------------
local candidates_cache = nil

get_action_driver = function()
    local go = find_player()
    if not go then return nil end
    local ok, comp = pcall(function()
        return go:call("getComponent(System.Type)",
            sdk.typeof("app.PlayerActionDriver"))
    end)
    if ok and comp then return comp end
    return nil
end

local function enumerate_action_names()
    local drv = get_action_driver()
    if not drv then
        state.status = "no PlayerActionDriver"
        return
    end
    local ok, set = pcall(function()
        return drv:call("getCopyActionCandidates")
    end)
    if not ok or not set then
        state.status = "getCopyActionCandidates failed"
        return
    end
    local list = {}
    -- HashSet iteration via get-elements-style API
    local ok_e, elems = pcall(function() return set:get_elements() end)
    if ok_e and elems then
        for _, e in ipairs(elems) do table.insert(list, e) end
    else
        -- try Count/ indexer style
        local ok_c, cnt = pcall(function() return set:call("get_Count") end)
        if ok_c and cnt then
            state.status = "hashset with " .. cnt .. " items (no iterator, dumping raw)"
            -- NameHash is a struct; dump via reflection fields of the set
            local okf, flds = pcall(function()
                return set:get_type_definition():get_fields()
            end)
            if okf and flds then
                for _, f in ipairs(flds) do
                    local okv, v = pcall(function() return f:get_data(set) end)
                    if okv then
                        table.insert(list, tostring(f:get_name()) .. " -> " .. tostring(v))
                    end
                end
            end
            json.dump_file("DiveDodge/action_candidates_raw.json", list)
            state.status = "raw dump saved (" .. #list .. ")"
            return
        end
    end
    candidates_cache = list
    json.dump_file("DiveDodge/action_candidates.json", list)
    state.status = "candidates: " .. #list
    push_log("ENUMERATE actions -> " .. #list .. " candidates")
end

local function dump_hashset(set, out)
    if not set then return end
    -- HashSet`1 has _buckets/_entries; entries hold the NameHash values.
    -- try elements API first
    local ok_e, elems = pcall(function() return set:get_elements() end)
    if ok_e and elems and #elems > 0 then
        for _, e in ipairs(elems) do table.insert(out, tostring(e)) end
        return
    end
    -- fallback: read _entries array fields directly
    local ok_td, td = pcall(function() return set:get_type_definition() end)
    if not ok_td or not td then return end
    local ok_f, flds = pcall(function() return td:get_fields() end)
    if not ok_f or not flds then return end
    for _, f in ipairs(flds) do
        local fn = f:get_name()
        if fn == "_count" then
            local okv, v = pcall(function() return f:get_data(set) end)
            if okv then table.insert(out, "count=" .. tostring(v)) end
        elseif fn == "_entries" then
            local okv, entries = pcall(function() return f:get_data(set) end)
            if okv and entries then
                local oke, el = pcall(function() return entries:get_elements() end)
                if oke and el then
                    for _, entry in ipairs(el) do
                        if entry then
                            -- each entry is a HashSet Entry struct with Value field
                            local okv2, val = pcall(function()
                                return entry:get_field("_value")
                                    or entry:get_field("Value")
                            end)
                            if okv2 and val then
                                table.insert(out, "entry:" .. tostring(val))
                            else
                                -- dump entry's fields
                                local oktd2, td2 = pcall(function()
                                    return entry:get_type_definition()
                                end)
                                if oktd2 and td2 then
                                    local parts = {}
                                    local okf2, flds2 = pcall(function()
                                        return td2:get_fields()
                                    end)
                                    if okf2 and flds2 then
                                        for _, f3 in ipairs(flds2) do
                                            local okv3, v3 = pcall(function()
                                                return f3:get_data(entry)
                                            end)
                                            if okv3 and type(v3) == "number" then
                                                table.insert(parts,
                                                    f3:get_name() .. "=" .. string.format("%X", v3))
                                            end
                                        end
                                    end
                                    table.insert(out, "entry{" .. table.concat(parts, ",") .. "}")
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

snapshot_action_state = function(tag)
    local drv = get_action_driver()
    if not drv then
        push_log("SNAP " .. tag .. ": no driver")
        return
    end
    local out = { tag = tag }
    -- current ActionState via the blackboard
    local ok_core, core = pcall(function()
        return drv:call("get_ActionBlackboardUnitCore")
    end)
    if ok_core and core then
        local ok_st, st = pcall(function()
            return core:call("get_ActionStateCore")
        end)
        if ok_st and st then
            local ok_u, unit = pcall(function() return st:call("get_Unit") end)
            if ok_u and unit then
                local okf, flds = pcall(function()
                    return unit:get_type_definition():get_fields()
                end)
                if okf and flds then
                    for _, f in ipairs(flds) do
                        local fn = f:get_name()
                        if fn == "<Action>k__BackingField"
                            or fn == "<Category>k__BackingField"
                            or fn == "_Priority"
                            or fn == "<ThinkOff>k__BackingField"
                            or fn == "<ActionEnd>k__BackingField"
                            or fn == "<ActionTrigger>k__BackingField" then
                            local okv, v = pcall(function() return f:get_data(unit) end)
                            if okv then
                                if fn == "<Action>k__BackingField"
                                    and type(v) ~= "table" and v ~= nil then
                                    -- NameHash struct: dig into its numeric fields
                                    local hash_parts = {}
                                    local ok_td2, td2 = pcall(function()
                                        return v:get_type_definition()
                                    end)
                                    if ok_td2 and td2 then
                                        local okf2, flds2 = pcall(function()
                                            return td2:get_fields()
                                        end)
                                        if okf2 and flds2 then
                                            for _, f2 in ipairs(flds2) do
                                                if not f2:is_static() then
                                                    local okv2, v2 = pcall(function()
                                                        return f2:get_data(v)
                                                    end)
                                                    if okv2 then
                                                        if type(v2) == "number" then
                                                            table.insert(hash_parts,
                                                                string.format("%s=0x%X(%d)",
                                                                    f2:get_name(), v2, v2))
                                                        elseif type(v2) == "string" then
                                                            table.insert(hash_parts,
                                                                f2:get_name() .. "=\"" .. v2 .. "\"")
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                    out[fn] = #hash_parts > 0
                                        and table.concat(hash_parts, ", ")
                                        or tostring(v)
                                else
                                    out[fn] = type(v) == "table" and "tbl" or tostring(v)
                                end
                            end
                        end
                    end
                end
            end
        end
        -- requester sets
        local ok_rq, rq = pcall(function()
            return core:call("get_ActionRequesterCore")
        end)
        if ok_rq and rq then
            local ok_ru, ru = pcall(function() return rq:call("get_Unit") end)
            if ok_ru and ru then
                out.volatile = {}
                local ok_vs, vs = pcall(function() return ru:call("get_VolatileActions") end)
                if ok_vs and vs then dump_hashset(vs, out.volatile) end
                out.occupied = {}
                local ok_oc, oc = pcall(function() return ru:call("get_OccupiedActions") end)
                if ok_oc and oc then dump_hashset(oc, out.occupied) end
                out.continuous = {}
                local ok_ct, ct = pcall(function() return ru:call("get_ContinuousActions") end)
                if ok_ct and ct then dump_hashset(ct, out.continuous) end
            end
        end
    end
    json.dump_file("DiveDodge/action_snap_" .. tag .. ".json", out)
    push_log("SNAP " .. tag .. " saved")
    state.status = "action snapshot: " .. tag
end

------------------------------------------------------
-- NameHash -> string reverse lookup
------------------------------------------------------
local function make_namehash(hash_value)
    -- NameHash is a struct (value type). Try multiple construction paths.

    -- path 1: struct ctor with hash argument
    local ok1, nh1 = pcall(function()
        return sdk.create_instance("app.NameHash"):add_ref()
    end)
    if ok1 and nh1 then
        local ok_set = pcall(function()
            local f = nh1:get_type_definition():get_field("_Hash")
            f:set_data(nh1, hash_value)
        end)
        local ok_v, v = pcall(function()
            local f = nh1:get_type_definition():get_field("_Hash")
            return f and f:get_data(nh1)
        end)
        if ok_set and ok_v and v == hash_value then
            return nh1
        end
    end

    -- path 2: clone the CURRENT Action's NameHash (known-good struct
    -- instance living inside the unit) and overwrite its _Hash
    local drv = get_action_driver()
    if drv then
        local ok_core, core = pcall(function()
            return drv:call("get_ActionBlackboardUnitCore")
        end)
        if ok_core and core then
            local ok_st, st = pcall(function()
                return core:call("get_ActionStateCore")
            end)
            if ok_st and st then
                local ok_u, unit = pcall(function()
                    return st:call("get_Unit")
                end)
                if ok_u and unit then
                    local ok_av, av = pcall(function()
                        local f = unit:get_type_definition()
                            :get_field("<Action>k__BackingField")
                        return f and f:get_data(unit)
                    end)
                    if ok_av and av then
                        -- av is the live NameHash struct; overwrite in place
                        local ok_set = pcall(function()
                            local f = av:get_type_definition():get_field("_Hash")
                            f:set_data(av, hash_value)
                        end)
                        local ok_v, v = pcall(function()
                            local f = av:get_type_definition():get_field("_Hash")
                            return f and f:get_data(av)
                        end)
                        if ok_set and ok_v and v == hash_value then
                            return av
                        end
                    end
                end
            end
        end
    end

    -- path 3: raw memory write into a fresh struct allocation
    -- (NameHash layout: probably just uint _Hash at offset 0x0 or with header)
    local ok3, nh3 = pcall(function()
        return sdk.create_instance("app.NameHash")
    end)
    if ok3 and nh3 then
        for _, off in ipairs({ 0x0, 0x8, 0x10 }) do
            local ok_w = pcall(function()
                nh3:write_dword(off, hash_value)
            end)
            if ok_w then
                local ok_r, v = pcall(function()
                    return nh3:read_dword(off)
                end)
                if ok_r and v == hash_value then
                    pcall(function() nh3:add_ref() end)
                    return nh3
                end
            end
        end
    end

    return nil
end

local function try_namehash_tostring(hash_value)
    local results = {}
    local td = sdk.find_type_definition("app.NameHash")
    if not td then
        table.insert(results, "app.NameHash type not found")
        return results
    end
    local ok_i, nh = pcall(function()
        return sdk.create_instance("app.NameHash"):add_ref()
    end)
    if ok_i and nh then
        pcall(function()
            local f = nh:get_type_definition():get_field("_Hash")
            if f then f:set_data(nh, hash_value) end
        end)
        local ok_s, s = pcall(function()
            return nh:call("ToString(System.String)", "")
        end)
        if not ok_s then
            ok_s, s = pcall(function() return nh:call("ToString") end)
        end
        if ok_s and s then
            table.insert(results, "ToString -> " .. tostring(s))
        else
            table.insert(results, "ToString failed: " .. tostring(s))
        end
    else
        table.insert(results, "create_instance failed")
    end
    -- list methods for diagnosis
    local ok_m, methods = pcall(function() return td:get_methods() end)
    if ok_m and methods then
        local names = {}
        for _, m in ipairs(methods) do
            table.insert(names, m:get_name())
        end
        table.insert(results, "methods: " .. table.concat(names, ", "))
    end
    return results
end

-- HASHES (confirmed via murmur3 utf16le seed FFFFFFFF)
local HASH = {
    Idle   = 0xCA03487C,
    Move   = 0x343FE603,
    Run    = 0x3280D156,
    Fall   = 0xEB17F249,   -- the knockdown main state (prio 4000)
    Unknown3900 = 0xA786DE97, -- state right after Fall (ground/getup?)
}

-- generic in-place action switch: overwrite the live NameHash then changeAction
local function set_action_raw(hash_value, tag)
    local drv = get_action_driver()
    if not drv then return false, "no driver" end
    local ok_core, core = pcall(function()
        return drv:call("get_ActionBlackboardUnitCore")
    end)
    if not ok_core or not core then return false, "no core" end
    local ok_st, st = pcall(function()
        return core:call("get_ActionStateCore")
    end)
    if not ok_st or not st then return false, "no state core" end
    local ok_u, unit = pcall(function() return st:call("get_Unit") end)
    if not ok_u or not unit then return false, "no unit" end

    local ok_av, av = pcall(function()
        local f = unit:get_type_definition():get_field("<Action>k__BackingField")
        return f and f:get_data(unit)
    end)
    if not ok_av or not av then return false, "no action value" end

    -- current hash
    local cur
    local ok_td, td = pcall(function() return av:get_type_definition() end)
    if ok_td and td then
        local ok_f, flds = pcall(function() return td:get_fields() end)
        if ok_f and flds then
            for _, f in ipairs(flds) do
                if f:get_name() == "_Hash" then
                    local okv, v = pcall(function() return f:get_data(av) end)
                    if okv and type(v) == "number" then cur = v end
                end
            end
        end
    end
    if cur == hash_value then
        return true, "already there"
    end

    -- raw-write the hash (offset scan like trigger_fall)
    local written = false
    for off = 0x0, 0x28, 4 do
        local okr, rv = pcall(function() return av:read_dword(off) end)
        if okr and rv == cur then
            local okw = pcall(function() av:write_dword(off, hash_value) end)
            local okr2, rv2 = pcall(function() return av:read_dword(off) end)
            if okw and rv2 == hash_value then
                written = true
                break
            end
        end
    end
    if not written then return false, "raw write failed" end

    pcall(function() st:call("changeAction") end)
    push_log("SET-ACTION " .. tostring(tag) .. " 0x" ..
        string.format("%X", hash_value) .. " (from 0x" ..
        string.format("%X", cur or 0) .. ")")
    return true
end

local function trigger_fall()
    push_log("TRIGGER begin (in-place)")
    local drv = get_action_driver()
    if not drv then
        push_log("TRIGGER abort: no driver")
        return false, "no driver"
    end
    local ok_core, core = pcall(function()
        return drv:call("get_ActionBlackboardUnitCore")
    end)
    if not ok_core or not core then
        push_log("TRIGGER abort: no core")
        return false, "no core"
    end

    -- get the live ActionStateInfo unit
    local ok_st, st = pcall(function()
        return core:call("get_ActionStateCore")
    end)
    if not ok_st or not st then
        push_log("TRIGGER abort: no ActionStateCore")
        return false
    end
    local ok_u, unit = pcall(function() return st:call("get_Unit") end)
    if not ok_u or not unit then
        push_log("TRIGGER abort: no unit")
        return false
    end

    -- 1) in-place _Hash overwrite on the LIVE Action NameHash struct
    local ok_av, av = pcall(function()
        local f = unit:get_type_definition():get_field("<Action>k__BackingField")
        return f and f:get_data(unit)
    end)
    if not ok_av or not av then
        push_log("TRIGGER abort: no Action field value")
        return false
    end

    -- find the actual hash-bearing field name inside NameHash
    local field_used = nil
    local cur_hash = nil
    local ok_td, td = pcall(function() return av:get_type_definition() end)
    if ok_td and td then
        local ok_f, flds = pcall(function() return td:get_fields() end)
        if ok_f and flds then
            for _, f in ipairs(flds) do
                local fn = f:get_name()
                local okv, v = pcall(function() return f:get_data(av) end)
                if okv and type(v) == "number" then
                    push_log(string.format("TRIGGER NameHash field %s = 0x%X",
                        fn, v))
                    if fn == "_Hash" then
                        field_used = f
                        cur_hash = v
                    end
                end
            end
        end
    end
    if not field_used then
        push_log("TRIGGER abort: no _Hash field inside NameHash")
        return false
    end

    -- GUARD: never re-trigger if we're already in the target action
    -- (double-triggering wedged the FSM into permanent Fall)
    if cur_hash == HASH.Fall then
        push_log("TRIGGER skip: already in Fall")
        state.last_replay_msg = "already Fall - skipped"
        return true
    end

    local ok_set = pcall(function()
        field_used:set_data(av, HASH.Fall)
    end)
    local ok_v2, v2 = pcall(function()
        return field_used:get_data(av)
    end)
    push_log(string.format("TRIGGER _Hash write: ok=%s now=0x%X (want 0x%X)",
        tostring(ok_set), ok_v2 and v2 or -1, HASH.Fall))

    if not ok_set or not v2 or v2 ~= HASH.Fall then
        -- set_data refused (value-type field). brute-force via raw memory:
        -- struct layout: _Hash is a uint somewhere in the first 0x20 bytes.
        local ok_addr, base = pcall(function() return av:get_address() end)
        if ok_addr and base and base ~= 0 then
            push_log(string.format("TRIGGER raw-write: struct @ 0x%X", base))
            -- find current 0xCA03487C (or any location equal to current idle hash)
            local cur_hash = v2 or 0xCA03487C
            for off = 0x0, 0x28, 4 do
                local okr, rv = pcall(function()
                    return av:read_dword(off)
                end)
                if okr and rv == cur_hash then
                    local okw = pcall(function()
                        av:write_dword(off, HASH.Fall)
                    end)
                    local okr2, rv2 = pcall(function()
                        return av:read_dword(off)
                    end)
                    push_log(string.format(
                        "TRIGGER raw-write @0x%X: ok=%s now=0x%X",
                        off, tostring(okw), okr2 and rv2 or -1))
                    if okw and rv2 == HASH.Fall then
                        ok_set = true
                        break
                    end
                end
            end
        else
            push_log("TRIGGER raw-write: no struct address")
        end
    end

    -- NOTE: we no longer touch ActionTrigger -- setting it true and being
    -- unable to reset it (set_data refuses bools, no get_offset in this
    -- REF build) left it stuck true = every action re-triggered forever
    -- (the endless walk / gun-never-lowers bug). changeAction alone was
    -- enough to start the Fall in all successful tests.
    pcall(function()
        local f = unit:get_type_definition():get_field("_Priority")
        if f then f:set_data(unit, 4000) end
    end)

    -- 3) official Core method: changeAction ONLY
    -- (updateTrigger+resetTrigger were called before and resetTrigger likely
    --  cleared the Fall->getup transition table, wedging the FSM. one call.)
    local okc, errc = pcall(function()
        st:call("changeAction")
    end)
    push_log("TRIGGER changeAction: ok=" .. tostring(okc)
        .. " err=" .. tostring(errc))

    -- 4) also push into VolatileActions set (in-place via entryVolatile
    --    using the SAME live struct av, now holding Fall's hash)
    local ok_ru, ru = pcall(function()
        return core:call("get_ActionRequesterCore"):call("get_Unit")
    end)
    if ok_ru and ru then
        local oke, erre = pcall(function()
            ru:call("entryVolatile", av)
        end)
        push_log("TRIGGER entryVolatile(live-struct): ok=" .. tostring(oke)
            .. " err=" .. tostring(erre))
    end

    state.last_replay_msg = "Fall injected (in-place)"
    return true
end

re.on_draw_ui(function()
    if not imgui.collapsing_header(PLUGIN_NAME) then return end
    local changed, val
    pcall(function()
        changed, val = imgui.checkbox("Enable", state.enabled)
        if changed then state.enabled = val end

        imgui.text("Player: " .. (state.player and state.player_name or "?"))
        imgui.text(state.status)
        imgui.text(state.last_replay_msg)

        changed, val = imgui.checkbox("F8 = replay last capture", state.auto_key)
        if changed then state.auto_key = val end

        changed, val = imgui.checkbox("Poll action state (auto-snapshot on change)",
            poll.active)
        if changed then
            poll.active = val
            if val then
                poll.changes = 0
                poll.last_key = nil
            end
        end
        imgui.same_line()
        imgui.text(poll.active and ("[" .. poll.changes .. " changes]") or "")
        imgui.text("live: " .. tostring(poll.last_key
            or (poll.last_err and ("ERR: " .. poll.last_err) or "?")))
        if poll.active then
            imgui.text("diag: " .. tostring(poll.diag or "(waiting first diag)"))
            imgui.text("hb: " .. heartbeat .. "  tick_fn: " .. tostring(poll_tick ~= nil))
        end

        if imgui.button("Install hook now") then install_hook() end
        imgui.same_line()
        if imgui.button("Explore blackboard types") then explore_blackboard() end
        imgui.same_line()
        if imgui.button("Reverse lookup hashes") then
            local targets = {
                { 0xA786DE97, "after-Fall(prio3900)" },
                { 0x24D0EA21, "cat7-hit(prio4000)" },
                { 0xA0327005, "cat3(prio2500)" },
                { 0x555DF83F, "locoA" },
                { 0x6DD4C918, "locoB" },
            }
            state.namehash_info = {}
            for _, t in ipairs(targets) do
                local r = try_namehash_tostring(t[1])
                local line = string.format("0x%X (%s): %s", t[1], t[2],
                    table.concat(r, " | "))
                table.insert(state.namehash_info, line)
                push_log("REVERSE " .. line)
            end
        end
        if state.namehash_info then
            for _, l in ipairs(state.namehash_info) do
                imgui.text(l)
            end
        end
        imgui.separator()
        if imgui.button("TRIGGER FALL (fake knockdown)") then
            trigger_fall()
        end
        imgui.same_line()
        imgui.text("<- the big one")
        imgui.same_line()
        if imgui.button("Enumerate action names") then enumerate_action_names() end
        imgui.same_line()
        if imgui.button("Snap action state (now)") then
            snapshot_action_state("manual")
        end
        imgui.same_line()
        if imgui.button("Clear captures") then
            state.captures = {}
            state.status = "captures cleared"
        end

        imgui.separator()
        imgui.text("Captures (newest last):")
        if #state.captures == 0 then
            imgui.text("(none yet - go get knocked around)")
        end
        for i, cap in ipairs(state.captures) do
            local alive = pcall(function() return cap.arg:get_address() end)
            imgui.text(string.format("#%d  t=%.1f  %s  %s",
                i, cap.t, cap.addr, alive and "" or "[DEAD]"))
            imgui.same_line()
            if imgui.button("Replay##c" .. i) then
                replay_capture(cap)
            end
            imgui.same_line()
            if imgui.button("Info##c" .. i) then
                state.status = describe_obj(cap.arg)
            end
        end
    end)
end)

-- independent frame registration for the poller (bypasses frame_loop entirely)
local heartbeat = 0
re.on_frame(function()
    heartbeat = heartbeat + 1
    if poll.active and poll_tick then
        poll_tick()
    end
end)

re.on_frame(frame_loop)

-- export for DiveDodge.lua (main orchestrator)
DiveBlow = {
    trigger_fall = trigger_fall,
    set_action_idle = function()
        return set_action_raw(HASH.Idle, "Idle")
    end,
    HASH = HASH,
    -- restore the unit flags our trigger messed with:
    -- ActionTrigger stuck true = every action keeps re-triggering
    -- (= walk anim never stops, gun never lowers)
    restore_after_fall = function()
        local drv = get_action_driver()
        if not drv then return false end
        local ok_core, core = pcall(function()
            return drv:call("get_ActionBlackboardUnitCore")
        end)
        if not ok_core or not core then return false end
        -- only clean the volatile set now (no bool flags were set)
        local ok_ru, ru = pcall(function()
            return core:call("get_ActionRequesterCore"):call("get_Unit")
        end)
        local r3 = false
        if ok_ru and ru then
            r3 = pcall(function() ru:call("clearVolatileActions") end)
        end
        push_log("RESTORE clearVolatile=" .. tostring(r3))
        return r3
    end,
    clear_volatile = function()
        local drv = get_action_driver()
        if not drv then return false end
        local ok_core, core = pcall(function()
            return drv:call("get_ActionBlackboardUnitCore")
        end)
        if not ok_core or not core then return false end
        local ok_ru, ru = pcall(function()
            return core:call("get_ActionRequesterCore"):call("get_Unit")
        end)
        if not ok_ru or not ru then return false end
        local ok_c = pcall(function()
            ru:call("clearVolatileActions")
        end)
        push_log("CLEAR clearVolatileActions: ok=" .. tostring(ok_c))
        return ok_c
    end,
}

log.info("[DiveBlow] Loaded. Get knocked down once to capture the trigger.")
