local mod = SMODS.current_mod
local duel = { lives = 9, classic = true, status = "" }
mod.duel = duel
duel.worker = assert(SMODS.NFS.read(mod.path .. "relay.lua"))
local Link = assert(SMODS.load_file("link.lua", mod.id))(duel)
assert(SMODS.load_file("board.lua", mod.id))(duel)
assert(SMODS.load_file("seat.lua", mod.id))(duel)
local Web = assert(SMODS.load_file("web.lua", mod.id))(duel)
-- The private code path has its own transport and no public account login.
local auto_open = false
for _, value in pairs(arg or {}) do
    if value == "duelpc" then
        duel.desktop = true
        auto_open = true
        MPAPI.connect = function() end
        -- This panel only reports the unrelated public account connection.
        MPAPI.account_button.as_uibox = function() end
    end
end
if duel.seat then
    local ok, warm = pcall(Web.start)
    if ok then duel.warm = warm end
end

local function tr(ru, en)
    return G.SETTINGS.language == "ru" and ru or en
end

local function line(text, size, color)
    return { n = G.UIT.R, config = { align = "cm", padding = 0.06 }, nodes = {
        { n = G.UIT.T, config = { text = text, scale = size, colour = color or G.C.WHITE, shadow = true } },
    } }
end

duel.tr = tr
assert(SMODS.load_file("options.lua", mod.id))(duel, Link)

local function lives_picker(count)
    local values = {}
    for i = 1, 16 do values[i] = tostring(i) end
    return { n = G.UIT.R, config = { align = "cm" }, nodes = {
        { n = G.UIT.C, config = { align = "cm", padding = 0.04 }, nodes = {
            line(tr("Очков до победы", "Points to win"), 0.32),
            Link:option_cycle("duel_lives", values, count, G.C.RED),
        } },
    } }
end

function Link:life_controls()
    local lives = PVP.LOBBY.config.starting_lives
    local control = self.host and lives_picker(lives) or line(tr("До  ", "First to  ") .. lives, 0.5, G.C.GOLD)
    local rows = { control }
    if self.udp and self.host then
        rows[#rows + 1] = UIBox_button({
            button = "duel_copy_link", label = { tr("Копировать ссылку", "Copy link") },
            scale = 0.32, minw = 3.1, minh = 0.49, colour = G.C.BLUE,
        })
    end
    return { n = G.UIT.C, config = { align = "cm", minw = 3.2, padding = 0.06 }, nodes = rows }
end

G.FUNCS.duel_lives = function(e)
    local lobby = MPAPI.get_current_lobby()
    if lobby and (not lobby.duel or not lobby.is_host) then return end
    duel.lives = e.to_key
    if lobby then
        PVP.LOBBY.setting_choices.starting_lives = duel.lives
        PVP.resolve_current_lobby_settings()
        lobby:set_metadata(PVP.pvp_lobby_metadata(PVP._pvp_gamemode))
    end
end

local function stop()
    if duel.web then duel.web:close() duel.web = nil end
    if duel.seat then love.event.quit() end
    if duel.link then duel.link:close() end
    duel.link, duel.opponent, duel.invite = nil, nil, nil
    duel.reset_board()
end

