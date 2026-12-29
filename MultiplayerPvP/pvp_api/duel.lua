-- Darkeip fork, 2026-12-29. Private two-client transport for the optional
-- BalatroDuel mod. Keep the existing private lobby, referee and action handlers.
-- Local practice and Nakama lobbies still use MPAPI's normal dispatch.
-- Keep the two-player referee and its start/leave handlers. This content
-- profile has neither the Attrition bans nor a boss replacement, at any ante.
PVP.DUEL_CLASSIC = "gamemode_mp_duel_classic"
PVP.Gamemode({
    key = "duel_classic",
    get_blinds_by_ante = function() return nil, nil, nil end,
})

local dispatch_local = MPAPI._internal.dispatch_local_action
MPAPI._internal.dispatch_local_action = function(instance, target)
    local lobby = instance._lobby
    if not lobby.duel then return dispatch_local(instance, target) end
    if target ~= lobby.player_id then
        lobby.duel:send({
            kind = "action", key = instance._action_type.key,
            params = instance.params or {}, target = target,
        })
    end
    if target ~= "*" and target ~= lobby.player_id then return end
    -- Drain nested broadcasts after their parent handler. In particular,
    -- start_game resets the run after the referee broadcasts starting lives.
    local queue = lobby.duel.loopback
    if queue then
        queue[#queue + 1] = { instance, target }
        return
    end
    queue = { { instance, target } }
    lobby.duel.loopback = queue
    for _, item in ipairs(queue) do
        if lobby._destroyed then break end
        dispatch_local(item[1], item[2])
    end
    lobby.duel.loopback = nil
end

-- A point is one of the other player's remaining lives. Use the referee's
-- unguarded loss path so a second miss on the SAME blind counts, and reaching
-- the target settles the match immediately without waiting for a tie-break.
local function award_against(id, penalty)
    for _ = 1, penalty do
        local player = PVP.REF.players[id]
        if not player or player.lives <= 0 then return end
        PVP.referee_on_fail_timer(id)
    end
end

function PVP.duel_miss(lobby, penalty)
    if lobby.is_host then
        award_against(lobby.player_id, penalty)
    else
        lobby.duel:send({kind="miss", cost=penalty})
    end
end

function PVP.receive_duel_event(lobby, event)
    if lobby ~= MPAPI.get_current_lobby() or lobby._destroyed then return end
    if event.kind == "miss" and lobby.is_host and (event.cost == 1 or event.cost == 2) then
        award_against("guest", event.cost)
        return
    end
    if event.kind == "settings" then
        if lobby.is_host then return end
        for key, value in pairs(event.values) do
            lobby._metadata[key] = value
        end
        lobby:_fire(MPAPI.LobbyEvent.METADATA_CHANGED, lobby._metadata)
        return
    end
    if event.kind ~= "action" or type(event.params) ~= "table" then return end
    if event.target ~= "*" and event.target ~= lobby.player_id then return end
    local action = lobby._action_types[event.key]
    if not action or action.authoritative then return end
    if lobby.is_host and (event.key == "pvp_start_game" or event.key == "pvp_stop_game") then return end
    if MPAPI._internal.validate_action_params(action.parameters, event.params) then return end
    action:on_receive(lobby.is_host and "guest" or "host", event.params)
end

function PVP.open_duel_lobby(link, lives, classic)
    local mode = PVP.GamemodeKey.PVP_NEMESIS
    PVP.reset_lobby_config()
    PVP.LOBBY.setting_choices = { starting_lives = lives }
    PVP.LOBBY.config.ruleset = PVP.RulesetKey.VANILLA
    PVP.LOBBY.config.gamemode = classic and PVP.DUEL_CLASSIC or "gamemode_mp_attrition"
    PVP._pvp_kind = PVP.LobbyAccess.PRIVATE
    PVP._pvp_gamemode = mode
    PVP.resolve_current_lobby_settings()

    MPAPI._internal.focus_mod_for_run(PVP.id)
    local lobby = MPAPI.create_local_lobby(PVP.id, {
        max_players = 2,
        metadata = PVP.pvp_lobby_metadata(mode, PVP.LobbyAccess.PRIVATE),
    })
    lobby.duel = link
    link.lobby = lobby
    lobby.code = "DUEL"
    lobby.is_host = link.host
    lobby.player_id = link.host and "host" or "guest"
    lobby._players = {
        host = { id = "host", displayName = "Host", is_away = false },
        guest = { id = "guest", displayName = "Guest", is_away = false },
    }
    PVP._pvp_action_helpers.note_host(lobby, "host")
    local set_metadata = lobby.set_metadata
    function lobby:set_metadata(patch)
        if not self.is_host or self._destroyed then return end
        link:send({ kind = "settings", values = patch })
        set_metadata(self, patch)
    end
    PVP.setup_lobby_mirror(lobby)
    if link.host then link:send({ kind = "settings", values = lobby:get_metadata() }) end
    return lobby
end
