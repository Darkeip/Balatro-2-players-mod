local duel = ...
local crypto = MPAPI.networking.openssl_ffi
local servers = { "broker.emqx.io", "test.mosquitto.org", "broker.hivemq.com" }
local first = 1
local Link = {}
Link.__index = Link

local function hex(bytes)
    return love.data.encode("string", "hex", bytes)
end

local function open(host, secret, slot, port)
    local self = setmetatable({
        host = host, secret = secret, slot = slot, sent = 0, received = 0,
        pending = {}, last_send = 0, last_peer = love.timer.getTime(),
        tx = love.thread.newChannel(), rx = love.thread.newChannel(),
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
    self.worker = love.thread.newThread(love.filesystem.newFileData(duel.worker, "duel-relay.lua"))
    self.worker:start(self.tx, self.rx, servers, slot, prefix .. mine, prefix .. theirs, self.client, first)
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
    local slot, code = invite:match("^D1%-(%d)%-(%x+)$")
    if not code or #code ~= 32 or not servers[tonumber(slot)] then return end
    return open(false, love.data.decode("string", "hex", code), tonumber(slot))
end

function Link:invite()
    return "D1-" .. self.slot .. "-" .. hex(self.secret)
end

function Link:send(event)
    if self.closed then return end
    self.sent = self.sent + 1
    -- Freeze now, before a local loopback can mutate the same action table.
    self.pending[#self.pending + 1] = { self.sent, MPAPI.json_encode(event) }
    self.dirty = true
end

function Link:publish(kind, board)
    local packet = { kind = kind, client = self.client, peer = self.peer,
        ack = self.received, events = self.pending, board = board }
    local nonce = assert(crypto.random_bytes(12))
    local wire = assert(crypto.aes256gcm_encrypt(self.out_key, nonce, MPAPI.json_encode(packet)))
    if #wire > 110000 or self.tx:getCount() > 48 then error("Relay backlog") end
    if self.udp then
        assert(#wire < 65000, "Local packet too large")
        if self.port then self.udp:sendto(nonce .. wire, "127.0.0.1", self.port) end
    else
        self.tx:push(nonce .. wire)
    end
    self.last_send = love.timer.getTime()
    self.dirty = false
end

function Link:receive(wire, port)
    if #wire < 28 then return end
    local clear = crypto.aes256gcm_decrypt(self.in_key, wire:sub(1, 12), wire:sub(13))
    if not clear then return end
    local data = MPAPI.json_decode(clear)
    if type(data) ~= "table" or type(data.client) ~= "string" then return end
    if self.peer and self.peer ~= data.client then return end
    if data.peer ~= self.client and not (self.host and data.kind == "join") then return end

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

function Link:update()
    local now = love.timer.getTime()
    if self.udp then
        for _ = 1, 24 do
            local wire, ip, port = self.udp:receivefrom(65535)
            if not wire then break end
            if ip == "127.0.0.1" and (not self.port or self.port == port) then self:receive(wire, port) end
            if self.closed then return end
        end
    end
    for _ = 1, 24 do
        local message = self.rx:pop()
        if not message then break end
        if type(message) == "string" then
            self:receive(message)
        elseif message.ready then
            self.slot, self.online, self.last_peer = message.ready, true, now
            if self.host then
                first = self.slot % #servers + 1
                duel.invite_ready(self:invite())
            end
        else
            sendWarnMessage(tostring(message.error), "Duel")
            return duel.fail("network")
        end
        if self.closed then return end
    end
    if self.worker and self.worker:getError() then error(self.worker:getError()) end
    if not self.online then return end
    if not self.lobby then
        if not self.host and now - self.last_send > 1 then self:publish("join") end
        if now - self.last_peer > (self.host and 300 or 35) then duel.fail("timeout") end
        return
    end
    if now - self.last_peer > 35 then return duel.fail("timeout") end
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
    self.tx:push(false)
end
return Link
