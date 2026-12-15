-- cc_probe4.lua v0.4
-- Test via.physics.System.castSphere: does a forward sphere sweep return a
-- contact point in front of the player? Also read CC.get_FilterInfo fields.

local OUT = "DiveDodge/cc_probe4.json"

local function find_player()
    local ok_cm, cm = pcall(function()
        return sdk.get_managed_singleton("app.CharacterManager")
    end)
    if not ok_cm or not cm then return nil end
    local ok_ctx, ctx = pcall(function()
        return cm:call("getPlayerContextRef")
    end)
    if not ok_ctx or not ctx then return nil end
    local ok_go, go = pcall(function()
        return ctx:call("get_GameObject")
    end)
    if not ok_go or not go then return nil end
    return go
end

local function to_json(v, indent)
    indent = indent or 0
    local pad = string.rep(" ", indent)
    local pad2 = string.rep(" ", indent + 2)
    if type(v) == "table" then
        local parts = {}
        for k, x in pairs(v) do
            if type(x) == "table" and x.name and x.items and #x.items > 0 then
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

local function run()
    local items = {}
    local go = find_player()
    if not go then
        return { name = "ERROR", items = { "no player" } }
    end

    local okc, cc = pcall(function()
        return go:call("getComponent(System.Type)",
            sdk.typeof("via.physics.CharacterController"))
    end)
    local ok_t, tr = pcall(function() return go:call("get_Transform") end)

    items[#items + 1] = string.format("cc=%s tr=%s",
        tostring(okc and cc or nil), tostring(ok_t and tr or nil))

    if okc and cc then
        local okfi, fi = pcall(cc.call, cc, "get_FilterInfo")
        items[#items + 1] = string.format("cc.get_FilterInfo ok=%s fi=%s",
            tostring(okfi), tostring(fi))
        if okfi and fi then
            for _, f in ipairs({ "get_Group", "get_Layer", "get_MaskBits",
                "get_ExcludeSelf" }) do
                local okv, v = pcall(fi.call, fi, f)
                items[#items + 1] = string.format("  filter.%s() = %s (ok=%s)",
                    f, tostring(okv and v or "ERR"), tostring(okv))
            end
            local ftd = sdk.find_type_definition("via.physics.FilterInfo")
            if ftd then
                for _, m in ipairs(ftd:get_methods()) do
                    local okn, n = pcall(function() return m:get_name() end)
                    if okn and n and n:lower():find("layer") then
                        items[#items + 1] = string.format("  FilterInfo method: %s", n)
                    end
                end
            end
        end
    end

    if ok_t and tr then
        local okp, p = pcall(function() return tr:call("get_Position") end)
        if okp and p then
            local base = { x = p.x, y = p.y, z = p.z }
            items[#items + 1] = string.format("player pos (%.3f,%.3f,%.3f)",
                base.x, base.y, base.z)

            local via_sys = sdk.get_native_singleton("via.physics.System")
            items[#items + 1] = string.format("physics system=%s", tostring(via_sys))

            local sphere_td = sdk.find_type_definition("via.Sphere")
            local sys_td = sdk.find_type_definition("via.physics.System")
            local shape_result_td = sdk.find_type_definition("via.physics.ShapeCastResult")
            items[#items + 1] = string.format("sphere=%s result=%s",
                tostring(sphere_td), tostring(shape_result_td))

            local cs_method = nil
            local cs6_method = nil
            if sys_td then
                local okm, m = pcall(function()
                    return sys_td:get_method("castSphere(via.Sphere, via.vec3, via.vec3, System.UInt32, via.physics.FilterInfo)")
                end)
                cs_method = okm and m or nil
                items[#items + 1] = string.format("castSphere method=%s", tostring(cs_method))
                local okm6, m6 = pcall(function()
                    return sys_td:get_method("castSphere(via.Sphere, via.vec3, via.vec3, System.UInt32, via.physics.FilterInfo, via.physics.ShapeCastResult)")
                end)
                cs6_method = okm6 and m6 or nil
                items[#items + 1] = string.format("castSphere6 method=%s", tostring(cs6_method))
            end

            if via_sys and sphere_td and cs_method then
                local sphere = sdk.create_instance("via.Sphere")
                items[#items + 1] = string.format("instances sphere=%s", tostring(sphere))
                if sphere then
                    pcall(sphere.call, sphere, "set_Radius", 0.4)
                    local fi = nil
                    if okc and cc then
                        local okfi2, fi2 = pcall(cc.call, cc, "get_FilterInfo")
                        if okfi2 then fi = fi2 end
                    end
                    items[#items + 1] = string.format("filterInfo=%s", tostring(fi))
                    local start_v = Vector3f.new(base.x, base.y, base.z)
                    local end_v = Vector3f.new(base.x, base.y, base.z + 2.0)
                    local okcs, csret = pcall(function()
                        return cs_method:call(via_sys, sphere, start_v, end_v, 1, fi)
                    end)
                    items[#items + 1] = string.format(
                        "castSphere(+Z 2m) ok=%s ret=%s", tostring(okcs), tostring(csret))
                    if okcs and csret then
                        local okn, ncp = pcall(function() return csret:call("get_NumContactPoints") end)
                        items[#items + 1] = string.format(
                            "  numContactPoints=%s (ok=%s)", tostring(okn and ncp or "ERR"),
                            tostring(okn))
                        if okn and ncp and ncp > 0 then
                            for i = 0, math.min(ncp - 1, 2) do
                                local okcp, cp = pcall(function()
                                    return csret:call("getContactPoint(System.UInt32)", i)
                                end)
                                if okcp and cp then
                                    local cp_td = sdk.find_type_definition("via.physics.ContactPoint")
                                    local cpd = sdk.get_native_field(cp, cp_td, "Position")
                                    local cpn = sdk.get_native_field(cp, cp_td, "Normal")
                                    local cpd_ = sdk.get_native_field(cp, cp_td, "Distance")
                                    local cpt_ = sdk.get_native_field(cp, cp_td, "TimeOfImpact")
                                    items[#items + 1] = string.format(
                                        "  contact[%d] Distance=%s TimeOfImpact=%s",
                                        i, tostring(cpd_), tostring(cpt_))
                                    if cpd then
                                        items[#items + 1] = string.format(
                                            "    pos x=%.3f y=%.3f z=%.3f",
                                            cpd.x, cpd.y, cpd.z)
                                    end
                                    if cpn then
                                        items[#items + 1] = string.format(
                                            "    normal x=%.3f y=%.3f z=%.3f",
                                            cpn.x, cpn.y, cpn.z)
                                    end
                                else
                                    items[#items + 1] = string.format(
                                        "  contact[%d] ERR %s", i, tostring(cp))
                                end
                            end
                        end
                    end

                    local okcs2, csret2 = pcall(function()
                        return cs_method:call(via_sys, sphere, start_v, end_v, 1, nil)
                    end)
                    items[#items + 1] = string.format(
                        "castSphere(nil filter) ok=%s ret=%s", tostring(okcs2),
                        tostring(csret2))
                    if okcs2 and csret2 then
                        local okn2, ncp2 = pcall(function() return csret2:call("get_NumContactPoints") end)
                        items[#items + 1] = string.format(
                            "  numContactPoints(nil filter)=%s", tostring(okn2 and ncp2 or "ERR"))
                    end

                    for _, dir in ipairs({ "X", "-X", "Z", "-Z" }) do
                        local dx, dz = 0, 0
                        if dir == "X" then dx = 3.0
                        elseif dir == "-X" then dx = -3.0
                        elseif dir == "Z" then dz = 3.0
                        else dz = -3.0 end
                        local sv = Vector3f.new(base.x, base.y, base.z)
                        local ev = Vector3f.new(base.x + dx, base.y, base.z + dz)
                        local okd, dret = pcall(function()
                            return cs_method:call(via_sys, sphere, sv, ev, 1, fi)
                        end)
                        items[#items + 1] = string.format(
                            "castSphere(%s 3m) ok=%s", dir, tostring(okd))
                        if okd and dret then
                            local okdn, dncp = pcall(function() return dret:call("get_NumContactPoints") end)
                            items[#items + 1] = string.format(
                                "  numContactPoints=%s", tostring(okdn and dncp or "ERR"))
                            if okdn and dncp and dncp > 0 then
                                for i = 0, math.min(dncp - 1, 1) do
                                    local okcp2, cp2 = pcall(function()
                                        return dret:call("getContactPoint(System.UInt32)", i)
                                    end)
                                    if okcp2 and cp2 then
                                        local cp2_td = sdk.find_type_definition("via.physics.ContactPoint")
                                        local pos2 = sdk.get_native_field(cp2, cp2_td, "Position")
                                        local dist2 = sdk.get_native_field(cp2, cp2_td, "Distance")
                                        items[#items + 1] = string.format(
                                            "    contact[%d] dist=%s pos=%s",
                                            i, tostring(dist2), tostring(pos2))
                                    else
                                        items[#items + 1] = string.format(
                                            "    contact[%d] ERR", i)
                                    end
                                end
                            end
                        end
                    end

                    local sv_down = Vector3f.new(base.x, base.y, base.z)
                    local ev_down = Vector3f.new(base.x, base.y - 5.0, base.z)
                    local okdown, dret = pcall(function()
                        return cs_method:call(via_sys, sphere, sv_down, ev_down, 1, fi)
                    end)
                    items[#items + 1] = string.format(
                        "castSphere(DOWN 5m) ok=%s", tostring(okdown))
                    if okdown and dret then
                        local okdn2, dncp2 = pcall(function() return dret:call("get_NumContactPoints") end)
                        items[#items + 1] = string.format(
                            "  numContactPoints=%s", tostring(okdn2 and dncp2 or "ERR"))
                        if okdn2 and dncp2 and dncp2 > 0 then
                            for i = 0, math.min(dncp2 - 1, 1) do
                                local okcp3, cp3 = pcall(function()
                                    return dret:call("getContactPoint(System.UInt32)", i)
                                end)
                                if okcp3 and cp3 then
                                    local cp3_td = sdk.find_type_definition("via.physics.ContactPoint")
                                    local pos3 = sdk.get_native_field(cp3, cp3_td, "Position")
                                    local dist3 = sdk.get_native_field(cp3, cp3_td, "Distance")
                                    items[#items + 1] = string.format(
                                        "    contact[%d] dist=%s pos=%s",
                                        i, tostring(dist3), tostring(pos3))
                                else
                                    items[#items + 1] = string.format(
                                        "    contact[%d] ERR", i)
                                end
                            end
                        end
                    end

                    local oknewfi, newfi = pcall(function()
                        return sdk.create_instance("via.physics.FilterInfo")
                    end)
                    items[#items + 1] = string.format(
                        "create FilterInfo ok=%s fi=%s", tostring(oknewfi), tostring(newfi))
                    if oknewfi and newfi then
                        local layer_names = { "Static", "World", "Map", "Ground",
                            "Character", "Object", "Collision", "Terrain" }
                        for _, ln in ipairs(layer_names) do
                            local okli, li = pcall(function()
                                return sdk.call_native_func(via_sys, sys_td,
                                    "getLayerIndex(System.String)", ln)
                            end)
                            if okli then
                                items[#items + 1] = string.format(
                                    "layer '%s' = %s", ln, tostring(li))
                            end
                        end
                        local okst = pcall(newfi.call, newfi, "set_Layer", 0)
                        local okms = pcall(newfi.call, newfi, "set_MaskBits", 0xFFFFFFFF)
                        items[#items + 1] = string.format(
                            "set layer=0 mask=0xFFFFFFFF ok=%s/%s", tostring(okst), tostring(okms))
                        if cs6_method then
                            local result6 = sdk.create_instance("via.physics.ShapeCastResult")
                            items[#items + 1] = string.format(
                                "create ShapeCastResult=%s", tostring(result6))
                            if result6 then
                                local ok6c, _ = pcall(function()
                                    return result6:call("clear")
                                end)
                                local okdn5, dret5 = pcall(function()
                                    return cs6_method:call(via_sys, sphere, sv_down, ev_down, 1, newfi, result6)
                                end)
                                items[#items + 1] = string.format(
                                    "castSphere6(DOWN 5m) ok=%s ret=%s", tostring(okdn5), tostring(dret5))
                                local okdn6, dncp6 = pcall(function() return result6:call("get_NumContactPoints") end)
                                items[#items + 1] = string.format(
                                    "  numContactPoints=%s", tostring(okdn6 and dncp6 or "ERR"))
                                if okdn6 and dncp6 and dncp6 > 0 then
                                    for i = 0, math.min(dncp6 - 1, 1) do
                                        local okcp5, cp5 = pcall(function()
                                            return result6:call("getContactPoint(System.UInt32)", i)
                                        end)
                                        if okcp5 and cp5 then
                                            local cp5_td = sdk.find_type_definition("via.physics.ContactPoint")
                                            local pos5 = sdk.get_native_field(cp5, cp5_td, "Position")
                                            local dist5 = sdk.get_native_field(cp5, cp5_td, "Distance")
                                            local norm5 = sdk.get_native_field(cp5, cp5_td, "Normal")
                                            local toi5 = sdk.get_native_field(cp5, cp5_td, "TimeOfImpact")
                                            if pos5 and pos5.x then
                                                items[#items + 1] = string.format(
                                                    "    contact[%d] dist=%s toi=%s pos=(%.3f,%.3f,%.3f)",
                                                    i, tostring(dist5), tostring(toi5),
                                                    pos5.x, pos5.y, pos5.z)
                                            else
                                                items[#items + 1] = string.format(
                                                    "    contact[%d] dist=%s toi=%s pos_obj=%s",
                                                    i, tostring(dist5), tostring(toi5),
                                                    tostring(pos5))
                                            end
                                            if norm5 and norm5.x then
                                                items[#items + 1] = string.format(
                                                    "    normal=(%.3f,%.3f,%.3f)",
                                                    norm5.x, norm5.y, norm5.z)
                                            end
                                        else
                                            items[#items + 1] = string.format(
                                                "    contact[%d] ERR", i)
                                        end
                                    end
                                end
                            end
                        end
                        local okdn3, dret3 = pcall(function()
                            return cs_method:call(via_sys, sphere, sv_down, ev_down, 1, newfi)
                        end)
                        items[#items + 1] = string.format(
                            "castSphere(DOWN 5m newfi) ok=%s", tostring(okdn3))
                        if okdn3 and dret3 then
                            local okdn4, dncp4 = pcall(function() return dret3:call("get_NumContactPoints") end)
                            items[#items + 1] = string.format(
                                "  numContactPoints=%s", tostring(okdn4 and dncp4 or "ERR"))
                            if okdn4 and dncp4 and dncp4 > 0 then
                                for i = 0, math.min(dncp4 - 1, 1) do
                                    local okcp4, cp4 = pcall(function()
                                        return dret3:call("getContactPoint(System.UInt32)", i)
                                    end)
                                    if okcp4 and cp4 then
                                        local cp4_td = sdk.find_type_definition("via.physics.ContactPoint")
                                        local pos4 = sdk.get_native_field(cp4, cp4_td, "Position")
                                        local dist4 = sdk.get_native_field(cp4, cp4_td, "Distance")
                                        local norm4 = sdk.get_native_field(cp4, cp4_td, "Normal")
                                        if pos4 and pos4.x then
                                            items[#items + 1] = string.format(
                                                "    contact[%d] dist=%s pos=(%.3f,%.3f,%.3f)",
                                                i, tostring(dist4), pos4.x, pos4.y, pos4.z)
                                        else
                                            items[#items + 1] = string.format(
                                                "    contact[%d] dist=%s pos_obj=%s",
                                                i, tostring(dist4), tostring(pos4))
                                        end
                                        if norm4 and norm4.x then
                                            items[#items + 1] = string.format(
                                                "    normal=(%.3f,%.3f,%.3f)",
                                                norm4.x, norm4.y, norm4.z)
                                        end
                                    else
                                        items[#items + 1] = string.format(
                                            "    contact[%d] ERR", i)
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return { name = "castSphere TEST", items = items }
end

local out = run()

local fh = io.open(OUT, "w")
if fh then
    fh:write(to_json(out))
    fh:close()
end
log.info("[cc_probe4] dumped to " .. OUT)