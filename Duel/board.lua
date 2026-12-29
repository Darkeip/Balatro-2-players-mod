local duel = ...
local lg = love.graphics
local scene = assert(SMODS.load_file("scene.lua", SMODS.current_mod.id))()
local split, next_sample, last_full, previous = false, 0, 0, nil
local quads = {}

function duel.reset_board()
    next_sample, last_full, previous = 0, 0, nil
    quads = {}
    scene.reset()
end

-- Sprite references are coordinates in each player's own atlas. Never serialize
-- a Card object, its callbacks, the draw pile, textures or the screen.
local function sprite(child)
    if not (child and child.atlas and child.atlas.name and child.sprite_pos) then return end
    return { child.atlas.name, child.sprite_pos.x, child.sprite_pos.y }
end

local function cards(area, prices)
    local result = {}
    for i, card in ipairs(area and area.cards or {}) do
        if i > 32 then break end
        local children = card.children or {}
        if card.facing == "back" then
            result[i] = { base = sprite(children.back) }
            if duel.link and duel.link.udp then result[i].id = duel.identify(card) end
        else
            result[i] = {
                base = sprite(children.center), face = sprite(children.front),
                extra = sprite(children.floating_sprite), raised = card.highlighted or nil,
                price = prices and card.cost or nil, disabled = card.debuff or nil,
                key = card.config and card.config.center and card.config.center.key,
            }
            if duel.link and duel.link.udp then duel.describe_card(result[i], card) end
        end
    end
    return result
end

