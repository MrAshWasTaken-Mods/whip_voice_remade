--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local serverConfig = require 'server.modules.config'
local soundRecipe = require 'shared.soundRecipe'
local voiceData = lib.load('data.voice')
local megaphoneData = lib.load('data.megaphone')

local worldMaxRange = 300.0
local maxPlaces = 32
local maxOffset = 10.0
local atHelp = 'at is { netId = n, offset?, model? }, { coords = vector3, model? }, or a list of them'

---@param value unknown
---@return boolean
local function isFinite(value)
    return type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge
end

---@param container table | vector3
---@param key string
---@param index integer
---@return number?
local function readCoord(container, key, index)
    local ok, raw = pcall(function()
        return container[key] or container[index]
    end)
    local num = ok and tonumber(raw) or nil
    if not num or not isFinite(num) or math.abs(num) >= 1e6 then return nil end
    return num
end

---@param model unknown
---@return integer?
local function parseModel(model)
    if type(model) == 'string' then
        return model ~= '' and #model <= 64 and joaat(model) or nil
    end
    local num = tonumber(model)
    return num and math.floor(num) == num and math.tointeger(num) or nil
end

---@param range unknown
---@param full unknown
---@return number
---@return number?
local function normalizeReach(range, full)
    local r = math.max(2.0, math.min(worldMaxRange, tonumber(range) or 12.0))
    local f = tonumber(full)
    f = (f and isFinite(f) and f > 0) and math.min(f, r) or nil
    return r, f
end

---@class VoiceBotRecord
---@field key string
---@field identity string
---@field name string
---@field owner string
---@field duration number
---@field made integer
---@field plays integer
---@field stopping? boolean
---@field lineId? string
---@field radio? number
---@field onDone? fun(key: string, reason: string)
---@field world? table

---@class VoiceBotManager : OxClass
---@field private builtin BuiltinServer
---@field private livekit LiveKitClient
---@field private registry PlayerRegistry
---@field private scheduler HearingScheduler
---@field private lineManager LineManager
---@field private radioManager? RadioManager
---@field private bots table<string, VoiceBotRecord>
---@field private counter integer
local VoiceBotManager = lib.class('VoiceBotManager')

---@param builtin BuiltinServer
---@param livekit LiveKitClient
---@param registry PlayerRegistry
---@param scheduler HearingScheduler
---@param lineManager LineManager
function VoiceBotManager:constructor(builtin, livekit, registry, scheduler, lineManager)
    self.private.builtin = builtin
    self.private.livekit = livekit
    self.private.registry = registry
    self.private.scheduler = scheduler
    self.private.lineManager = lineManager
    self.private.bots = {}
    self.private.counter = 0

    builtin:onBotRestart(function()
        self:removeAll('failed')
    end)

    AddEventHandler('onResourceStop', function(res)
        for key, bot in pairs(self.private.bots) do
            if res == cache.resource or bot.owner == res then
                bot.onDone = nil
                self:remove(key, 'removed')
            end
        end
    end)
end

---@param radioManager RadioManager
function VoiceBotManager:setRadioManager(radioManager)
    self.private.radioManager = radioManager
end

---@return string
function VoiceBotManager:getServiceUrl()
    if self.private.builtin.enabled then
        return (self.private.builtin:getBotEndpoint()) or 'http://127.0.0.1:7899'
    end
    local url = serverConfig.get().botServiceUrl
    return url ~= '' and url or 'http://127.0.0.1:7899'
end

---@return string
function VoiceBotManager:getServiceToken()
    if self.private.builtin.enabled then
        local url, token = self.private.builtin:getBotEndpoint()
        return url and token or ''
    end
    return serverConfig.get().botServiceToken
end

---@return string
function VoiceBotManager:getUnavailableReason()
    if self.private.builtin.enabled then
        return self.private.builtin:getBotWhy()
    end
    return 'whip_voicebot_token is not set in server.cfg (docs/SETUP.md)'
