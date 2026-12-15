
-- ============================================================================
-- Dual Wield Left Gun Ammo HUD (RE9) - Enhanced with [D] Keycap Badge
-- ============================================================================

local FONTS = {
    { name = "Arial Narrow Bold (神似原版/推荐)", file = "Arial-Narrow-Bold.ttf" },
    { name = "Arial Narrow (原版偏细)",           file = "Arial-Narrow.ttf" },
    { name = "Agency FB Bold (现代硬朗)",        file = "AgencyFB-Bold.ttf" },
    { name = "Segoe UI Bold (现代黑体)",         file = "SegoeUI-Bold.ttf" },
    { name = "Impact (粗壮力量感)",              file = "Impact.ttf" },
    { name = "Consolas Bold (战斗终端等宽)",      file = "Consolas-Bold.ttf" },
    { name = "NotoSans SC Bold (思源黑体加粗)",    file = "NotoSansSC-Bold.otf" },
    { name = "NotoSans JP (日文原装黑体)",       file = "NotoSansJP-Regular.otf" }
}

local cfg = {
    enabled = true,
    sync_native_ui = true,
    always_show_preview = false,
    unlock_drag = false,
    offset_x = -93.0,
    offset_y = -251.0,
    font_size = 34.0,
    font_index = 2,
    fade_in_speed = 4.0,              -- 显示时的淡入速度 (数值越小越柔和丝滑)
    fade_speed    = 12.0,              -- 隐藏时的淡出速度
    enable_shadow = true,
    shadow_offset = 2.0,
    shadow_alpha = 0.95,
    enable_subtext = true,
    subtext_content = "",
    subtext_use_small_font = false,
    -- Colors use 0-255 integers (no conversion needed)
    col_full  = { r = 160, g = 230, b = 170 }, -- Full ammo: mint green
    col_mid   = { r = 255, g = 255, b = 255 }, -- Mid ammo:  pure white
    col_empty = { r = 242, g =  64, b =  76 }, -- Empty:     warning red

    -- ==========================================
    -- [D] Badge Settings (独立方框徽章设置)
    -- ==========================================
    enable_badge       = true,             -- 是否显示方框徽章 (true / false)
    badge_text         = "D",              -- 框内文字 (可改成 D / L / R 等)
    badge_x            = -138.0,           -- 徽章独立位置 X 轴 (可拖拽或在菜单调节)
    badge_y            = -157.0,           -- 徽章独立位置 Y 轴 (可拖拽或在菜单调节)
    badge_size         = 35.0,             -- 方框尺寸 (默认正方形 38x38)
    badge_round        = 5.1,              -- 方框圆角 (0 为硬直角，越大越圆润)
    badge_border_thick = 2.3,              -- 边框线条粗细 (1.0~5.0 像素)
    badge_bg_alpha     = 0.2,             -- 内部深色底透明度 (0.0 为完全镂空透明底)
    badge_match_ammo   = false,             -- 边框与文字颜色是否跟随弹药状态 (满弹绿/正常白/空仓红)
    badge_col          = { r = 220, g = 220, b = 220 }, -- 若不跟随弹药时的固定 RGB 颜色
}

local _last_shot_time = 0

local _last_active_time = 0

local _prev_total_ammo = nil

local _log_lines = {}

local _log_t = 0

local _start_t = os.clock()

local LOG_PATH = "reframework/data/hud_diag.log"
local ENABLE_DIAG_DISK_LOG = false

