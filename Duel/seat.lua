-- Local guest controller. All rules, shuffles, purchases and scoring still run
-- in the player's installed game. The browser can only submit the actions below.
local duel = ...
local function read_seat()
    for _, value in pairs(arg or {}) do
        if type(value) == "string" then
            local port, code, first = value:match("^duelseat%-(%d+)%-(%x+)%-([12])$")
            if port and #code == 32 and tonumber(port) <= 65535 then
                return {port = tonumber(port), code = code, first = tonumber(first)}
            end
        end
    end
end
duel.seat = read_seat()

-- Lovely creates its own log window. Only hide windows belonging to this PID.
-- Keep the guest's SDL event loop running so its browser and LAN links stay live.
local function setup_windows()
    if love.system.getOS() ~= "Windows" then return end
    local ffi = require("ffi")
    ffi.cdef[[
        unsigned long __stdcall GetCurrentProcessId(void);
        void* __stdcall FindWindowExA(void*, void*, const char*, const char*);
        unsigned long __stdcall GetWindowThreadProcessId(void*, unsigned long*);
        int __stdcall ShowWindow(void*, int);
        int __stdcall GetWindowTextA(void*, char*, int);
    ]]
    local ui = ffi.load("user32")
    local pid = ffi.C.GetCurrentProcessId()
    local owner, title = ffi.new("unsigned long[1]"), ffi.new("char[256]")
    local function hide()
        local hwnd
        repeat
            hwnd = ui.FindWindowExA(nil, hwnd, nil, nil)
            if hwnd == nil then break end
            ui.GetWindowThreadProcessId(hwnd, owner)
            if owner[0] == pid and ui.GetWindowTextA(hwnd, title, 256) > 0 then
                local name = ffi.string(title)
                if name:match("^Lovely %d") or (duel.seat and (name == "Balatro" or name == "Duel - Browser guest")) then
                    ui.ShowWindow(hwnd, 0)
                end
            end
        until false
    end
    hide()
    duel.hide_windows = hide
end
local ok, err = pcall(setup_windows)
if not ok then sendWarnMessage(tostring(err), "Duel") end

if duel.seat then
    -- This process is exclusively a local seat. No public matchmaking or
    -- account connection is needed. The main game keeps its normal startup.
    MPAPI.connect = function() end
    local splash = Game.splash_screen
    function Game:splash_screen(...)
        local old = G.SETTINGS.skip_splash
        G.SETTINGS.skip_splash = "Yes"
        splash(self, ...)
        G.SETTINGS.skip_splash = old
    end
end

