-- DiveRagdoll.lua  v0.1
-- Ragdoll recon for the shootdodge project.
-- Goal: find how the game turns the player into a ragdoll (enemy knockdown),
-- so we can fake it at dive-landing and let the game's getup system take over.
--
-- Panel: "Dive Ragdoll"
--   1. Reflection dump of ragdoll-related types -> DiveDodge/ragdoll_api.json
--   2. Hooks on ALL methods of watched components -> live call log
--      (get smacked by an enemy and watch which functions fire)
--   3. Live field monitor: bools/numbers, change highlighting + rolling log
--   4. F9 snapshots + diff vs baseline (which fields flip during ragdoll)
--
-- Watched types (editable in UI):
--   app.PlayerRagdollDriver + whatever you add

local PLUGIN_NAME = "Dive Ragdoll"
local OUT_API  = "DiveDodge/ragdoll_api.json"
local OUT_SNAP = "DiveDodge/ragdoll_snap.json"

local DEFAULT_WATCH = {
    "app.PlayerRagdollDriver",
    "via.dynamics.Ragdoll",
    "app.PlayerDeadBodyDriver",
    "app.PlayerThinkDriver",
    "app.PlayerActionDriver",
}

local PLAYER_NAMES = { "Player", "cp_A000", "cp_A100", "cp_A110", "ch000", "ch0000" }

local state = {
    enabled     = true,
    player      = nil,
    player_name = "",
    watch_types = {},
    comps       = {},     -- [type_name] = component managed object
    -- field cache for change detection: [type_name .. "." .. field] = last value
    field_last  = {},
    -- rolling log of changes / hook calls
    log         = {},    -- {t=, text=}
    -- snapshots
    baseline    = nil,   -- [type.field] = value
    hooks_on    = false,
    hooked_types = {},   -- type names that got hooks installed
    log_cap     = 300,
    status      = "",
}

for _, t in ipairs(DEFAULT_WATCH) do table.insert(state.watch_types, t) end

------------------------------------------------------
-- Scene / player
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
        state.comps = {}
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
            state.comps = {}
            return go
        end
    end
    return nil
end

local function get_comp(go, type_name)
    local cached = state.comps[type_name]
    if cached ~= nil then
        if cached == false then return nil end
        local ok = pcall(function() return cached:get_address() end)
        if ok then return cached end
        state.comps[type_name] = nil
    end
    local ok, comp = pcall(function()
        return go:call("getComponent(System.Type)", sdk.typeof(type_name))
    end)
    if ok and comp then
        state.comps[type_name] = comp
        return comp
    end
    state.comps[type_name] = false
    return nil
end

------------------------------------------------------
-- Logging
------------------------------------------------------
local t0 = os.clock()

local LOG_FILE = "DiveDodge/ragdoll_events.log"

local function push_log(text)
    table.insert(state.log, { t = os.clock() - t0, text = text })
    while #state.log > state.log_cap do table.remove(state.log, 1) end
    -- append to file so it can be read offline
    pcall(function()
        local fh = io.open(LOG_FILE, "a")
        if fh then
            fh:write(string.format("%.2f\t%s\n", os.clock() - t0, text))
            fh:close()
        end
    end)
end

------------------------------------------------------
-- Reflection dump
------------------------------------------------------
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
            -- full param type list for hook arg decoding
            local ptypes = {}
            local ok_p, plist = pcall(function() return m:get_param_types() end)
            if ok_p and plist then
                for _, pt in ipairs(plist) do
                    local okn, pn = pcall(function() return pt:get_full_name() end)
                    table.insert(ptypes, okn and pn or "?")
                end
            end
            local sig = string.format("%s(%s)", name, table.concat(ptypes, ", "))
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
            if not f:is_static() then
                local ft = "?"
                local ok_ft, t = pcall(function()
                    return f:get_type():get_full_name()
                end)
                if ok_ft and t then ft = t end
                table.insert(entry.fields, f:get_name() .. " : " .. ft)
            end
        end
    end
    return entry
