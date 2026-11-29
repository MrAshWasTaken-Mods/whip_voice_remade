--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local voiceData = lib.load('data.voice')

---@class PlayerSessionData
---@field identity string
---@field joined boolean
---@field speaking boolean
---@field range VoiceRangeName

---@class PlayerRegistry : OxClass
---@field private bridge QboxBridge
---@field private livekit LiveKitClient
---@field private room? string
---@field private players table<integer, PlayerSessionData>
---@field private sourceOf table<string, integer>
---@field private loaded table<integer, boolean>
---@field private dead table<integer, boolean>
---@field private megaphoneChecker? fun(src: integer): boolean
---@field private megaphoneMultiplier? number
---@field private dropListeners fun(src: integer, identity: string)[]
---@field private wakeListener? fun()
---@field private rangeListener? fun(src: integer)
local PlayerRegistry = lib.class('PlayerRegistry')

---@param bridge QboxBridge
---@param livekit LiveKitClient
function PlayerRegistry:constructor(bridge, livekit)
    self.private.bridge = bridge
    self.private.livekit = livekit
    self.private.room = nil
    self.private.players = {}
    self.private.sourceOf = {}
    self.private.loaded = {}
    self.private.dead = {}
    self.private.dropListeners = {}

    self:registerLifecycleEvents()
end

---@return nil
function PlayerRegistry:registerLifecycleEvents()
    AddEventHandler('QBCore:Server:PlayerLoaded', function(player)
        local src = (type(player) == 'table' and player.PlayerData and player.PlayerData.source) or source
        self:markLoaded(src, type(player) == 'table' and player or nil)
    end)

    AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
        self:markUnloaded(src or source)
    end)

    AddStateBagChangeHandler('deathState', '', function(bagName, _, value)
        local src = GetPlayerFromStateBagName(bagName)
        if not src or src <= 0 or not self.private.loaded[src] then return end
        self.private.dead[src] = (value == 'dead' or value == 'laststand') or nil
    end)

    local function syncDeadSoon(targetSrc)
        local src = tonumber(targetSrc)
        if not src or src <= 0 or not self.private.loaded[src] then return end

        SetTimeout(0, function()
            if not self.private.loaded[src] then return end
            self.private.dead[src] = self.private.bridge:isDead(src) or nil
        end)
    end

    AddEventHandler('hospital:server:SetDeathStatus', function() syncDeadSoon(source) end)
    AddEventHandler('hospital:server:SetLaststandStatus', function() syncDeadSoon(source) end)
    AddEventHandler('qbx_medical:server:playerDied', function(src) syncDeadSoon(src or source) end)
    AddEventHandler('qbx_medical:server:playerRevived', function(src) syncDeadSoon(src or source) end)

    AddEventHandler('playerDropped', function()
        local src = source
        self.private.loaded[src] = nil
        self.private.dead[src] = nil
        self:forget(src)
    end)
end

---@param fn fun()
function PlayerRegistry:setWakeListener(fn)
    self.private.wakeListener = fn
end

---@param fn fun(src: integer)
function PlayerRegistry:setRangeListener(fn)
    self.private.rangeListener = fn
end

