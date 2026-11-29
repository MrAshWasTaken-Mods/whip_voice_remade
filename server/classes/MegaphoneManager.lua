--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local megaphoneData = lib.load('data.megaphone')

---@class MegaphoneManager : OxClass
---@field private bridge QboxBridge
---@field private registry PlayerRegistry
---@field private scheduler HearingScheduler
---@field private active table<integer, boolean>
local MegaphoneManager = lib.class('MegaphoneManager')

---@param bridge QboxBridge
---@param registry PlayerRegistry
---@param scheduler HearingScheduler
function MegaphoneManager:constructor(bridge, registry, scheduler)
    self.private.bridge = bridge
    self.private.registry = registry
    self.private.scheduler = scheduler
    self.private.active = {}

    registry:setMegaphoneProvider(function(src)
        return self:isActive(src)
    end, self:getMultiplier())

    AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
        local target = tonumber(src) or source
        if target then
            self:set(target, false)
        end
    end)

    AddEventHandler('playerDropped', function()
        self.private.active[source] = nil
    end)

    AddEventHandler('onResourceStop', function(res)
        if res ~= cache.resource then return end
        for src in pairs(self.private.active) do
            if self.private.bridge:validSource(src) then
                Player(src).state:set('whipVoiceMegaphone', nil, true)
            end
        end
        table.wipe(self.private.active)
    end)
end

---@return number
function MegaphoneManager:getMultiplier()
    return tonumber(megaphoneData.rangeMultiplier) or 6.0
end

---@param src integer
---@return boolean
function MegaphoneManager:isActive(src)
    return self.private.active[src] == true
end

---@param src integer
---@param on boolean
function MegaphoneManager:set(src, on)
    local target = tonumber(src)
    if not target then return end

    local enabled = on == true
    if self:isActive(target) == enabled then return end

    self.private.active[target] = enabled or nil

    if self.private.bridge:validSource(target) then
        Player(target).state:set('whipVoiceMegaphone', enabled or nil, true)
        TriggerClientEvent('whip_voice:client:megaphone', target, enabled)
    end

    self.private.scheduler:notifyRangeChanged(target)
end

---@param src integer
---@return boolean
function MegaphoneManager:toggle(src)
    local target = tonumber(src)
    if not target or not self.private.bridge:isLoaded(target) then return false end

    if self:isActive(target) then
        self:set(target, false)
        return false
    end

    if self.private.registry:isDead(target) or self.private.bridge:isDead(target) then
        return false
    end

    if not self.private.bridge:hasItem(target, 'megaphone') then
        return false
    end

    self:set(target, true)
    return false
end

---@param guard SecurityGuard
function MegaphoneManager:registerEvents(guard)
    guard:registerNetEvent('whip_voice:server:megaphoneDown', {
        rateLimit = 250,
        burst = 4,
        whileDead = true,
    }, function(src)
        self:set(src, false)
    end)
end

return MegaphoneManager

