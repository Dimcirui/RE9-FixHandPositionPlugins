-- CameraOffset.lua  v1.2
-- 稳定相机位置偏移 mod (RE9), 按角色独立配置.
--  - 只在游戏过程中改相机 (CG 动画 / 菜单界面时不改)
--  - 第一人称时额外偏移两个肩膀骨骼 (R/L_Arm_Clavicle), 让手臂跟随相机
-- 注入点: 相机 = re.on_pre_application_entry("LockScene"); 肩膀 = LateUpdateBehavior
-- (时机参考 cg_weapon_snap 的 CG 检测 与 FixFPSADS 的 FPS 判断 / 骨骼偏移)

local LEON_FILE  = "CamDriverFind/camera_offset_leon.json"
local GRACE_FILE = "CamDriverFind/camera_offset_grace.json"

-- 全局设置 (硬编码默认; 不写入文件)
local cfg = {
    enabled = true,
    smooth = false,
    smooth_speed = 12.0,
    edit_char = "leon",
    fov_default = 60.0,   -- 读取相机 FOV 失败时的兜底 (水平 FOV 度)
    near = 0.05,          -- 相机近裁面 (引擎常量, z->depth 换算用; 读不到时兜底)
    far  = 100.0,         -- 相机远裁面 (引擎常量)
    force_nf = false,     -- true=忽略相机读取, 强制用上面的 near/far
    prompt_scale = 15200.0, -- 自动联动: 补偿强度 (补偿 = scale × (1-z) × 偏移). 调一次锁死.
    prompt_stabilize = false, -- 多提示交替时: 锁定主提示(出现最多), 把其余提示移到主提示位置 -> 单点稳定
    pause_on_scope = true, -- TPS下狙击枪开镜(瞄准镜)时暂停相机偏移与UI提示偏移
    prompt_fps_mul = 14.0, -- FPS 下 z 补偿倍率 (实测校准值; (1-z)∝1/距离 保留距离响应)
    reticle_gain = 1.61,  -- 阻挡准星补偿倍率: 瞄准变焦(FOV窄→焦距长)+弹着点近, prompt 标定值偏弱 (实测校准 1.61)
}

-- 每角色独立配置 (各自独立 json)
--  offset_*: 相机偏移; clav_link: 肩膀跟随相机; clav_*: 不跟随时手动肩膀偏移
--  prompt: 交互提示(箭头/光圈/按键)像素补偿开关
--  prompt_x/y: 补偿像素基准(TPS, 在 prompt_ref_* 相机偏移下调准的值)
--  prompt_ref_x/y: 校准时该角色的相机偏移 -> 启用 prompt_link 后, 改相机偏移 prompt 自动跟随
--  prompt_link: 自动联动开关 (有效像素 = prompt_* * 当前offset/ref)
--  reticle: 阻挡准星(枪口贴墙时墙上的 Gui_ui2022)像素补偿开关
--  reticle_x/y: 手动像素补偿; reticle_link: 与 prompt 同源自动联动 (共用 prompt_scale)
local chars = {
    leon  = { space = "local", offset_x = 0.0, offset_y = 0.0, offset_z = 0.0,
              clav_link = true, clav_x = 0.0, clav_y = 0.0, clav_z = 0.0,
              prompt = true, prompt_x = 0.0, prompt_y = 0.0,
              prompt_ref_x = 0.0, prompt_ref_y = 0.0, prompt_link = false,
              reticle = true, reticle_x = 0.0, reticle_y = 0.0, reticle_link = true },
    grace = { space = "local", offset_x = 0.0, offset_y = 0.0, offset_z = 0.0,
              clav_link = true, clav_x = 0.0, clav_y = 0.0, clav_z = 0.0,
              prompt = true, prompt_x = 0.0, prompt_y = 0.0,
              prompt_ref_x = 0.0, prompt_ref_y = 0.0, prompt_link = false,
              reticle = true, reticle_x = 0.0, reticle_y = 0.0, reticle_link = true },
}
local cur = {
    leon  = { x = 0.0, y = 0.0, z = 0.0 },
    grace = { x = 0.0, y = 0.0, z = 0.0 },
}
local last_t = os.clock()

------------------------------------------------------
-- 配置
------------------------------------------------------
local CHAR_FILE = { leon = LEON_FILE, grace = GRACE_FILE }
local function load_char(name)
    local data = json.load_file(CHAR_FILE[name])
    if data then
        for k, v in pairs(data) do
            if chars[name][k] ~= nil and type(v) == type(chars[name][k]) then chars[name][k] = v end
        end
    end
end
local function save_char(name) json.dump_file(CHAR_FILE[name], chars[name]) end
load_char("leon")
load_char("grace")