---@param fn fun(src: integer, identity: string)
function PlayerRegistry:onDrop(fn)
    local list = self.private.dropListeners
    list[#list + 1] = fn
end

---@param checker fun(src: integer): boolean
---@param multiplier number
function PlayerRegistry:setMegaphoneProvider(checker, multiplier)
    self.private.megaphoneChecker = checker
    self.private.megaphoneMultiplier = multiplier
end

---@return string?
function PlayerRegistry:getRoom()
    return self.private.room
end

---@param roomName? string
function PlayerRegistry:setRoom(roomName)
    self.private.room = roomName
end

---@param src integer
---@param player? QboxPlayer
function PlayerRegistry:markLoaded(src, player)
    local id = tonumber(src)
    if not id then return end

    self.private.loaded[id] = true
    self.private.dead[id] = self.private.bridge:isDead(id, player) or nil

    if self.private.wakeListener then
        self.private.wakeListener()
    end
end

---@param src integer
function PlayerRegistry:markUnloaded(src)
    local id = tonumber(src)
    if not id then return end

    self.private.loaded[id] = nil
    self.private.dead[id] = nil
end

function PlayerRegistry:seedLoaded()
    local players = self.private.bridge:getLoadedPlayers()
    self.private.dead = {}

    for src, info in pairs(players) do
        self.private.loaded[src] = true
        if info.isDead then
            self.private.dead[src] = true
        end
    end
end

---@param src integer
---@return boolean
function PlayerRegistry:isLoaded(src)
    return self.private.loaded[src] == true
end

---@param src integer
---@return boolean
function PlayerRegistry:isDead(src)
    return self.private.dead[src] == true
end

---@param src integer
---@return PlayerSessionData?
function PlayerRegistry:getSession(src)
    return self.private.players[src]
end

---@return table<integer, PlayerSessionData>
function PlayerRegistry:getAllSessions()
    return self.private.players
end

---@param src integer
---@return string?
function PlayerRegistry:getIdentity(src)
    local session = self.private.players[src]
    return session and session.identity or nil
end

---@param identity string
---@return integer?
function PlayerRegistry:getSourceByIdentity(identity)
    return self.private.sourceOf[identity]
end

---@return integer
function PlayerRegistry:getConnectedCount()
    local count = 0
    for src, session in pairs(self.private.players) do
        if session.joined and self.private.loaded[src] then
            count += 1
        end
    end
    return count
end

---@return boolean, string?
function PlayerRegistry:ensureRoom()
    if not self.private.room then
        return false, 'voice is still starting'
    end

    local p = promise.new()
    self.private.livekit:call('CreateRoom', {
        name = self.private.room,
        empty_timeout = 600,
        departure_timeout = 60,
    }, function(ok, why)
        p:resolve({ ok, why })
    end)

    local ok, why = table.unpack(Citizen.Await(p))
    if not ok then
        return false, tostring(why)
    end

    return true
end

---@param src integer
function PlayerRegistry:forget(src)
    local session = self.private.players[src]
    if not session then return end

    self.private.players[src] = nil
    self.private.sourceOf[session.identity] = nil

    for _, fn in ipairs(self.private.dropListeners) do
        fn(src, session.identity)
    end

    if self.private.room then
        self.private.livekit:call('RemoveParticipant', {
            room = self.private.room,
            identity = session.identity,
        })
    end
end

---@param src integer
---@return { url: string, token: string } | false
---@return string?
function PlayerRegistry:issueToken(src)
    local ok, why = self:ensureRoom()
    if not ok then
        return false, 'Voice is unavailable: ' .. tostring(why)
    end

    -- Re-check presence and loaded status after async HTTP yield.
    if not self.private.bridge:validSource(src) or not self:isLoaded(src) then
        return false, 'Player left or unloaded'
    end

    local identity = self.private.livekit:randomIdentity()
    if not identity or identity == '' then
        return false, 'Voice is unavailable (no identity generated)'
    end

    local old = self.private.players[src]
    local range = old and old.range or 'normal'
    self:forget(src)

    local token = self.private.livekit:createToken({
        sub = identity,
        video = {
            roomJoin = true,
            room = self.private.room,
            canPublish = true,
            canPublishSources = { 'microphone' },
            canPublishData = false,
            canSubscribe = true,
        },
    }, 120)

    if not token then
        return false, 'Voice credentials are not ready'
    end

    self.private.players[src] = {
        identity = identity,
        joined = false,
        speaking = false,
        range = range,
    }
    self.private.sourceOf[identity] = src

    return {
        url = self.private.livekit:getPlayerUrl(),
        token = token,
    }
end

---@param src integer
---@param joined boolean
---@param speaking boolean
---@return boolean
function PlayerRegistry:setState(src, joined, speaking)
    local session = self.private.players[src]
    if not session then return false end

    session.joined = joined == true
    session.speaking = speaking == true

    if self.private.wakeListener then
        self.private.wakeListener()
    end

    return true
end

---@param src integer
---@param range VoiceRangeName
---@return boolean
function PlayerRegistry:setRange(src, range)
    local session = self.private.players[src]
    if not session or not voiceData.ranges[range] then return false end

    session.range = range

    if self.private.rangeListener then
        self.private.rangeListener(src)
    end

    return true
end

---@param src integer
---@return number
function PlayerRegistry:getRangeMetres(src)
    local session = self.private.players[src]
    local range = voiceData.ranges[session and session.range or 'normal'] or 8.0

    if self.private.megaphoneChecker and self.private.megaphoneChecker(src) then
        range *= (self.private.megaphoneMultiplier or 6.0)
    end

    return range
end

---@param src integer
---@return string?
function PlayerRegistry:getFx(src)
    if self.private.megaphoneChecker and self.private.megaphoneChecker(src) then
        return 'megaphone'
    end
    return nil
end

---@return PlayerVoiceSnapshot[]
function PlayerRegistry:buildHearingSnapshot()
    local list = {}
    local deadCanTalk = voiceData.deadCanTalk == true

    for src, session in pairs(self.private.players) do
        if session.joined and self.private.loaded[src] then
            local ped = GetPlayerPed(src)
            if ped and ped ~= 0 then
                local coords = GetEntityCoords(ped)
                local dead = self.private.dead[src] == true
                list[#list + 1] = {
                    src = src,
                    bucket = GetPlayerRoutingBucket(src),
                    x = coords.x,
                    y = coords.y,
                    z = coords.z,
                    range = self:getRangeMetres(src),
                    speaks = session.speaking and (deadCanTalk or not dead),
                }
            end
        end
    end

    return list
end

return PlayerRegistry

