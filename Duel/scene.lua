-- A display list of the run canvas only. The receiver resolves every texture
-- against its own atlases. No pixels, files, shaders or Lua cross the wire.
local lg, ld = love.graphics, love.data
local scene = {}
local max_ops, max_json, max_wire = 1600, 240000, 38000
local effects = { foil=true, holo=true, polychrome=true, negative=true, negative_shine=true,
    debuff=true, played=true, voucher=true, booster=true, hologram=true }
local text = setmetatable({}, { __mode = "k" })
local newText = lg.newText
local methods = getmetatable(newText(lg.getFont(), "")).__index
if type(methods) == "table" and methods.set then
    local set = methods.set
    function methods.set(obj, value, ...)
        text[obj] = value
        return set(obj, value, ...)
    end
end
function lg.newText(font, value, ...)
    local obj = newText(font, value, ...)
    text[obj] = value
    return obj
end

local function round(x) return math.floor(x + 0.5) end
local function byte(x) return math.min(255, math.max(0, round(255 * x))) end
local function colour(tint)
    local r, g, b, a = lg.getColor()
    if tint then
        r, g, b, a = r * tint[1], g * tint[2], b * tint[3], a * (tint[4] or 1)
    end
    return ((byte(r) * 256 + byte(g)) * 256 + byte(b)) * 256 + byte(a)
end