end

---@return string
function VoiceBotManager:getRoomWsUrl()
    return (self.private.livekit:getApiUrl():gsub('^http', 'ws'))
end

---@param status integer
---@param data? table
---@return string
function VoiceBotManager:explainServiceError(status, data)
    if status == 0 then
        return (data and data.error) or (self.private.builtin.enabled and self.private.builtin:getBotWhy())
            or 'the voice bot service is not running'
    end
    return (data and data.error) or ('the voice bot service answered ' .. tostring(status))
end

---@param method string
---@param path string
---@param body? table
---@return integer status
---@return table? data
function VoiceBotManager:request(method, path, body)
    local token = self:getServiceToken()
    if token == '' then
        return 0, { ok = false, error = self:getUnavailableReason() }
    end

    local p = promise.new()
    PerformHttpRequest(self:getServiceUrl() .. path, function(status, text)
        local ok, data = pcall(json.decode, text or '')
        p:resolve({ status, ok and type(data) == 'table' and data or nil })
    end, method, body and json.encode(body) or '', {
        ['Content-Type'] = 'application/json',
        ['Authorization'] = 'Bearer ' .. token,
    })

    local result = Citizen.Await(p)
    return result[1], result[2]
end

---@param method string
---@param path string
---@param body? table
function VoiceBotManager:sendFireAndForget(method, path, body)
    local token = self:getServiceToken()
    if token == '' then return end

    PerformHttpRequest(self:getServiceUrl() .. path, function() end, method, body and json.encode(body) or '', {
        ['Content-Type'] = 'application/json',
        ['Authorization'] = 'Bearer ' .. token,
    })
end

---@param key any
---@return boolean
function VoiceBotManager:hasKey(key)
    return self.private.bots[key] ~= nil
end

---@return boolean
function VoiceBotManager:hasActiveBots()
    return next(self.private.bots) ~= nil
end

---@param key any
---@return string?
function VoiceBotManager:identityOf(key)
    local bot = self.private.bots[key]
    return bot and bot.identity or nil
end

