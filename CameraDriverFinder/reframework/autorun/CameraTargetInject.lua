-- CameraTargetInject.lua  v1
-- 在 _PositionInterpolation 的插值方法 PRE 里把 <TargetPosition> += offset.
-- 平滑器随后读取 TargetPosition+offset 平滑趋近 => 稳定叠加, 保留跟随.
--
-- 目标字段: ctrl._TPSActionInterpolation._PositionInterpolation.<TargetPosition>k__BackingField
--   ctrl = blender.<BusyCameraController> (PlayerTPSCameraController)

local cfg = {
    enabled = false,
    offset_x = 0.0,
    offset_y = 2.0,
    offset_z = 0.0,
}

local _pi_td_hint = nil
local _pi_ref = nil
local _tp_field = nil           -- <TargetPosition> field descriptor
local _tp_offset = nil          -- 内存偏移
local _hooked_methods = {}      -- {name=, count=}
local _injected_this_frame = false

------------------------------------------------------
-- 场景/对象访问
------------------------------------------------------
local function get_scene()
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    return sdk.call_native_func(sm, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
end

local function find_player(scene)
    if not scene then return nil end
    local p = scene:call("findGameObject(System.String)", "Player")
    if not p then
        for _, name in ipairs({ "cp_A000", "cp_A100", "cp_A110" }) do
            p = scene:call("findGameObject(System.String)", name)
            if p then break end
        end
    end
    return p
end

local _blender_ref
local function get_blender()
    if _blender_ref then
        local ok = pcall(function() return _blender_ref:get_field("_CameraPosition") end)
        if ok then return _blender_ref end
        _blender_ref = nil
    end
    local scene = get_scene()
    local player = find_player(scene)
    if not player then return nil end
    local ok_pcs, pcs = pcall(player.call, player, "getComponent(System.Type)", sdk.typeof("app.PlayerCameraPositionSetting"))
    if not ok_pcs or not pcs then return nil end
    local ok_b, b = pcall(pcs.get_field, pcs, "_CameraBlender")
    if ok_b and b then _blender_ref = b; return b end
    return nil
end

local function get_busy_controller()
    local b = get_blender()
    if not b then return nil end
    local ok, c = pcall(b.get_field, b, "<BusyCameraController>k__BackingField")
    if ok and c then return c end
    return nil
end

local function get_pi()
    if _pi_ref then
        local ok = pcall(function() return _pi_ref:get_field("<TargetPosition>k__BackingField") end)
        if ok then return _pi_ref end
        _pi_ref = nil; _tp_field = nil; _tp_offset = nil
    end
    local bc = get_busy_controller()
    if not bc then return nil end
    local ok_t, tps = pcall(bc.get_field, bc, "_TPSActionInterpolation")
    if not ok_t or not tps then return nil end
    local ok_p, pi = pcall(tps.get_field, tps, "_PositionInterpolation")
    if ok_p and pi then
        _pi_ref = pi
        local ok_td, td = pcall(pi.get_type_definition, pi)
        if ok_td and td then
            _pi_td_hint = td:get_full_name()
            local ok_f, f = pcall(td.get_field, td, "<TargetPosition>k__BackingField")
            if ok_f and f then
                _tp_field = f
                local ok_o, o = pcall(f.get_offset_from_base, f)
                if ok_o and o then _tp_offset = o end
            end
        end
        return pi
    end
    return nil
end

------------------------------------------------------
-- 读写 TargetPosition
------------------------------------------------------
local function read_target(pi)
    if not _tp_field then return nil end
    local ok, v = pcall(_tp_field.get_data, _tp_field, pi)
    if not ok or not v then return nil end
    local ok2, x, y, z = pcall(function() return v.x, v.y, v.z end)
    if ok2 then return { x = x, y = y, z = z } end
    return nil
end

local function add_offset_to_target(pi)
    if not _tp_offset then return false, "no offset" end
    local cur = read_target(pi)
    if not cur then return false, "read fail" end
    local ok1 = pcall(pi.write_float, pi, _tp_offset, cur.x + cfg.offset_x)
    local ok2 = pcall(pi.write_float, pi, _tp_offset + 4, cur.y + cfg.offset_y)
    local ok3 = pcall(pi.write_float, pi, _tp_offset + 8, cur.z + cfg.offset_z)
    return (ok1 and ok2 and ok3), nil
end

------------------------------------------------------
-- 安装 hook: 枚举 _PositionInterpolation 的方法, hook 候选插值方法
------------------------------------------------------
local CANDIDATE = function(n)
    local ln = n:lower()
    if n == "update" or n == "lateUpdate" then return true end
    if ln:find("interpolat") or ln:find("calc") or ln:find("exec") or ln:find("step") or ln:find("apply") then
        return true
    end
    return false
end

local function install_hooks()
    local pi = get_pi()
    if not pi then return false, "pi not resolved" end
    local ok_td, td = pcall(pi.get_type_definition, pi)
    if not ok_td or not td then return false, "no td" end
    local ok_m, methods = pcall(td.get_methods, td)
    if not ok_m or not methods then return false, "no methods" end
    local seen = {}
    for _, m in ipairs(methods) do
        local ok_n, n = pcall(m.get_name, m)
        if ok_n and n and not seen[n] and CANDIDATE(n) then
            seen[n] = true
            local entry = { name = n, count = 0 }
            pcall(sdk.hook, m,
                function(args)
                    if not cfg.enabled then return end
                    if _injected_this_frame then return end
                    local cur_pi = get_pi()
                    if not cur_pi then return end
                    local ok, err = add_offset_to_target(cur_pi)
                    if ok then
                        _injected_this_frame = true
                        entry.count = entry.count + 1
                    end
                end,
                function(r) return r end)
            table.insert(_hooked_methods, entry)
        end
    end
    return true, #_hooked_methods .. " methods hooked"
end

-- 每帧重置注入标志
re.on_frame(function()
    _injected_this_frame = false
end)

------------------------------------------------------
-- UI
------------------------------------------------------
local function v3s(v) if not v then return "(nil)" end return string.format("(%.3f, %.3f, %.3f)", v.x, v.y, v.z) end

local function draw_body()
    local pi = get_pi()
    imgui.text("_PositionInterpolation: " .. (pi and "resolved" or "NOT resolved"))
    imgui.text("type: " .. (_pi_td_hint or "?"))
    imgui.text("TargetPosition offset: " .. (_tp_offset and tostring(_tp_offset) or "NOT resolved"))
    imgui.text("hooked methods: " .. #_hooked_methods)

    if #_hooked_methods == 0 then
        if imgui.button("Install hooks") then
            local ok, msg = install_hooks()
            imgui.text_colored(msg, ok and 0xFF00FF66 or 0xFFFF6666)
        end
    else
        imgui.text("methods:")
        for _, e in ipairs(_hooked_methods) do
            imgui.text(string.format("  %s  x%d", e.name, e.count))
        end
    end

    imgui.separator()
    local c1, v1 = imgui.checkbox("Enable injection", cfg.enabled)
    if c1 then cfg.enabled = v1 end
    local dx, vx = imgui.slider_float("Offset X", cfg.offset_x, -10, 10, "%.2f")
    if dx then cfg.offset_x = vx end
    local dy, vy = imgui.slider_float("Offset Y", cfg.offset_y, -10, 10, "%.2f")
    if dy then cfg.offset_y = vy end
    local dz, vz = imgui.slider_float("Offset Z", cfg.offset_z, -10, 10, "%.2f")
    if dz then cfg.offset_z = vz end

    imgui.separator()
    imgui.text("Live:")
    if pi then
        imgui.text("  TargetPosition: " .. v3s(read_target(pi)))
    end
    local b = get_blender()
    if b then
        local ok, v = pcall(b.get_field, b, "_CameraPosition")
        if ok and v then imgui.text("  blender._CameraPosition: " .. v3s({x=v.x,y=v.y,z=v.z})) end
    end

    imgui.separator()
    imgui.text("判读:")
    imgui.text(" - 相机稳定抬高+保留跟随 => 成功! 这就是叠加偏移 mod 的注入点")
    imgui.text(" - 某方法 count 不涨 => 换它 hook 的方法(看哪个 count 涨)")
    imgui.text(" - 仍抖 => TargetPosition 也被反馈污染, 需更上游")
end

re.on_draw_ui(function()
    if not imgui.collapsing_header("Camera Target Inject") then return end
    local ok, err = pcall(draw_body)
    if not ok then
        imgui.text_colored("UI ERROR: " .. tostring(err), 0xFF0000FF)
    end
end)

log.info("[Camera Target Inject] Loaded.")
