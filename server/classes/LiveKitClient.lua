--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local serverConfig = require 'server.modules.config'
local tokenModule = require 'server.modules.token'

---@class LiveKitClient : OxClass
---@field private builtin BuiltinServer
---@field private adminTokens table<string, { token: string, untilAt: integer, key: string }>
local LiveKitClient = lib.class('LiveKitClient')

---@param builtin BuiltinServer
function LiveKitClient:constructor(builtin)
    self.private.builtin = builtin
    self.private.adminTokens = {}
end

---@return string
function LiveKitClient:getApiUrl()
    if self.private.builtin.enabled then
        return self.private.builtin:getApiUrl() or serverConfig.get().api
    end
    return serverConfig.get().api
end

---@return string key
---@return string secret
function LiveKitClient:getCredentials()
    if self.private.builtin.enabled then
        local key, secret = self.private.builtin:getCredentials()
        return key or '', secret or ''
    end
    local cfg = serverConfig.get()
    return cfg.key, cfg.secret
end

---@return string
function LiveKitClient:getPlayerUrl()
    if self.private.builtin.enabled then
        return self.private.builtin.url
    end
    return serverConfig.get().url
end

---@return { builtin: boolean, url: string, api: string, key: boolean, secret: integer }
function LiveKitClient:getSettings()
    local key, secret = self:getCredentials()
    return {
        builtin = self.private.builtin.enabled,
        url = self:getPlayerUrl(),
        api = self:getApiUrl(),
        key = key ~= '',
        secret = #secret,
    }
end

---@return string
function LiveKitClient:randomIdentity()
    local _, secret = self:getCredentials()
    return tokenModule.randomId(secret)
end

---@param claims table
---@param ttlSeconds number
---@return string?
function LiveKitClient:createToken(claims, ttlSeconds)
    local key, secret = self:getCredentials()
    return tokenModule.sign(key, secret, claims, ttlSeconds)
end

---@param room? string
---@return string?
function LiveKitClient:getAdminToken(room)
    local keyName = room or ''
    local key = self:getCredentials()
    local cached = self.private.adminTokens[keyName]
    local now = os.time()

    if cached and cached.key == key and now < cached.untilAt - 60 then
        return cached.token
    end

    local token = self:createToken({
        video = { roomAdmin = true, roomCreate = true, roomList = true, room = room },
    }, 600)

    if token then
        self.private.adminTokens[keyName] = { token = token, untilAt = now + 600, key = key }
    end

    return token
end

---@param text? string
---@return table?
local function safeDecodeJson(text)
    if type(text) ~= 'string' or text == '' then return nil end
    local ok, decoded = pcall(json.decode, text)
    return ok and type(decoded) == 'table' and decoded or nil
end

---@param status integer
---@param text? string
---@return string
function LiveKitClient:explainError(status, text)
    local api = self:getApiUrl()
    if status == 0 then
        if self.private.builtin.enabled then
            return self.private.builtin:getWhy()
                or ('the built-in voice server is not answering at %s (whip_voice_remade/bin/logs/livekit.log says why)'):format(api)
        end
        return ('the voice server is not answering at %s — is it running, and is whip_voice_api its address?'):format(api)
    end

    if status == 401 then
        if self.private.builtin.enabled then
            return 'the built-in voice server refused our key: restart whip_voice_remade'
        end
        return 'the voice server refused our key — whip_voice_key / whip_voice_secret in server.cfg are not one of its key pairs'
    end

    local decoded = safeDecodeJson(text)
    local msg = (decoded and (decoded.msg or decoded.code)) or tostring(text or '')
    return ('the voice server answered %s: %s'):format(tostring(status), msg:sub(1, 200))
end

---@param method string
---@param body? table
---@param cb? fun(ok: boolean, reply: table | string)
function LiveKitClient:call(method, body, cb)
    cb = cb or function() end
    local token = self:getAdminToken(body and body.room)

    if not token then
        if self.private.builtin.enabled then
            cb(false, self.private.builtin:getWhy() or 'the built-in voice server has no keys yet')
        else
            cb(false, 'whip_voice_key / whip_voice_secret are not set in server.cfg')
        end
        return
    end

    local payload = (body and next(body)) and json.encode(body) or '{}'
    PerformHttpRequest(('%s/twirp/livekit.RoomService/%s'):format(self:getApiUrl(), method), function(status, text)
        if status == 200 then
            cb(true, safeDecodeJson(text) or {})
        else
            cb(false, self:explainError(status, text))
        end
    end, 'POST', payload, {
        ['Content-Type'] = 'application/json',
        ['Authorization'] = 'Bearer ' .. token,
    })
end

---@param cb fun(ok: boolean, reason: string)
function LiveKitClient:check(cb)
    local builtin = self.private.builtin
    if builtin.enabled then
        if not builtin:isReady() then
            return cb(false, builtin:getWhy() or 'built-in voice server not ready')
        end

        return self:call('ListRooms', nil, function(ok, reply)
            if not ok then return cb(false, tostring(reply)) end
            cb(true, ('built-in voice server OK (LiveKit %s; players\' games send voices to %s)'):format(
                tostring(builtin:getStateSnapshot().version),
                builtin:getPorts()
            ))
        end)
    end

    local settings = self:getSettings()
    if settings.url == '' then
        return cb(false, 'whip_voice_url is not set in server.cfg (see docs/SETUP.md)')
    end
    if not settings.url:match('^wss://') then
        return cb(false, ('whip_voice_url must start with wss://, not "%s"'):format(settings.url))
    end
    if not settings.key then
        return cb(false, 'whip_voice_key is not set in server.cfg')
    end
    if settings.secret < 32 then
        return cb(false, 'whip_voice_secret is missing or too short (minimum 32 chars)')
    end

    self:call('ListRooms', nil, function(ok, reply)
        if ok then
            cb(true, ('voice server OK (players connect to %s)'):format(settings.url))
        else
            cb(false, tostring(reply))
        end
    end)
end

return LiveKitClient
