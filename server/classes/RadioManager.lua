--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local serverConfig = require 'server.modules.config'
local radioData = lib.load('data.radio')

---@param freq unknown
---@return number?
local function normalizeFreq(freq)
    local n = tonumber(freq)
    if not n or n ~= n or n == math.huge or n == -math.huge then return nil end
    return math.floor(n * 100 + 0.5) / 100
end

---@param freq number
---@return string
local function lineKeyFor(freq)
    return 'radio:' .. tostring(freq)
end

---@class RadioManager : OxClass
---@field private bridge QboxBridge
---@field private engine AudibilityEngine
---@field private scheduler HearingScheduler
---@field private lineManager LineManager
---@field private members table<integer, number>
---@field private jammed table<integer, number>
---@field private speakers table<integer, boolean>
local RadioManager = lib.class('RadioManager')

---@param bridge QboxBridge
---@param engine AudibilityEngine
---@param scheduler HearingScheduler
---@param lineManager LineManager
function RadioManager:constructor(bridge, engine, scheduler, lineManager)
    self.private.bridge = bridge
    self.private.engine = engine
    self.private.scheduler = scheduler
    self.private.lineManager = lineManager
    self.private.members = {}
    self.private.jammed = {}
    self.private.speakers = {}

    AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
        local target = tonumber(src) or source
        if target then
            self:setPlayerChannel(target, false)
        end
    end)

    AddEventHandler('playerDropped', function()
        local src = source
        self.private.members[src] = nil
        self.private.jammed[src] = nil
        self.private.speakers[src] = nil
    end)
end

---@param freq unknown
---@return boolean valid
---@return number | string normalizedOrReason
function RadioManager:validateFrequency(freq)
    local lo = tonumber(radioData.minFrequency) or 0.01
    local hi = tonumber(radioData.maxFrequency) or 999.99
    local norm = normalizeFreq(freq)

    if not norm or norm < lo or norm > hi then
        return false, ('a frequency must be between %.2f and %.2f'):format(lo, hi)
    end

    return true, norm
end

---@return LineSpec
function RadioManager:buildLineSpec()
    return {
        track = 'radio',
        rx = true,
        sameWorld = true,
        pickup = false,
        minMembers = 1,
        quality = {
            clear = tonumber(radioData.clearWithin) or 500,
            range = tonumber(radioData.maxRange) or 1500,
        },
        speakerRange = tonumber(radioData.speakerRange) or 8,
        margin = self.private.engine.margin,
        hold = self.private.engine.holdMs,
        recipe = {
            {
                type = 'radio',
                static = tonumber(radioData.staticVolume) or 0.06,
                distortion = tonumber(radioData.distortion) or 1.0,
            },
            { type = 'beeps' },
        },
    }
end

---@param freq number
---@return string | false
function RadioManager:getOrCreateLineFor(freq)
    local ok, norm = self:validateFrequency(freq)
    local target = ok and tonumber(norm) or tonumber(freq)
    if not target then return false end

    return self.private.lineManager:openShared(lineKeyFor(target), function()
        return self:buildLineSpec()
    end)
end

---@param src integer
---@param freq? number
---@param reason? string
function RadioManager:leaveFrequency(src, freq, reason)
    if not freq then return end
    local id = self.private.lineManager:getLineIdByKey(lineKeyFor(freq))
    if id then
        self.private.lineManager:leave(id, src, reason or 'off')
    end
end

---@param src integer
function RadioManager:syncClient(src)
    if not self.private.bridge:validSource(src) then return end

    TriggerClientEvent('whip_voice:client:radioState', src, {
        on = self.private.members[src] ~= nil,
        freq = self.private.members[src] or self.private.jammed[src],
        speaker = self.private.speakers[src] == true,
        jammed = self.private.jammed[src] ~= nil,
    })
end

