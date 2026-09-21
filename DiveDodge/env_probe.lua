-- probe: sample get_IsMoveFrontStopWall every frame during a dive to see if
-- the game's own wall flag flips while WE are teleporting the player.
local OUT = "DiveDodge/env_probe.json"

local samples = {}
local phase_seen = ""

local function get_player_go()
    local cm = sdk.get_managed_singleton("app.CharacterManager")
    if not cm then return nil end
    local ok, ctx = pcall(function() return cm:call("getPlayerContextRef") end)
    if not ok or not ctx then return nil end
    local ok2, go = pcall(function() return ctx:call("get_GameObject") end)
    if ok2 then return go end
    return nil
end

local go_cache = nil
local comp_cache = nil

re.on_frame(function()
    if not go_cache then
        go_cache = get_player_go()
        if go_cache then
            local ok, comp = pcall(function()
                return go_cache:call("getComponent(System.Type)",
                    sdk.typeof("app.EnvironmentCheckController"))
            end)
            comp_cache = ok and comp or nil
        end
    end
    if not go_cache or not comp_cache then return end

    local ok_p, p = pcall(function() return go_cache:call("get_Transform"):call("get_Position") end)
    if not ok_p or not p then return end

    local vals = {}
    local fns = {
        "get_IsMoveFrontStopWall",
        "get_IsFindStopWall",
        "get_IsFindClimbWall",
    }
    for _, fn in ipairs(fns) do
        local okc, v = pcall(function() return comp_cache:call(fn) end)
        vals[fn] = okc and v or ("ERR:" .. tostring(v))
    end
    vals.x = p.x
    vals.y = p.y
    vals.z = p.z
    table.insert(samples, vals)

    if #samples > 900 then
        table.remove(samples, 1)
    end
end)

re.on_script_destroy(function()
    local fh = io.open(OUT, "w")
    if fh then
        fh:write(sdk.to_json({ count = #samples, samples = samples }))
        fh:close()
    end
end)