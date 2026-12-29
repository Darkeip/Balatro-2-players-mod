local duel, Link = ...
local tr = duel.tr

local function button(text, width, color, action, ref, id)
    return { n = G.UIT.C, config = {
        align = "cm", minw = width, minh = 0.58, r = 0.1, id = id,
        colour = action and color or G.C.UI.BACKGROUND_INACTIVE,
        hover = action ~= nil, shadow = action ~= nil, button = action, ref_table = ref,
    }, nodes = {
        { n = G.UIT.T, config = { text = text, colour = G.C.WHITE, scale = 0.39, maxw = width - 0.08 } },
    } }
end

-- The stock cycle treats the middle as a label. Make it a next button too.
function Link:option_cycle(callback, labels, index, color, key, values, id)
    local function step(label, width, dir, control_id)
        return button(label, width, color, "duel_step", {
            callback = callback, to_key = (index - 1 + dir) % #labels + 1,
            cycle_config = { setting_key = key, setting_values = values },
        }, control_id)
    end
    return { n = G.UIT.R, config = { align = "cm", padding = 0.04 }, nodes = {
        step("<", 0.52, -1), step(labels[index], 2.05, 1, id), step(">", 0.52, 1),
    } }
end

G.FUNCS.duel_step = function(e)
    local args = e.config.ref_table
    G.FUNCS[args.callback](args)
    if not MPAPI.get_current_lobby() then duel.refresh_menu() end
end

local function classic()
    return PVP.LOBBY.config.gamemode == PVP.DUEL_CLASSIC
end

local function mode_button(plain, editable)
    return button(plain and tr("Обычные боссы", "Normal bosses") or tr("PvP-боссы", "PvP bosses"),
        3.85, plain and G.C.GREEN or G.C.RED, editable and "duel_toggle_mode" or nil)
end

function duel.mode_row()
    return { n = G.UIT.R, config = { align = "cm", padding = 0.06 }, nodes = {
        mode_button(duel.classic, true),
    } }
end

function Link:mode_controls()
    local editable = PVP.lobby_opts.can_edit()
    local rules = PVP.ruleset_display_name(PVP.LOBBY.config.ruleset) or "Vanilla"
    return {
        mode_button(classic(), editable),
        button(tr("Правила  ", "Rules  ") .. rules, 4.15, G.C.BLUE,
            editable and "mp_pvp_opt_ruleset" or nil, { dir = 1 }),
    }
end

G.FUNCS.duel_toggle_mode = function()
    local lobby = MPAPI.get_current_lobby()
    if not lobby then
        duel.classic = not duel.classic
        duel.refresh_menu()
        return
    end
    if not lobby.duel or not PVP.lobby_opts.can_edit() then return end
    duel.classic = not classic()
    PVP.LOBBY.config.gamemode = duel.classic and PVP.DUEL_CLASSIC or "gamemode_mp_attrition"
    PVP.resolve_current_lobby_settings()
    lobby:set_metadata(PVP.pvp_lobby_metadata(PVP._pvp_gamemode))
end

function Link:options_hint()
    if not self.host then return tr("Настройки меняет ведущий", "Only the host can change settings") end
    if classic() then
        return tr("Без PvP-блайндов. Нажмите на значение, чтобы изменить его.",
            "No PvP blinds. Click a value to change it.")
    end
    return tr("На PvP-блайндах побеждает больший счёт.", "Higher score wins on PvP blinds.")
end

function Link:points_label(desc)
    if desc then
        return tr("Не хватило рук  +1 сопернику\nКолода пуста  +2 сопернику",
            "Out of hands  +1 to rival\nEmpty deck  +2 to rival")
    end
    return tr("Цель в очках", "Points to win")
end