---@param world table
---@return { x: number, y: number, z: number, bucket: integer }[]
local function resolveWorldPoints(world)
    local out = {}
    for _, pt in ipairs(world.points) do
        if pt.netId then
            local ent = NetworkGetEntityFromNetworkId(pt.netId)
            if ent ~= 0 and DoesEntityExist(ent) then
                local coords = GetEntityCoords(ent)
                out[#out + 1] = {
                    x = coords.x,
                    y = coords.y,
                    z = coords.z,
                    bucket = GetEntityRoutingBucket(ent),
                }
            end
        else
            out[#out + 1] = { x = pt.x, y = pt.y, z = pt.z, bucket = world.bucket or 0 }
        end
    end
    return out
end

---@param world table
---@return { x: number, y: number, z: number, bucket: integer }?
---@return number? spread
local function getWorldMiddle(world)
    local pts = resolveWorldPoints(world)
    if #pts == 0 then return nil end
    if #pts == 1 then return pts[1], 0 end

    local sx, sy, sz = 0.0, 0.0, 0.0
    for _, p in ipairs(pts) do
        sx += p.x
        sy += p.y
        sz += p.z
    end
    sx /= #pts
    sy /= #pts
    sz /= #pts

    local spread = 0.0
    for _, p in ipairs(pts) do
        local d = math.sqrt((p.x - sx) ^ 2 + (p.y - sy) ^ 2 + (p.z - sz) ^ 2)
        if d > spread then spread = d end
    end

    return { x = sx, y = sy, z = sz, bucket = pts[1].bucket }, spread
end

---@param world table
---@return number
local function getWorldRange(world)
    if world.megaphone then
        return world.range * (tonumber(megaphoneData.rangeMultiplier) or 6.0)
    end
    return world.range
end

---@param players table[]
---@return table[]
function VoiceBotManager:talkers(players)
    local out = table.create(#players, 0)
    for i = 1, #players do
        out[i] = players[i]
    end

    for key, bot in pairs(self.private.bots) do
        if bot.lineId then
            local entry = {
                src = key,
                bot = true,
                speaks = true,
                bucket = -1,
                x = 0.0,
                y = 0.0,
                z = 0.0,
                range = 0,
            }

            if bot.world then
                local mid = getWorldMiddle(bot.world)
                if mid then
                    entry.placed = true
                    entry.bucket = mid.bucket
                    entry.x = mid.x
                    entry.y = mid.y
                    entry.z = mid.z
                    out[#out + 1] = entry
                end
            else
                out[#out + 1] = entry
            end
        end
    end

    return out
end

---@param players table[]
---@return table[]
function VoiceBotManager:inWorld(players)
    local out
    for key, bot in pairs(self.private.bots) do
        local w = bot.world
        local mid, spread
        if w then
            mid, spread = getWorldMiddle(w)
        end

        if mid then
            if not out then
                out = table.create(#players, 0)
                for i = 1, #players do
                    out[i] = players[i]
                end
            end

            out[#out + 1] = {
                src = key,
                bot = true,
                speaks = true,
                bucket = mid.bucket,
                x = mid.x,
                y = mid.y,
                z = mid.z,
                range = getWorldRange(w) + (spread or 0),
            }
        end
    end

    return out or players
end

---@param key any
---@return table?
function VoiceBotManager:worldEntry(key)
    local bot = self.private.bots[key]
    if not (bot and bot.world) then return nil end

    local w = bot.world
    local fx = w.megaphone and 'megaphone' or w.sound
    local entry = {
        id = bot.identity,
        range = getWorldRange(w),
        full = w.full,
        fx = fx,
        mu = w.music or nil,
    }

    if #w.points == 1 and w.points[1].netId and not w.points[1].off then
        entry.ent = w.points[1].netId
    else
        entry.pts = {}
        for i, p in ipairs(w.points) do
            if p.netId then
                entry.pts[i] = { ent = p.netId, off = p.off, model = p.off and p.model or nil }
            else
                entry.pts[i] = { at = { p.x, p.y, p.z }, model = p.model }
            end
        end
    end

    return entry
end

---@param key string
---@param allowIds string[]
---@param radioIds? string[]
function VoiceBotManager:allow(key, allowIds, radioIds)
    local bot = self.private.bots[key]
    if not bot then return end
    self:sendFireAndForget('POST', '/calls/' .. bot.identity .. '/allow', {
        allow = allowIds,
        radio = radioIds or {},
    })
end

---@param reason? string
function VoiceBotManager:removeAll(reason)
    local keys = {}
    for key in pairs(self.private.bots) do
        keys[#keys + 1] = key
    end
    for _, key in ipairs(keys) do
        self:remove(key, reason)
    end
end

---@param key string
---@param reason? string
function VoiceBotManager:remove(key, reason)
    local bot = self.private.bots[key]
    if not bot then return end

    self.private.bots[key] = nil

    if bot.onDone then
        local fn, why = bot.onDone, reason or 'removed'
        bot.onDone = nil
        CreateThread(function()
            local ok, err = pcall(fn, key, why)
            if not ok then
                lib.print.error(('%s onDone failed: %s'):format(bot.owner, tostring(err)))
            end
        end)
    end

    local line = bot.lineId and self.private.lineManager:getLineObject(bot.lineId)
    if line and line:hasMember(key) then
        self.private.lineManager:leave(bot.lineId, key, reason or 'removed')
    end

    self.private.scheduler:dropIdentity(key, bot.identity)
    self:sendFireAndForget('DELETE', '/calls/' .. bot.identity)
end

---@param audio string
---@return string?
---@return string?
function VoiceBotManager:resolveResourceAudio(audio)
    local res, path = audio:match('^@([%w_%-%.]+)/([%w%-%._/]+)$')
    if not res or path:find('..', 1, true) then
        return nil, "a resource's recording is '@resource/folder/file.ogg'"
    end

    local ext = (path:match('%.(%w+)$') or ''):lower()
    if ext ~= 'mp3' and ext ~= 'ogg' and ext ~= 'wav' then
        return nil, 'only mp3, ogg and wav files are played'
    end

    if GetResourceState(res) ~= 'started' then
        return nil, ('the resource %s is not started'):format(res)
    end

    local root = GetResourcePath(res)
    if type(root) ~= 'string' or root == '' then
        return nil, ('the resource %s has no folder'):format(res)
    end

    return (root:gsub('[\\/]+$', '')) .. '/' .. path
end

---@param audio unknown
---@return string?
---@return string?
function VoiceBotManager:normalizeAudio(audio)
    if type(audio) ~= 'string' or audio == '' or #audio > 255 then
        return nil, "audio is a recording link or '@resource/file.ogg'"
    end

    if audio:sub(1, 1) == '@' then
        local file, err = self:resolveResourceAudio(audio)
        if not file then return nil, err end
        return 'file:' .. file
    end

    if not audio:match('^https?://') or audio:find('..', 1, true) then
        return nil, 'audio URL must be http(s) without path traversal'
    end

    return audio
end

---@param rawPoint unknown
---@return table?
---@return string?
function VoiceBotManager:parsePlace(rawPoint)
    if type(rawPoint) ~= 'table' or soundRecipe.isFuncRef(rawPoint) then
        return nil, atHelp
    end

    local netIdRaw = rawget(rawPoint, 'netId')
    if netIdRaw ~= nil then
        local num = tonumber(netIdRaw)
        local netId = num and math.floor(num) == num and math.tointeger(num) or nil
        if not netId or netId <= 0 then return nil, atHelp end

        local ent = NetworkGetEntityFromNetworkId(netId)
        if ent == 0 or not DoesEntityExist(ent) then return nil, 'no entity with that netId' end

        local off = rawget(rawPoint, 'offset')
        if off == nil then return { netId = netId } end
        if type(off) ~= 'vector3' and (type(off) ~= 'table' or soundRecipe.isFuncRef(off)) then
            return nil, 'offset is a vector3'
        end

        local ox, oy, oz = readCoord(off, 'x', 1), readCoord(off, 'y', 2), readCoord(off, 'z', 3)
        if not (ox and oy and oz) or math.sqrt(ox * ox + oy * oy + oz * oz) > maxOffset then
            return nil, ('offset must be within %d m of the entity'):format(maxOffset)
        end

        return { netId = netId, off = { ox + 0.0, oy + 0.0, oz + 0.0 }, model = parseModel(rawget(rawPoint, 'model')) }
    end

    local c = rawget(rawPoint, 'coords')
    local isVec = type(c) == 'vector3' or type(c) == 'vector4'
    if not isVec and (type(c) ~= 'table' or soundRecipe.isFuncRef(c)) then
        return nil, atHelp
    end

    local x, y, z = readCoord(c, 'x', 1), readCoord(c, 'y', 2), readCoord(c, 'z', 3)
    if not (x and y and z) then
        return nil, 'coords must be a vector3'
    end

    return { x = x + 0.0, y = y + 0.0, z = z + 0.0, model = parseModel(rawget(rawPoint, 'model')) }
end

---@param rawAt unknown
---@return table[]?
---@return string?
function VoiceBotManager:parsePlaces(rawAt)
    if type(rawAt) ~= 'table' or soundRecipe.isFuncRef(rawAt) then
        return nil, atHelp
    end

    if rawget(rawAt, 'netId') ~= nil or rawget(rawAt, 'coords') ~= nil then
        local single, err = self:parsePlace(rawAt)
        if not single then return nil, err end
        return { single }
    end

    local count = #rawAt
    if count == 0 then return nil, atHelp end
    if count > maxPlaces then return nil, ('at most %d places'):format(maxPlaces) end

    local out = table.create(count, 0)
    for i = 1, count do
        local pt, err = self:parsePlace(rawget(rawAt, i))
        if not pt then return nil, ('place %d: %s'):format(i, tostring(err)) end
        out[i] = pt
    end

    return out
end

---@param owner string
---@param spec table
---@return string? key
---@return number | string? durationOrReason
function VoiceBotManager:create(owner, spec)
    local room = self.private.registry:getRoom()
    if not room then return nil, 'voice is still starting' end

    local name = type(spec.name) == 'string' and spec.name:sub(1, 80) or 'Caller'
    local audio, audioErr
    if not spec.world then
        audio, audioErr = self:normalizeAudio(spec.audio)
        if not audio then return nil, audioErr end
    end

    local identity = self.private.livekit:randomIdentity()
    local token = self.private.livekit:createToken({
        sub = identity,
        name = name,
        video = {
            room = room,
            roomJoin = true,
            canPublish = true,
            canPublishSources = { 'microphone' },
            canSubscribe = false,
            canPublishData = false,
        },
    }, 600)

    if not token then
        return nil, self.private.builtin.enabled
            and (self.private.builtin:getWhy() or 'no voice keys yet')
            or 'server.cfg has no whip_voice_key / whip_voice_secret'
    end

    local roomOk, roomErr = self.private.registry:ensureRoom()
    if not roomOk then return nil, roomErr end

    local waitSec = tonumber(voiceData.voiceBot and voiceData.voiceBot.waitSeconds) or 5
    local deadline = GetGameTimer() + math.floor(waitSec * 1000)
    local status, data

    repeat
        status, data = self:request('POST', '/calls', {
            id = identity,
            url = self:getRoomWsUrl(),
            token = token,
            audio = audio,
            allow = {},
            keep = spec.world ~= nil,
            radio = spec.world ~= nil,
        })
        if status ~= 429 then break end
        Wait(500)
    until GetGameTimer() > deadline

    if status ~= 200 or not (data and data.ok) then
        return nil, status == 429 and 'every voice bot line is in use' or self:explainServiceError(status, data)
    end

    self.private.counter += 1
    local key = 'bot:' .. self.private.counter
    local duration = tonumber(data.duration) or 0

    self.private.bots[key] = {
        key = key,
        identity = identity,
        name = name,
        owner = owner,
        duration = duration,
        made = GetGameTimer(),
        world = spec.world,
        plays = 0,
    }

    if spec.world then
        self.private.scheduler:wake()
    end

    return key, duration
end

---@param owner string
---@param spec table
---@return string? key
---@return number | string? durationOrReason
function VoiceBotManager:createWorld(owner, spec)
    local points, err = self:parsePlaces(rawget(spec, 'at'))
    if not points then return nil, err end

    local range, full = normalizeReach(rawget(spec, 'range'), nil)
    local bucket = math.tointeger(tonumber(rawget(spec, 'bucket'))) or 0

    return self:create(owner, {
        name = rawget(spec, 'name'),
        world = {
            points = points,
            range = range,
            full = full,
            bucket = bucket,
            music = rawget(spec, 'music') == true or nil,
        },
    })
end

---@param key string
---@param lineId string
---@return boolean
---@return string?
function VoiceBotManager:joinLine(key, lineId)
    local bot = self.private.bots[key]
    if not bot then return false, 'no such voice bot' end

    local line = self.private.lineManager:getLineObject(lineId)
    if not line then return false, 'no such line' end
    if bot.lineId and bot.lineId ~= lineId then return false, 'it is on another line' end

    bot.lineId = lineId
    return self.private.lineManager:join(lineId, key)
end

---@param key string
---@param freq? number
---@return boolean
---@return string?
function VoiceBotManager:setRadio(key, freq)
    local bot = self.private.bots[key]
    if not (bot and bot.world) then return false, 'no such world voice' end
    if freq ~= nil and bot.radio == freq then return true end

    if freq ~= nil and self.private.radioManager then
        local valid, reason = self.private.radioManager:validateFrequency(freq)
        if not valid then return false, tostring(reason) end
        freq = tonumber(reason) or freq
    end

    if bot.lineId then
        local oldLine = bot.lineId
        bot.lineId = nil
        bot.radio = nil
        local line = self.private.lineManager:getLineObject(oldLine)
        if line and line:hasMember(key) then
            self.private.lineManager:leave(oldLine, key, 'off')
        end
    end

    if freq == nil then return true end
    if not self.private.radioManager then return false, 'radio manager unavailable' end

    local lineId = self.private.radioManager:getOrCreateLineFor(freq)
    if not lineId then return false, 'could not open radio line' end

    local ok, joinErr = self:joinLine(key, lineId)
    if not ok then return false, joinErr end

    bot.radio = freq
    return true
end

---@param key string
---@param onDone? fun(key: string, reason: string)
---@return number? duration
---@return string? reason
function VoiceBotManager:play(key, onDone)
    local bot = self.private.bots[key]
    if not bot then return nil, 'no such voice bot' end

    bot.onDone = onDone
    local status, data = self:request('POST', '/calls/' .. bot.identity .. '/play')
    if status ~= 200 then
        self:remove(key, 'failed')
        return nil, self:explainServiceError(status, data)
    end

    CreateThread(function()
        local limit = GetGameTimer() + bot.duration + 15000
        Wait(math.max(500, bot.duration))
        while self.private.bots[key] == bot and GetGameTimer() < limit do
            local st, d = self:request('GET', '/calls/' .. bot.identity)
            local state = st == 200 and d and d.state or 'gone'
            if state == 'done' or state == 'gone' then break end
            Wait(500)
        end
        if self.private.bots[key] == bot then
            self:remove(key, 'done')
        end
    end)

    return bot.duration
end

---@param key string
---@param audio string
---@param onDone? fun(key: string, reason: string)
---@param opts? table
---@return number? duration
---@return string? reason
function VoiceBotManager:say(key, audio, onDone, opts)
    opts = type(opts) == 'table' and opts or {}
    local bot = self.private.bots[key]
    if not (bot and bot.world) then return nil, 'no such world voice' end

    local normalized, err = self:normalizeAudio(audio)
    if not normalized then return nil, err end

    if bot.onDone then
        local fn = bot.onDone
        bot.onDone = nil
        CreateThread(function()
            pcall(fn, key, 'cut')
        end)
    end

    bot.plays += 1
    bot.stopping = nil
    local playToken = bot.plays
    local loop = opts.loop == true
    local fadeIn = math.max(0, math.min(30000, math.floor(tonumber(opts.fadeIn) or 0)))

    local status, data = self:request('POST', '/calls/' .. bot.identity .. '/play', {
        audio = normalized,
        loop = loop or nil,
        music = opts.music == true or nil,
        fadeIn = fadeIn,
    })

    if status ~= 200 or not (data and data.ok) then
        return nil, self:explainServiceError(status, data)
    end

    local duration = tonumber(data.duration) or 0
    if self.private.bots[key] ~= bot or bot.plays ~= playToken then
        local how = self.private.bots[key] ~= bot and 'removed' or 'cut'
        if onDone then
            CreateThread(function()
                pcall(onDone, key, how)
            end)
        end
        return duration
    end

    bot.onDone = onDone
    CreateThread(function()
        local limit = loop and math.huge or (GetGameTimer() + duration + 15000)
        local every = (loop or duration > 30000) and 1000 or 300
        Wait(loop and 1000 or math.max(300, duration))

        while self.private.bots[key] == bot and bot.plays == playToken and GetGameTimer() < limit do
            local st, d = self:request('GET', '/calls/' .. bot.identity)
            local state = st == 200 and d and d.state or 'gone'
            if state ~= 'playing' then break end
            Wait(every)
        end

        if self.private.bots[key] == bot and bot.plays == playToken and bot.onDone then
            local fn = bot.onDone
            bot.onDone = nil
            local ok, cbErr = pcall(fn, key, bot.stopping and 'stopped' or 'done')
            if not ok then
                lib.print.error(('%s onDone failed: %s'):format(bot.owner, tostring(cbErr)))
            end
        end
    end)

    return duration
end

---@param key string
---@param fadeMs? number
---@return boolean
---@return string?
function VoiceBotManager:stop(key, fadeMs)
    local bot = self.private.bots[key]
    if not (bot and bot.world) then return false, 'no such world voice' end
    if not bot.onDone then return true end

    bot.stopping = true
    local status, data = self:request('POST', '/calls/' .. bot.identity .. '/stop', {
        fade = math.max(0, math.min(30000, math.floor(tonumber(fadeMs) or 0))),
    })

    if status ~= 200 then
        bot.stopping = nil
        return false, self:explainServiceError(status, data)
    end

    return true
end

---@param key string
---@param range number
---@param full? number
---@return boolean
---@return string?
function VoiceBotManager:setWorldRange(key, range, full)
    local bot = self.private.bots[key]
    if not (bot and bot.world) then return false, 'no such world voice' end

    bot.world.range, bot.world.full = normalizeReach(range, full)
    self.private.scheduler:notifyRangeChanged(key)
    return true
end

---@param key string
---@param recipe SoundRecipe | false | nil
---@return boolean
---@return string?
function VoiceBotManager:setWorldSound(key, recipe)
    local bot = self.private.bots[key]
    if not (bot and bot.world) then return false, 'no such world voice' end

    if recipe == false or recipe == nil then
        bot.world.sound = nil
    else
        local validated, err = soundRecipe.validate(recipe)
        if not validated then return false, err end
        bot.world.sound = #validated > 0 and validated or nil
    end

    self.private.scheduler:notifyRangeChanged(key)
    return true
end

---@param owner string
---@param key unknown
---@return VoiceBotRecord?
---@return string?
function VoiceBotManager:getOwnedBot(owner, key)
    local bot = type(key) == 'string' and self.private.bots[key] or nil
    if not bot then return nil, 'no such voice bot (gone?)' end
    if bot.owner ~= owner then return nil, 'that voice bot is not yours' end
    return bot
end

function VoiceBotManager:registerExports()
    local resource = cache.resource

    exports('CreateVoiceBot', function(spec)
        local owner = GetInvokingResource()
        if not owner or owner == resource then return false, 'call it from another resource' end
        if type(spec) ~= 'table' or soundRecipe.isFuncRef(spec) then
            return false, 'a voice bot is { name, audio }'
        end
        local key, result = self:create(owner, {
            name = rawget(spec, 'name'),
            audio = rawget(spec, 'audio'),
        })
        if not key then return false, result end
        return key, result
    end)

    exports('PutVoiceBotOnLine', function(key, lineId)
        local owner = GetInvokingResource()
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end

        local line = self.private.lineManager:getOwnedLine(owner, lineId)
        if not line then return false, 'no such line of yours' end
        return self:joinLine(key, lineId)
    end)

    exports('PlayVoiceBot', function(key, onDone)
        local owner = GetInvokingResource()
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        if onDone ~= nil and not soundRecipe.isCallable(onDone) then return false, 'onDone is a function' end

        local cb = onDone and function(...)
            if GetResourceState(owner) == 'started' then onDone(...) end
        end or nil

        local duration, playErr = self:play(key, cb)
        if not duration then return false, playErr end
        return duration
    end)

    exports('RemoveVoiceBot', function(key)
        local owner = GetInvokingResource()
        if type(key) ~= 'string' or not self.private.bots[key] then return true end
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        self:remove(key, 'removed')
        return true
    end)

    exports('VoiceBotStatus', function()
        local status, data = self:request('GET', '/health')
        if status ~= 200 or not data then return false, self:explainServiceError(status, data) end
        return data
    end)

    exports('CreateWorldVoice', function(spec)
        local owner = GetInvokingResource()
        if not owner or owner == resource then return false, 'call it from another resource' end
        if type(spec) ~= 'table' or soundRecipe.isFuncRef(spec) then
            return false, 'a world voice is { name, at, range, bucket, music }'
        end
        local key, err = self:createWorld(owner, spec)
        if not key then return false, err end
        return key
    end)

    exports('PlayWorldVoice', function(key, audio, onDone, opts)
        local owner = GetInvokingResource()
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        if not bot.world then return false, 'that voice bot is on a line, not in the world (PlayVoiceBot)' end
        if onDone ~= nil and not soundRecipe.isCallable(onDone) then return false, 'onDone is a function' end

        local parsedOpts = {}
        if type(opts) == 'table' and not soundRecipe.isFuncRef(opts) then
            parsedOpts.loop = rawget(opts, 'loop') == true
            parsedOpts.music = rawget(opts, 'music') == true
            parsedOpts.fadeIn = tonumber(rawget(opts, 'fadeIn'))
        end

        local cb = onDone and function(...)
            if GetResourceState(owner) == 'started' then onDone(...) end
        end or nil

        local duration, playErr = self:say(key, audio, cb, parsedOpts)
        if not duration then return false, playErr end
        return duration
    end)

    exports('StopWorldVoice', function(key, fadeMs)
        local owner = GetInvokingResource()
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        if not bot.world then return false, 'that voice bot is on a line, not in the world' end
        return self:stop(key, fadeMs)
    end)

    exports('SetWorldVoiceSound', function(key, recipe)
        local owner = GetInvokingResource()
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        if not bot.world then return false, 'that voice bot is on a line, not in the world' end
        return self:setWorldSound(key, recipe)
    end)

    exports('MoveWorldVoice', function(key, at)
        local owner = GetInvokingResource()
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        if not bot.world then return false, 'that voice bot is on a line, not in the world' end

        local points, ptErr = self:parsePlaces(at)
        if not points then return false, ptErr end

        bot.world.points = points
        self.private.scheduler:notifyRangeChanged(key)
        return true
    end)

    exports('SetWorldVoiceRange', function(key, range, full)
        local owner = GetInvokingResource()
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        if not bot.world then return false, 'that voice bot is on a line, not in the world' end
        if tonumber(range) == nil then return false, 'range is a number of metres' end
        return self:setWorldRange(key, range, full)
    end)

    exports('SetWorldVoiceMegaphone', function(key, on)
        local owner = GetInvokingResource()
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        if not bot.world then return false, 'that voice bot is on a line, not in the world' end

        local enabled = on == true
        if (bot.world.megaphone == true) == enabled then return true end
        bot.world.megaphone = enabled or nil

        self.private.scheduler:notifyRangeChanged(key)
        self.private.scheduler:wake()
        return true
    end)

    exports('SetWorldVoiceRadio', function(key, freq)
        local owner = GetInvokingResource()
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        if not bot.world then return false, 'that voice bot is on a line, not in the world' end

        if freq == false or freq == nil then
            return self:setRadio(key, nil)
        end

        local num = tonumber(freq)
        if not isFinite(num) then return false, 'a frequency must be a number' end
        return self:setRadio(key, num)
    end)

    exports('RemoveWorldVoice', function(key)
        local owner = GetInvokingResource()
        if type(key) ~= 'string' or not self.private.bots[key] then return true end
        local bot, err = self:getOwnedBot(owner, key)
        if not bot then return false, err end
        self:remove(key, 'removed')
        return true
    end)
end

return VoiceBotManager

