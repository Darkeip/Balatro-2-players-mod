local duel = ...
local crypto = MPAPI.networking.openssl_ffi
local Web = {}
Web.__index = Web
local servers = {"broker.emqx.io","broker.hivemq.com"}
local function hex(data)
    return love.data.encode("string", "hex", data)
end
local function now()
    return love.timer.getTime()
end

function Web.start()
    local key = assert(crypto.random_bytes(16))
    local function derive(tag)
        return assert(crypto.hmac_sha256(key, "duel-web-v1/"..tag))
    end
    local prefix = "balatro-duel/web/"..hex(derive("topic")).."/"
    local self = setmetatable({
        tx = love.thread.newChannel(), rx = love.thread.newChannel(), secret = key,
        encrypt = derive("view"), decrypt = derive("input"), rev = 0, serial = 0,
        started = now(), next_sample = 0, next_send = 0, ack = 0, unlock = 0,
    }, Web)
    -- Try the two browser-compatible brokers concurrently while Balatro boots.
    self.candidates = {}
    for i = 1, #servers do
        local slot = (duel.seat.first+i-2) % #servers + 1
        local worker = {tx=love.thread.newChannel(),rx=love.thread.newChannel()}
        worker.thread = love.thread.newThread(love.filesystem.newFileData(duel.worker, "web-relay.lua"))
        worker.thread:start(worker.tx, worker.rx, servers, slot, prefix.."input", prefix.."view", hex(crypto.random_bytes(10)), slot)
        self.candidates[i] = worker
    end
    return self
end

function Web:close()
    for _, worker in ipairs(self.candidates or {}) do worker.tx:push(false) end
    self.tx:push(false)
end

function Web:choose()
    local alive = false
    for _, worker in ipairs(self.candidates) do
        local message = worker.rx:peek()
        if message and message.ready then
            for _, other in ipairs(self.candidates) do
                if other ~= worker then other.tx:push(false) end
            end
            self.thread, self.tx, self.rx = worker.thread, worker.tx, worker.rx
            self.candidates = nil
            return true
        end
        if not message and not worker.thread:getError() then alive = true end
    end
    if not alive then error("Browser relay unavailable") end
end

function Web:sample()
    local b = duel.web_state()
    if now() < self.unlock then b.enabled = false end
    local serialized = MPAPI.json_encode(b)
    if self.previous ~= serialized then
        self.previous = serialized
        self.rev = self.rev + 1
        self.next_send = 0
    end
    self.board = b
end

function Web:receive(wire)
    if #wire < 28 or #wire > 1536 then return end
    local clear = crypto.aes256gcm_decrypt(self.decrypt, wire:sub(1,12), wire:sub(13))
    if not clear then return end
    local ok, a = pcall(MPAPI.json_decode, clear)
    if not ok or type(a) ~= "table" or type(a.client) ~= "string" or not a.client:match("^%x+$") or #a.client ~= 24 then return end
    if self.client ~= a.client then
        if a.op ~= "hello" or (self.last and now()-self.last < 9) then return end
        if not self.client then duel.link:send({kind="browser_connected"}) end
        self.client, self.ack, self.next_send, self.error = a.client, 0, 0, nil
    end
    self.last = now()
    if a.op == "hello" then return end
    if type(a.seq) ~= "number" or a.seq ~= self.ack + 1 then return end
    self.ack, self.next_send = a.seq, 0
    self:sample()
    self.error = "stale"
    if a.rev == self.rev and self.board.enabled then
        local success, applied = pcall(duel.web_action, a, self.board)
        if not success then sendWarnMessage(tostring(applied), "Duel") end
        self.error = nil
        if not success or not applied then self.error = "invalid" end
        -- An action may queue asynchronous animation before the state flips.
        -- Acknowledge it exactly once, even when the reply has to be retried.
        self.unlock = now() + 0.45
        self:sample()
    end
end

function Web:update()
    if self.candidates and not self:choose() then return end
    for _ = 1, 12 do
        local msg = self.rx:pop()
        if not msg then break end
        if type(msg) == "string" then
            self:receive(msg)
        elseif msg.ready then
            local url = "https://darkeip.github.io/Balatro-2-players-mod/#W1-"..msg.ready.."-"..hex(self.secret)
            duel.link:send({kind="browser_invite",url=url})
        else
            error("Browser relay unavailable")
        end
    end
    if self.thread:getError() then error(self.thread:getError()) end
    if now() - (self.last or self.started) > (self.last and 150 or 360) then error("Browser timeout") end
    if not self.last or now() - self.last > 12 or now() < self.next_sample then return end
    self.next_sample = now()+0.17
    self:sample()
    local other = duel.opponent
    if self.other ~= other then self.other, self.next_send = other, 0 end
    if now() < self.next_send then return end
    self.next_send = now()+1.8
    self.serial = self.serial+1
    local nonce = assert(crypto.random_bytes(12))
    local payload = MPAPI.json_encode({client=self.client, serial=self.serial, ack=self.ack,
        rev=self.rev, error=self.error, me=self.board, other=other})
    if #payload > 100000 or self.tx:getCount() > 64 then error("Web queue full") end
    self.tx:push(nonce..assert(crypto.aes256gcm_encrypt(self.encrypt,nonce,payload)))
end
return Web