---@param src integer
---@param on boolean
---@param freq? number
---@return boolean
---@return string?
function RadioManager:setPlayerChannel(src, on, freq)
    local target = tonumber(src)
    if not target or not self.private.bridge:isLoaded(target) then
        return false, 'player not loaded'
    end

    local was = self.private.members[target]

    if on then
        local valid, normOrWhy = self:validateFrequency(freq)
        if not valid then
            self:syncClient(target)
            return false, tostring(normOrWhy)
        end

        local norm = normOrWhy --[[@as number]]
        if self.private.jammed[target] then
            self.private.jammed[target] = norm
            self:syncClient(target)
            return true
        end

        if was ~= norm then
            self:leaveFrequency(target, was, 'retuned')
        end

        self.private.members[target] = norm
        local lineId = self:getOrCreateLineFor(norm)
        if lineId then
            self.private.lineManager:join(lineId, target)
            if self.private.speakers[target] then
                self.private.lineManager:setSpeaker(lineId, target, true)
            end
        end
    else
        self.private.jammed[target] = nil
        if was == nil then
            self:syncClient(target)
            return true
        end

        self.private.members[target] = nil
        self.private.speakers[target] = nil
        self:leaveFrequency(target, was, 'off')
    end

    self:syncClient(target)
    self.private.scheduler:wake()
    return true
end

---@param src integer
---@param jammed boolean
---@return boolean
function RadioManager:setJammed(src, jammed)
    local target = tonumber(src)
    if not target then return false end

    local isJammed = jammed == true
    if isJammed then
        local cur = self.private.members[target]
        if cur then
            self.private.jammed[target] = cur
            self.private.members[target] = nil
            self:leaveFrequency(target, cur, 'jammed')
        end
    else
        local saved = self.private.jammed[target]
        self.private.jammed[target] = nil
        if saved and self.private.bridge:isLoaded(target) then
            self.private.members[target] = saved
            local lineId = self:getOrCreateLineFor(saved)
            if lineId then
                self.private.lineManager:join(lineId, target)
                if self.private.speakers[target] then
                    self.private.lineManager:setSpeaker(lineId, target, true)
                end
            end
        end
    end

    self:syncClient(target)
    self.private.scheduler:wake()
    return true
end

---@param src integer
---@param on boolean
---@return boolean
---@return string?
function RadioManager:setSpeaker(src, on)
    local target = tonumber(src)
    if not target then return false, 'invalid source' end

    local enabled = on == true
    local active = self.private.members[target] or self.private.jammed[target]
    if enabled and active == nil then
        self:syncClient(target)
        return false, locale('radio_is_off')
    end

    self.private.speakers[target] = enabled or nil
    local activeFreq = self.private.members[target]
    local lineId = activeFreq and self.private.lineManager:getLineIdByKey(lineKeyFor(activeFreq)) or nil
    if lineId then
        self.private.lineManager:setSpeaker(lineId, target, enabled)
    end

    self:syncClient(target)
    self.private.scheduler:wake()
    return true
end

---@param src integer
---@return number | false
function RadioManager:getPlayerChannel(src)
    local freq = self.private.members[tonumber(src) or -1]
    return freq ~= nil and freq or false
end

---@param guard SecurityGuard
function RadioManager:registerEvents(guard)
    local hi = tonumber(radioData.maxFrequency) or 999.99

    guard:registerNetEvent('whip_voice:server:radioChannel', {
        rateLimit = 150,
        burst = 8,
        params = { { 'channel', 'number', 0, hi } },
        onReject = function(src)
            self:syncClient(src)
        end,
    }, function(src, _, channel)
        if serverConfig.get().strictRadio then
            self:syncClient(src)
            return
        end

        if channel <= 0 then
            self:setPlayerChannel(src, false)
        else
            self:setPlayerChannel(src, true, channel)
        end
    end)

    guard:registerNetEvent('whip_voice:server:radioJam', {
        rateLimit = 200,
        burst = 6,
        whileDead = true,
        params = { { 'jammed', 'bool' } },
    }, function(src, _, jammed)
        if serverConfig.get().strictRadio then
            self:syncClient(src)
            return
        end

        self:setJammed(src, jammed)
    end)

    guard:registerNetEvent('whip_voice:server:radioSpeaker', {
        rateLimit = 250,
        burst = 4,
        params = { { 'on', 'bool' } },
        onReject = function(src)
            self:syncClient(src)
        end,
    }, function(src, _, on)
        self:setSpeaker(src, on)
    end)
end

function RadioManager:registerExports()
    exports('SetPlayerRadio', function(src, channel)
        local ch = tonumber(channel)
        if not ch or ch <= 0 then
            return self:setPlayerChannel(src, false)
        end
        return self:setPlayerChannel(src, true, ch)
    end)

    exports('SetPlayerRadioSpeaker', function(src, on)
        return self:setSpeaker(src, on == true)
    end)

    exports('GetPlayerRadio', function(src)
        return self:getPlayerChannel(src)
    end)
end

return RadioManager