local function record(draw, game)
    local ops, lookup = {}, {}
    for _, group in ipairs({ G.ASSET_ATLAS, G.ANIMATION_ATLAS }) do
        for name, atlas in pairs(group) do
            if atlas.image then lookup[atlas.image] = name end
        end
    end
    local width, height = G.CANVAS:getDimensions()
    local unit = 1000 / width
    local effect, shadow, params
    local function point(x, y)
        local px, py = lg.transformPoint(x, y)
        return round(px * unit), round((py - height / 2) * unit)
    end
    local function polygon(mode, verts, ...)
        if mode ~= "fill" and mode ~= "line" then return end
        if type(verts) ~= "table" then verts = { verts, ... } end
        if #verts < 6 or #verts > 256 then return end
        local op = { mode == "fill" and 1 or 4, colour() }
        for i = 1, #verts, 2 do op[i + 2], op[i + 3] = point(verts[i], verts[i+1]) end
        ops[#ops + 1] = op
    end
    local function rect(mode, x, y, w, h)
        polygon(mode, { x, y, x+w, y, x+w, y+h, x, y+h })
    end
    local function transform(op, w, h, x, y, r, sx, sy, ox, oy)
        x, y, sx, sy = x or 0, y or 0, sx or 1, sy or sx or 1
        local px, py = lg.transformPoint(x, y)
        local dx, dy = lg.transformPoint(x + 1, y)
        local ux, uy = lg.transformPoint(x, y + 1)
        dx, dy, ux, uy = dx - px, dy - py, ux - px, uy - py
        local c, s = math.cos(r or 0), math.sin(r or 0)
        dx, dy, ux, uy = (dx*c+ux*s)*sx, (dy*c+uy*s)*sx, (ux*c-dx*s)*sy, (uy*c-dy*s)*sy
        local angle = math.atan2(dy, dx)
        if ox or oy then
            px = px - (ox or 0)*dx - (oy or 0)*ux
            py = py - (ox or 0)*dy - (oy or 0)*uy
        end
        op[3], op[4] = round(px * unit), round((py - height / 2) * unit)
        op[5], op[6] = round(w*math.sqrt(dx*dx+dy*dy)*unit), round(h*math.sqrt(ux*ux+uy*uy)*unit)
        if dx*uy < dy*ux then op[6] = -op[6] end
        op[7] = round(angle*1000)
        ops[#ops + 1] = op
    end
    local function drawable(obj, arg, ...)
        local name = lookup[obj]
        if name then
            local shader = lg.getShader()
            if shader and (shader == G.SHADERS.background or shader == G.SHADERS.flame) then return end
            local x,y,w,h = arg:getViewport()
            local iw,ih = obj:getDimensions()
            local op = { 2, shadow and 75 or colour() }
            op[8], op[9], op[10], op[11], op[12], op[13], op[14] = name, x,y,w,h,iw,ih
            if effects[effect] and not shadow and type(params) == "table" then
                op[15], op[16], op[17] = effect, round(params[1]*100), round(params[2]*100)
            end
            transform(op, w, h, ...)
        elseif text[obj] then
            local value, tint = text[obj]
            if type(value) == "table" then
                local parts = {}
                for _, part in ipairs(value) do
                    if type(part) == "table" then tint = tint or part
                    elseif type(part) == "string" then parts[#parts+1] = part end
                end
                value = table.concat(parts)
            end
            value = tostring(value)
            if #value == 0 or #value > 512 then return end
            local op = { 3, colour(tint) }
            op[8] = value
            local w,h = obj:getDimensions()
            transform(op, w,h, arg, ...)
        end
    end

    local originals, active, finished = {}, false, false
    local draw_shader = Sprite.draw_shader
    function Sprite:draw_shader(key, shade, send, ...)
        effect, shadow, params = key, shade, send
        draw_shader(self, key, shade, send, ...)
        effect, shadow, params = nil, nil, nil
    end
    local setCanvas = lg.setCanvas
    function lg.setCanvas(target, ...)
        if active then finished = true end
        if not finished then
            local t = type(target) == "table" and target[1] or target
            if type(t) == "table" then t = t[1] end
            active = t == G.CANVAS
        else
            active = false
        end
        return setCanvas(target, ...)
    end
    for name, observe in pairs({ draw=drawable, polygon=polygon, rectangle=rect }) do
        local original = lg[name]
        originals[name] = original
        lg[name] = function(...)
            if active and #ops < max_ops then pcall(observe, ...) end
            return original(...)
        end
    end
    local ok, err = pcall(draw, game)
    Sprite.draw_shader = draw_shader
    lg.setCanvas = setCanvas
    for name, original in pairs(originals) do lg[name] = original end
    if not ok then error(err, 0) end
    return { ops=ops, lang=G.LANG.key, ratio=height/width, bg=G.C.BACKGROUND }
end

local function encode(frame)
    if #frame.ops < 8 or #frame.ops >= max_ops then return end
    local json = MPAPI.json_encode(frame)
    if #json > max_json then return end
    local data = ld.encode("string", "base64", ld.compress("string", "lz4", json))
    if #data <= max_wire then return data end
end

local sample, previous, cache, next_capture, canvas, zoom
function scene.reset()
    sample, previous, cache, next_capture = nil, nil, nil, 0
    canvas, zoom = nil, 1
end
scene.reset()

function scene.draw(draw, game, now)
    if now < next_capture or G.OVERLAY_MENU or G.SETTINGS.paused or not G.CANVAS then
        return draw(game)
    end
    next_capture = now + 0.20
    local frame = record(draw, game)
    local ok, value = pcall(encode, frame)
    sample = ok and value or nil
end

function scene.latest() return sample end

local header = ld.unpack("<I4", ld.compress("string","lz4","test")) == 4 and "<I4" or ">I4"
local function number(n, limit)
    return type(n) == "number" and math.abs(n) <= limit
end
local function decode(data)
    if type(data) ~= "string" or #data > max_wire then return end
    local raw = ld.decode("string", "base64", data)
    if #raw < 5 or ld.unpack(header, raw) > max_json then return end
    local frame = MPAPI.json_decode(ld.decompress("string", "lz4", raw))
    if type(frame) ~= "table" or not number(frame.ratio, 2) or frame.ratio <= 0 then return end
    local ops = frame.ops
    if type(ops) ~= "table" or #ops < 8 or #ops >= max_ops then return end
    local font = (G.LANGUAGES[frame.lang] or G.LANG).font.FONT
    frame.font = font
    for _, op in ipairs(ops) do
        if type(op) ~= "table" or not number(op[2], 4294967295) or #op > 258 then return end
        for i = 3, 7 do if not number(op[i], 100000) then return end end
        if op[1] == 1 or op[1] == 4 then
            if #op < 8 or #op % 2 ~= 0 then return end
            local points = {}
            for i = 3, #op do
                if not number(op[i], 100000) then return end
                points[i-2] = op[i]
            end
            op.points = points
        elseif op[1] == 2 then
            if type(op[8]) ~= "string" then return end
            for i = 9, 14 do if not number(op[i], 65536) then return end end
            local atlas = G.ASSET_ATLAS[op[8]] or G.ANIMATION_ATLAS[op[8]]
            if atlas and atlas.image and op[13] > 0 and op[14] > 0 and op[11] > 0 and op[12] > 0 then
                local iw, ih = atlas.image:getDimensions()
                local sx, sy = iw / op[13], ih / op[14]
                op.quad = lg.newQuad(op[9]*sx,op[10]*sy,op[11]*sx,op[12]*sy,iw,ih)
                op.image = atlas.image
                op.sx, op.sy = op[5]/(op[11]*sx), op[6]/(op[12]*sy)
                if effects[op[15]] and number(op[16], 100000) and number(op[17], 1000000000) then
                    op.shader = G.SHADERS[op[15]]
                    op.details = {op[9]/op[11], op[10]/op[12], op[11]*sx, op[12]*sy}
                    op.dims = {iw, ih}
                end
            end
        elseif op[1] == 3 and type(op[8]) == "string" and #op[8] <= 512 then
            op.sx, op.sy = op[5]/math.max(1,font:getWidth(op[8])), op[6]/font:getHeight()
        else return end
    end
    return frame
end

local function background(bg, w, h)
    local shader = G.SHADERS.background
    if not shader or type(bg) ~= "table" or not number(bg.contrast, 10) then return end
    for i, key in ipairs({"C", "L", "D"}) do
        local c = bg[key]
        if type(c) ~= "table" or #c ~= 4 then return end
        for j=1,4 do if not number(c[j], 4) then return end end
        shader:send("colour_"..i, c)
    end
    shader:send("contrast", bg.contrast)
    lg.setShader(shader)
    lg.setColor(1,1,1,1)
    lg.rectangle("fill", 0,0,w,h)
    lg.setShader()
end

-- Only use the game's own effects. Their uniforms are set afresh by Balatro
-- on the next draw. No peer-supplied paths or shader source are accepted.
local function edition(op)
    local sh = op.shader
    sh:send("texture_details", op.details)
    sh:send("image_details", op.dims)
    sh:send("shadow", false)
    sh:send("hovering", 0)
    sh:send("dissolve", 0)
    sh:send(op[15], {op[16]/100,op[17]/100})
    lg.setShader(sh)
end

-- Render at double size once per update. The canvas also clips UI that
-- Balatro parks outside of the visible table during transitions.
local function render(frame, width)
    local w = math.min(width*2, 2560)
    local h = math.max(1, round(w*frame.ratio))
    if not canvas or canvas:getWidth() ~= w or canvas:getHeight() ~= h then
        canvas = lg.newCanvas(w,h)
    end
    lg.origin()
    lg.setScissor()
    lg.setCanvas(canvas)
    lg.clear(0.12,0.41,0.31,1)
    background(frame.bg, w, h)
    lg.translate(0, h/2)
    lg.scale(w/1000)
    lg.setLineWidth(1.5)
    for _, op in ipairs(frame.ops) do
        local c = op[2]
        lg.setColor(math.floor(c/16777216)/255, math.floor(c/65536)%256/255, math.floor(c/256)%256/255, c%256/255)
        if op.points then
            lg.polygon(op[1] == 4 and "line" or "fill", op.points)
        elseif op.quad then
            if op.shader then pcall(edition, op) end
            lg.draw(op.image, op.quad, op[3],op[4],op[7]/1000,op.sx,op.sy)
            if op.shader then lg.setShader() end
        elseif op[1] == 3 then
            lg.print(op[8], frame.font, op[3],op[4],op[7]/1000,op.sx,op.sy)
        end
    end
end

function scene.paint(data, w, h)
    if previous ~= data then
        previous, cache = data, nil
        local frame = decode(data)
        if frame then
            lg.push("all")
            local ok, err = pcall(render, frame, w)
            lg.pop()
            if not ok then error(err,0) end
            cache = frame
        end
    end
    if not cache then return false end
    local mx, my = love.mouse.getPosition()
    mx = mx - (lg.getWidth() - w)
    local over = mx >= 0 and mx < w and my >= 0 and my < h and love.window.hasMouseFocus()
    zoom = zoom + ((over and 1.95 or 1) - zoom) * math.min(1, love.timer.getDelta()*14)
    local width = math.min(w,h*0.87/cache.ratio)
    local scale = width/canvas:getWidth()*zoom
    local x = (w-width)/2 - (zoom-1)*width*math.min(1,math.max(0,mx/w))
    local y = (h-canvas:getHeight()*scale)/2
    lg.setColor(0.08,0.16,0.18,1)
    lg.rectangle("fill",0,0,w,h)
    lg.setColor(1,1,1,1)
    lg.draw(canvas, x,y,0,scale,scale)
    return y
end
return scene
