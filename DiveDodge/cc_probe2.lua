-- cc_probe2.lua v0.2
-- Dump method NAMES of via.physics.CharacterController (tostring gives pointers).
-- Also try Move with a tiny delta and dump the return value type + MoveFlags enum.

local OUT = "DiveDodge/cc_probe2.json"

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

local out = {}

-- dump method NAMES of a type
local td = sdk.find_type_definition("via.physics.CharacterController")
if td then
    local names = {}
    for _, m in ipairs(td:get_methods()) do
        local ok, n = pcall(function() return m:get_name() end)
        if ok and n then table.insert(names, n) end
    end
    table.sort(names)
    out[#out + 1] = { name = "CC METHODS", items = names }

    -- dump the enum types it references (MoveFlags / CollisionFlags)
    for _, m in ipairs(td:get_methods()) do
        local ok, n = pcall(function() return m:get_name() end)
        if ok and n and (n:lower():find("move") or n:lower():find("collid")
            or n:lower():find("flag")) then
            local okrt, rt = pcall(function() return m:get_return_type() end)
            out[#out + 1] = { name = "CC METHOD " .. tostring(n),
                return_type = okrt and tostring(rt) or "ERR" }
        end
    end
end

-- enum values for likely names
for _, ename in ipairs({ "via.physics.CharacterController.MoveFlags",
    "via.physics.CharacterController.CollisionFlags",
    "via.physics.CollisionFlags", "via.physics.MoveFlags" }) do
    local e = sdk.find_type_definition(ename)
    if e then
        local items = {}
        for _, f in ipairs(e:get_fields()) do
            if f:is_static() then
                local ok, v = pcall(function() return f:get_data(nil) end)
                table.insert(items, string.format("%s = %s", f:get_name(),
                    tostring(ok and v or "ERR")))
            end
        end
        out[#out + 1] = { name = ename, items = items }
    end
end

-- live test: move the player by tiny amounts and read back position + ground/wall
local go = find_player()
if go then
    local ok, cc = pcall(function()
        return go:call("getComponent(System.Type)",
            sdk.typeof("via.physics.CharacterController"))
    end)
    if ok and cc then
        local rec = { name = "LIVE MOVE TEST", items = {} }
        local ok_t, tr = pcall(function() return go:call("get_Transform") end)
        if ok_t and tr then
            local okp, p = pcall(function() return tr:call("get_Position") end)
            if okp and p then
                local base = { x = p.x, y = p.y, z = p.z }
                table.insert(rec.items, string.format("base pos (%.3f,%.3f,%.3f)",
                    base.x, base.y, base.z))
                -- move +0.1 X
                local okm, mres = pcall(cc.call, cc, "Move",
                    Vector3f.new(0.1, 0, 0))
                table.insert(rec.items, string.format(
                    "Move(+0.1,0,0) ok=%s ret=%s type=%s",
                    tostring(okm), tostring(mres),
                    okm and mres and sdk.get_type_name(mres) or "-"))
                local okp2, p2 = pcall(function() return tr:call("get_Position") end)
                if okp2 and p2 then
                    table.insert(rec.items, string.format(
                        "after pos (%.3f,%.3f,%.3f) d=(%.3f,%.3f,%.3f)",
                        p2.x, p2.y, p2.z, p2.x - base.x, p2.y - base.y, p2.z - base.z))
                end
                -- move back
                pcall(cc.call, cc, "Move", Vector3f.new(-0.1, 0, 0))
                -- check ground/wall getters again
                for _, f in ipairs({ "get_Ground", "get_Wall", "get_Floor",
                    "get_IsGround", "get_IsWall", "get_Contact" }) do
                    local okv, v = pcall(cc.call, cc, f)
                    table.insert(rec.items, string.format("%s() = %s (ok=%s)",
                        f, tostring(okv and v or "ERR"), tostring(okv)))
                end
            end
        end
        out[#out + 1] = rec
    end
end

local function to_json(v, indent)
    indent = indent or 0
    local pad = string.rep(" ", indent)
    local pad2 = string.rep(" ", indent + 2)
    if type(v) == "table" then
        local parts = {}
        if v.name and v.items and type(v.items) == "table"
            and not v.return_type and #v.items > 0
            and (v.items[1] == nil or type(v.items[1]) ~= "table") then
            for _, x in ipairs(v.items) do
                table.insert(parts, pad2 .. string.format("%q", tostring(x)))
            end
            return string.format("{\n%s\"%s\": [\n%s\n%s]}",
                pad2, "name", table.concat(parts, ",\n"), pad)
        else
            for k, x in pairs(v) do
                table.insert(parts, string.format("%s%q: %s", pad2,
                    tostring(k), to_json(x, indent + 2)))
            end
            return "{\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "}"
        end
    elseif type(v) == "string" then
        return string.format("%q", v)
    else
        return tostring(v)
    end
end

local fh = io.open(OUT, "w")
if fh then
    fh:write(to_json(out))
    fh:close()
end
log.info("[cc_probe2] dumped to " .. OUT)