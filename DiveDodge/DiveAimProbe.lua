-- DiveAimProbe.lua  v0.1
-- Find the "airborne / grounded" flag that gates aim/fire while flying.
-- Snap A = on ground (standing), Snap B = while dive-flying (airborne).
-- Dumps fields on the player's components whose NAME matches keywords:
--   ground/air/fall/float/feet/land/step/hover/aim/ads
-- Output: reframework/data/DiveDodge/aim_ground.json / aim_air.json

local PLAYER_NAMES = { "Player", "cp_A000", "cp_A100", "cp_A110", "ch000", "ch0000" }

-- Lua patterns have NO alternation (|) -- plain substring matching instead
local KEYWORDS = {
    "Ground", "ground", "Air", "air", "Fall", "fall", "Float", "float",
    "Feet", "feet", "Land", "land", "Step", "step", "Hover", "hover",
    "Held", "held", "Aim", "aim", "ADS", "Ads", "ads", "Scope", "scope",
    "Shoot", "shoot", "Fire", "fire", "Jump", "jump", "Stand", "stand",
    "Crouch", "crouch", "Move", "move", "Speed", "speed", "Velocity", "velocity",
}

local FULL_DRIVERS = {
    "app.PlayerHoldDriver",
    "app.PlayerStanceDriver",
    "app.PlayerActionDriver",
    "app.PlayerInputMediator",
    "app.PlayerEnvironmentProcessDriver",
    "app.PlayerGripHandOverWriteDriver",
    "app.PlayerFPSMovementDriver",
    "app.PlayerDefine",
    "app.PlayerStateMachine",
}

local function matches_kw(s)
    for _, kw in ipairs(KEYWORDS) do
        if s:find(kw, 1, true) then return true end
    end
    return false
end

local state = {
    player = nil,
    target_name = "Player",
    msg = "idle",
    enabled = true,
    mon = nil,
    force_stance = false,
    pin_cc = false,
    pin_y = nil,
    force_action = false,
}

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
            state.target_name = name
            return go
        end
    end
    return nil
end

local function format_value(v)
    if type(v) == "userdata" then
        local str = tostring(v)
        if str:find("sol.glm::vec<3") then
            pcall(function() str = string.format("(%.4f,%.4f,%.4f)", v.x, v.y, v.z) end)
        elseif str:find("sol.glm::vec<4") then
            pcall(function() str = string.format("(%.4f,%.4f,%.4f,%.4f)", v.x, v.y, v.z, v.w) end)
        elseif str:find("sol.glm::qua") then
            pcall(function() str = string.format("Q(%.3f,%.3f,%.3f,%.3f)", v.x, v.y, v.z, v.w) end)
        elseif str:find("REManagedObject") then
            pcall(function()
                local t = v:get_type_definition()
                if t then str = "<" .. t:get_full_name() .. ">" end
            end)
        end
        return str
    end
    if type(v) == "boolean" then
        return tostring(v)
    end
    return tostring(v)
end