function duel.launch_seat(port, code)
    local ffi = require("ffi")
    ffi.cdef[[
        int __stdcall MultiByteToWideChar(unsigned int, unsigned long, const char*, int, wchar_t*, int);
        void* __stdcall ShellExecuteW(void*, const wchar_t*, const wchar_t*, const wchar_t*, const wchar_t*, int);
    ]]
    local function wide(s)
        local buf = ffi.new("wchar_t[?]", #s+1)
        assert(ffi.C.MultiByteToWideChar(65001, 0, s, -1, buf, #s+1) > 0)
        return buf
    end
    local folder = love.filesystem.getSourceBaseDirectory():gsub("/", "\\")
    local command = "duelseat-"..tonumber(port).."-"..code.."-"..(duel.first or 1)
    duel.first = duel.first == 2 and 1 or 2
    local handle = ffi.load("shell32").ShellExecuteW(nil, nil, wide(folder.."\\Balatro.exe"), wide(command), wide(folder), 7)
    assert(tonumber(ffi.cast("intptr_t", handle)) > 32, "Cannot open local seat")
end

local locales = {}
local function name(language, set, key)
    if not locales[language] then
        local chunk = love.filesystem.load("localization/"..language..".lua")
        locales[language] = chunk and chunk().descriptions or {}
    end
    local entry = (locales[language][set] or {})[key]
    local text = entry and entry.name
    if type(text) == "table" then text = table.concat(text, " ") end
    if type(text) == "string" then return (text:gsub("{[^}]*}", "")) end
end

local ids = setmetatable({}, {__mode="k"})
local last_id = 0
local function identify(card)
    if not ids[card] then last_id = last_id + 1 ids[card] = last_id end
    return ids[card]
end

duel.identify = identify
function duel.describe_card(out, card)
    local base, ability = card.base or {}, card.ability or {}
    out.id, out.sell = identify(card), card.sell_cost
    out.rank, out.suit = base.value, base.suit
    out.edition, out.seal = card.edition and card.edition.type, card.seal
    out.set = ability.set
    if out.key and out.key ~= "c_base" then
        local set = out.set == "Booster" and "Other" or out.set
        out.en = name("en-us", set, out.key) or ability.name
        out.ru = name("ru", set, out.key) or out.en
    end
end

function duel.describe_board(b)
    local game = G.GAME
    b.target = game.blind and number_format(game.blind.chips or 0)
    b.reroll = game.current_round.reroll_cost
    b.deck = G.deck and #G.deck.cards
    b.limit = G.hand and G.hand.config.highlighted_limit or 5
    if b.phase == "select" then
        b.blind = game.round_resets.blind_choices[game.blind_on_deck]
        b.pvp = b.blind == "bl_mp_nemesis" or not not (game.round_resets.pvp_blind_choices or {})[game.blind_on_deck]
        b.ready = PVP.GAME.ready_blind
    end
    b.en, b.ru = name("en-us", "Blind", b.blind), name("ru", "Blind", b.blind)
end

local function selection()
    if not G.blind_select or not G.blind_select_opts then return end
    local panel = MPAPI.playback.current_blind_panel()
    return panel and panel:get_UIE_by_ID("select_blind_button"), panel
end

function duel.web_state()
    if G.STAGE ~= G.STAGES.RUN then
        local lobby = MPAPI.get_current_lobby()
        return {phase = "lobby", lives=PVP.LOBBY.config.starting_lives,
            classic=PVP.LOBBY.config.gamemode == PVP.DUEL_CLASSIC,
            differentSeeds=PVP.LOBBY.config.different_seeds == true,
            ready=lobby and PVP.lobby.ready:is_ready("guest") or false,
            enabled=not not (lobby and PVP.lobby.buttons_initialized)}
    end
    local b = duel.snapshot()
    if PVP.GAME.result_handled then
        b.phase = "over"
        b.won = PVP.GAME.lives > 0
        b.enabled = false
        return b
    end
    local s = G.STATES
    if G.STATE == s.SELECTING_HAND then
        b.enabled = #b.hand > 0
    elseif b.phase == "select" then
        local button, panel = selection()
        b.enabled = not not (button and button.config.button)
        b.skip = not b.pvp and G.GAME.blind_on_deck ~= "Boss" and panel and panel:get_UIE_by_ID("tag_container") ~= nil
    elseif b.phase == "reward" then
        b.enabled = MPAPI.playback.find_cash_out_button() ~= nil
    elseif b.phase == "shop" then
        b.enabled = not not (G.shop and G.shop_jokers and G.shop_booster)
    elseif b.phase == "pack" then
        b.enabled = #b.action > 0
    end
    if G.CONTROLLER.locked or G.OVERLAY_MENU or (G.GAME.STOP_USE or 0) > 0 then b.enabled = false end
    return b
end

local function lookup(area, id)
    for i, c in ipairs(area and area.cards or {}) do
        if identify(c) == id then return c, i end
    end
end
local function click(check, fn, card)
    local e = {config={ref_table=card}}
    G.FUNCS[check](e)
    if not e.config.button then return false end
    if fn == "buy_from_shop" then e.config.id = MPAPI.playback.buy_button_id(card) end
    return G.FUNCS[fn](e) ~= false
end

local function highlight(ids)
    if type(ids) ~= "table" or #ids > G.hand.config.highlighted_limit then return false end
    local cards = {}
    for i, id in ipairs(ids) do
        cards[i] = lookup(G.hand, id)
        if not cards[i] then return false end
    end
    G.hand:unhighlight_all()
    for _, c in ipairs(cards) do
        if not c.highlighted then G.hand:add_to_highlighted(c, true) end
    end
    return #G.hand.highlighted == #cards
end

function duel.web_action(a, b)
    if not b.enabled or a.phase ~= b.phase then return false end
    local op, phase, f = a.op, b.phase, G.FUNCS
    if phase == "lobby" then
        if op ~= "ready" then return false end
        f.mp_pvp_toggle_ready()
    elseif phase == "select" and (op == "select" or op == "skip") then
        local button, panel = selection()
        if not button then return false end
        if op == "skip" and b.skip then f.skip_blind({UIBox=panel,config={}})
        elseif op == "select" and button.config.button == "mp_toggle_ready" then f.mp_toggle_ready(button)
        elseif op == "select" and not b.pvp and button.config.button == "select_blind" then f.select_blind(button)
        else return false end
    elseif phase == "play" and (op == "play" or op == "discard") then
        if not highlight(a.cards) or #G.hand.highlighted == 0 then return false end
        if op == "play" then return click("can_play", "play_cards_from_highlighted") end
        return click("can_discard", "discard_cards_from_highlighted")
    elseif phase == "play" and op == "rank" then f.sort_hand_value()
    elseif phase == "play" and op == "suit" then f.sort_hand_suit()
    elseif phase == "reward" and op == "cash" then
        f.cash_out(MPAPI.playback.find_cash_out_button())
    elseif phase == "shop" and op == "next" then f.toggle_shop({config={}})
    elseif phase == "shop" and op == "reroll" then return click("can_reroll", "reroll_shop")
    elseif phase == "shop" and op == "buy" then
        local c = lookup(G.shop_jokers,a.id) or lookup(G.shop_vouchers,a.id) or lookup(G.shop_booster,a.id)
        if not c then return false end
        if c.area == G.shop_vouchers then return click("can_redeem","use_card",c) end
        if c.area == G.shop_booster then return click("can_open","use_card",c) end
        return click("can_buy","buy_from_shop",c)
    elseif phase == "pack" and op == "pass" then return click("can_skip_booster","skip_booster")
    elseif phase == "pack" and op == "pick" then
        local c = lookup(G.pack_cards,a.id)
        if not c then return false end
        if c.ability.consumeable and not c:check_use() then
            if not highlight(a.cards) then return false end
            return click("can_use_consumeable","use_card",c)
        end
        return click("can_select_from_booster","use_card",c)
    elseif op == "use" then
        local c = lookup(G.consumeables, a.id)
        if not c or not highlight(a.cards) then return false end
        return click("can_use_consumeable","use_card",c)
    elseif op == "sell" then
        local c = lookup(G.jokers,a.id) or lookup(G.consumeables,a.id)
        return c and click("can_sell_card","sell_card",c) or false
    elseif op == "left" or op == "right" then
        local c, i = lookup(G.jokers,a.id)
        if not c then c,i = lookup(G.hand,a.id) end
        if not c or c.pinned then return false end
        local list, j = c.area.cards, i + (op == "left" and -1 or 1)
        if not list[j] or list[j].pinned then return false end
        list[i],list[j] = list[j],list[i]
        c.area:align_cards()
    else return false end
    return true
end
