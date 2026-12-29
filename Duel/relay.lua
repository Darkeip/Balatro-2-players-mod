-- MQTT 3.1.1 transport. Only authenticated ciphertext crosses this boundary.
-- DNS, handshakes and socket waits run outside the game's render thread.
local commands, events, servers, index, inbox, outbox, client_id, start, persistent = ...
local socket = require("socket")
local char = string.char
local MAX_FRAME = 128 * 1024

local function field(value)
    return char(math.floor(#value / 256), #value % 256) .. value
end

local function packet(header, body)
    local size = #body
    local length = ""
    repeat
        local byte = size % 128
        size = math.floor(size / 128)
        length = length .. char(byte + (size > 0 and 128 or 0))
    until size == 0
    return char(header) .. length .. body
end

local function read_frame(data)
    if #data < 2 then return end
    local size, factor = 0, 1
    for pos = 2, 5 do
        local byte = data:byte(pos)
        if not byte then return end
        size = size + (byte % 128) * factor
        if size > MAX_FRAME then error("Oversized packet") end
        if byte < 128 then
            if #data < pos + size then return end
            return data:byte(1), data:sub(pos + 1, pos + size), data:sub(pos + size + 1)
        end
        factor = factor * 128
    end
    error("Bad MQTT length")
end

local subscribed, retry_until = false, nil
local function run(tcp, slot)
    tcp:settimeout(5)
    assert(tcp:connect(servers[slot], 1883))
    tcp:setoption("tcp-nodelay", true)
    local function send(header, body)
        tcp:settimeout(3)
        assert(tcp:send(packet(header, body)))
    end
    send(16, field("MQTT") .. char(4, 2, 0, 30) .. field(client_id))
    assert(tcp:receive(4) == char(32, 2, 0, 0), "MQTT refused")
    send(130, char(0, 1) .. field(inbox) .. char(0))
    assert(tcp:receive(5) == char(144, 3, 0, 1, 0), "Subscription refused")
    if persistent or not subscribed then events:push({ ready = slot }) end
    subscribed = true
    index = slot
    retry_until = nil

    local buffer, prefix = "", field(inbox)
    local last_ping, last_reply = socket.gettime(), socket.gettime()
    while true do
        local message = commands:pop()
        if message == false then
            send(224, "")
            return
        end
        if message then send(48, field(outbox) .. message) end
        local now = socket.gettime()
        if now - last_ping > 10 then
            send(192, "")
            last_ping = now
        end
        if now - last_reply > 32 then error("No ping response") end
        tcp:settimeout(0.02)
        local chunk, err, partial = tcp:receive(8192)
        if err and err ~= "timeout" then error(err) end
        buffer = buffer .. (chunk or partial or "")
        while true do
            local header, body, rest = read_frame(buffer)
            if not header then break end
            buffer = rest
            if header == 208 then
                last_reply = now
            elseif header == 48 and body:sub(1, #prefix) == prefix and events:getCount() < 128 then
                events:push(body:sub(#prefix + 1))
            end
        end
    end
end

-- A new invite can try several relays. An existing invite must reconnect
-- to the exact same one. Reliable events are retried by link.lua.
local attempt, deadline = 0, socket.gettime() + 28
while true do
    local slot = index or (start - 1 + attempt) % #servers + 1
    attempt = attempt + 1
    local tcp = assert(socket.tcp())
    local ok, reason = pcall(run, tcp, slot)
    tcp:close()
    if ok then return end
    if commands:peek() == false then return end
    if persistent then
        -- The PC link resends unconfirmed events on all live paths. Do not
        -- deliver stale frames when this socket comes back after a VPN change.
        events:push({ error = tostring(reason) })
        while true do
            local item = commands:pop()
            if item == false then return end
            if not item then break end
        end
        if subscribed then attempt = 1 end
        subscribed = false
        local pause = math.min(5, 0.5 * attempt)
        if commands:demand(pause) == false then return end
    else
        if subscribed and not retry_until then retry_until = socket.gettime() + 25 end
        if socket.gettime() >= (retry_until or deadline) or (not subscribed and attempt >= (index and 6 or #servers * 6)) then
            events:push({ error = tostring(reason) })
            return
        end
        socket.sleep(index and 1 or 0.3)
    end
end