end

local function do_api_dump()
    local result = { player = state.player_name, types = {} }
    for _, tn in ipairs(state.watch_types) do
        local td = sdk.find_type_definition(tn)
        result.types[tn] = td and dump_type(td) or { error = "type not found" }
    end
    -- bonus: anything ragdoll-ish visible on the player GO
    local go = find_player()
    if go then
        local ok, clist = pcall(function() return go:call("get_Components") end)
        if ok and clist then
            local ok_e, elems = pcall(function() return clist:get_elements() end)
            if ok_e and elems then
                result.player_components = {}
                for _, comp in ipairs(elems) do
                    if comp then
                        local okn, fn = pcall(function()
                            return comp:get_type_definition():get_full_name()
                        end)
                        if okn and fn then
                            table.insert(result.player_components, fn)
                        end
                    end
                end
            end
        end
    end
    json.dump_file(OUT_API, result)
    state.status = "api dumped -> " .. OUT_API
    push_log("API DUMP written")
end

------------------------------------------------------
-- Hooks: log every method call on watched components
-- (marker-based dedupe so reloads don't double-hook)
------------------------------------------------------
local HOOK_MARKER_PREFIX = "__dive_hooked_"

local function install_hooks()
    local installed = 0
    for _, tn in ipairs(state.watch_types) do
        if not state.hooked_types[tn] then
            local td = sdk.find_type_definition(tn)
            if td then
                local ok_m, methods = pcall(function() return td:get_methods() end)
                if ok_m and methods then
                    for _, m in ipairs(methods) do
                        local mname = m:get_name()
                        -- skip noisy framework methods
                        if mname ~= ".ctor" and mname ~= ".cctor"
                            and not mname:find("^get_")
                            and not mname:find("^set_")
                            and not mname:find("^<")
                            -- high-frequency noise: per-frame updates
                            and mname ~= "onLateUpdate"
                            and mname ~= "onUpdateTrack"
                            and mname ~= "onCallbackTrack"
                            and not mname:find("^onUpdate")
                        then
                            local mref = td:get_method(mname)
                            if mref then
                                local marker = HOOK_MARKER_PREFIX .. tn .. "." .. mname
                                if not rawget(_G, marker) then
                                    rawset(_G, marker, true)
                                    pcall(function()
                                        sdk.hook(mref,
                                            function(args)
                                                local extra = ""
                                                local okp, np = pcall(function()
                                                    return mref:get_num_params()
                                                end)
                                                if okp and np and np > 0 then
                                                    local params = {}
                                                    -- REFramework args: this at args[1], params from args[2].
                                                    -- But some call conventions put the object at args[2]
                                                    -- when this was args[1]. We probe args[1..np+1] and skip
                                                    -- anything that resolves to the declaring type itself.
                                                    for ai = 1, math.min(np + 1, 5) do
                                                        local desc = nil
                                                        local is_this = false
                                                        -- try managed object first (most informative)
                                                        local oko, obj = pcall(function()
                                                            return sdk.to_managed_object(args[ai])
                                                        end)
                                                        if oko and obj then
                                                            local okn, tn2 = pcall(function()
                                                                return obj:get_type_definition():get_full_name()
                                                            end)
                                                            if okn and tn2 then
                                                                if tn2 == tn then
                                                                    is_this = true
                                                                else
                                                                    desc = "<" .. tn2 .. ">"
                                                                    -- try to show a few scalar fields of the object
                                                                    local parts = {}
                                                                    local okf, flds = pcall(function()
                                                                        return obj:get_type_definition():get_fields()
                                                                    end)
                                                                    if okf and flds then
                                                                        local shown = 0
                                                                        for _, f2 in ipairs(flds) do
                                                                            if shown >= 4 then break end
                                                                            if not f2:is_static() then
                                                                                local okv, v2 = pcall(function()
                                                                                    return f2:get_data(obj)
                                                                                end)
                                                                                if okv then
                                                                                    local tv = type(v2)
                                                                                    if tv == "number" or tv == "boolean" then
                                                                                        table.insert(parts, f2:get_name() .. "=" .. tostring(v2))
                                                                                        shown = shown + 1
                                                                                    elseif tv == "string" and #v2 < 24 then
                                                                                        table.insert(parts, f2:get_name() .. "=\"" .. v2 .. "\"")
                                                                                        shown = shown + 1
                                                                                    end
                                                                                end
                                                                            end
                                                                        end
                                                                    end
                                                                    if #parts > 0 then
                                                                        desc = desc .. " {" .. table.concat(parts, ", ") .. "}"
                                                                    end
                                                                end
                                                            end
                                                        end
                                                        if not is_this then
                                                            if not desc then
                                                                -- try string
                                                                local oks, s = pcall(function()
                                                                    return sdk.to_string(args[ai])
                                                                end)
                                                                if oks and s and #s < 48 then
                                                                    desc = "\"" .. s .. "\""
                                                                end
                                                            end
                                                            if not desc then
                                                                local okq, q = pcall(function()
                                                                    return tostring(args[ai])
                                                                end)
                                                                if okq then desc = q end
                                                            end
                                                            table.insert(params, desc or "?")
                                                        end
                                                    end
                                                    if #params > 0 then
                                                        extra = " " .. table.concat(params, " ")
                                                    end
                                                end
                                                push_log("CALL " .. tn .. "." .. mname .. extra)
                                            end,
                                            function(retval)
                                                return retval
                                            end)
                                    end)
                                    installed = installed + 1
                                end
                            end
                        end
                    end
                end
                state.hooked_types[tn] = true
            end
        end
    end
    state.hooks_on = #state.hooked_types > 0
    state.status = "hooks: " .. installed .. " new (auto-deduped)"
end

local function remove_hooks()
    -- REFramework hooks persist; we just stop logging them
    state.hooks_on = false
    push_log("hook logging paused (uninstall needs reload)")
end

------------------------------------------------------
-- Field monitor
------------------------------------------------------
local MON_INTERVAL = 0.1
local mon_last = 0

local function read_scalar(comp, f)
    local ok, val = pcall(function() return f:get_data(comp) end)
    if not ok then return nil end
    local tv = type(val)
    if tv == "boolean" or tv == "number" then return val end
    if tv == "string" then
        -- cap length for logging safety
        if #val <= 64 then return val end
        return val:sub(1, 64) .. "..."
    end
    return nil
end

local function monitor_tick()
    local now = os.clock()
    if now - mon_last < MON_INTERVAL then return end
    mon_last = now

    local go = find_player()
    if not go then return end

    for _, tn in ipairs(state.watch_types) do
        local comp = get_comp(go, tn)
        if comp then
            local td = sdk.find_type_definition(tn)
            local ok_f, fields = pcall(function() return td:get_fields() end)
            if ok_f and fields then
                for _, f in ipairs(fields) do
                    if not f:is_static() then
                        local key = tn .. "." .. f:get_name()
                        local v = read_scalar(comp, f)
                        if v ~= nil then
                            local last = state.field_last[key]
                            if last ~= nil and last ~= v then
                                push_log(string.format("FIELD %s.%s: %s -> %s",
                                    (tn:gsub("^app%.", "")), f:get_name(),
                                    tostring(last), tostring(v)))
                            end
                            state.field_last[key] = v
                        end
                    end
                end
            end
        end
    end
end

------------------------------------------------------
-- Snapshots (F9) + diff
------------------------------------------------------
local kb_singleton = sdk.get_native_singleton("via.hid.Keyboard")
local kb_typedef = sdk.find_type_definition("via.hid.Keyboard")
local key_f9 = nil
do
    local t = sdk.find_type_definition("via.hid.KeyboardKey")
    if t then
        for _, f in ipairs(t:get_fields()) do
            if f:is_static() and f:get_name() == "F9" then
                key_f9 = f:get_data(nil); break
            end
        end
    end
end

local function is_f9()
    if not kb_singleton or not key_f9 then return false end
    local dev = sdk.call_native_func(kb_singleton, kb_typedef, "get_Device")
    if not dev then return false end
    local ok, r = pcall(dev.call, dev, "isDown", key_f9)
    return ok and r
end

local function capture_snapshot()
    local go = find_player()
    if not go then return nil end
    local snap = {}
    for _, tn in ipairs(state.watch_types) do
        local comp = get_comp(go, tn)
        if comp then
            local td = sdk.find_type_definition(tn)
            local ok_f, fields = pcall(function() return td:get_fields() end)
            if ok_f and fields then
                for _, f in ipairs(fields) do
                    if not f:is_static() then
                        local v = read_scalar(comp, f)
                        if v ~= nil then
                            snap[tn .. "." .. f:get_name()] = v
                        end
                    end
                end
            end
        end
    end
    return snap
end

local f9_was_down = false
local snap_count = 0

local function snapshot_flow()
    -- F9 handling: first snapshot = baseline, subsequent = diff vs baseline
    local f9 = is_f9()
    if f9_was_down and not f9 then
        local snap = capture_snapshot()
        if snap then
            snap_count = snap_count + 1
            if not state.baseline then
                state.baseline = snap
                state.status = "baseline captured (" .. snap_count .. ")"
                push_log("SNAPSHOT #" .. snap_count .. " = BASELINE")
            else
                local diff = {}
                for k, v in pairs(snap) do
                    local b = state.baseline[k]
                    if b == nil then
                        table.insert(diff, string.format("%s = %s (new)", k, tostring(v)))
                    elseif b ~= v then
                        table.insert(diff, string.format("%s: %s -> %s",
                            k, tostring(b), tostring(v)))
                    end
                end
                for k, b in pairs(state.baseline) do
                    if snap[k] == nil then
                        table.insert(diff, string.format("%s: %s -> (gone)", k, tostring(b)))
                    end
                end
                json.dump_file(OUT_SNAP, { n = snap_count, diff = diff, values = snap })
                state.status = "snapshot #" .. snap_count .. ": "
                    .. #diff .. " diffs (saved)"
                push_log("SNAPSHOT #" .. snap_count .. " -> " .. #diff .. " DIFFS")
                for _, d in ipairs(diff) do push_log("  DIFF " .. d) end
            end
        end
    end
    f9_was_down = f9
end

------------------------------------------------------
-- Force-apply loop (game overwrites our values every frame;
-- we fight back the same way the layer-lock does)
------------------------------------------------------
local force = {
    active          = false,
    keyframe        = nil,   -- bool or nil (=don't touch)
    kf_strength     = nil,   -- float or nil
    motor           = nil,   -- bool or nil
    motor_strength  = nil,   -- float or nil
    state_name      = nil,   -- string or nil
}

local function force_tick()
    if not force.active then return end
    local go = find_player()
    if not go then return end
    local dyn = get_comp(go, "via.dynamics.Ragdoll")
    if not dyn then return end
    if force.keyframe ~= nil then
        pcall(function() dyn:call("set_KeyFrameControl", force.keyframe) end)
    end
    if force.kf_strength ~= nil then
        pcall(function() dyn:call("set_KeyFrameControlStrength", force.kf_strength) end)
    end
    if force.motor ~= nil then
        pcall(function() dyn:call("set_MotorControl", force.motor) end)
    end
    if force.motor_strength ~= nil then
        pcall(function() dyn:call("set_MotorStrength", force.motor_strength) end)
    end
    if force.state_name ~= nil then
        pcall(function() dyn:call("set_RagdollStateName", force.state_name) end)
    end
end

------------------------------------------------------
-- Main loop
------------------------------------------------------
re.on_frame(function()
    if not state.enabled then return end
    pcall(function()
        snapshot_flow()
        monitor_tick()
        force_tick()
    end)
end)

-- auto-install hooks shortly after load (game objects need to exist first)
re.on_frame(function()
    if state.hooks_auto_done then return end
    state.hooks_auto_wait = (state.hooks_auto_wait or 0) + 1
    if state.hooks_auto_wait > 60 then
        state.hooks_auto_done = true
        pcall(install_hooks)
    end
end)

------------------------------------------------------
-- UI
------------------------------------------------------
-- tree_node wrapper that ALWAYS pops and surfaces the real error
local function safe_tree(label, draw_fn)
    if not imgui.tree_node(label) then return end
    local ok, err = pcall(draw_fn)
    if not ok then
        state.status = "UI ERROR: " .. tostring(err)
        push_log("UI ERROR: " .. tostring(err))
        log.error("[DiveRagdoll] " .. tostring(err))
    end
    imgui.tree_pop()
end

local function ui_ragdoll_trigger()
    local go = find_player()
    local comp = go and get_comp(go, "app.PlayerRagdollDriver") or nil
    local dyn = go and get_comp(go, "via.dynamics.Ragdoll") or nil

    imgui.text_colored("-- app.PlayerRagdollDriver --", 0xFFAAAA00)
    if not comp then
        imgui.text("PlayerRagdollDriver not found on player")
    else
        -- current string state
        local cur = "?"
        local okg, gv = pcall(function()
            return comp:call("get_OverWriteRagdollStateFromMFSM")
        end)
        if okg then cur = tostring(gv) end
        imgui.text("current state: " .. cur)

        state.ui_rag_state = state.ui_rag_state or ""
        local changed_in, new_val = imgui.input_text(
            "state string##trig", state.ui_rag_state)
        if changed_in then state.ui_rag_state = new_val end
        if imgui.button("SET") and #state.ui_rag_state > 0 then
            local oks = pcall(function()
                comp:call("set_OverWriteRagdollStateFromMFSM",
                    state.ui_rag_state)
            end)
            push_log("TRIGGER set_OverWriteRagdollStateFromMFSM("
                .. state.ui_rag_state .. ") -> "
                .. (oks and "called" or "FAILED"))
        end
        if imgui.button("CLEAR (empty string)") then
            pcall(function()
                comp:call("set_OverWriteRagdollStateFromMFSM", "")
            end)
            push_log("TRIGGER cleared (empty string)")
        end

        imgui.separator()
        imgui.text("candidates (click to try):")
        local cands = {
            "Ragdoll", "RagdollStart", "Blow", "BlowStart",
            "Down", "DownStart", "Knockdown", "KnockDown",
            "Lie", "LieDown", "Getup", "GetUp", "StandUp",
            "WakeUp", "Recovery",
        }
        for i, cand in ipairs(cands) do
            if imgui.button(cand .. "##cand" .. i) then
                state.ui_rag_state = cand
                local oks = pcall(function()
                    comp:call("set_OverWriteRagdollStateFromMFSM", cand)
                end)
                push_log("TRIGGER " .. cand .. " -> "
                    .. (oks and "called" or "FAILED"))
            end
            if i % 4 ~= 0 then imgui.same_line() end
        end
    end

    imgui.separator()
    imgui.text_colored("-- via.dynamics.Ragdoll (physics) --", 0xFFAAAA00)
    if not dyn then
        imgui.text("via.dynamics.Ragdoll not found on player")
        return
    end

    -- live readout
    local function dyn_get(getter)
        local ok, v = pcall(function() return dyn:call(getter) end)
        return ok and tostring(v) or "?"
    end
    imgui.text("RagdollStateName : " .. dyn_get("get_RagdollStateName")
        .. "  (hash " .. dyn_get("get_RagdollStateNameHash") .. ")")
    imgui.text("LimitStateName  : " .. dyn_get("get_LimitStateName"))
    imgui.text("KeyFrameControl : " .. dyn_get("get_KeyFrameControl")
        .. "  strength " .. dyn_get("get_KeyFrameControlStrength"))
    imgui.text("KF-ENABLED(lamp): " .. dyn_get("get_KeyFrameControlEnabled"))
    imgui.text("MotorControl    : " .. dyn_get("get_MotorControl")
        .. "  strength " .. dyn_get("get_MotorStrength"))
    imgui.text("UpdatePosture   : " .. dyn_get("get_UpdatePosture"))

    -- verify hash calling convention using the current name's hash
    if imgui.button("verify hasRagdollStateNameHash(current)##dyn") then
        local okh, chash = pcall(function()
            return dyn:call("get_RagdollStateNameHash")
        end)
        if okh and chash then
            local okc, has = pcall(function()
                return dyn:call("hasRagdollStateNameHash", chash)
            end)
            push_log("hasRagdollStateNameHash(" .. tostring(chash)
                .. ") -> " .. tostring(okc and has or "call failed"))
        else
            push_log("get_RagdollStateNameHash failed")
        end
    end

    imgui.separator()
    -- KeyFrameControl toggle
    local kf_now
    local ok_kf, v_kf = pcall(function() return dyn:call("get_KeyFrameControl") end)
    kf_now = ok_kf and v_kf or false
    local ck, vk = imgui.checkbox("KeyFrameControl##dyn", kf_now)
    if ck then
        force.keyframe = vk
        push_log("TRIGGER KeyFrameControl = " .. tostring(vk))
    end
    imgui.same_line()
    local cm, vm = imgui.checkbox("MotorControl##dyn",
        (select(2, pcall(function() return dyn:call("get_MotorControl") end))) or false)
    if cm then
        force.motor = vm
        push_log("TRIGGER MotorControl = " .. tostring(vm))
    end

    local cs1, vs1 = imgui.slider_float("KF Strength##dyn",
        tonumber(dyn_get("get_KeyFrameControlStrength")) or 0.0, 0.0, 1.0, "%.2f")
    if cs1 then
        force.kf_strength = vs1
    end
    local cs2, vs2 = imgui.slider_float("Motor Strength##dyn",
        tonumber(dyn_get("get_MotorStrength")) or 0.0, 0.0, 10.0, "%.2f")
    if cs2 then
        force.motor_strength = vs2
    end

    -- force-apply panel
    imgui.separator()
    local cf, vf = imgui.checkbox("FORCE APPLY every frame##dyn", force.active)
    if cf then
        force.active = vf
        if not vf then
            force.keyframe, force.kf_strength = nil, nil
            force.motor, force.motor_strength = nil, nil
            force.state_name = nil
        end
        push_log("FORCE APPLY " .. (vf and "ON" or "OFF"))
    end
    if force.active then
        imgui.text_colored("fighting the game for these values:", 0xFF00A5FF)
        if force.keyframe ~= nil then
            imgui.text("  KeyFrameControl = " .. tostring(force.keyframe))
            imgui.same_line()
            if imgui.button("stop##fkf") then force.keyframe = nil end
        end
        if force.kf_strength ~= nil then
            imgui.text(string.format("  KF Strength = %.2f", force.kf_strength))
            imgui.same_line()
            if imgui.button("stop##fkfs") then force.kf_strength = nil end
        end
        if force.motor ~= nil then
            imgui.text("  MotorControl = " .. tostring(force.motor))
            imgui.same_line()
            if imgui.button("stop##fmc") then force.motor = nil end
        end
        if force.motor_strength ~= nil then
            imgui.text(string.format("  Motor Strength = %.2f", force.motor_strength))
            imgui.same_line()
            if imgui.button("stop##fms") then force.motor_strength = nil end
        end
        if force.state_name ~= nil then
            imgui.text("  RagdollStateName = " .. force.state_name)
            imgui.same_line()
            if imgui.button("stop##fsn") then force.state_name = nil end
        end
    end

    imgui.separator()
    -- RagdollStateName setter with hash validation
    state.ui_dyn_state = state.ui_dyn_state or ""
    local cd, vd = imgui.input_text("state name##dyn", state.ui_dyn_state)
    if cd then state.ui_dyn_state = vd end
    if imgui.button("Set RagdollStateName##dyn") and #state.ui_dyn_state > 0 then
        local oks = pcall(function()
            dyn:call("set_RagdollStateName", state.ui_dyn_state)
        end)
        push_log("TRIGGER RagdollStateName=" .. state.ui_dyn_state
            .. " -> " .. (oks and "called" or "FAILED"))
    end
    imgui.same_line()
    if imgui.button("Set+Lock##dyn") and #state.ui_dyn_state > 0 then
        force.active = true
        force.state_name = state.ui_dyn_state
        push_log("TRIGGER RagdollStateName=" .. state.ui_dyn_state .. " + LOCK")
    end
    imgui.same_line()
    if imgui.button("Set LimitStateName##dyn") and #state.ui_dyn_state > 0 then
        local oks = pcall(function()
            dyn:call("set_LimitStateName", state.ui_dyn_state)
        end)
        push_log("TRIGGER LimitStateName=" .. state.ui_dyn_state
            .. " -> " .. (oks and "called" or "FAILED"))
    end

    if imgui.button("overwritePosture()##dyn") then
        pcall(function() dyn:call("overwritePosture") end)
        push_log("TRIGGER overwritePosture()")
    end
    imgui.same_line()
    local cu, vu = imgui.checkbox("UpdatePosture##dyn",
        (select(2, pcall(function() return dyn:call("get_UpdatePosture") end))) or false)
    if cu then
        pcall(function() dyn:call("set_UpdatePosture", vu) end)
        push_log("TRIGGER UpdatePosture = " .. tostring(vu))
    end
    imgui.same_line()
    if imgui.button("resetTransform##dyn") then
        pcall(function() dyn:call("resetTransform", 1.0) end)
        push_log("TRIGGER resetTransform(1.0)")
    end

    imgui.separator()
    imgui.text_colored("-- activation experiments --", 0xFFAAAA00)

    -- component Enabled toggle (via.Behaviour)
    local en_now
    local oke, ve = pcall(function() return dyn:call("get_Enabled") end)
    en_now = oke and ve or false
    local ce, vve = imgui.checkbox("Component Enabled##dyn", en_now)
    if ce then
        pcall(function() dyn:call("set_Enabled", vve) end)
        push_log("TRIGGER Ragdoll component Enabled = " .. tostring(vve))
    end
    if imgui.button("Is Component Enabled?##dyn") then
        local okq, q = pcall(function() return dyn:call("get_Enabled") end)
        push_log("query Ragdoll.Enabled -> " .. tostring(okq and q or "call failed"))
    end

    -- onSetLayerForScriptControl(layer?, bool?) experiment
    state.ui_sslc_layer = state.ui_sslc_layer or 0
    local cl2, vl2 = imgui.slider_int("Layer##sslc", state.ui_sslc_layer, 0, 8)
    if cl2 then state.ui_sslc_layer = vl2 end
    if imgui.button("onSetLayerForScriptControl##dyn") then
        local drv = comp
        if drv then
            local ok1 = pcall(function()
                drv:call("onSetLayerForScriptControl", state.ui_sslc_layer, true)
            end)
            push_log("TRIGGER onSetLayerForScriptControl("
                .. state.ui_sslc_layer .. ", true) -> "
                .. (ok1 and "called" or "FAILED"))
        else
            push_log("TRIGGER onSetLayerForScriptControl: no driver comp")
        end
    end
end

local function ui_live_fields()
    local shown = 0
    for key, v in pairs(state.field_last) do
        imgui.text(string.format("%s = %s", key, tostring(v)))
        shown = shown + 1
    end
    if shown == 0 then imgui.text("(waiting for data...)") end
end

local function ui_event_log()
    if imgui.button("Clear log") then
        state.log = {}
        pcall(function()
            local fh = io.open(LOG_FILE, "w")
            if fh then fh:write("") fh:close() end
        end)
    end
    imgui.same_line()
    imgui.text("(file: reframework/data/" .. LOG_FILE .. ")")
    -- plain loop, no child window (begin_child not callable in this build)
    local n = #state.log
    local from = math.max(1, n - 40)
    if n > 40 then imgui.text("(showing last 40 of " .. n .. ")") end
    for i = n, from, -1 do
        local e = state.log[i]
        local col = 0xFFBBBBBB
        if e.text:find("^CALL") then col = 0xFF7070FF end
        if e.text:find("DIFF") or e.text:find("^FIELD") then col = 0xFF30B030 end
        if e.text:find("TRIGGER") then col = 0xFF30A0FF end
        if e.text:find("FAILED") then col = 0xFF4040FF end
        imgui.text_colored(string.format("%8.2f  %s", e.t, e.text), col)
    end
end

local function ui_watched_types()
    state.ui_new_type = state.ui_new_type or ""
    local changed_in, new_val = imgui.input_text(
        "Add type##rag", state.ui_new_type)
    if changed_in then state.ui_new_type = new_val end
    if imgui.button("Add##rag") and #state.ui_new_type > 0 then
        local dup = false
        for _, t in ipairs(state.watch_types) do
            if t == state.ui_new_type then dup = true end
        end
        if not dup then
            table.insert(state.watch_types, state.ui_new_type)
            state.hooks_on = false  -- allow re-run install for new type
            state.comps = {}
        end
    end
    for i, t in ipairs(state.watch_types) do
        imgui.text("- " .. t)
        imgui.same_line()
        if imgui.button("Remove##rt" .. i) then
            table.remove(state.watch_types, i)
            state.comps = {}
            break
        end
    end
end

re.on_draw_ui(function()
    if not imgui.collapsing_header(PLUGIN_NAME) then return end
    local changed, val = imgui.checkbox("Enable", state.enabled)
    if changed then state.enabled = val end

    imgui.text("Player: " .. (state.player and state.player_name or "not found"))
    imgui.text(state.status)

    imgui.separator()
    if imgui.button("Dump API (ragdoll types)") then do_api_dump() end
    imgui.same_line()
    if not state.hooks_on then
        if imgui.button("Install Hooks") then install_hooks() end
    else
        imgui.text_colored("HOOKS LOGGING", 0xFF00FF00)
        imgui.same_line()
        if imgui.button("Pause logging") then remove_hooks() end
    end

    imgui.separator()
    if imgui.button("Set Baseline now") then
        state.baseline = capture_snapshot()
        push_log("baseline re-captured via UI")
        state.status = "baseline (re)set"
    end
    imgui.same_line()
    if imgui.button("Diff now") then
        if state.baseline then
            local snap = capture_snapshot()
            local diff = {}
            for k, v in pairs(snap) do
                local b = state.baseline[k]
                if b == nil then
                    table.insert(diff, k .. " = " .. tostring(v) .. " (new)")
                elseif b ~= v then
                    table.insert(diff, k .. ": " .. tostring(b) .. " -> " .. tostring(v))
                end
            end
            for k, b in pairs(state.baseline) do
                if snap[k] == nil then
                    table.insert(diff, k .. ": " .. tostring(b) .. " -> (gone)")
                end
            end
            if #diff == 0 then
                push_log("diff: no changes")
            else
                for _, d in ipairs(diff) do push_log("  DIFF " .. d) end
            end
            state.status = #diff .. " diffs vs baseline (see log)"
        else
            state.status = "set baseline first"
        end
    end
    if state.baseline then
        if imgui.button("Clear Baseline") then
            state.baseline = nil
            snap_count = 0
        end
    end

    imgui.separator()
    safe_tree("Ragdoll Trigger (experiment)", ui_ragdoll_trigger)
    imgui.separator()
    safe_tree("Live Fields (bools/numbers)", ui_live_fields)
    imgui.separator()
    safe_tree("Event Log (hooks + field changes)", ui_event_log)
    imgui.separator()
    safe_tree("Watched Types", ui_watched_types)
end)

log.info("[DiveRagdoll] Loaded. F9 = baseline then diff snapshots.")
