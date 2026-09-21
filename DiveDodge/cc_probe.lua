-- cc_probe.lua v0.1
-- Dump all methods/fields of via.physics.CharacterController (and related
-- MoveFlags/CollisionFlags enums) so we can implement collision-aware dive.

local OUT = "DiveDodge/cc_probe.json"

local function find_player()
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    local scene = sdk.call_native_func(sm,
        sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    if not scene then return nil end
    for _, name in ipairs({ "Player", "cp_A000", "cp_A100", "cp_A110", "ch000", "ch0000" }) do
        local ok, go = pcall(function()
            return scene:call("findGameObject(System.String)", name)
        end)
        if ok and go then return go end
    end
    return nil
end

local function dump_type(name, seen, out)
    local td = sdk.find_type_definition(name)
    if not td then return end
    if seen[name] then return end
    seen[name] = true
    local rec = { name = name, methods = {}, fields = {} }
    local okm, methods = pcall(function() return td:get_methods() end)
    if okm and methods then
        for _, m in ipairs(methods) do
            table.insert(rec.methods, tostring(m))
        end
    end
    local okf, fields = pcall(function() return td:get_fields() end)
    if okf and fields then
        for _, f in ipairs(fields) do
            table.insert(rec.fields, tostring(f))
        end
    end
    table.insert(out, rec)
end

local function dump_members(obj, name, seen, out, depth)
    if depth <= 0 then return end
    local td = sdk.try_get_type_definition(name)
    if not td then return end
    if seen[name] then return end
    seen[name] = true
    local rec = { name = name, methods = {}, fields = {} }
    local okm, methods = pcall(function() return td:get_methods() end)
    if okm and methods then
        for _, m in ipairs(methods) do
            table.insert(rec.methods, tostring(m))
        end
    end
    local okf, fields = pcall(function() return td:get_fields() end)
    if okf and fields then
        for _, f in ipairs(fields) do
            table.insert(rec.fields, tostring(f))
        end
    end
    table.insert(out, rec)
end

local function to_json(v, indent)
    indent = indent or 0
    local pad = string.rep(" ", indent)
    local pad2 = string.rep(" ", indent + 2)
    if type(v) == "table" then
        local parts = {}
        local is_arr = true
        for k in pairs(v) do
            if type(k) ~= "number" then is_arr = false break end
        end
        if is_arr then
            for _, x in ipairs(v) do
                table.insert(parts, pad2 .. to_json(x, indent + 2))
            end
            return "[\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "]"
        else
            local keys = {}
            for k in pairs(v) do table.insert(keys, k) end
            table.sort(keys)
            for _, k in ipairs(keys) do
                table.insert(parts, string.format("%s\"%s\": %s",
                    pad2, tostring(k), to_json(v[k], indent + 2)))
            end
            return "{\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "}"
        end
    elseif type(v) == "string" then
        return string.format("\"%s\"", v:gsub("\\", "\\\\"):gsub("\"", "\\\""))
    else
        return tostring(v)
    end
end

local function main()
    local out = {}
    local seen = {}
    dump_type("via.physics.CharacterController", seen, out)
    dump_type("via.physics.CharacterController.MoveFlags", seen, out)
    dump_type("via.physics.CollisionFlags", seen, out)

    local go = find_player()
    if go then
        local ok, cc = pcall(function()
            return go:call("getComponent(System.Type)",
                sdk.typeof("via.physics.CharacterController"))
        end)
        if ok and cc then
            local rec = { name = "CC LIVE FIELDS", fields = {} }
            for _, f in ipairs({ "get_Ground", "get_Wall", "get_Ceiling",
                "get_IsGround", "get_IsWall", "get_Radius", "get_Height",
                "get_Center", "get_Slope", "get_Floor", "get_Velocity",
                "get_IsEnableGroundCheck", "get_ContactOffset" }) do
                local okv, v = pcall(cc.call, cc, f)
                rec.fields[#rec.fields + 1] = string.format("%s() = %s",
                    f, tostring(okv and v or "ERR"))
            end
            -- try Move with zero to see what it returns (no movement)
            local okm, mres = pcall(cc.call, cc, "Move",
                sdk.create_instance("via.Vector3f"))
            rec.fields[#rec.fields + 1] = string.format(
                "Move(0,0,0) = %s (ok=%s)", tostring(mres), tostring(okm))
            table.insert(out, rec)
        end
    end

    local fh = io.open(OUT, "w")
    if fh then
        fh:write(to_json(out))
        fh:close()
    end
    log.info("[cc_probe] dumped to " .. OUT)
end

re.on_config_save(main)
main()