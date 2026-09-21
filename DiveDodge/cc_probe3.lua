-- cc_probe3.lua v0.3
-- Dump signatures of CC methods: applyWorldOffset, warp, set_Position,
-- and check castShape/castSphere on via.physics.System. Then live-test
-- applyWorldOffset to see if it collides.

local OUT = "DiveDodge/cc_probe3.json"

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

local function dump_method_sig(td, name)
    for _, m in ipairs(td:get_methods()) do
        local ok, n = pcall(function() return m:get_name() end)
        if ok and n == name then
            local rec = { name = name }
            local okp, params = pcall(function() return m:get_param_types() end)
            if okp and params then
                local parts = {}
                for _, p in ipairs(params) do
                    table.insert(parts, tostring(p))
                end
                rec.params = parts
            end
            local okr, rt = pcall(function() return m:get_return_type() end)
            if okr and rt then rec.ret = tostring(rt) end
            out[#out + 1] = rec
        end
    end
end

local cc_td = sdk.find_type_definition("via.physics.CharacterController")
if cc_td then
    for _, n in ipairs({ "applyWorldOffset", "warp", "set_Position",
        "get_Position", "get_Ground", "get_Wall", "set_OverwritePosition" }) do
        dump_method_sig(cc_td, n)
    end
end

-- physics system castShape/castSphere signatures
local ps_td = sdk.find_type_definition("via.physics.System")
if ps_td then
    for _, m in ipairs(ps_td:get_methods()) do
        local ok, n = pcall(function() return m:get_name() end)
        if ok and n and (n:lower():find("cast") or n:lower():find("ray")) then
            local rec = { name = "via.physics.System." .. n }
            local okp, params = pcall(function() return m:get_param_types() end)
            if okp and params then
                local parts = {}
                for _, p in ipairs(params) do
                    table.insert(parts, tostring(p))
                end
                rec.params = parts
            end
            out[#out + 1] = rec
        end
    end
end

-- live test applyWorldOffset
local go = find_player()
if go then
    local ok, cc = pcall(function()
        return go:call("getComponent(System.Type)",
            sdk.typeof("via.physics.CharacterController"))
    end)
    if ok and cc then
        local rec = { name = "LIVE applyWorldOffset TEST", items = {} }
        local ok_t, tr = pcall(function() return go:call("get_Transform") end)
        if ok_t and tr then
            local okp, p = pcall(function() return tr:call("get_Position") end)
            if okp and p then
                local base = { x = p.x, y = p.y, z = p.z }
                table.insert(rec.items, string.format("base pos (%.3f,%.3f,%.3f)",
                    base.x, base.y, base.z))
                -- applyWorldOffset(+0.1,0,0)
                local okm, mres = pcall(cc.call, cc, "applyWorldOffset",
                    Vector3f.new(0.1, 0, 0))
                table.insert(rec.items, string.format(
                    "applyWorldOffset(+0.1,0,0) ok=%s ret=%s", tostring(okm),
                    tostring(mres)))
                local okp2, p2 = pcall(function() return tr:call("get_Position") end)
                if okp2 and p2 then
                    table.insert(rec.items, string.format(
                        "after pos (%.3f,%.3f,%.3f) d=(%.3f,%.3f,%.3f)",
                        p2.x, p2.y, p2.z, p2.x - base.x, p2.y - base.y, p2.z - base.z))
                end
                -- applyWorldOffset(0,-0.1,0) (down)
                pcall(cc.call, cc, "applyWorldOffset", Vector3f.new(0, -0.1, 0))
                local okp3, p3 = pcall(function() return tr:call("get_Position") end)
                if okp3 and p3 then
                    table.insert(rec.items, string.format(
                        "after down pos (%.3f,%.3f,%.3f) d=(%.3f,%.3f,%.3f)",
                        p3.x, p3.y, p3.z, p3.x - base.x, p3.y - base.y, p3.z - base.z))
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
        for k, x in pairs(v) do
            if type(x) == "table" and x.name and x.items and #x.items > 0
                and not x.params and not x.ret then
                local items = {}
                for _, it in ipairs(x.items) do
                    table.insert(items, pad2 .. string.format("%q", tostring(it)))
                end
                table.insert(parts, string.format("%s%q: [\n%s\n%s]",
                    pad2, tostring(k), table.concat(items, ",\n"), pad))
            else
                table.insert(parts, string.format("%s%q: %s", pad2,
                    tostring(k), to_json(x, indent + 2)))
            end
        end
        return "{\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "}"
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
log.info("[cc_probe3] dumped to " .. OUT)