local function menu()
    local buttons = {}
    local function button(key, label, colour)
        buttons[#buttons + 1] = UIBox_button({
            button = key, label = { label }, colour = colour, minw = 4.9,
            minh = 0.9, scale = 0.46, col = true,
        })
    end
    local rows = {
        line(tr("ДУЭЛЬ 1x1", "DUEL 1v1"), 0.82, G.C.GOLD),
        line(tr("Общий сид  /  Открытые руки", "Shared seed  /  Open hands"), 0.4),
    }
    if duel.link then
        if duel.invite then
            button("duel_copy", duel.link.udp and tr("Копировать ссылку", "Copy link") or tr("Копировать код", "Copy invite"), G.C.BLUE)
            if duel.link.udp and duel.link.host and duel.link.lobby then
                rows[#rows + 1] = UIBox_button({ button = "duel_show_lobby",
                    label = { tr("Перейти в лобби", "Open lobby") }, colour = G.C.GREEN,
                    minw = 10.1, minh = 0.85, scale = 0.46 })
            end
        end
        button("duel_cancel", tr("Отменить", "Cancel"), G.C.RED)
    else
        rows[#rows + 1] = lives_picker(duel.lives)
        rows[#rows + 1] = duel.mode_row()
        button("duel_host", tr("Создать (ПК)", "Host (PC)"), G.C.GREEN)
        button("duel_join", tr("Войти (ПК)", "Join (PC)"), G.C.BLUE)
    end
    rows[#rows + 1] = { n = G.UIT.R, config = { align = "cm", padding = 0.12 }, nodes = buttons }
    if not duel.link and duel.desktop then
        rows[#rows + 1] = UIBox_button({ button = "language_selection",
            label = {tr("Язык игры", "Game language") .. "   /   " .. G.LANG.label}, colour = G.C.UI.BACKGROUND_INACTIVE,
            minw = 10.1, minh = 0.63, scale = 0.36 })
    elseif not duel.link then
        rows[#rows + 1] = UIBox_button({ button = "duel_browser",
            label = {tr("Ссылка для браузера", "Browser guest · Create link")}, colour = G.C.UI.BACKGROUND_INACTIVE,
            minw = 10.1, minh = 0.63, scale = 0.36 })
    elseif not duel.link.udp then
        rows[#rows + 1] = line(duel.routes_text or tr("Проверяем связь...", "Checking connections..."), 0.34, G.C.GOLD)
    end
    rows[#rows + 1] = line(duel.status, 0.36, G.C.UI.TEXT_LIGHT)
    G.FUNCS.overlay_menu({ definition = create_UIBox_generic_options({
        back_func = "duel_back", minw = 10.5,
        contents = { { n = G.UIT.C, config = { align = "cm", padding = 0.12 }, nodes = rows } },
    }) })
    duel.overlay = G.OVERLAY_MENU
end
duel.refresh_menu = menu

function duel.route_status(link, count, total)
    duel.routes_text = tr("Доступно серверов  ", "Servers connected  ") .. count .. "/" .. total
    if count == 0 then
        duel.status = tr("Ищем связь. Можно включить VPN.", "Trying all routes. You can switch VPN now.")
    elseif link.host then
        duel.status = tr("Код скопирован. Ждём друга.", "Code copied. Waiting for your friend.")
    else
        duel.status = tr("Ищем ведущего по коду...", "Looking for the host...")
    end
    if duel.overlay == G.OVERLAY_MENU then menu() end
end

local function initial()
    duel.status = tr("Для входа скопируйте код друга", "Copy your friend's code before joining")
    menu()
end

G.FUNCS.duel_open = function()
    local lobby = MPAPI.get_current_lobby()
    if lobby and lobby.duel then
        MPAPI._internal.activate_mod(PVP.id)
    elseif lobby or MPAPI.get_busy_mod() then
        PVP.UI.UTILS.overlay_message(tr("Сначала выйдите из лобби или очереди.", "Leave your lobby or queue first."))
    else
        initial()
    end
end

G.FUNCS.duel_back = function()
    local lobby = duel.link and duel.link.lobby
    stop()
    if lobby then lobby:leave() end
    duel.overlay = nil
    G.FUNCS.exit_overlay_menu()
end

G.FUNCS.duel_cancel = function()
    local lobby = duel.link and duel.link.lobby
    stop()
    if lobby then lobby:leave() end
    initial()
end

function duel.invite_ready(code)
    duel.invite = code
    G.FUNCS.duel_copy()
end

G.FUNCS.duel_show_lobby = function()
    if duel.overlay and duel.overlay == G.OVERLAY_MENU then G.FUNCS.exit_overlay_menu() end
    duel.overlay = nil
end

G.FUNCS.duel_copy_link = function()
    if not duel.invite or not duel.link or not duel.link.udp then return end
    love.system.setClipboardText(duel.invite)
    play_sound("button")
end

G.FUNCS.duel_copy = function()
    love.system.setClipboardText(duel.invite)
    duel.status = duel.link.udp and tr("Ссылка скопирована. Отправьте другу.", "Link copied. Send it to your friend.")
        or tr("Код скопирован. Отправьте другу.", "Invite copied. Send it to your friend.")
    menu()
end

function duel.fail(reason)
    local lobby = duel.link and duel.link.lobby
    stop()
    local errors = {
        network = tr("Нет связи с сервером. Попробуйте ещё раз.", "Relay unavailable. Please retry."),
        timeout = tr("Игрок не отвечает. Создайте новую дуэль.", "Peer timed out. Create a new duel."),
        left = tr("Соперник вышел из дуэли.", "Your opponent left the duel."),
        code = tr("Скопируйте приглашение из дуэли друга.", "Copy your friend's Duel invite first."),
    }
    duel.status = errors[reason] or errors.network
    if lobby then
        lobby:leave()
        if G.STAGE == G.STAGES.RUN then MPAPI.exit_to_menu() end
        G.E_MANAGER:add_event(Event({ trigger = "after", delay = 0.6, no_delete = true,
            func = function() PVP.UI.UTILS.overlay_message(duel.status) return true end }))
    else
        menu()
    end
end

local function begin(create, code)
    if duel.link then return end
    local ok, link = pcall(create, code)
    if not ok then
        sendWarnMessage(tostring(link), "Duel")
        return duel.fail("network")
    end
    if not link then return duel.fail("code") end
    duel.link, duel.routes_text = link, nil
    duel.status = tr("Подключение...", "Connecting...")
    menu()
end

G.FUNCS.duel_host = function() begin(Link.create) end
G.FUNCS.duel_browser = function()
    begin(Link.web_host)
    if duel.link then
        duel.status = tr("Запускаем гостя в фоне...", "Starting guest in background...")
        menu()
    end
end
G.FUNCS.duel_join = function()
    begin(Link.join, (love.system.getClipboardText() or ""):gsub("%s+", ""))
end

function duel.connected(link)
    duel.overlay = nil
    duel.status = ""
    G.FUNCS.exit_overlay_menu()
    PVP.open_duel_lobby(link, duel.lives, duel.classic)
    if link.udp and link.host then
        duel.status = tr("Готовим ссылку...", "Preparing link...")
        menu()
    elseif duel.seat then
        duel.web = duel.warm or Web.start()
        duel.warm = nil
    end
end

function duel.deliver(lobby, event)
    if lobby.duel.udp and lobby.is_host then
        if event.kind == "browser_invite" then
            duel.invite_ready(event.url)
            return
        elseif event.kind == "browser_connected" then
            return G.FUNCS.duel_show_lobby()
        end
    end
    PVP.receive_duel_event(lobby, event)
end

MPAPI.on_lobby_gone(PVP.id, function(lobby)
    if lobby.duel and duel.link == lobby.duel then stop() end
    if lobby.duel and duel.desktop and G.STAGE == G.STAGES.MAIN_MENU then
        G.E_MANAGER:add_event(Event({blockable=false, blocking=false, func=function()
            if not duel.link and MPAPI.get_focused_mod() == PVP.id then
                MPAPI._internal.deactivate_mod()
            end
            return true
        end}))
    end
end)

local original_menu = create_UIBox_main_menu_buttons
function create_UIBox_main_menu_buttons(...)
    local root = original_menu(...)
    local column = root.nodes[1].nodes
    table.insert(column, 1, {
        n = G.UIT.R, config = { align = "cm", padding = 0.13 },
        nodes = { UIBox_button({
            id = "duel_open", button = "duel_open", colour = HEX("008984"), minw = 4.8,
            minh = 0.86, label = { tr("ДУЭЛЬ 1x1", "DUEL 1v1") }, scale = 0.57,
        }) },
    })
    return root
end

local update = Game.update
function Game:update(dt)
    update(self, dt)
    if auto_open and PVP.open_duel_lobby and G.STAGE == G.STAGES.MAIN_MENU and G.MAIN_MENU_UI and not G.OVERLAY_MENU then
        auto_open = false
        G.FUNCS.duel_open()
    end
    if duel.seat and not duel.seat.started and PVP.open_duel_lobby and G.STAGE == G.STAGES.MAIN_MENU and G.MAIN_MENU_UI then
        duel.seat.started = true
        love.audio.setVolume(0)
        love.window.setTitle("Duel - Browser guest")
        if duel.hide_windows then duel.hide_windows() end
        G.F_NO_SAVING = true
        begin(Link.web_guest)
    end
    if duel.link then
        if not duel.link.lobby and G.OVERLAY_MENU ~= duel.overlay then
            stop()
        else
            local ok, reason = pcall(duel.link.update, duel.link)
            if not ok then
                sendWarnMessage(tostring(reason), "Duel")
                duel.fail("network")
            end
            if duel.web then
                local success, err = pcall(duel.web.update, duel.web)
                if not success then
                    sendWarnMessage(tostring(err), "Duel")
                    duel.fail("network")
                end
            end
        end
    end
    duel.update_view()
end

local quit = love.quit
function love.quit(...)
    if quit and quit(...) then return true end
    if duel.link then duel.link:close() end
end