local function snap(filename)
    local go = find_player()
    if not go then state.msg = "player not found"; return end
    local comps = nil
    pcall(function() comps = go:get_components() end)
    if not comps then pcall(function() comps = go:call("get_Components") end) end
    if not comps then
        state.msg = "no components"
        return
    end
    local out = {}
    local count = 0
    pcall(function() count = comps:get_Count() end)
    if count == 0 then pcall(function() count = comps:get_size() end) end
    if not count or count == 0 then count = 0 end
    out[#out + 1] = "components on " .. state.target_name .. ": " .. tostring(count)
    for i = 0, count - 1 do
        local comp = nil
        pcall(function() comp = comps:get_Item(i) end)
        if not comp then pcall(function() comp = comps[i] end) end
        if comp then
            local td = comp:get_type_definition()
            if td then
                local tname = td:get_full_name()
                out[#out + 1] = "[" .. tname .. "]"
                local is_full = false
                for _, dn in ipairs(FULL_DRIVERS) do
                    if tname:find(dn, 1, true) then
                        is_full = true
                        break
                    end
                end
                local matches = 0
                for _, f in ipairs(td:get_fields()) do
                    pcall(function()
                        local fname = f:get_name()
                        if fname and (is_full or matches_kw(fname)) then
                            local okv, v = pcall(f.get_data, f, comp)
                            local vs = "nil"
                            if okv and v ~= nil then vs = format_value(v) end
                            out[#out + 1] = "    ." .. fname .. " = " .. vs
                            matches = matches + 1
                        end
                    end)
                end
                if matches == 0 then
                    out[#out + 1] = "    (no keyword fields)"
                end
                -- dive into known blackboard objects: move state, crouch,
                -- environment process (landing/fall detection)
                for _, f in ipairs(td:get_fields()) do
                    pcall(function()
                        local fname = f:get_name()
                        if fname and (fname:find("BlackboardUnit", 1, true)
                            or fname:find("UnitCore", 1, true)) then
                            local okv, v = pcall(f.get_data, f, comp)
                            if okv and v then
                                local btd = v:get_type_definition()
                                if btd then
                                    out[#out + 1] = "    [" .. btd:get_full_name() .. "]"
                                    for _, bf in ipairs(btd:get_fields()) do
                                        local okn, bfn = pcall(bf.get_name, bf)
                                        if okn and bfn then
                                            local okbv, bv = pcall(bf.get_data, bf, v)
                                            local bvs = "nil"
                                            if okbv and bv ~= nil then bvs = format_value(bv) end
                                            out[#out + 1] = "        ." .. bfn .. " = " .. bvs
                                        end
                                    end
                                end
                            end
                        end
                    end)
                end
                out[#out + 1] = ""
            else
                out[#out + 1] = "[?unknown type]"
            end
        else
            out[#out + 1] = "[?item " .. tostring(i) .. " null]"
        end
    end
    local f = io.open("reframework/data/DiveDodge/" .. filename, "w")
    if f then
        f:write(table.concat(out, "\n"))
        f:close()
        state.msg = "snap -> " .. filename
    else
        state.msg = "write failed"
    end
end

local TARGETS = {
    { out = "stance",    want = "PlayerStanceBlackboardUnit", sub = "<Stance>k__BackingField" },
    { out = "movespeed", want = "MoveBlackboardUnit",         sub = "<Speed>k__BackingField" },
    { out = "shot",      want = "PlayerInputBlackboardUnit",  sub = "<IsShotAttackInput>k__BackingField" },
    { out = "hold",      want = "PlayerInputBlackboardUnit",  sub = "<IsHoldInput>k__BackingField" },
}

re.on_frame(function()
    if not state.enabled then return end
    local okm, err = pcall(function()
        local go = state.player or find_player()
        if not go then
            state.mon = { err = "player not found" }
            return
        end
        local comps = nil
        pcall(function() comps = go:get_components() end)
        if not comps then pcall(function() comps = go:call("get_Components") end) end
        if not comps then
            state.mon = { err = "no components" }
            return
        end
        local count = 0
        pcall(function() count = comps:get_Count() end)
        if count == 0 then pcall(function() count = comps:get_size() end) end
        if not count then count = 0 end
        local mon = { ground = "?", stance = "?", movespeed = "?", shot = "?", hold = "?", action = "?", trY = "?", ccY = "?" }
        local found = {}
        for i = 0, count - 1 do
            local comp = nil
            pcall(function() comp = comps:get_Item(i) end)
            if not comp then pcall(function() comp = comps[i] end) end
            if comp then
                local td = comp:get_type_definition()
                if td then
                    local tname = td:get_full_name()
                    if tname == "via.physics.CharacterController" then
                        local ok, g = pcall(comp.call, comp, "get_Ground")
                        mon.ground = (ok and g) or "ERR"
                        local okp, cp = pcall(comp.call, comp, "get_Position")
                        if okp and cp then mon.ccY = string.format("%.2f", cp.y) end
                    elseif tname == "via.Transform" then
                        local okp, tp = pcall(comp.call, comp, "get_Position")
                        if okp and tp then mon.trY = string.format("%.2f", tp.y) end
                    elseif tname == "app.PlayerActionDriver" then
                        local okcu, unit = pcall(function()
                            return comp:call("get_ActionBlackboardUnitCore")
                                :call("get_ActionStateCore"):call("get_Unit")
                        end)
                        if okcu and unit then
                            local okav, av = pcall(function()
                                local f = unit:get_type_definition():get_field("<Action>k__BackingField")
                                return f and f:get_data(unit)
                            end)
                            if okav and av then
                                local okh, hv = pcall(function()
                                    local f = av:get_type_definition():get_field("_Hash")
                                    return f and f:get_data(av)
                                end)
                                if okh and type(hv) == "number" then
                                    mon.action = string.format("%08X", hv)
                                end
                            end
                        end
                    else
                        for _, t in ipairs(TARGETS) do
                            if not found[t.out] then
                                local fields = nil
                                pcall(function() fields = td:get_fields() end)
                                if not fields then
                                    break
                                end
                                for _, f in ipairs(fields) do
                                    local okv, v = pcall(f.get_data, f, comp)
                                    if okv and v and type(v) == "userdata" then
                                        local okb, btd = pcall(function() return v:get_type_definition() end)
                                        if okb and btd then
                                            local okn, bname = pcall(btd.get_full_name, btd)
                                            if okn and bname and bname:find(t.want, 1, true) then
                                                found[t.out] = true
                                                local sf = btd:get_field(t.sub)
                                                if sf then
                                                    local okr, sv = pcall(sf.get_data, sf, v)
                                                    if okr then
                                                        mon[t.out] = tostring(sv)
                                                    else
                                                        mon[t.out] = "err:" .. tostring(sv)
                                                    end
                                                else
                                                    mon[t.out] = "nofield:" .. t.sub
                                                end
                                                break
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        state.mon = mon
    end)
    if not okm then
        state.mon = { err = tostring(err) }
    end
end)

local bb_cache = {}

local function find_blackboard(want)
    if bb_cache[want] then
        local ok = pcall(function() return bb_cache[want]:get_type_definition() end)
        if ok then return bb_cache[want] end
        bb_cache[want] = nil
    end
    local go = state.player or find_player()
    if not go then return nil end
    local comps = nil
    pcall(function() comps = go:get_components() end)
    if not comps then pcall(function() comps = go:call("get_Components") end) end
    if not comps then return nil end
    local count = 0
    pcall(function() count = comps:get_Count() end)
    if count == 0 then pcall(function() count = comps:get_size() end) end
    for i = 0, count - 1 do
        local comp = nil
        pcall(function() comp = comps:get_Item(i) end)
        if not comp then pcall(function() comp = comps[i] end) end
        if comp then
            local td = comp:get_type_definition()
            if td then
                local fields = nil
                pcall(function() fields = td:get_fields() end)
                if fields then
                    for _, f in ipairs(fields) do
                        local okv, v = pcall(f.get_data, f, comp)
                        if okv and v and type(v) == "userdata" then
                            local okb, btd = pcall(function() return v:get_type_definition() end)
                            if okb and btd then
                                local okn, bname = pcall(btd.get_full_name, btd)
                                if okn and bname and bname:find(want, 1, true) then
                                    bb_cache[want] = v
                                    return v
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return nil
end

local function player_transform()
    local go = state.player or find_player()
    if not go then return nil end
    local ok, tr = pcall(function() return go:call("get_Transform") end)
    if ok then return tr end
    return nil
end

local function player_cc()
    local go = state.player or find_player()
    if not go then return nil end
    local ok, cc = pcall(function()
        return go:call("getComponent(System.Type)",
            sdk.typeof("via.physics.CharacterController"))
    end)
    if ok then return cc end
    return nil
end

-- in-place overwrite of the live action NameHash (no changeAction call --
-- we only need the FSM / hold-check to READ our hash).
local function write_action_hash(hash)
    local go = state.player or find_player()
    if not go then return false end
    local okc, comp = pcall(function()
        return go:call("getComponent(System.Type)", sdk.typeof("app.PlayerActionDriver"))
    end)
    if not okc or not comp then return false end
    local okcore, core = pcall(function() return comp:call("get_ActionBlackboardUnitCore") end)
    if not okcore or not core then return false end
    local okst, st = pcall(function() return core:call("get_ActionStateCore") end)
    if not okst or not st then return false end
    local oku, unit = pcall(function() return st:call("get_Unit") end)
    if not oku or not unit then return false end
    local okav, av = pcall(function()
        local f = unit:get_type_definition():get_field("<Action>k__BackingField")
        return f and f:get_data(unit)
    end)
    if not okav or not av then return false end
    local cur = nil
    local oktd, td = pcall(function() return av:get_type_definition() end)
    if oktd and td then
        for _, f in ipairs(td:get_fields()) do
            if f:get_name() == "_Hash" then
                local okv, v = pcall(function() return f:get_data(av) end)
                if okv and type(v) == "number" then cur = v end
            end
        end
    end
    if cur == hash then return true end
    for off = 0x0, 0x28, 4 do
        local okr, rv = pcall(function() return av:read_dword(off) end)
        if okr and rv == cur then
            local okw = pcall(function() av:write_dword(off, hash) end)
            if okw then return true end
        end
    end
    return false
end

-- forced writes: run right before the game's LateUpdateBehavior so the
-- aim FSM reads our values when it makes its per-frame decision.
re.on_pre_application_entry("LateUpdateBehavior", function()
    if not state.enabled then return end
    pcall(function()
        if state.force_action then
            write_action_hash(0xCA03487C)  -- Idle
        end
        if state.force_stance then
            local bb = find_blackboard("PlayerStanceBlackboardUnit")
            if bb then
                local btd = bb:get_type_definition()
                local sf = btd:get_field("<Stance>k__BackingField")
                if sf then
                    pcall(sf.set_data, sf, bb, 0)
                else
                    pcall(bb.call, bb, "set_Stance", 0)
                end
            end
        end
        if state.pin_cc then
            if not state.pin_y then
                local tr = player_transform()
                if tr then
                    local ok, p = pcall(function() return tr:call("get_Position") end)
                    if ok and p then state.pin_y = p.y end
                end
            end
            local cc = player_cc()
            local tr = player_transform()
            if cc and tr and state.pin_y then
                local ok, p = pcall(function() return tr:call("get_Position") end)
                if ok and p then
                    pcall(function()
                        cc:call("set_Position",
                            Vector3f.new(p.x, state.pin_y, p.z))
                    end)
                end
            end
        end
    end)
end)

re.on_draw_ui(function()
    if not imgui.collapsing_header("Dive Aim Probe") then return end
    pcall(function()
        imgui.text("player: " .. state.target_name)
        imgui.text("msg: " .. state.msg)
        local m = state.mon
        if m then
            if m.err then
                imgui.text("monitor err: " .. m.err)
            else
                imgui.text(string.format("ground: %s  stance: %s  movespeed: %s",
                    tostring(m.ground), tostring(m.stance), tostring(m.movespeed)))
                imgui.text(string.format("shotInput: %s  holdInput: %s",
                    tostring(m.shot), tostring(m.hold)))
                imgui.text(string.format("action: %s  trY: %s  ccY: %s",
                    tostring(m.action), tostring(m.trY), tostring(m.ccY)))
            end
        else
            imgui.text("monitor: no data yet (reload + wait a frame)")
        end
        if imgui.button("SNAP: ON GROUND (standing)") then snap("aim_ground.json") end
        imgui.same_line()
        if imgui.button("SNAP: AIRBORNE (during dive)") then snap("aim_air.json") end
        local fs = state.force_stance
        if imgui.checkbox("FORCE Stance=0 every frame", fs) then
            state.force_stance = not fs
            if state.force_stance then state.msg = "forcing stance 0" end
        end
        local fa = state.force_action
        if imgui.checkbox("FORCE action=Idle every frame (fight Fall)", fa) then
            state.force_action = not fa
            state.msg = fa and "forcing action Idle" or "action force off"
        end
        local pc = state.pin_cc
        if imgui.checkbox("PIN CC to ground (enable BEFORE dive)", pc) then
            state.pin_cc = not pc
            if not state.pin_cc then state.pin_y = nil end
            state.msg = state.pin_cc and "pinning cc to ground" or "pin off"
        end
        if state.pin_y then
            imgui.text("pin_y: " .. string.format("%.2f", state.pin_y))
        end
    end)
end)

log.info("[DiveAimProbe] Loaded.")