local function append_log(line)
    if not ENABLE_DIAG_DISK_LOG then return end
    _log_lines[#_log_lines + 1] = line
    if #_log_lines > 3000 then table.remove(_log_lines, 1) end
end

local function flush_log()
    if not ENABLE_DIAG_DISK_LOG then return end
    pcall(function()
        local f = io.open(LOG_PATH, "w")
        if f then
            for _, v in ipairs(_log_lines) do f:write(v .. "\n") end
            f:close()
        end
    end)
end

local _diag = {

    is_dw_active = false,

    aiming_active = false,

    shot_guard_active = false,

    hold_timer_active = false,

    final_visible = false,

    target_alpha = 0.0,

    current_alpha = 0.0,

    win_rendered = false,

    last_rendered_text = "",

}

-- (execFire hook + gui-element scanner removed for performance: the hook was
-- redundant with DualWield.lua's own execFire hook and only fed the disabled
-- diag log; the scanner registered a per-gui-element Lua callback that fired
-- every frame even though _scan_active was constantly false.)

local function get_dw_info()

    if _G.DualWieldGetHUDInfo then

        local ok, t = pcall(_G.DualWieldGetHUDInfo)

        if ok and type(t) == "table" then return t end

    end

    return nil

end

local function check_player_aiming(dw_info)

    if dw_info and dw_info.aiming == true then return true end

    local is_aiming = false

    pcall(function()

        local sm = sdk.get_native_singleton("via.SceneManager")

        if not sm then return end

        local scn = sdk.call_native_func(sm, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")

        if not scn then return end

        local pgo = scn:call("findGameObject(System.String)", "Player")

        if not pgo then return end

        local cps = pgo:call("getComponent(System.Type)", sdk.typeof("app.PlayerCameraPositionSetting"))

        if cps then

            local v = cps:get_field("_IsHold")

            if v == true then is_aiming = true end

        end

    end)

    return is_aiming

end

-- ============================================================================
-- 100% Native Weapon Condition UI Mirror (直接读取游戏原生弹药UI的显示状态)
-- ============================================================================
local _native_ui_cached = false
local _native_ui_t = 0
local function is_native_ammo_ui_active()
    -- throttled probe: singleton+bridge walk every frame was wasteful, and a
    -- 0.1s lag is invisible under the 0.25s fade-in
    local now = os.clock()
    if now - _native_ui_t < 0.1 then return _native_ui_cached end
    _native_ui_t = now
    local is_active = false
    pcall(function()
        local gm = sdk.get_managed_singleton("app.GuiManager")
        if not gm then return end
        local bridge = gm:call("get_WeaponCondition")
        if not bridge then return end

        -- 1. Direct active status from engine bridge
        if bridge:call("get_Active") == true then
            is_active = true
            return
        end

        -- 2. Check UnitList size in ViewController
        local ctrl = bridge:call("get_ViewController")
        if ctrl then
            local uc = ctrl:get_field("_UnitController")
            if uc then
                local ul = uc:get_field("_UnitList")
                if ul and (ul:get_field("_size") or 0) > 0 then
                    is_active = true
                    return
                end
            end
        end
    end)
    _native_ui_cached = is_active
    return is_active
end

local _HUD_PAUSE_GETTERS = { "get_PauseMenu", "get_Inventory", "get_Map", "get_ItemBox" }
local _hud_pause_cached = false
local _hud_pause_t = 0
local function is_pause_menu_open()
    -- throttled to 0.2s: 4 getter probes per frame were wasted in the common
    -- (not paused) case; a fifth of a second of HUD linger on pause-open is
    -- imperceptible
    local now = os.clock()
    if now - _hud_pause_t < 0.2 then return _hud_pause_cached end
    _hud_pause_t = now
    local result = false
    local gui_mgr = sdk.get_managed_singleton("app.GuiManager") or sdk.get_managed_singleton(sdk.game_namespace("GuiManager"))
    if gui_mgr then
        for _, getter in ipairs(_HUD_PAUSE_GETTERS) do
            local menu = nil
            pcall(function() menu = gui_mgr:call(getter) end)
            if not menu then
                pcall(function() menu = gui_mgr:get_field("<" .. getter:sub(5) .. ">k__BackingField") end)
            end
            if menu then
                local active = false
                pcall(function() active = menu:call("get_Active") end)
                if active then
                    result = true
                    break
                end
            end
        end
    end
    _hud_pause_cached = result
    return result
end

local function evaluate_native_ui_visible(dw_info)
    if is_pause_menu_open() then
        _diag.final_visible = false
        return false
    end

    if not cfg.sync_native_ui then
        _diag.final_visible = true
        return true
    end

    -- 纯看原版UI的显示与不显示，不依赖瞄准或开枪计时器
    local native_showing = is_native_ammo_ui_active()
    _diag.draw_callback_active = native_showing
    _diag.final_visible = native_showing
    return native_showing
end

local _screen = { w = 1920, h = 1080 }

local function update_screen_size()

    pcall(function()

        local io = imgui.get_io()

        if io and io.DisplaySize then

            if io.DisplaySize.x > 100 then _screen.w = io.DisplaySize.x end

            if io.DisplaySize.y > 100 then _screen.h = io.DisplaySize.y end

        end

    end)

end

local font_cache = {}

local active_font = nil

local active_font_info = "Default"

local last_font_key = ""

local function ensure_font()

    local item = FONTS[cfg.font_index] or FONTS[1]

    local target_file = item.file

    local target_size = math.max(12, math.floor(cfg.font_size))

    local key = string.format("%s_%d", target_file, target_size)

    if key == last_font_key and active_font then return active_font end

    if font_cache[key] then

        active_font = font_cache[key]; active_font_info = item.name; last_font_key = key

        return active_font

    end

    if imgui.load_font then

        local ok, f = pcall(imgui.load_font, target_file, target_size)

        if ok and f then

            font_cache[key] = f; active_font = f; active_font_info = item.name; last_font_key = key

            return active_font

        end

    end

    active_font = nil; active_font_info = "Default"; last_font_key = key

    return nil

end

local function to_color_u32(c, alpha_mult)

    -- Color values are 0-255 integers; alpha_mult is still 0.0-1.0 float

    local r = math.max(0, math.min(255, math.floor(c.r or 255)))

    local g = math.max(0, math.min(255, math.floor(c.g or 255)))

    local b = math.max(0, math.min(255, math.floor(c.b or 255)))

    local a = math.max(0, math.min(255, math.floor((alpha_mult or 1.0) * 255 + 0.5)))

    return (a << 24) | (b << 16) | (g << 8) | r

end

local current_alpha = 0.0

local last_frame_time = os.clock()

local function draw_rounded_box(bx, by, bw, bh, rnd, thick, border_col, bg_col, bg_alpha)
    if not draw or not draw.filled_rect then return end

    rnd = math.max(0.0, math.min(rnd or 0.0, math.min(bw, bh) * 0.45))
    thick = math.max(1.0, math.floor((thick or 2.0) + 0.5))
    local r = math.floor(rnd + 0.5)

    -- 1. Background Fill
    if bg_alpha > 0.01 and bg_col then
        if r <= 1 then
            draw.filled_rect(bx, by, bw, bh, bg_col)
        else
            draw.filled_rect(bx + r, by, bw - r * 2, bh, bg_col)
            draw.filled_rect(bx, by + r, r, bh - r * 2, bg_col)
            draw.filled_rect(bx + bw - r, by + r, r, bh - r * 2, bg_col)
            local r2 = r * r
            for dy = 0, r - 1 do
                local rem = r - dy
                local dx_start = r - math.floor(math.sqrt(math.max(0, r2 - rem * rem)))
                local span = r - dx_start
                if span > 0 then
                    draw.filled_rect(bx + dx_start, by + dy, span, 1, bg_col)
                    draw.filled_rect(bx + bw - r, by + dy, span, 1, bg_col)
                    draw.filled_rect(bx + dx_start, by + bh - 1 - dy, span, 1, bg_col)
                    draw.filled_rect(bx + bw - r, by + bh - 1 - dy, span, 1, bg_col)
                end
            end
        end
    end

    -- 2. 4 Border Sides + 4 Rounded Corners (100% closed, zero gaps)
    if thick > 0 and border_col then
        if r <= 1 then
            draw.filled_rect(bx, by, bw, thick, border_col)
            draw.filled_rect(bx, by + bh - thick, bw, thick, border_col)
            draw.filled_rect(bx, by + thick, thick, bh - thick * 2, border_col)
            draw.filled_rect(bx + bw - thick, by + thick, thick, bh - thick * 2, border_col)
        else
            local straight_w = bw - r * 2
            local straight_h = bh - r * 2
            if straight_w > 0 then
                draw.filled_rect(bx + r, by, straight_w, thick, border_col)
                draw.filled_rect(bx + r, by + bh - thick, straight_w, thick, border_col)
            end
            if straight_h > 0 then
                draw.filled_rect(bx, by + r, thick, straight_h, border_col)
                draw.filled_rect(bx + bw - thick, by + r, thick, straight_h, border_col)
            end
            local r_in2 = math.max(0, r - thick)^2
            local r_out2 = r * r
            -- span-based corner fill: one rect per row instead of per-pixel
            -- 1x1 rects (~6x fewer draw calls for typical corner radii)
            for dy = 0, r do
                local rem2 = (r - dy) * (r - dy)
                local dx_min = r - math.floor(math.sqrt(math.max(0, r_out2 - rem2)))
                local dx_max = r
                if r_in2 > rem2 then
                    dx_max = r - math.ceil(math.sqrt(r_in2 - rem2))
                end
                local span = dx_max - dx_min + 1
                if span > 0 then
                    draw.filled_rect(bx + dx_min, by + dy, span, 1, border_col)
                    draw.filled_rect(bx + bw - 1 - dx_max, by + dy, span, 1, border_col)
                    draw.filled_rect(bx + dx_min, by + bh - 1 - dy, span, 1, border_col)
                    draw.filled_rect(bx + bw - 1 - dx_max, by + bh - 1 - dy, span, 1, border_col)
                end
            end
        end
    end
end

re.on_frame(function()

    local now = os.clock()
    
    local dt = now - last_frame_time
    
    last_frame_time = now

    if dt <= 0 or dt > 0.5 then dt = 0.016 end

    update_screen_size()

    if not cfg.enabled then current_alpha = 0.0; return end

    if is_pause_menu_open() then
        current_alpha = 0.0
        _diag.win_rendered = false
        _diag.badge_rendered = false
        return
    end

    local info = get_dw_info()

    local is_dw_active = false

    local cur_left = 0; local cur_right = 0

    if info and type(info) == "table" then

        is_dw_active = (info.active == true)

        cur_left = tonumber(info.left_ammo) or 0

        cur_right = tonumber(info.right_ammo) or 0

    end

    _diag.is_dw_active = is_dw_active

    local total_ammo = cur_left + cur_right

    if _prev_total_ammo ~= nil and is_dw_active then

        if total_ammo ~= _prev_total_ammo then

            _last_shot_time = now; _last_active_time = now

            if ENABLE_DIAG_DISK_LOG then
                append_log(string.format("AMMO_CHANGE t=%.2f old=%d new=%d", now - _start_t, _prev_total_ammo, total_ammo))
            end

        end

    end

    _prev_total_ammo = total_ammo

    local should_show = false

    if cfg.always_show_preview then should_show = true

    elseif is_dw_active then should_show = evaluate_native_ui_visible(info) end

    local target_alpha = should_show and 1.0 or 0.0

    _diag.target_alpha = target_alpha

    local in_spd = cfg.fade_in_speed or 7.0
    local out_spd = cfg.fade_speed or 7.0
    if should_show then
        current_alpha = math.min(1.0, current_alpha + dt * in_spd)
        AnimationX_Num = cfg.offset_x - (1.0 - current_alpha) * 20.0
        AnimationX_D = cfg.badge_x - (1.0 - current_alpha) * 20.0
    else
        current_alpha = math.max(0.0, current_alpha - dt * out_spd)
    end

    _diag.current_alpha = current_alpha

    -- Write log every 0.05s (only if diagnostic disk log enabled)
    if ENABLE_DIAG_DISK_LOG and (now - _log_t) >= 0.05 then

        _log_t = now

        local ago_shot = now - _last_shot_time

        local ago_active = now - _last_active_time

        append_log(string.format(

            "t=%.2f ca=%.3f show=%s aim=%s sg=%.2f hold=%.2f L=%d R=%d dw=%s",

            now - _start_t, current_alpha, tostring(should_show),

            tostring(_diag.aiming_active), ago_shot, ago_active,

            cur_left, cur_right, tostring(is_dw_active)))

        if #_log_lines % 20 == 0 then flush_log() end

    end

    if current_alpha <= 0.005 and not cfg.unlock_drag then _diag.win_rendered = false; return end

    ensure_font()

    local wx = _screen.w + AnimationX_Num

    local wy = _screen.h + cfg.offset_y

    local pos_vec = (Vector2f and Vector2f.new) and Vector2f.new(wx, wy) or nil

    local current_flags = cfg.unlock_drag and (1 | 2 | 64) or 3071

    local left_ammo = cur_left

    local left_max = info and tonumber(info.left_max) or 0

    if cfg.always_show_preview and not is_dw_active then left_ammo = 15; left_max = 15 end

    local base_color = cfg.col_mid

    if left_ammo <= 0 then base_color = cfg.col_empty

    elseif left_max > 0 and left_ammo >= left_max then base_color = cfg.col_full end

    local final_color_u32 = to_color_u32(base_color, current_alpha)

    local text_str = left_ammo <= 0 and "0" or string.format("%d", left_ammo)

    if cfg.unlock_drag then text_str = text_str .. " [drag]" end

    _diag.last_rendered_text = text_str

    if pos_vec then pcall(function() imgui.set_next_window_pos(pos_vec, 1) end) end

    local ok, opened = pcall(function() return imgui.begin_window("##DualWieldLeftHUD", true, current_flags) end)

    if ok and opened then

        _diag.win_rendered = true

        if not cfg.unlock_drag and pos_vec then

            pcall(function() imgui.set_window_pos(pos_vec, 1) end)

        end

        if cfg.unlock_drag then

            pcall(function()

                local cur_p = imgui.get_window_pos()

                if cur_p then cfg.offset_x = cur_p.x - _screen.w; cfg.offset_y = cur_p.y - _screen.h end

            end)

        end

        local pushed_font = false

        if active_font and imgui.push_font then

            pcall(function() imgui.push_font(active_font); pushed_font = true end)

        end

        -- 2. Ammo Number (Shadow + Main text)

        local cp = nil

        if cfg.enable_shadow and imgui.get_cursor_pos and imgui.set_cursor_pos and Vector2f and Vector2f.new then

            pcall(function() cp = imgui.get_cursor_pos() end)

            if cp then

                local sh_col = to_color_u32({ r = 0, g = 0, b = 0, a = cfg.shadow_alpha or 0.95 }, current_alpha)

                local ox = cfg.shadow_offset or 2.0

                pcall(function()

                    imgui.set_cursor_pos(Vector2f.new(cp.x + ox, cp.y + ox))

                    imgui.text_colored(text_str, sh_col)

                    imgui.set_cursor_pos(cp)

                end)

            end

        end

        if imgui.text_colored then imgui.text_colored(text_str, final_color_u32)

        else imgui.text(text_str) end

        if cfg.enable_subtext and cfg.subtext_content and cfg.subtext_content ~= "" then

            if cfg.subtext_use_small_font and pushed_font and imgui.pop_font then

                pcall(imgui.pop_font); pushed_font = false

            end

            local sub_col = to_color_u32({ r = 217, g = 217, b = 217, a = 0.90 }, current_alpha)

            if cfg.enable_shadow and imgui.get_cursor_pos and imgui.set_cursor_pos and Vector2f and Vector2f.new then

                local sub_cp = nil

                pcall(function() sub_cp = imgui.get_cursor_pos() end)

                if sub_cp then

                    local sh_col2 = to_color_u32({ r = 0, g = 0, b = 0, a = cfg.shadow_alpha or 0.95 }, current_alpha)

                    local ox2 = (cfg.shadow_offset or 2.0) * 0.75

                    pcall(function()

                        imgui.set_cursor_pos(Vector2f.new(sub_cp.x + ox2, sub_cp.y + ox2))

                        imgui.text_colored(cfg.subtext_content, sh_col2)

                        imgui.set_cursor_pos(sub_cp)

                    end)

                end

            end

            if imgui.text_colored then imgui.text_colored(cfg.subtext_content, sub_col)

            else imgui.text(cfg.subtext_content) end

        end

        if pushed_font and imgui.pop_font then pcall(imgui.pop_font) end

        pcall(imgui.end_window)

    else

        _diag.win_rendered = false

    end

    -- ========================================================================
    -- ========================================================================
    -- Independent Badge [D] HUD Window (完全独立、四周留足安全边距防截断)
    -- ========================================================================
    if cfg.enable_badge and (current_alpha > 0.005 or cfg.unlock_drag or cfg.always_show_preview) then
        local b_size = cfg.badge_size or 38.0
        local box_w = b_size
        local box_h = b_size
        local margin = 14.0
        local win_w = box_w + margin * 2.0
        local win_h = box_h + margin * 2.0

        local b_wx = _screen.w + (AnimationX_D or -150.0)
        local b_wy = _screen.h + (cfg.badge_y or -251.0)
        local b_pos_vec = (Vector2f and Vector2f.new) and Vector2f.new(b_wx, b_wy) or nil
        local b_size_vec = (Vector2f and Vector2f.new) and Vector2f.new(win_w, win_h) or nil

        if b_pos_vec then pcall(function() imgui.set_next_window_pos(b_pos_vec, 1) end) end
        if b_size_vec then pcall(function() imgui.set_next_window_size(b_size_vec) end) end

        local b_flags = cfg.unlock_drag and (1 | 2 | 64) or 3071
        local b_ok, b_opened = pcall(function() return imgui.begin_window("##DualWieldBadgeHUD", true, b_flags) end)

        if b_ok and b_opened then
            if not cfg.unlock_drag and b_pos_vec then
                pcall(function() imgui.set_window_pos(b_pos_vec, 1) end)
            end
            if cfg.unlock_drag then
                pcall(function()
                    local b_cur_p = imgui.get_window_pos()
                    if b_cur_p then
                        cfg.badge_x = b_cur_p.x - _screen.w
                        cfg.badge_y = b_cur_p.y - _screen.h
                    end
                end)
            end

            -- Ensure window size is never collapsed by AutoResize
            if imgui.dummy and Vector2f and Vector2f.new then
                pcall(function() imgui.dummy(Vector2f.new(win_w - 4.0, win_h - 4.0)) end)
            end

            local pushed_b_font = false
            if active_font and imgui.push_font then
                pcall(function() imgui.push_font(active_font); pushed_b_font = true end)
            end

            local b_text = cfg.badge_text or "D"
            if cfg.unlock_drag then b_text = b_text .. " [drag]" end

            local col_rgb = cfg.badge_match_ammo and base_color or (cfg.badge_col or { r = 255, g = 255, b = 255 })
            local border_col = to_color_u32(col_rgb, current_alpha)
            local bg_alpha = (cfg.badge_bg_alpha or 0.40) * current_alpha
            local bg_col = to_color_u32({ r = 0, g = 0, b = 0 }, bg_alpha)

            local tw, th = 20.0, 28.0
            if imgui.calc_text_size then
                pcall(function()
                    local ts = imgui.calc_text_size(b_text)
                    if ts then tw = ts.x; th = ts.y end
                end)
            end

            local wp = nil
            if imgui.get_window_pos then pcall(function() wp = imgui.get_window_pos() end) end

            -- Draw complete 4-sided rounded box safely within the window padding
            if wp and draw then
                local bx = wp.x + margin
                local by = wp.y + margin
                pcall(function()
                    draw_rounded_box(bx, by, box_w, box_h, cfg.badge_round or 4.0, cfg.badge_border_thick or 2.0, border_col, bg_col, bg_alpha)
                end)
            end

            -- Perfectly center the letter D inside the box
            if imgui.set_cursor_pos and Vector2f and Vector2f.new then
                local cx = margin + (box_w - tw) * 0.5
                local cy = margin + (box_h - th) * 0.5
                pcall(function() imgui.set_cursor_pos(Vector2f.new(cx, cy)) end)
            end

            if imgui.text_colored then
                imgui.text_colored(b_text, border_col)
            else
                imgui.text(b_text)
            end

            if pushed_b_font and imgui.pop_font then pcall(imgui.pop_font) end
            pcall(imgui.end_window)
        end
    end
end)

local function draw_color_picker(label, col_tbl)

    -- Integer 0-255 sliders per channel; no alpha exposed

    imgui.text(label .. ":")

    local cr, vr = imgui.slider_int(label .. " R##r", col_tbl.r or 255, 0, 255)

    if cr then col_tbl.r = vr end

    imgui.same_line()

    local cg, vg = imgui.slider_int(label .. " G##g", col_tbl.g or 255, 0, 255)

    if cg then col_tbl.g = vg end

    imgui.same_line()

    local cb, vb = imgui.slider_int(label .. " B##b", col_tbl.b or 255, 0, 255)

    if cb then col_tbl.b = vb end

end

-- re.on_draw_ui(function()

--     if not imgui.tree_node("Dual Wield Left Gun HUD (v40_DIAG)") then return end

--     local c1, v1 = imgui.checkbox("Enable", cfg.enabled)

--     if c1 then cfg.enabled = v1 end

--     local csync, vsync = imgui.checkbox("Sync Native UI Visibility", cfg.sync_native_ui)

--     if csync then cfg.sync_native_ui = vsync end

--     local cp2, vp2 = imgui.checkbox("Preview Mode", cfg.always_show_preview)

--     if cp2 then cfg.always_show_preview = vp2 end

--     local cd, vd = imgui.checkbox("Unlock Drag", cfg.unlock_drag)

--     if cd then cfg.unlock_drag = vd end

--     if imgui.button("Save Diag Log Now") then flush_log() end

--     imgui.same_line()

--     imgui.text(string.format("Log entries: %d", #_log_lines))

--     imgui.separator()

--     imgui.text_colored("--- LIVE Diagnostics ---", 0xFF00FFFF)

--     imgui.text(string.format("DW: %s | Alpha: %.3f -> %.1f | Visible: %s",

--         tostring(_diag.is_dw_active), _diag.current_alpha, _diag.target_alpha, tostring(_diag.final_visible)))

--     imgui.text(string.format("Aim: %s | ShotGuard: %s | Hold: %s",

--         tostring(_diag.aiming_active), tostring(_diag.shot_guard_active),

--         tostring(_diag.hold_timer_active)))

--     imgui.text("col_mid alpha: locked at 1.0 (always opaque)")

--     imgui.text(string.format("Text: '%s' | Rendered: %s", _diag.last_rendered_text, tostring(_diag.win_rendered)))

--     imgui.separator()

--     imgui.text_colored("--- Colors (alpha locked to 1.0) ---", 0xFF80FFFF)

--     draw_color_picker("Full Ammo Color", cfg.col_full)

--     draw_color_picker("Mid Ammo Color", cfg.col_mid)

--     draw_color_picker("Empty Color", cfg.col_empty)

--     imgui.separator()

--     imgui.text_colored("--- Font ---", 0xFF80FFFF)

--     local font_names = {}

--     for i, item in ipairs(FONTS) do font_names[i] = item.name end

--     local cf, vf = imgui.combo("Font Preset", cfg.font_index or 1, font_names)

--     if cf then cfg.font_index = vf end

--     if imgui.button("Arial Narrow") then cfg.font_index = 8 end imgui.same_line()

--     if imgui.button("BiauKai") then cfg.font_index = 2 end imgui.same_line()

--     if imgui.button("Impact") then cfg.font_index = 13 end

--     local cs, vs = imgui.slider_float("Font Size", cfg.font_size, 16.0, 100.0, "%.0f")

--     if cs then cfg.font_size = vs end

--     imgui.separator()

--     local cf_in, vf_in = imgui.slider_float("Fade In Speed (渐入速度)", cfg.fade_in_speed or 7.0, 1.0, 30.0, "%.1f")
--     if cf_in then cfg.fade_in_speed = vf_in end

--     local cfs, vfs = imgui.slider_float("Fade Out Speed (淡出速度)", cfg.fade_speed or 7.0, 1.0, 30.0, "%.1f")
--     if cfs then cfg.fade_speed = vfs end
--     local cx, vx = imgui.slider_float("Offset X", cfg.offset_x, -_screen.w, 100.0, "%.0f")

--     if cx then cfg.offset_x = vx end

--     local cy, vy = imgui.slider_float("Offset Y", cfg.offset_y, -_screen.h, 100.0, "%.0f")

--     if cy then cfg.offset_y = vy end

--     imgui.separator()

--     imgui.text_colored("--- Shadow ---", 0xFF80FFFF)

--     local c_sh, v_sh = imgui.checkbox("Enable Shadow", cfg.enable_shadow)

--     if c_sh then cfg.enable_shadow = v_sh end

--     if cfg.enable_shadow then

--         local c_so, v_so = imgui.slider_float("Shadow Offset", cfg.shadow_offset, 0.5, 5.0, "%.1f")

--         if c_so then cfg.shadow_offset = v_so end

--     end

--     imgui.separator()

--     imgui.text_colored("--- Subtext ---", 0xFF80FFFF)

--     local c_sub, v_sub = imgui.checkbox("Enable Subtext", cfg.enable_subtext)

--     if c_sub then cfg.enable_subtext = v_sub end

--     if cfg.enable_subtext then

--         if imgui.input_text then

--             local changed, new_val = imgui.input_text("Content", cfg.subtext_content or "")

--             if changed and new_val then cfg.subtext_content = new_val end

--         end

--         if imgui.button("111") then cfg.subtext_content = "111" end imgui.same_line()

--         if imgui.button("/ 15") then cfg.subtext_content = "/ 15" end imgui.same_line()

--         if imgui.button("Clear") then cfg.subtext_content = "" end

--     end

--     imgui.separator()

--     imgui.text_colored("--- Badge [D] Settings ---", 0xFF80FFFF)

--     local c_bdg, v_bdg = imgui.checkbox("Enable Badge", cfg.enable_badge)
--     if c_bdg then cfg.enable_badge = v_bdg end

--     if cfg.enable_badge then
--         if imgui.input_text then
--             local changed, new_t = imgui.input_text("Badge Text", cfg.badge_text or "D")
--             if changed and new_t then cfg.badge_text = new_t end
--         end

--         local c_bx, v_bx = imgui.slider_float("Badge Pos X", cfg.badge_x or -150.0, -_screen.w, 100.0, "%.0f")
--         if c_bx then cfg.badge_x = v_bx end

--         local c_by, v_by = imgui.slider_float("Badge Pos Y", cfg.badge_y or -251.0, -_screen.h, 100.0, "%.0f")
--         if c_by then cfg.badge_y = v_by end

--         local c_bs, v_bs = imgui.slider_float("Badge Size", cfg.badge_size or 34.0, 10.0, 100.0, "%.0f")
--         if c_bs then cfg.badge_size = v_bs end

--         local c_br, v_br = imgui.slider_float("Corner Round", cfg.badge_round or 4.0, 0.0, 20.0, "%.1f")
--         if c_br then cfg.badge_round = v_br end

--         local c_bth, v_bth = imgui.slider_float("Border Thickness", cfg.badge_border_thick or 1.8, 0.5, 6.0, "%.1f")
--         if c_bth then cfg.badge_border_thick = v_bth end

--         local c_ba, v_ba = imgui.slider_float("BG Box Alpha", cfg.badge_bg_alpha or 0.35, 0.0, 1.0, "%.2f")
--         if c_ba then cfg.badge_bg_alpha = v_ba end

--         local c_bma, v_bma = imgui.checkbox("Badge Match Ammo Color", cfg.badge_match_ammo)
--         if c_bma then cfg.badge_match_ammo = v_bma end

--         if not cfg.badge_match_ammo then
--             draw_color_picker("Badge Custom Color", cfg.badge_col)
--         end
--     end

--     imgui.tree_pop()

-- end)

log.info("[_hud_capture18] perf-optimized build loaded")

