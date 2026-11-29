--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@class SecurityGuard : OxClass
---@field private bridge QboxBridge
---@field private buckets table<string, table<integer, { tokens: number, at: integer }>>
---@field private deadOverrideFn? fun(src: integer): boolean
local SecurityGuard = lib.class('SecurityGuard')

---@param bridge QboxBridge
function SecurityGuard:constructor(bridge)
    self.private.bridge = bridge
    self.private.buckets = {}
    self.private.deadOverrideFn = nil

    AddEventHandler('playerDropped', function()
        self:purgePlayer(source)
    end)
end

---@param fn fun(src: integer): boolean
function SecurityGuard:setDeadChecker(fn)
    self.private.deadOverrideFn = fn
end

---@param src integer
function SecurityGuard:purgePlayer(src)
    for _, list in pairs(self.private.buckets) do
        list[src] = nil
    end
end

---@param n number
---@param lo? number
---@param hi? number
---@return number
local function clampNumber(n, lo, hi)
    if lo and n < lo then n = lo end
    if hi and n > hi then n = hi end
    return n
end

---@param value unknown
---@return boolean
local function isFiniteNumber(value)
    return type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge
end

---@param spec ValidationParamSpec
---@param raw unknown
---@return boolean ok
---@return any parsedOrReason
function SecurityGuard:validateParam(spec, raw)
    local key, kind, argA, argB, defaultVal = spec[1], spec[2], spec[3], spec[4], spec[5]

    if kind == 'bool' then
        if type(raw) ~= 'boolean' then return false, key end
        return true, raw
    end

    if kind == 'id' then
        local num = tonumber(raw)
        local n = num and math.floor(num) == num and isFiniteNumber(num) and math.tointeger(num) or nil
        if not n then return false, key end
        if argA and n < argA then return false, key end
        if argB and n > argB then return false, key end
        return true, n
    end

    if kind == 'int' then
        local num = tonumber(raw)
        local n = num and math.floor(num) == num and isFiniteNumber(num) and math.tointeger(num) or nil
        if not n then
            if defaultVal ~= nil then return true, defaultVal end
            return false, key
        end
        return true, clampNumber(n, argA, argB)
    end

    if kind == 'number' then
        local n = tonumber(raw)
        if not isFiniteNumber(n) then
            if defaultVal ~= nil then return true, defaultVal end
            return false, key
        end
        return true, clampNumber(n, argA, argB)
    end

    if kind == 'string' then
        if raw == nil and argB ~= nil then return true, argB end
        if type(raw) ~= 'string' then return false, key end
        local maxLen = tonumber(argA) or 255
        if #raw > maxLen then
            raw = raw:sub(1, maxLen)
        end
        return true, raw
    end

    if kind == 'enum' then
        if type(argA) ~= 'table' or not lib.table.contains(argA, raw) then
            return false, key
        end
        return true, raw
    end

    if kind == 'vec3' then
        if type(raw) ~= 'vector3' and type(raw) ~= 'table' then return false, key end
        local x, y, z = tonumber(raw.x), tonumber(raw.y), tonumber(raw.z)
        if not isFiniteNumber(x) or not isFiniteNumber(y) or not isFiniteNumber(z) then
            return false, key
        end
        return true, vec3(x, y, z)
    end

    return false, key
end

---@param channelName string
---@param src integer
---@param opts SecureEventOptions
---@param rawArgs any[]
---@return boolean ok
---@return QboxPlayer? player
---@return any[]? parsed
function SecurityGuard:authorize(channelName, src, opts, rawArgs)
    if not src or src <= 0 or GetPlayerName(src) == nil then
        return false
    end

    local bridge = self.private.bridge
    local player = bridge:getPlayer(src)

    if not opts.allowUnloaded and not player then
        if opts.onReject then opts.onReject(src, 'unloaded') end
        return false
    end

    if opts.whileDead ~= true then
        local dead = (self.private.deadOverrideFn and self.private.deadOverrideFn(src)) or bridge:isDead(src, player)
        if dead then
            if opts.onReject then opts.onReject(src, 'dead') end
            return false
        end
    end

    local rateMs = tonumber(opts.rateLimit) or 200
    local burst = tonumber(opts.burst) or 5
    local bucketMap = self.private.buckets[channelName]
    local now = GetGameTimer()
    local bucket = bucketMap[src]

    if not bucket then
        bucket = { tokens = burst, at = now }
        bucketMap[src] = bucket
    else
        bucket.tokens = math.min(burst, bucket.tokens + (now - bucket.at) / rateMs)
        bucket.at = now
    end

    if bucket.tokens < 1 then
        if opts.onReject then opts.onReject(src, 'rate_limited') end
        return false
    end
    bucket.tokens -= 1

    local params = opts.params or {}
    local parsed = table.create(#params, 0)

    for i = 1, #params do
        local ok, value = self:validateParam(params[i], rawArgs[i])
        if not ok then
            if opts.onReject then opts.onReject(src, tostring(value)) end
            return false
        end
        parsed[i] = value
    end

    return true, player, parsed
end

---Register a secured server net event with immediate source capture, auth, rate limit, and schema checks.
---@param eventName string
---@param opts SecureEventOptions
---@param handler fun(src: integer, player: QboxPlayer?, ...: any)
function SecurityGuard:registerNetEvent(eventName, opts, handler)
    opts = opts or {}
    self.private.buckets[eventName] = {}

    RegisterNetEvent(eventName, function(...)
        local src = source
        local incoming = table.pack(...)
        local ok, player, parsed = self:authorize(eventName, src, opts, incoming)
        if not ok then return end

        local paramCount = opts.params and #opts.params or 0
        handler(src, player, table.unpack(parsed, 1, paramCount))
    end)
end

---Register a secured ox_lib callback with identical auth, rate limit, and schema checks.
---@param callbackName string
---@param opts SecureEventOptions
---@param handler fun(src: integer, player: QboxPlayer?, ...: any): ...
function SecurityGuard:registerCallback(callbackName, opts, handler)
    opts = opts or {}
    local bucketKey = 'cb:' .. callbackName
    self.private.buckets[bucketKey] = {}

    lib.callback.register(callbackName, function(src, ...)
        local incoming = table.pack(...)
        local ok, player, parsed = self:authorize(bucketKey, src, opts, incoming)
        if not ok then return false, 'rejected' end

        local paramCount = opts.params and #opts.params or 0
        return handler(src, player, table.unpack(parsed, 1, paramCount))
    end)
end

return SecurityGuard

