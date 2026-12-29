local duel = ...
local crypto = MPAPI.networking.openssl_ffi
local servers = { "broker.emqx.io", "test.mosquitto.org", "broker.hivemq.com" }
local Link = {}
Link.__index = Link

local function hex(bytes)
    return love.data.encode("string", "hex", bytes)
end

local function start_route(route)
    route.tx = love.thread.newChannel()
    route.rx = love.thread.newChannel()
    route.thread = love.thread.newThread(love.filesystem.newFileData(duel.worker, "duel-relay.lua"))
    route.thread:start(route.tx, route.rx, servers, route.slot, route.inbox, route.outbox, route.client, route.slot, true)
end

local function open(host, secret, slot, port)
    local self = setmetatable({
        host = host, secret = secret, slot = slot, sent = 0, received = 0,
        pending = {}, last_send = 0, last_peer = love.timer.getTime(),
        routes = {}, serial = 0, seen = 0,
    }, Link)
    local function derive(purpose)
        return assert(crypto.hmac_sha256(secret, "balatro-duel-v1/" .. purpose))
    end
    local prefix = "balatro-duel/v1/" .. hex(derive("topic")) .. "/"
    local mine = host and "host" or "guest"
    local theirs = host and "guest" or "host"
    self.out_key, self.in_key = derive(mine), derive(theirs)
    self.client = hex(assert(crypto.random_bytes(10)))
    if port then
        local udp = assert(require("socket").udp())
        assert(udp:setsockname("127.0.0.1", 0))
        udp:settimeout(0)
        self.udp, self.port, self.online = udp, port ~= 0 and port or nil, true
        return self
    end
    -- The first broker reachable from one player may be unreachable from the
    -- other. Subscribe independently and keep the other paths warm mid-game.
    for i = 1, #servers do
        if not slot or slot == i then
            local route = {slot=i, inbox=prefix..mine, outbox=prefix..theirs, client=self.client}
            start_route(route)
            self.routes[#self.routes+1] = route
        end
    end
    return self
end

function Link.web_host()
    local secret = assert(crypto.random_bytes(16))
    local link = open(true, secret, nil, 0)
    local _, port = link.udp:getsockname()
    duel.launch_seat(port, hex(secret))
    return link
end

function Link.web_guest()
    return open(false, love.data.decode("string", "hex", duel.seat.code), nil, duel.seat.port)
end

function Link.create()
    return open(true, assert(crypto.random_bytes(16)))
end

function Link.join(invite)
    local key = invite:match("^D2%-(%x+)$")
    if key and #key == 32 then return open(false, love.data.decode("string", "hex", key)) end
    -- A pre-update host can only listen on the broker in its old code.
    local slot, code = invite:match("^D1%-(%d)%-(%x+)$")
    if not code or #code ~= 32 or not servers[tonumber(slot)] then return end
    return open(false, love.data.decode("string", "hex", code), tonumber(slot))
end

function Link:invite()
    return "D2-" .. hex(self.secret)
end

function Link:send(event)
    if self.closed then return end
    self.sent = self.sent + 1
    -- Freeze now, before a local loopback can mutate the same action table.
    self.pending[#self.pending + 1] = { self.sent, MPAPI.json_encode(event) }
    self.dirty = true
end

function Link:publish(kind, board)
    self.serial = self.serial + 1
    local packet = { kind = kind, serial = self.serial, client = self.client, peer = self.peer,
        ack = self.received, events = self.pending, board = board, seen = self.seen }
    local clear = MPAPI.json_encode(packet)
    -- A large snapshot must never crowd reliable actions out of a packet.
    if #clear > 109980 and board then
        packet.board = nil
        clear = MPAPI.json_encode(packet)
    end
    local nonce = assert(crypto.random_bytes(12))
    local wire = assert(crypto.aes256gcm_encrypt(self.out_key, nonce, clear))
    if #wire > 110000 then error("Duel packet too large") end
    if self.udp then
        assert(#wire < 65000, "Local packet too large")
        if self.port then self.udp:sendto(nonce .. wire, "127.0.0.1", self.port) end
    else
        -- Keep all subscriptions warm. Send replaceable scenes on the most
        -- recent working route, and fan out on loss or missing feedback.
        -- Handshakes, reliable actions and periodic probes use every route.
        local now = love.timer.getTime()
        local single = board and board.scene and not self.pending[1] and self.active_slot
            and now - (self.last_probe or 0) < 3 and now - self.last_peer < 1.5
            and self.peer_seen and self.serial - self.peer_seen < 8
        local preferred
        for _, route in ipairs(self.routes) do
            if single and route.slot == self.active_slot and route.online and route.tx:getCount() < 2 then
                preferred = route
            end
        end
        if preferred then
            preferred.tx:push(nonce .. wire)
        else
            self.last_probe = now
            for _, route in ipairs(self.routes) do
                if route.online and (route.tx:getCount() < 3 or kind == "leave") then
                    route.tx:push(nonce .. wire)
                end
            end
        end
    end
    self.last_send = love.timer.getTime()
    self.dirty = false
end

function Link:receive(wire, port, slot)
    if #wire < 28 then return end
    local clear = crypto.aes256gcm_decrypt(self.in_key, wire:sub(1, 12), wire:sub(13))
    if not clear then return end
    local data = MPAPI.json_decode(clear)
    if type(data) ~= "table" or type(data.client) ~= "string" then return end
    if self.peer and self.peer ~= data.client then return end
    if data.peer ~= self.client and not (self.host and data.kind == "join") then return end
    -- Copies may arrive in different orders. Never roll back a board, or
    -- let an old handshake restart a match after a relay reconnects.
    if data.serial then
        if data.serial <= self.seen then return end
        self.seen = data.serial
    end
    if slot then self.active_slot = slot end
    if type(data.seen) == "number" then self.peer_seen = data.seen end

    if self.host and data.kind == "join" then
        if self.udp then self.port = port end
        self.peer = data.client
        self:publish("welcome")
        return
    end
    if not self.host and data.kind == "welcome" then
        self.peer = data.client
        self:publish("confirm")
    end
    if not self.peer then return end
    self.last_peer = love.timer.getTime()
    if data.kind == "leave" then return duel.fail("left") end
    if not self.lobby then
        if self.host and data.kind ~= "confirm" and data.kind ~= "update" then return end
        duel.connected(self)
    end

    -- Only reliable game actions enter the ordered queue. A board is replaceable.
    while self.pending[1] and self.pending[1][1] <= data.ack do
        table.remove(self.pending, 1)
    end
    for _, item in ipairs(data.events or {}) do
        if item[1] == self.received + 1 then
            self.received = item[1]
            self.dirty = true
            duel.deliver(self.lobby, MPAPI.json_decode(item[2]))
            if self.closed then return end
        end
    end
    if data.board then duel.opponent = data.board end
end

function Link:poll_routes(now)
    local count = 0
    for _, route in ipairs(self.routes) do
        for _ = 1, 16 do
            local msg = route.rx:pop()
            if not msg then break end
            if type(msg) == "string" then
                self:receive(msg, nil, route.slot)
                if self.closed then return end
            elseif msg.ready then
                route.online = true
                self.dirty = true
                sendInfoMessage(servers[route.slot] .. " connected", "Duel")
            else
                if route.online or not route.logged then
                    sendWarnMessage(servers[route.slot] .. " retry: " .. tostring(msg.error), "Duel")
                    route.logged = true
                end
                route.online = false
            end
        end
        if not route.thread:isRunning() then
            route.online = false
            route.retry = route.retry or now + 2
            if now >= route.retry then
                route.retry = nil
                start_route(route)
            end
        end
        if route.online then count = count + 1 end
    end
    self.online = count > 0
    if self.online then self.offline_since = nil else self.offline_since = self.offline_since or now end
    if self.online and not self.ready then
        self.ready, self.last_peer = true, now
        if self.host then duel.invite_ready(self:invite()) end
    end
    if not self.lobby and self.count ~= count then
        self.count = count
        duel.route_status(self, count, #self.routes)
    end
end

function Link:update()
    local now = love.timer.getTime()
    if self.udp then
        for _ = 1, 24 do
            local wire, ip, port = self.udp:receivefrom(65535)
            if not wire then break end
            if ip == "127.0.0.1" and (not self.port or self.port == port) then self:receive(wire, port) end
            if self.closed then return end
        end
    else
        self:poll_routes(now)
        if self.closed then return end
        if not self.online then
            if now - (self.lobby and self.last_peer or self.offline_since) > (self.lobby and 120 or 90) then return duel.fail("network") end
            return
        end
    end
    if not self.lobby then
        if not self.host and now - self.last_send > 1 then self:publish("join") end
        if now - self.last_peer > (self.host and 900 or self.udp and 35 or 90) then duel.fail("timeout") end
        return
    end
    if now - self.last_peer > (self.udp and 35 or 120) then return duel.fail("timeout") end
    if now - self.last_send < 0.06 then return end
    local board = duel.changed_board(now)
    local delay = self.pending[1] and 0.5 or 3
    if self.dirty or board or now - self.last_send > delay then self:publish("update", board) end
end

function Link:close()
    if self.closed then return end
    if self.online and self.peer then pcall(self.publish, self, "leave") end
    self.closed = true
    if self.udp then self.udp:close() end
    for _, route in ipairs(self.routes) do route.tx:push(false) end
end
return Link