------------------------------------------------------
-- 场景 / 角色 / 状态检测
------------------------------------------------------
local function get_scene()
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm then return nil end
    return sdk.call_native_func(sm, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
end

------------------------------------------------------
-- 单例缓存 (TTL, 避免每帧重复 get_managed_singleton)
------------------------------------------------------
local _gui_mgr = nil
local _gui_mgr_t = 0
local function get_gui_mgr()
    local now = os.clock()
    if _gui_mgr and (now - _gui_mgr_t) < 1.0 then return _gui_mgr end
    _gui_mgr = sdk.get_managed_singleton("app.GuiManager") or sdk.get_managed_singleton(sdk.game_namespace("GuiManager"))
    _gui_mgr_t = now
    return _gui_mgr
end

local _cm_mgr = nil
local function get_char_manager()
    if _cm_mgr then return _cm_mgr end
    _cm_mgr = sdk.get_managed_singleton("app.CharacterManager")
    return _cm_mgr
end

------------------------------------------------------
-- 每帧状态缓存 (char / fps / gameplay 一帧只算一次; LockScene + LateUpdate + UI 共享)
------------------------------------------------------
local _fv = 0
local _fc = { ver = -1, char = nil, fps = false, gameplay = true, is_normal = true, is_anim_active = true, aiming = false, scope_mode = false, force_tps_mesh = false }
re.on_frame(function() _fv = _fv + 1 end)

local _canDemoSkip_field = nil
local function menu_active(gui_mgr, getter, field_name)
    local menu = nil
    pcall(function() menu = gui_mgr:call(getter) end)
    if not menu then pcall(function() menu = gui_mgr:get_field(field_name) end) end
    if not menu then return false end
    local active = false
    pcall(function() active = menu:call("get_Active") end)
    return active == true
end

local _player_go
local function get_player_go()
    if _player_go then
        local ok = pcall(function() return _player_go:get_Name() end)
        if ok then
            local ok2, us = pcall(_player_go.call, _player_go, "get_UpdateSelf")
            if ok2 and us == false then _player_go = nil end
        else _player_go = nil end
    end
    if not _player_go then
        local scene = get_scene()
        if not scene then return nil end
        for _, name in ipairs({ "cp_A000", "cp_A100", "cp_A110" }) do
            local cand = scene:call("findGameObject(System.String)", name)
            if cand then
                local ok, us = pcall(cand.call, cand, "get_UpdateSelf")
                if not ok or us ~= false then _player_go = cand; break end
            end
        end
    end
    return _player_go
end

local _adj_terrain_type = nil
local _fps_move_type = nil
local _mesh_ctrl_type = nil

local function compute_frame_state()
    if _fc.ver == _fv then return end
    _fc.ver = _fv

    -- ctx / char / fps (只取一次 context)
    local cm = get_char_manager()
    local ctx = nil
    if cm then
        local ok, c = pcall(cm.call, cm, "get_PlayerContextFast")
        if ok then ctx = c end
    end
    _fc.char = nil
    _fc.fps = false
    if ctx then
        local ok2, is_leon = pcall(ctx.call, ctx, "get_IsCp_A0Character")
        _fc.char = (ok2 and is_leon == true) and "leon" or "grace"
        local okv, vm = pcall(ctx.get_field, ctx, "<CurrentViewMode>k__BackingField")
        _fc.fps = okv and tonumber(vm) == 1
    end

    -- gameplay = not CG && not (pause/inventory). GuiManager 只取一次
    _fc.gameplay = true
    _fc.is_normal = true
    local gui_mgr = get_gui_mgr()
    if gui_mgr then
        if not _canDemoSkip_field then
            local ok, fields = pcall(function() return gui_mgr:get_type_definition():get_fields() end)
            if ok and fields then
                for _, f in ipairs(fields) do
                    local okn, n = pcall(f.get_name, f)
                    if okn and n and n:find("canDemoSkip") then _canDemoSkip_field = f; break end
                end
            end
        end
        local in_cg = false
        if _canDemoSkip_field then
            local ok, v = pcall(_canDemoSkip_field.get_data, _canDemoSkip_field, gui_mgr)
            in_cg = ok and v == true
        end
        local in_pause = menu_active(gui_mgr, "get_PauseMenu", "<PauseMenu>k__BackingField")
        local in_inv   = menu_active(gui_mgr, "get_Inventory",  "<Inventory>k__BackingField")
        -- is_anim_active: 动画引擎是否在运行 (暂停/背包时为 false，用于骨骼 hold 模式)
        if in_cg or in_pause or in_inv then
            _fc.is_anim_active = false
        else
            _fc.is_anim_active = true
        end
        -- gameplay: 只有 CG 时才停用（暂停/背包时相机偏移继续保持）
        if in_cg
        --    or in_pause
        --    or in_inv
           then
            _fc.gameplay = false
        end
    end

    -- 检查是否处于非正常交互状态（看纸条、看保险箱等）+ 是否瞄准 (瞄准时骨骼让位给 FixFPSADS)
    _fc.aiming = false
    _fc.scope_mode = false
    _fc.force_tps_mesh = false
    if _fc.gameplay then
        local pgo = get_player_go()
        if pgo then
            -- 狙击枪瞄准镜检测 + 摄像机离开脑袋(体技/被抓取)检测: 同一个 PlayerMeshController
            -- (仅狙击枪开镜时 IsScopeModeVisible=true; 体技/被抓取时 ForceTempTPSMeshModeChange=true)
            if not _mesh_ctrl_type then _mesh_ctrl_type = sdk.typeof("app.PlayerMeshController") end
            local ok_mc, mc = pcall(pgo.call, pgo, "getComponent(System.Type)", _mesh_ctrl_type)
            if ok_mc and mc then
                local ok_sv, sv = pcall(mc.call, mc, "get_IsScopeModeVisible")
                if ok_sv and sv == true then _fc.scope_mode = true end
                local ok_ft, ft = pcall(mc.get_field, mc, "<ForceTempTPSMeshModeChange>k__BackingField")
                if ok_ft and ft == true then _fc.force_tps_mesh = true end
            end
            -- 瞄准检测: FPS 且 _IsHold (此时 FixFPSADS 会改 clavicle, CameraOffset 不重复改)
            if _fc.fps then
                local ok_ps, ps = pcall(pgo.call, pgo, "getComponent(System.Type)", sdk.typeof("app.PlayerCameraPositionSetting"))
                if ok_ps and ps then
                    local ok_h, h = pcall(ps.get_field, ps, "_IsHold")
                    if ok_h and h == true then _fc.aiming = true end
                end
            end
            if not _adj_terrain_type then _adj_terrain_type = sdk.typeof("app.AdjustTerrain") end
            local ok, adj_c = pcall(pgo.call, pgo, "getComponent(System.Type)", _adj_terrain_type)
            if ok and adj_c then
                local ok2, is_calc = pcall(adj_c.call, adj_c, "get_IsCalcSubAdjust")
                if ok2 and is_calc == false then
                    _fc.is_normal = false
                    _fc.is_anim_active = false  -- 看纸条/保险箱时骨骼也切换为 hold 模式
                end
            end
            -- 检视背包内物品时 get_IsApplyRot 变 false (玩家旋转被锁) => 相机偏移也停 (只影响相机)
            if _fc.is_normal and _fc.fps then
                if not _fps_move_type then _fps_move_type = sdk.typeof("app.PlayerFPSMovementDriver") end
                local ok_m, mv = pcall(pgo.call, pgo, "getComponent(System.Type)", _fps_move_type)
                if ok_m and mv then
                    local ok_r, ar = pcall(mv.call, mv, "get_IsApplyRot")
                    if ok_r and ar == false then
                        _fc.is_normal = false
                    end
                end
            end
        end
    else
        _fc.is_normal = false
        _fc.is_anim_active = false
    end
end

local function get_active_char()   compute_frame_state(); return _fc.char end
local function is_first_person()   compute_frame_state(); return _fc.fps end
local function is_gameplay()       compute_frame_state(); return _fc.gameplay end
local function is_normal_state()   compute_frame_state(); return _fc.is_normal end
local function is_anim_active()    compute_frame_state(); return _fc.is_anim_active end
local function is_aiming()         compute_frame_state(); return _fc.aiming end
local function is_scope_mode()     compute_frame_state(); return _fc.scope_mode end
local function is_force_tps_mesh() compute_frame_state(); return _fc.force_tps_mesh end

------------------------------------------------------
-- 相机 / 玩家访问
------------------------------------------------------
local _cam_go, _cam_tform
local function get_camera_transform()
    if _cam_go then
        local ok = pcall(function() return _cam_go:get_Name() end)
        if not ok then _cam_go = nil; _cam_tform = nil end
    end
    if not _cam_go then
        local cam = sdk.get_primary_camera()
        if not cam then return nil end
        _cam_go = cam:call("get_GameObject")
    end
    if not _cam_go then return nil end
    if _cam_tform then
        local ok = pcall(function() return _cam_tform:get_Position() end)
        if ok then return _cam_tform end
        _cam_tform = nil
    end
    local ok, t = pcall(_cam_go.call, _cam_go, "get_Transform")
    if ok and t then _cam_tform = t; return t end
    return nil
end



------------------------------------------------------
-- 数学
------------------------------------------------------
local function quat_rotate_vec3(q, v)
    local qvx, qvy, qvz = q.x, q.y, q.z
    local uvx = qvy * v.z - qvz * v.y
    local uvy = qvz * v.x - qvx * v.z
    local uvz = qvx * v.y - qvy * v.x
    local uuvx = qvy * uvz - qvz * uvy
    local uuvy = qvz * uvx - qvx * uvz
    local uuvz = qvx * uvy - qvy * uvx
    return {
        x = v.x + (uvx * q.w + uuvx) * 2.0,
        y = v.y + (uvy * q.w + uuvy) * 2.0,
        z = v.z + (uvz * q.w + uuvz) * 2.0,
    }
end

-- 给骨骼加世界偏移 (自适应当前/冻结两种状态, 不依赖任何 gameplay 标志)
-- 原理: 每帧对比 cur_lp 和我们上帧设的值.
--   - 不相等 => 动画引擎本帧重置/改了骨骼 (cur_lp 是干净 base) => 直接 cur_lp + delta
--   - 相等   => 动画冻结 (暂停/背包/看纸条) => cur_lp - prev_delta + new_delta (先撤销再加, 不累积)
local _joint_state = {}  -- [joint_address] = { last_set={x,y,z}, prev_delta={x,y,z} }

local function apply_joint_world_offset(transform, joint_name, world_delta)
    local joint = transform:call("getJointByName", joint_name)
    if not joint then return end
    local parent = joint:call("get_Parent")
    if not parent then return end
    local p_rot = parent:call("get_Rotation")
    if not p_rot then return end
    local inv = { x = -p_rot.x, y = -p_rot.y, z = -p_rot.z, w = p_rot.w }
    local local_delta = quat_rotate_vec3(inv, world_delta)
    local cur_lp = joint:call("get_LocalPosition")
    if not cur_lp then return end

    local addr = nil
    local ok_a, a = pcall(joint.get_address, joint)
    if ok_a and a then addr = tostring(a) end
    local st = addr and _joint_state[addr] or nil

    local new_pos
    if st and st.last_set then
        local dx = math.abs(cur_lp.x - st.last_set.x)
        local dy = math.abs(cur_lp.y - st.last_set.y)
        local dz = math.abs(cur_lp.z - st.last_set.z)
        if dx < 1e-5 and dy < 1e-5 and dz < 1e-5 then
            -- 动画没动 cur_lp (冻结) => 撤销上帧 delta 再加新 delta, 杜绝累积
            new_pos = {
                x = cur_lp.x - st.prev_delta.x + local_delta.x,
                y = cur_lp.y - st.prev_delta.y + local_delta.y,
                z = cur_lp.z - st.prev_delta.z + local_delta.z,
            }
        else
            -- 动画重置/改了 cur_lp (干净 base) => 直接加新 delta
            new_pos = {
                x = cur_lp.x + local_delta.x,
                y = cur_lp.y + local_delta.y,
                z = cur_lp.z + local_delta.z,
            }
        end
    else
        -- 首帧 => 直接加
        new_pos = {
            x = cur_lp.x + local_delta.x,
            y = cur_lp.y + local_delta.y,
            z = cur_lp.z + local_delta.z,
        }
    end

    pcall(joint.call, joint, "set_LocalPosition", Vector3f.new(new_pos.x, new_pos.y, new_pos.z))
    if addr then
        _joint_state[addr] = {
            last_set = new_pos,
            prev_delta = { x = local_delta.x, y = local_delta.y, z = local_delta.z },
        }
    end
end

------------------------------------------------------
-- 相机偏移 (LockScene)
------------------------------------------------------
local _cam_blend = 1.0
local _mod_blend = 1.0

local function apply_offset()
    local char = get_active_char()
    if not char then return end
    local ch = chars[char]
    local c = cur[char]
    if not ch or not c then return end

    local t = get_camera_transform()
    if not t then return end
    local ok_p, pos = pcall(t.call, t, "get_Position")
    if not ok_p or not pos then return end

    local now = os.clock()
    local dt = now - last_t
    last_t = now
    -- FPS 时 X/Y/Z 全部 x2; TPS 用原值. json 存的是 TPS 值.
    local mul = is_first_person() and 2.0 or 1.0
    local tgt_x = ch.offset_x * mul
    local tgt_y = ch.offset_y * mul
    local tgt_z = ch.offset_z * mul
    if cfg.smooth and dt > 0 and dt < 0.5 then
        local k = math.min(1.0, cfg.smooth_speed * dt)
        c.x = c.x + (tgt_x - c.x) * k
        c.y = c.y + (tgt_y - c.y) * k
        c.z = c.z + (tgt_z - c.z) * k
    else
        c.x, c.y, c.z = tgt_x, tgt_y, tgt_z
    end

    local tgt_blend = is_normal_state() and 1.0 or 0.0
    -- TPS下狙击枪开镜时暂停相机偏移与UI提示偏移 (共用 _cam_blend -> 两者一起淡出)
    local scope_pause = cfg.pause_on_scope and is_scope_mode()
    if scope_pause then tgt_blend = 0.0 end
    local tgt_mod = cfg.enabled and 1.0 or 0.0
    
    if dt > 0 and dt < 0.5 then
        -- 平滑过渡进入和退出“查看”状态，速度默认调慢为 5.0 以便看清过渡
        local blend_speed = cfg.smooth and cfg.smooth_speed or 5.0
        local k2 = math.min(1.0, blend_speed * dt)
        _cam_blend = _cam_blend + (tgt_blend - _cam_blend) * k2
        _mod_blend = _mod_blend + (tgt_mod - _mod_blend) * k2
    else
        _cam_blend = tgt_blend
        _mod_blend = tgt_mod
    end

    local final_mult = _cam_blend * _mod_blend
    local wx, wy, wz = c.x * final_mult, c.y * final_mult, c.z * final_mult
    if math.abs(wx) < 1e-5 and math.abs(wy) < 1e-5 and math.abs(wz) < 1e-5 then return end

    if ch.space == "local" then
        local ok_r, rot = pcall(t.call, t, "get_Rotation")
        if ok_r and rot then
            local w = quat_rotate_vec3({ x = rot.x, y = rot.y, z = rot.z, w = rot.w }, {x=wx, y=wy, z=wz})
            wx, wy, wz = w.x, w.y, w.z
        end
    end

    if Vector3f and Vector3f.new then
        pcall(t.call, t, "set_Position", Vector3f.new(pos.x + wx, pos.y + wy, pos.z + wz))
    end
end

------------------------------------------------------
-- 肩膀骨骼偏移 (LateUpdateBehavior, 仅 FPS)
------------------------------------------------------
local function apply_clavicle_offset()
    -- 摄像机离开脑袋(体技/被抓取, ForceTempTPSMeshModeChange=true)时显示全身,
    -- 此时肩膀/脖子偏移会显得变形 -> 停用骨骼偏移.
    if is_force_tps_mesh() then return end
    -- 仅在"动画冻结(暂停/背包/看纸条) 且 正在瞄准"时跳过:
    -- 此时 FixFPSADS 冻结的偏移留在骨骼上, CameraOffset 若继续跑会和自动检测冲突产生双倍.
    -- 正常瞄准时不跳过 (避免和 FixFPSADS 接手时手飞).
    if is_aiming() and (not is_anim_active()) then return end
    local char = get_active_char()
    if not char then return end
    local ch = chars[char]
    local c = cur[char]
    if not ch or not c then return end

    -- 肩膀偏移: link 时跟随(平滑后的)相机偏移; 否则用手动 clav_*
    local lx, ly, lz
    if ch.clav_link then
        lx, ly, lz = c.x, c.y, c.z
    else
        lx, ly, lz = ch.clav_x, ch.clav_y, ch.clav_z
    end
    
    -- 骨骼偏移也要受大开关 (cfg.enabled) 的平滑影响，但不受查看状态影响
    lx, ly, lz = lx * _mod_blend, ly * _mod_blend, lz * _mod_blend
    
    if math.abs(lx) < 1e-5 and math.abs(ly) < 1e-5 and math.abs(lz) < 1e-5 then return end

    local pgo = get_player_go()
    if not pgo then return end
    local pxform = pgo:call("get_Transform")
    if not pxform then return end

    -- 偏移按相机本地空间转世界 (和相机偏移一致; 相机看向 -Z)
    local world = { x = lx, y = ly, z = lz }
    local cam_t = get_camera_transform()
    if cam_t then
        local ok_r, rot = pcall(cam_t.call, cam_t, "get_Rotation")
        if ok_r and rot then
            world = quat_rotate_vec3({ x = rot.x, y = rot.y, z = rot.z, w = rot.w }, world)
        end
    end

    apply_joint_world_offset(pxform, "R_Arm_Clavicle", world)
    apply_joint_world_offset(pxform, "L_Arm_Clavicle", world)
    apply_joint_world_offset(pxform, "Neck_0", world)
end

------------------------------------------------------
-- 交互提示(箭头/光圈/按键)像素补偿 (原 PromptOffsetFix)
-- 相机被偏移后, 提示用未偏移相机投影会错位; 这里每帧把提示 set_Position 挪回原位.
-- 偏移值 prompt_x/prompt_y (像素) 存在角色 json, FPS 时 x2 (与相机一致).
------------------------------------------------------
local ctrl_td, rt
pcall(function() ctrl_td = sdk.find_type_definition("via.gui.Control"); rt = ctrl_td:get_runtime_type() end)

local function try_iterate(arr)
    if arr == nil then return nil end
    local n
    for _, m in ipairs({"get_Count","get_Length","get_Size"}) do
        pcall(function() n = arr:call(m) end); n = tonumber(n); if n then break end
    end
    if not n then pcall(function() n = tonumber(#arr) end) end
    if not n then return nil end
    local out = {}
    for i = 0, n - 1 do
        local e
        for _, m in ipairs({"get_Item","get_Value","get_Element"}) do
            pcall(function() e = arr:call(m, i) end); if e then break end
        end
        if not e then pcall(function() e = arr[i] end) end
        if e then table.insert(out, e) end
    end
    return out, n
end

local function get_vec(c, getter)
    local ok, v = pcall(c.call, c, getter)
    if not ok or v == nil then return nil end
    local x = tonumber(v.x); local y = tonumber(v.y); local z = tonumber(v.z)
    if not x then
        pcall(function() x = v:get_x() end); pcall(function() y = v:get_y() end); pcall(function() z = v:get_z() end)
        x = tonumber(x); y = tonumber(y); z = tonumber(z)
    end
    return { x = x or 0, y = y or 0, z = z or 0 }
end

-- 轻量访问器: 避免热循环里反复 pcall(function()...end) 闭包分配
local function get_name(c)
    local ok, n = pcall(c.call, c, "get_Name")
    if ok and n then return tostring(n) end
    return ""
end
local function ctrl_visible(c)
    local ok, v = pcall(c.call, c, "get_Visible")
    return ok and (v == true or v == 1)
end
local function addr_of(c)
    local ok, a = pcall(c.get_address, c)
    if ok and a then return tostring(a) end
    return tostring(c)
end

local function gui_name(g) local n="?"; pcall(function() local go=g:call("get_GameObject"); if go then n=tostring(go:call("get_Name")) end end); return n end
local function ctrl_name(c) return get_name(c) end

-- 自动计算: 相机FOV + offset → 屏幕像素位移
local _screen = { w = 1920, h = 1080 }
local function update_screen()
    pcall(function() local io = imgui.get_io(); _screen.w = io.DisplaySize.x; _screen.h = io.DisplaySize.y end)
end

local _prompt_targets = {}
local _target_z = {}    -- [target_addr] = z (每帧 refresh 时, 遍历所有 z 元素按父链归属到 target)
local _target_z_all = {} -- [target_addr] = { {z=, src=}, ... } 所有 z 元素 (调试用)
-- 引擎每帧把整个提示 UI 换到另一批控件 (双缓冲, 地址每帧都变, 见 multi_prompt dump).
-- 地址做 key 会每帧全失效 -> 补偿在两个 z 之间来回跳 -> 乱跳.
-- 改用"提示屏幕位置取整"做 key: 同一提示跨实例位置稳定, 可做 z 平滑 + 累积保护.
local _pstate = {}   -- [pos_key] = { last_x, last_y, prev_ox, prev_oy }  累积安全
local _zema = {}     -- [pos_key] = EMA 平滑后的 z
local _zema_fv = {}  -- [pos_key] = 最近更新帧 (定期清理过期 key)
-- 统一 z (EMA): 提示在多个实例组之间轮换时, 每个组自身 z 略不同.
-- 若各自用自己的 z 补偿, 轮换时补偿量跳变 -> 提示在几个位置间乱跳.
-- 提示稳定: 多提示交替时锁定"离相机最近"的提示为主(距离稳定不翻转), 其余移到主提示位置
local _nearest_key = nil     -- 锁定的主提示 pos_key (z 最小 = 最近)
local _nearest_z = nil       -- 主提示的 z
local _nearest_fv = -999     -- 主提示最近一次出现的帧 (过期重锁)
local _pcomp_primary = nil   -- {nx, ny} 主提示最近一次补偿后位置(供少数提示重叠用)
-- 元素引用缓存: findObjects 每帧只找到一个提示(双缓冲), 缓存另一个的引用, 下帧继续补偿它
local _ecache = {}           -- [addr] = { elem, last_fv, z, lx, ly, px, py, pk }
local _prompt_err
local _last_apply_fv = -1  -- 每帧只应用一次补偿 (pre_gui 对每个子元素都触发, 不加 guard 补偿会叠加 -> 飞屏)
local _last_refresh_fv = -1  -- refresh_prompt_targets 每帧只跑一次 (pre_gui 对每个子元素都触发)

-- 位置量化步长(px): 同桶内视为同一提示. 相机/玩家小幅移动时 key 不变 =>
-- z EMA 持续生效, 避免逐像素 key 每帧失效导致 z 无平滑 -> 提示抖动.
local POS_KEY_BUCKET = 8
local function pos_key(x, y)
    return (math.floor(x / POS_KEY_BUCKET + 0.5) * 65536) + math.floor(y / POS_KEY_BUCKET + 0.5)
end

-- z 记录器: 按 Record 按钮, 记录 10s 全部 z-bearing 元素, dump 到 json
local _z_log = nil
local _z_log_start = 0
local Z_LOG_DURATION = 10.0

-- 自动校准: 相机平移时测 "prompt屏幕位移 / 相机本地位移" = 焦距/深度 (px per unit).
-- 原理: prompt 投影用未偏移相机, 相机纯平移 Δc 时 prompt 屏幕位移 Δp ≈ -focal/d * Δc.
-- 玩家走动时持续采样, 指数滑动平均收敛. 之后 补偿像素 = scale * offset.
-- 提示深度数据: 每帧从 prompt global position 读 z (深度编码), on_draw_ui 更新
-- (get_GlobalPosition 在 pre_gui_draw_element 里返回 nil, 只能在 on_draw_ui 读)
local _depth = { z = nil }  -- UI 显示用 (取第一个有效 target 的 z)

-- 焦距: 从相机 FOV + 分辨率算 (缓存 0.5s)
local _focal_cache = { val = nil, t = 0 }
local function get_focal_px()
    local now = os.clock()
    if _focal_cache.val and (now - _focal_cache.t) < 0.5 then return _focal_cache.val end
    local f = nil
    local cam = sdk.get_primary_camera()
    if cam then
        pcall(function() f = cam:call("get_FieldOfView") end)
        if not (tonumber(f) and tonumber(f) > 5) then
            pcall(function() f = cam:get_field("FieldOfView") end)
        end
    end
    if not (tonumber(f) and tonumber(f) > 5) then f = cfg.fov_default end
    local fov_h = tonumber(f)
    local fov_v = 2 * math.atan(math.tan(fov_h * math.pi / 360) * _screen.h / _screen.w)
    local focal = (_screen.h * 0.5) / math.tan(fov_v * 0.5)
    _focal_cache.val = focal
    _focal_cache.t = now
    return focal
end

-- 读取相机 near/far (引擎常量, 亘古不变). 读不到用 cfg 兜底. cfg.force_nf 时强制用 cfg 值.
local _nf_cache = { n = nil, f = nil, t = 0, src = "", force = nil }
local function get_near_far()
    local now = os.clock()
    local cached = _nf_cache.n and (now - _nf_cache.t) < 1.0 and _nf_cache.force == cfg.force_nf
    if cached then return _nf_cache.n, _nf_cache.f, _nf_cache.src end
    local n, f, src = nil, nil, "fallback(cfg)"
    if not cfg.force_nf then
        local cam = sdk.get_primary_camera()
        if cam then
            for _, g in ipairs({ "get_NearClip", "get_Near", "get_NearPlane", "get_ZNear" }) do
                pcall(function() n = cam:call(g) end)
                if tonumber(n) and tonumber(n) > 0.0001 and tonumber(n) < 10 then break else n = nil end
            end
            for _, g in ipairs({ "get_FarClip", "get_Far", "get_FarPlane", "get_ZFar" }) do
                pcall(function() f = cam:call(g) end)
                if tonumber(f) and tonumber(f) > 1 then break else f = nil end
            end
            if n and f then src = "camera" end
        end
    else
        src = "manual(cfg)"
    end
    if not (n and f) then n, f = cfg.near, cfg.far end
    _nf_cache.n, _nf_cache.f, _nf_cache.t, _nf_cache.src, _nf_cache.force = n, f, now, src, cfg.force_nf
    return n, f, src
end

-- 补偿 = 强度 × (1-z) × 相机偏移. (1-z) 是深度因子(远小近大), 自动处理远近.
-- 接受 per-target z. 无有效 z -> 返回 0 (不补偿).
local function compute_auto_px_z(z, ch, mul)
    if not ch.prompt_link then return 0, 0, 0 end
    if not (z and z > -1 and z < 1) then return 0, 0, 0 end
    local zf = 1.0 - z
    local k = cfg.prompt_scale
    return -k * zf * ch.offset_x * mul, k * zf * ch.offset_y * mul, zf
end

-- 统一补偿计算 (z 标定模型):
--  补偿 ∝ (1-z), 透视编码下 (1-z)∝1/距离 -> 自带距离响应(远少补近多补).
--  FPS 下 GUI 的 z 整体偏小, 用 prompt_fps_mul 放大到正确量级.
local function compute_prompt_offset(ch, tz)
    if not ch.prompt_link then return 0, 0 end
    if not (tz and tz > -1 and tz < 1) then return 0, 0 end
    local mul = is_first_person() and cfg.prompt_fps_mul or 1.0
    local zf = 1.0 - tz
    local k = cfg.prompt_scale
    return -k * zf * ch.offset_x * mul, k * zf * ch.offset_y * mul
end

-- UI 用: 取第一个 target 的 z 算显示值
local function compute_auto_px(ch)
    return compute_prompt_offset(ch, _depth.z)
end

-- 只留最顶层 vis:true typeN (父链上没有任何 vis typeN 祖先).
-- 否则箭头(嵌套在两层 type0 下)会被加两次偏移 -> 2x.
local function refresh_prompt_targets(gui)
    if _last_refresh_fv == _fv then return end
    _last_refresh_fv = _fv
    _prompt_targets = {}
    _target_z = {}
    local all = try_iterate(gui:call("findObjects", rt))
    if not all then return end
    local vis_types = {}
    for _, c in ipairs(all) do
        local nm = get_name(c)
        if nm:match("^type%d+$") and ctrl_visible(c) then
            vis_types[addr_of(c)] = c
        end
    end
    for ad, c in pairs(vis_types) do
        local nested = false
        local cur = c
        local guard = 0
        while cur and guard < 16 do
            local okp, p = pcall(cur.call, cur, "get_Parent")
            if not okp or not p then break end
            local pnm = get_name(p)
            if pnm:match("^type%d+$") and vis_types[addr_of(p)] then
                nested = true
                break
            end
            cur = p
            guard = guard + 1
        end
        if not nested then table.insert(_prompt_targets, c) end
    end
    -- (累积保护状态改用提示位置做 key, 见 apply 循环; 地址每帧在变, 这里不再清任何状态)
    local logging = _z_log ~= nil
    if logging then _target_z_all = {} end
    -- Per-target z: 遍历所有有 z 的元素, 向上查父链归属到某个 target.
    -- 这样每个提示用自己的距离算补偿, 多提示不争抢.
    if #_prompt_targets > 0 then
        local target_set = {}
        for _, t in ipairs(_prompt_targets) do
            local ta = addr_of(t)
            target_set[ta] = ta
        end
        -- z 记录: 记录所有 z-bearing 元素 (含地址/z/所属target)
        local log_entry = nil
        if logging then
            log_entry = { fv = _fv, all_z = {} }
        end
        for _, c in ipairs(all) do
            local g = get_vec(c, "get_GlobalPosition")
            if g and g.z ~= 0 and g.z > -1 and g.z < 1 then
                local caddr = addr_of(c)
                local owner = "none"
                local cur = c
                local guard = 0
                while cur and guard < 16 do
                    local ca = addr_of(cur)
                    local ta = target_set[ca]
                    if ta then
                        owner = ta
                        if not _target_z[ta] then _target_z[ta] = g.z end
                        if logging then
                            if not _target_z_all[ta] then _target_z_all[ta] = {} end
                            table.insert(_target_z_all[ta], { z = g.z, src = caddr })
                        end
                        break
                    end
                    local okp, p = pcall(cur.call, cur, "get_Parent")
                    if not okp or not p then break end
                    cur = p
                    guard = guard + 1
                end
                if log_entry then
                    table.insert(log_entry.all_z, { addr = caddr, z = g.z, owner = owner })
                end
            end
        end
        if log_entry then
            table.insert(_z_log, log_entry)
            if os.clock() - _z_log_start > Z_LOG_DURATION then
                json.dump_file("CamDriverFind/z_dump.json", _z_log)
                _z_log = nil
            end
        end
    end
end

re.on_pre_gui_draw_element(function(element, context)
    local ok, err = pcall(function()
        if not rt then return end
        if gui_name(element) ~= "Gui_ui2010" then return end
        local char = get_active_char()
        if not char then return end
        local ch = chars[char]
        if not ch or not ch.prompt or not cfg.enabled or not is_gameplay() then return end
        -- 补偿实际为 0 时整体跳过: 省掉 findObjects + 全量 get_GlobalPosition(数百次原生调用/帧)
        local final_mult = _cam_blend * _mod_blend
        if final_mult < 0.001 and math.abs(ch.prompt_x) < 1e-3 and math.abs(ch.prompt_y) < 1e-3 then return end
        refresh_prompt_targets(element)
        if #_prompt_targets == 0 then return end
        if _last_apply_fv == _fv then return end
        _last_apply_fv = _fv

        local Z_SNAP = 0.05    -- z 跳变阈值: 超过视为提示切换/真实距离变化 -> 直接吸附(避免锁死旧值)
        _depth.z = nil
        if cfg.prompt_stabilize and _nearest_key and (_fv - _nearest_fv) > 60 then
            _nearest_key, _nearest_z = nil, nil
        end
        if _fv % 600 == 0 then
            for k, f in pairs(_zema_fv) do
                if _fv - f > 600 then _zema[k] = nil; _zema_fv[k] = nil; _pstate[k] = nil end
            end
        end

        for _, c in ipairs(_prompt_targets) do
            local a = addr_of(c)
            local raw_z = _target_z[a]
            local curp = get_vec(c, "get_Position")
            if curp then
                local k = pos_key(curp.x, curp.y)
                local tz = raw_z
                -- [z-EMA 已禁用 - 测试] 直接用原始 z, 不做双缓冲 z 平滑.
                -- (恢复 EMA: 见 CameraOffset.lua.ema.bak)
                if not (tz and tz > -1 and tz < 1) then tz = nil end
                if not _depth.z and tz then _depth.z = tz end
                local auto_px, auto_py = compute_prompt_offset(ch, tz)
                local ox = (auto_px + ch.prompt_x) * final_mult
                local oy = (auto_py + ch.prompt_y) * final_mult
                if math.abs(ox) >= 1e-3 or math.abs(oy) >= 1e-3 then
                    local st = _pstate[k]
                    local nx, ny
                    if st and math.abs(curp.x - st.last_x) < 1e-3 and math.abs(curp.y - st.last_y) < 1e-3 then
                        nx = curp.x - st.prev_ox + ox
                        ny = curp.y - st.prev_oy + oy
                    else
                        nx = curp.x + ox
                        ny = curp.y + oy
                    end
                    if cfg.prompt_stabilize then
                        if tz and (_nearest_z == nil or tz < _nearest_z) then
                            _nearest_key, _nearest_z, _nearest_fv = k, tz, _fv
                        end
                        if k == _nearest_key then
                            _pcomp_primary = { nx, ny }
                            _nearest_fv = _fv
                        elseif _pcomp_primary then
                            nx, ny = _pcomp_primary[1], _pcomp_primary[2]
                        end
                    end
                    pcall(function()
                        c:call("set_Position", Vector3f.new(nx, ny, curp.z))
                    end)
                    _pstate[k] = { last_x = nx, last_y = ny, prev_ox = ox, prev_oy = oy }
                    _ecache[a] = { elem = c, last_fv = _fv, z = tz, lx = nx, ly = ny, px = ox, py = oy, pk = k }
                end
            end
        end
        -- 缓存补偿: findObjects 双缓冲每帧只找到一个提示, 用缓存引用补偿另一个
        -- 按地址 key (地址稳定), 不按 pos_key (摄像机动会变 -> 同一元素多条目 -> 冲突飞屏)
        -- 累积保护按元素跟踪(存在缓存条目里 lx/px)
        for ca, ce in pairs(_ecache) do
            if ce.last_fv < _fv then
                if _fv - ce.last_fv > 30 then
                    _ecache[ca] = nil
                else
                    local ok3 = pcall(function()
                        local cp2 = get_vec(ce.elem, "get_Position")
                        if cp2 and (math.abs(cp2.x) > 0.5 or math.abs(cp2.y) > 0.5) then
                            local tz2 = ce.z
                            local apx2, apy2 = compute_prompt_offset(ch, tz2)
                            local ox2 = (apx2 + ch.prompt_x) * final_mult
                            local oy2 = (apy2 + ch.prompt_y) * final_mult
                            if math.abs(ox2) < 1e-3 and math.abs(oy2) < 1e-3 then return end
                            local nx2, ny2, px2, py2
                            if cfg.prompt_stabilize and ce.pk ~= _nearest_key and _pcomp_primary then
                                nx2, ny2 = _pcomp_primary[1], _pcomp_primary[2]
                                px2, py2 = 0, 0
                            elseif math.abs(cp2.x - ce.lx) < 1e-3 and math.abs(cp2.y - ce.ly) < 1e-3 then
                                nx2 = cp2.x - ce.px + ox2
                                ny2 = cp2.y - ce.py + oy2
                                px2, py2 = ox2, oy2
                            else
                                nx2 = cp2.x + ox2
                                ny2 = cp2.y + oy2
                                px2, py2 = ox2, oy2
                            end
                            ce.elem:call("set_Position", Vector3f.new(nx2, ny2, cp2.z))
                            ce.lx, ce.ly, ce.px, ce.py, ce.pk, ce.last_fv = nx2, ny2, px2, py2, pos_key(cp2.x, cp2.y), _fv
                        end
                    end)
                    if not ok3 then _ecache[ca] = nil end
                end
            end
        end
    end)
    if not ok then
        if _prompt_err == nil then _prompt_err = tostring(err):sub(1, 200) end
    end
    return true
end)

------------------------------------------------------
-- 阻挡准星像素补偿 (Gui_ui2022, 枪口贴墙时墙上的 "会射中这里" UI)
-- 结构 (ReticleFinder 调研): 屏幕空间 GUI (ViewType=0), 挪根 Transform 无效;
-- 位置锚点 = layout 子 Panel (app.UI2022GuiBehavior._LayoutControl),
-- 游戏把弹着点(世界)投影成像素写进去. 相机被偏移后投影错位 ->
-- 和 prompt 同款像素补偿: z 取 layout GlobalPosition 深度, 公式/标定共用.
------------------------------------------------------
local _beh2022_type
local _ret_layout, _ret_root_key
local _ret_state = {}
local _ret_last_fv = -1
local _ret_z = nil  -- UI 显示用

local function resolve_reticle_layout(root)
    local ok_k, k = pcall(root.get_address, root)
    if not ok_k or not k then k = tostring(root) end
    if k ~= _ret_root_key then
        _ret_root_key = k
        _ret_layout = nil
        _ret_state = {}
    end
    if _ret_layout then return _ret_layout end
    if not _beh2022_type then _beh2022_type = sdk.typeof("app.UI2022GuiBehavior") end
    local go; pcall(function() go = root:call("get_GameObject") end)
    if go then
        local beh; pcall(function() beh = go:call("getComponent(System.Type)", _beh2022_type) end)
        if beh then pcall(function() _ret_layout = beh:get_field("_LayoutControl") end) end
    end
    if not _ret_layout and rt then
        -- 兜底: 按名字找 layout panel
        local ok, arr = pcall(root.call, root, "findObjects", rt)
        if ok and arr then
            local list = try_iterate(arr)
            if list then
                for _, c in ipairs(list) do
                    local nm; pcall(function() nm = tostring(c:call("get_Name")) end)
                    if nm == "layout" then _ret_layout = c; break end
                end
            end
        end
    end
    return _ret_layout
end

re.on_pre_gui_draw_element(function(element, context)
    pcall(function()
        if not rt then return end
        if gui_name(element) ~= "Gui_ui2022" then return end
        local layout = resolve_reticle_layout(element)
        if not layout then return end
        local char = get_active_char()
        if not char then return end
        local ch = chars[char]
        if not ch.prompt or not ch.reticle or not cfg.enabled or not is_gameplay() then return end
        local final_mult = _cam_blend * _mod_blend
        -- 补偿实际为 0 时整体跳过 (与 prompt 一致; scope 暂停已折进 _cam_blend)
        if final_mult < 0.001 and math.abs(ch.reticle_x) < 1e-3 and math.abs(ch.reticle_y) < 1e-3 then return end
        if _ret_last_fv == _fv then return end
        _ret_last_fv = _fv

        -- FPS 倍率与 prompt 同源 (cfg.prompt_fps_mul, 实测标定; 狙击镜暂停走 _cam_blend)
        local mul = is_first_person() and cfg.prompt_fps_mul or 1.0

        -- 深度: layout GlobalPosition z (弹着点在墙上的实际深度)
        local g = get_vec(layout, "get_GlobalPosition")
        local z = g and g.z or nil
        if not (z and z > -1 and z < 1) then z = nil end
        _ret_z = z

        local ox, oy = 0, 0
        if ch.reticle_link and z then
            local zf = 1.0 - z
            local k = cfg.prompt_scale * cfg.reticle_gain
            ox = -k * zf * ch.offset_x * mul
            oy = k * zf * ch.offset_y * mul
        end
        ox = (ox + ch.reticle_x) * final_mult
        oy = (oy + ch.reticle_y) * final_mult
        if math.abs(ox) < 1e-3 and math.abs(oy) < 1e-3 then return end

        local curp = get_vec(layout, "get_Position")
        if not curp then return end
        local a; pcall(function() a = tostring(layout:get_address()) end)
        local st = _ret_state[a]
        local nx, ny
        if st and st.last_set then
            if math.abs(curp.x - st.last_set.x) < 1e-3 and math.abs(curp.y - st.last_set.y) < 1e-3 then
                nx = curp.x - st.prev_ox + ox
                ny = curp.y - st.prev_oy + oy
            else
                nx = curp.x + ox
                ny = curp.y + oy
            end
        else
            nx = curp.x + ox
            ny = curp.y + oy
        end
        pcall(function() layout:call("set_Position", Vector3f.new(nx, ny, curp.z)) end)
        _ret_state[a] = { last_set = { x = nx, y = ny }, prev_ox = ox, prev_oy = oy }
    end)
    return true
end)

------------------------------------------------------
-- 注入点
------------------------------------------------------
re.on_pre_application_entry("LockScene", function()
    if not is_gameplay() then return end
    pcall(apply_offset)
end)

re.on_application_entry("LateUpdateBehavior", function()
    -- 骨骼偏移不受 gameplay 限制，暂停/背包时也要维持骨骼位置，防止肩膀弹飞
    if not is_first_person() then return end
    pcall(apply_clavicle_offset)
end)

------------------------------------------------------
-- UI
------------------------------------------------------
local function draw_body()
    local active = get_active_char()
    local gameplay = is_gameplay()
    local fps = is_first_person()
    imgui.text(string.format("Active: %s | %s | %s",
        active or "unknown",
        gameplay and "GAMEPLAY" or "CG/MENU(skip)",
        fps and "FPS" or "TPS"))

    local c1, v1 = imgui.checkbox("Enable", cfg.enabled)
    if c1 then cfg.enabled = v1 end

    imgui.text("-- Scope pause (狙击镜) --")
    local sp_c, sp_v = imgui.checkbox("Pause offsets while sniper scope aiming (TPS)", cfg.pause_on_scope)
    if sp_c then cfg.pause_on_scope = sp_v end
    if is_scope_mode() then
        imgui.same_line(); imgui.text_colored("(scope active)", 0xFF00FF66)
    end

    imgui.separator()
    imgui.text("Edit character:")
    if imgui.button(cfg.edit_char == "leon" and "[* Leon *]" or " Leon ") then cfg.edit_char = "leon" end
    imgui.same_line()
    if imgui.button(cfg.edit_char == "grace" and "[* Grace *]" or " Grace ") then cfg.edit_char = "grace" end
    if active == cfg.edit_char then imgui.text_colored("(active)", 0xFF00FF66) end

    local ch = chars[cfg.edit_char]

    imgui.text("-- Camera offset --")
    if imgui.button(ch.space == "local" and "[* Local *]" or " Local ") then ch.space = "local" end
    imgui.same_line()
    if imgui.button(ch.space == "world" and "[* World *]" or " World ") then ch.space = "world" end
    local dx, vx = imgui.slider_float("Cam X##" .. cfg.edit_char, ch.offset_x, -3, 3, "%.3f")
    if dx then ch.offset_x = vx end
    local dy, vy = imgui.slider_float("Cam Y##" .. cfg.edit_char, ch.offset_y, -3, 3, "%.3f")
    if dy then ch.offset_y = vy end
    local dz, vz = imgui.slider_float("Cam Z##" .. cfg.edit_char, ch.offset_z, -3, 3, "%.3f")
    if dz then ch.offset_z = vz end

    imgui.text("-- FPS clavicle offset (第一人称肩膀) --")
    local cl, vl = imgui.checkbox("Link to camera (肩膀跟随相机)##" .. cfg.edit_char, ch.clav_link)
    if cl then ch.clav_link = vl end
    if not ch.clav_link then
        local cx2, vx2 = imgui.slider_float("Clav X##" .. cfg.edit_char, ch.clav_x, -3, 3, "%.3f")
        if cx2 then ch.clav_x = vx2 end
        local cy2, vy2 = imgui.slider_float("Clav Y##" .. cfg.edit_char, ch.clav_y, -3, 3, "%.3f")
        if cy2 then ch.clav_y = vy2 end
        local cz2, vz2 = imgui.slider_float("Clav Z##" .. cfg.edit_char, ch.clav_z, -3, 3, "%.3f")
        if cz2 then ch.clav_z = vz2 end
    end

    imgui.text("-- Prompt offset fix (交互提示像素补偿) --")
    local pe, ve = imgui.checkbox("Enable prompt fix##" .. cfg.edit_char, ch.prompt)
    if pe then ch.prompt = ve end
    local lk, vl = imgui.checkbox("Auto-link to camera##" .. cfg.edit_char, ch.prompt_link)
    if lk then ch.prompt_link = vl end
    if ch.prompt_link then
        local fps_dbg = is_first_person()
        local apx, apy = compute_auto_px(ch)
        imgui.text(string.format("  %s | z=%.4f (1-z)=%.4f | eff: (%.0f, %.0f) px",
            fps_dbg and "FPS" or "TPS", _depth.z or -999, _depth.z and (1-_depth.z) or 0, apx, apy))
    end
    -- if ch.prompt_link then
    --     local fps2 = is_first_person()
    --     local mul2 = fps2 and 2.0 or 1.0
    --     local apx, apy, zf = compute_auto_px(ch, mul2)
    --     imgui.text(string.format("  [v3.2] %s | targets: %d | clamp=%.3f", fps2 and "FPS" or "TPS", #_prompt_targets, 0.006))
    --     imgui.text(string.format("  z=%.4f (1-z)=%.4f | effective: (%.0f, %.0f) px", _depth.z or -999, zf or 0, apx, apy))
    --     -- 每个 target 的独立 z (调试用)
    --     local i = 0
    --     for _, c in ipairs(_prompt_targets) do
    --         local ca; pcall(function() ca = tostring(c:get_address()) end)
    --         local tz = _target_z[ca]
    --         i = i + 1
    --         imgui.text(string.format("  [%d] z=%s", i, tz and string.format("%.4f", tz) or "nil"))
    --     end
    --     local csc, vsc = imgui.slider_float("补偿强度 (调到对齐)##ps", cfg.prompt_scale, 1000, 60000, "%.0f")
    --     if csc then cfg.prompt_scale = vsc end
    --     if not (_depth.z and _depth.z > -1 and _depth.z < 1) then imgui.text_colored("  (no z -> 不补偿, 正常)", 0xFF888888) end
    --     imgui.separator()
    --     local stc, stv = imgui.checkbox("Stabilize (lock primary, overlap others)##st", cfg.prompt_stabilize)
    --     if stc then cfg.prompt_stabilize = stv end
    --     if imgui.button("Record z (10s)##zlog") then
    --         _z_log = {}
    --         _z_log_start = os.clock()
    --     end
    --     if _z_log then
    --         imgui.text(string.format("  recording... %.1fs / %.0fs", os.clock() - _z_log_start, Z_LOG_DURATION))
    --     else
    --         imgui.text("  dump: reframework/data/CamDriverFind/z_dump.json")
    --     end
    -- end
    -- local px2, vx2 = imgui.slider_float("Prompt X##" .. cfg.edit_char, ch.prompt_x, -500, 500, "%.0f")
    -- if px2 then ch.prompt_x = vx2 end
    -- local py2, vy2 = imgui.slider_float("Prompt Y##" .. cfg.edit_char, ch.prompt_y, -500, 500, "%.0f")
    -- if py2 then ch.prompt_y = vy2 end

    -- 阻挡准星 (Gui_ui2022): 与交互提示共用 prompt 开关/联动/z-补偿公式, 只是 z 独立取自弹着点深度
    if ch.prompt then
        imgui.text("  reticle (阻挡准星): " .. (ch.reticle and "on" or "off"))
        imgui.same_line()
        if imgui.button(ch.reticle and "[* 补偿阻挡准星 *]" or " 补偿阻挡准星 ") then ch.reticle = not ch.reticle end
        imgui.text(string.format("  reticle z=%s (nil=不在墙上/不补偿)", _ret_z and string.format("%.4f", _ret_z) or "nil"))
        local rg, vrg = imgui.slider_float("阻挡准星补偿强度##rg", cfg.reticle_gain, 0.5, 4.0, "%.2f")
        if rg then cfg.reticle_gain = vrg end
        local rx2, vrx2 = imgui.slider_float("Reticle X##" .. cfg.edit_char, ch.reticle_x, -500, 500, "%.0f")
        if rx2 then ch.reticle_x = vrx2 end
        local ry2, vry2 = imgui.slider_float("Reticle Y##" .. cfg.edit_char, ch.reticle_y, -500, 500, "%.0f")
        if ry2 then ch.reticle_y = vry2 end
    end

    imgui.separator()
    local cs, vs = imgui.checkbox("Smooth", cfg.smooth)
    if cs then cfg.smooth = vs end
    if cfg.smooth then
        local sp, vp = imgui.slider_float("Smooth speed", cfg.smooth_speed, 1, 40, "%.1f")
        if sp then cfg.smooth_speed = vp end
    end

    imgui.separator()
    if imgui.button("Save this char") then
        save_char(cfg.edit_char)
    end
    imgui.same_line()
    if imgui.button("Zero this char") then
        ch.offset_x = 0; ch.offset_y = 0; ch.offset_z = 0
        ch.clav_x = 0; ch.clav_y = 0; ch.clav_z = 0
        ch.prompt_x = 0; ch.prompt_y = 0
        ch.reticle_x = 0; ch.reticle_y = 0
    end
    imgui.same_line()
    if imgui.button("Copy to other char") then
        local other = (cfg.edit_char == "leon") and "grace" or "leon"
        chars[other].space = ch.space
        chars[other].offset_x = ch.offset_x; chars[other].offset_y = ch.offset_y; chars[other].offset_z = ch.offset_z
        chars[other].clav_link = ch.clav_link
        chars[other].clav_x = ch.clav_x; chars[other].clav_y = ch.clav_y; chars[other].clav_z = ch.clav_z
        chars[other].prompt = ch.prompt
        chars[other].prompt_x = ch.prompt_x; chars[other].prompt_y = ch.prompt_y
        chars[other].prompt_ref_x = ch.prompt_ref_x; chars[other].prompt_ref_y = ch.prompt_ref_y
        chars[other].prompt_link = ch.prompt_link
        chars[other].reticle = ch.reticle
        chars[other].reticle_x = ch.reticle_x; chars[other].reticle_y = ch.reticle_y
        chars[other].reticle_link = ch.reticle_link
    end
    imgui.same_line()
    if imgui.button("Reload this char") then load_char(cfg.edit_char) end

    imgui.separator()
    imgui.text(string.format("cur %s: (%.3f, %.3f, %.3f)", cfg.edit_char, cur[cfg.edit_char].x, cur[cfg.edit_char].y, cur[cfg.edit_char].z))
    imgui.text(string.format("prompt targets: %d", #_prompt_targets))
    if _prompt_err then imgui.text_colored("prompt err: " .. _prompt_err, 0xFF0000FF) end
end

re.on_draw_ui(function()
    update_screen()
    if not imgui.collapsing_header("Camera Offset") then return end
    local ok, err = pcall(draw_body)
    if not ok then
        imgui.text_colored("UI ERROR: " .. tostring(err), 0xFF0000FF)
    end
end)

log.info("[Camera Offset v5.2] Loaded. (+reticle fix Gui_ui2022 via _LayoutControl, shares prompt z-scale/fps_mul/scope pause)")
