--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@class VoiceTokenModule
local tokenModule = {}

local K = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local mask32 = 0xffffffff
local b64Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_'
local generatedCount = 0

---@param x integer
---@param bits integer
---@return integer
local function rrot(x, bits)
    return ((x >> bits) | (x << (32 - bits))) & mask32
end

---@param msg string
---@return string
function tokenModule.sha256(msg)
    local h0, h1, h2, h3 = 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
    local h4, h5, h6, h7 = 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19

    local bitLen = #msg * 8
    msg = msg .. '\128' .. string.rep('\0', (55 - #msg) % 64) .. string.pack('>I8', bitLen)

    local w = {}
    for chunk = 1, #msg, 64 do
        for i = 0, 15 do
            w[i] = (string.unpack('>I4', msg, chunk + i * 4))
        end

        for i = 16, 63 do
            local a, b = w[i - 15], w[i - 2]
            local s0 = rrot(a, 7) ~ rrot(a, 18) ~ (a >> 3)
            local s1 = rrot(b, 17) ~ rrot(b, 19) ~ (b >> 10)
            w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & mask32
        end

        local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
        for i = 0, 63 do
            local sum1 = rrot(e, 6) ~ rrot(e, 11) ~ rrot(e, 25)
            local ch = (e & f) ~ ((~e) & g)
            local t1 = (h + sum1 + ch + K[i + 1] + w[i]) & mask32
            local sum0 = rrot(a, 2) ~ rrot(a, 13) ~ rrot(a, 22)
            local maj = (a & b) ~ (a & c) ~ (b & c)
            local t2 = (sum0 + maj) & mask32
            h, g, f, e, d, c, b, a = g, f, e, (d + t1) & mask32, c, b, a, (t1 + t2) & mask32
        end

        h0, h1, h2, h3 = (h0 + a) & mask32, (h1 + b) & mask32, (h2 + c) & mask32, (h3 + d) & mask32
        h4, h5, h6, h7 = (h4 + e) & mask32, (h5 + f) & mask32, (h6 + g) & mask32, (h7 + h) & mask32
    end

    return string.pack('>I4I4I4I4I4I4I4I4', h0, h1, h2, h3, h4, h5, h6, h7)
end

---@param str string
---@param xorByte integer
---@return string
local function xorEach(str, xorByte)
    return (str:gsub('.', function(c)
        return string.char(c:byte() ~ xorByte)
    end))
end

---@param key string
---@param msg string
---@return string
function tokenModule.hmac(key, msg)
    if #key > 64 then
        key = tokenModule.sha256(key)
    end
    key = key .. string.rep('\0', 64 - #key)
    return tokenModule.sha256(xorEach(key, 0x5c) .. tokenModule.sha256(xorEach(key, 0x36) .. msg))
end

---@param data string
---@return string
function tokenModule.b64url(data)
    local out = table.create(math.ceil(#data / 3) * 4, 0)
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = (a << 16) | ((b or 0) << 8) | (c or 0)
        out[#out + 1] = b64Alphabet:sub((n >> 18) + 1, (n >> 18) + 1)
        out[#out + 1] = b64Alphabet:sub(((n >> 12) & 63) + 1, ((n >> 12) & 63) + 1)
        if b then
            out[#out + 1] = b64Alphabet:sub(((n >> 6) & 63) + 1, ((n >> 6) & 63) + 1)
        end
        if c then
            out[#out + 1] = b64Alphabet:sub((n & 63) + 1, (n & 63) + 1)
        end
    end
    return table.concat(out)
end

---Sign an HS256 JWT token for LiveKit.
---@param key string
---@param secret string
---@param claims table
---@param ttlSeconds number
---@return string?
function tokenModule.sign(key, secret, claims, ttlSeconds)
    if key == '' or secret == '' then return nil end

    local now = os.time()
    local body = {}
    for k, v in pairs(claims or {}) do
        body[k] = v
    end
    body.iss = key
    body.nbf = now - 10
    body.exp = now + math.max(10, math.floor(tonumber(ttlSeconds) or 60))

    local headerSeg = tokenModule.b64url(json.encode({ alg = 'HS256', typ = 'JWT' }))
    local bodySeg = tokenModule.b64url(json.encode(body))
    local payload = ('%s.%s'):format(headerSeg, bodySeg)

    return ('%s.%s'):format(payload, tokenModule.b64url(tokenModule.hmac(secret, payload)))
end

---Generate an opaque, unguessable 16-hex-character participant identity.
---@param secret? string
---@return string
function tokenModule.randomId(secret)
    generatedCount += 1
    local seed = ('voice-id|%d|%d|%s|%d|%d'):format(
        generatedCount,
        os.time(),
        tostring(os.clock()),
        GetGameTimer(),
        math.random(0, 0x7fffffff)
    )
    local digest = (type(secret) == 'string' and secret ~= '') and tokenModule.hmac(secret, seed) or tokenModule.sha256(seed)
    return (digest:sub(1, 8):gsub('.', function(c)
        return ('%02x'):format(c:byte())
    end))
end

return tokenModule