local function snapshot()
    local game, state, states = G.GAME, G.STATE, G.STATES
    local round = game.current_round or {}
    local shop = state == states.SHOP
    local pack = G.pack_cards and G.pack_cards.cards and #G.pack_cards.cards > 0
    local phase = shop and "shop" or pack and "pack" or state == states.BLIND_SELECT and "select"
        or state == states.ROUND_EVAL and "reward" or state == states.GAME_OVER and "over" or "play"
    local action = cards(shop and G.shop_jokers or pack and G.pack_cards or G.play, shop)
    if shop then
        for _, area in ipairs({ G.shop_vouchers, G.shop_booster }) do
            for _, card in ipairs(cards(area, true)) do action[#action + 1] = card end
        end
    end
    local blind = game.blind and game.blind.config and game.blind.config.blind
    local board = {
        goal = PVP.LOBBY.config.starting_lives,
        phase = phase, lives = PVP.GAME.lives, cash = game.dollars, ante = game.round_resets.ante,
        hands = round.hands_left, discards = round.discards_left, score = number_format(game.chips or 0),
        blind = blind and blind.key, jokers = cards(G.jokers), items = cards(G.consumeables),
        action = action, hand = cards(G.hand),
    }
    if duel.link and duel.link.udp then duel.describe_board(board) end
    return board
end
duel.snapshot = snapshot

function duel.changed_board(now)
    if not split or now < next_sample or not G.GAME.round_resets then return end
    next_sample = now + 0.2
    local board = snapshot()
    if not duel.link.udp then board.scene = scene.latest() end
    local encoded = MPAPI.json_encode(board)
    if encoded == previous and now - last_full < 3 then return end
    previous, last_full = encoded, now
    return board
end

local resize = love.resize
function love.resize(w, h)
    resize(split and math.floor(w * 2 / 3) or w, h)
end

local press = love.mousepressed
function love.mousepressed(x, ...)
    if split and x >= math.floor(lg.getWidth()*2/3) then return end
    return press(x, ...)
end

function duel.update_view()
    local active = duel.link ~= nil and duel.link.lobby ~= nil and G.STAGE == G.STAGES.RUN
    if split == active then return end
    split = active
    if not split then duel.opponent = nil end
    duel.reset_board()
    love.resize(lg.getDimensions())
end

local function layer(info, x, y, w, h)
    if not info then return end
    local atlas = G.ASSET_ATLAS[info[1]]
    if not atlas or not atlas.image or not atlas.px or not atlas.py then return end
    local key = table.concat(info, ":")
    local quad = quads[key]
    if not quad then
        quad = lg.newQuad(info[2] * atlas.px, info[3] * atlas.py, atlas.px, atlas.py, atlas.image:getDimensions())
        quads[key] = quad
    end
    lg.draw(atlas.image, quad, x, y, 0, w / atlas.px, h / atlas.py)
end

local function label(value, x, y, width, size, colour, align)
    local font = G.LANG.font.FONT
    local str = tostring(value or "-")
    local scale = math.min(size / font:getHeight(), width / math.max(1, font:getWidth(str)))
    lg.setColor(colour or G.C.WHITE)
    lg.printf(str, font, x, y, width / scale, align or "left", 0, scale)
end

local function row(title, list, top, height)
    label(title, 22, top, 356, 20, G.C.UI.TEXT_INACTIVE)
    local n = #list
    if n == 0 then
        label("-", 22, top + 30, 356, 25)
        return
    end
    local width = math.min((height - 45) * 0.74, 356 / (1 + (n - 1) * 0.58), 76)
    local step = math.min(width + 7, (356 - width) / math.max(1, n - 1))
    for i, card in ipairs(list) do
        local x, y = 22 + (i - 1) * step, top + (card.raised and 20 or 31)
        local h = width * 1.34
        lg.setColor(0.08, 0.14, 0.16, 1)
        lg.rectangle("fill", x, y + 3, width, h, 5)
        lg.setColor(1, 1, 1, 1)
        layer(card.base, x, y, width, h)
        layer(card.face, x, y, width, h)
        layer(card.extra, x, y, width, h)
        if card.disabled then
            lg.setColor(G.C.RED)
            lg.line(x, y, x + width, y + h)
        end
        if card.price then label("$" .. card.price, x, y + h, width, 16, G.C.GOLD, "center") end
    end
end

local function phase_label(board)
    local names = G.SETTINGS.language == "ru"
        and {shop="Магазин", pack="Набор", select="Выбор блайнда", reward="Награда", over="Итог"}
        or {shop="Shop", pack="Booster", select="Blind select", reward="Cash out", over="Game over"}
    local blind = G.P_BLINDS[board.blind]
    return names[board.phase] or (blind and localize({ type = "name_text", set = "Blind", key = board.blind })) or "PvP"
end

local function scene_labels(board, w, h, margin)
    local tr = duel.tr
    local goal = PVP.LOBBY.config.starting_lives
    local us = math.max(0, goal - (tonumber(board.lives) or goal))
    local them = math.max(0, goal - PVP.GAME.lives)
    local size = math.min(w/19, h/20)
    lg.setColor(0.06, 0.12, 0.14, 0.95)
    lg.rectangle("fill", 0, 0, w, size*2.4)
    label(tr("ВЫ", "YOU"), size*0.7, size*0.56, w*0.25, size, G.C.BLUE)
    label(us.." : "..them, w*0.32, size*0.26, w*0.36, size*1.5, G.C.WHITE, "center")
    label(tr("СОПЕРНИК", "RIVAL"), w*0.655, size*0.56, w*0.31, size, G.C.RED, "right")
    if margin >= size*4.5 then
        label(tr("До ", "First to ")..goal, 0, size*2.65, w, size*0.84, G.C.GOLD, "center")
    end
    if margin >= size*7 then
        label(phase_label(board), size*0.7, margin-size*2.85, w*0.64, size*1.12)
        label(tr("Анте ", "Ante ")..board.ante, w*0.7, margin-size*2.8, w*0.26, size, G.C.GOLD, "right")
        label(tr("Руки ", "Hands ")..board.hands, size*0.7, margin-size*1.45, w*0.28, size*0.85, G.C.BLUE)
        label(tr("Сбросы ", "Discards ")..board.discards, w*0.33, margin-size*1.45, w*0.34, size*0.85, G.C.RED, "center")
        label("$"..board.cash, w*0.7, margin-size*1.45, w*0.26, size*0.85, G.C.GOLD, "right")
    end
    -- When there is room below the full table, enlarge the cards together.
    if margin >= size*7 then
        local shop = board.phase == "shop" or board.phase == "pack"
        local list = shop and board.action or #board.hand > 0 and board.hand or board.jokers
        if #list > 0 then
            local scale = math.min(w/400, (margin-size*2)/134)
            lg.push()
            lg.translate((w - 400*scale)/2, h-margin+size*0.3)
            lg.scale(scale)
            row(shop and phase_label(board) or (list == board.hand and tr("Рука", "Hand") or tr("Джокеры", "Jokers")), list, 0, 128)
            lg.pop()
        end
    end
    lg.setColor(0.07, 0.67, 0.6, 1)
    lg.rectangle("fill", 0, 0, 3, h)
    local offline = love.timer.getTime() - duel.link.last_peer > 7
    if offline or margin > size*1.7 then
        local hint = offline and tr("Восстановление связи...", "Reconnecting...") or tr("Наведите мышь для увеличения", "Hover to zoom")
        label(hint, 8, h-size*1.5, w-16, size*0.8, offline and G.C.GOLD or G.C.UI.TEXT_LIGHT, "center")
    end
end

local function draw_panel(w, h)
    local ru = G.SETTINGS.language == "ru"
    local board = duel.opponent
    if board and board.scene then
        lg.push("all")
        local ok, margin = pcall(scene.paint, board.scene, w, h)
        lg.pop()
        if ok and margin then
            return scene_labels(board, w, h, margin)
        elseif not ok and not duel.scene_error then
            duel.scene_error = true
            sendWarnMessage(tostring(margin), "Duel")
        end
    end
    local scale = math.min(w / 400, h / 670)
    lg.setColor(0.08, 0.16, 0.18, 1)
    lg.rectangle("fill", 0, 0, w, h)
    lg.setColor(0.07, 0.67, 0.6, 1)
    lg.rectangle("fill", 0, 0, 3, h)
    lg.translate((w - 400 * scale) / 2, (h - 670 * scale) / 2)
    lg.scale(scale)
    label(ru and "СОПЕРНИК" or "OPPONENT", 22, 9, 240, 29)
    if not board then
        label(ru and "Ожидание..." or "Waiting...", 22, 60, 356, 22)
        return
    end
    local goal = PVP.LOBBY.config.starting_lives
    local points = math.max(0, goal - PVP.GAME.lives)
    label((ru and "Очки " or "Pts ") .. points .. "/" .. goal, 250, 10, 128, 26, G.C.RED, "right")
    local phase = phase_label(board)
    label(phase, 22, 51, 237, 22)
    label((ru and "Анте " or "Ante ") .. tostring(board.ante), 260, 51, 118, 22, G.C.GOLD, "right")
    lg.setColor(0.05, 0.10, 0.12, 1)
    lg.rectangle("fill", 18, 82, 364, 76, 10)
    label(board.score, 27, 86, 346, 36, G.C.WHITE, "center")
    label((ru and "Руки " or "Hands ") .. tostring(board.hands or 0), 30, 129, 110, 20, G.C.BLUE)
    label((ru and "Сбросы " or "Discards ") .. tostring(board.discards or 0), 144, 129, 134, 20, G.C.RED)
    label("$" .. tostring(board.cash or 0), 278, 129, 91, 20, G.C.GOLD, "right")
    row(ru and "Джокеры" or "Jokers", board.jokers, 173, 138)
    row(ru and "Расходники" or "Consumables", board.items, 311, 104)
    row((board.phase == "shop" or board.phase == "pack") and phase or (ru and "На столе" or "Played"), board.action, 415, 126)
    row(ru and "Рука" or "Hand", board.hand, 541, 124)
    if love.timer.getTime() - duel.link.last_peer > 7 then
        label(ru and "Связь прервана" or "Reconnecting...", 185, 640, 195, 18, G.C.GOLD, "right")
    end
end

local draw = Game.draw
function Game:draw()
    if split and duel.link and not duel.link.udp then
        scene.draw(draw, self, love.timer.getTime())
    else
        draw(self)
    end
    if not split then return end
    local w, h = lg.getDimensions()
    local x = math.floor(w * 2 / 3)
    lg.push("all")
    lg.origin()
    lg.setShader()
    lg.setScissor(x, 0, w - x, h)
    lg.translate(x, 0)
    local ok, err = pcall(draw_panel, w - x, h)
    lg.pop()
    if not ok and not duel.draw_error then
        duel.draw_error = true
        sendWarnMessage(tostring(err), "Duel")
    end
end
