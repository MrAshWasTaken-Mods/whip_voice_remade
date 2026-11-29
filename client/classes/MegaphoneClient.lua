--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local watchMs = 250

---@class MegaphoneClient : OxClass
---@field private bridge QboxClientBridge
---@field private active boolean
local MegaphoneClient = lib.class('MegaphoneClient')

---@param bridge QboxClientBridge
function MegaphoneClient:constructor(bridge)
    self.private.bridge = bridge
    self.private.active = false

    RegisterNetEvent('whip_voice:client:megaphone', function(on)
        self:handleServerToggle(on == true)
    end)

    local function putDown()
        self:putDown()
    end

    bridge:onDied(putDown)
    bridge:onLogout(putDown)

    AddEventHandler('ox_inventory:updateInventory', function()
        if not self.private.active then return end
        local count = exports.ox_inventory:GetItemCount('megaphone')
        if (tonumber(count) or 0) < 1 then
            self:putDown()
        end
    end)

    AddEventHandler('onResourceStop', function(res)
        if res ~= cache.resource then return end
        if self.private.active and bridge:isEmoting() == 'megaphone' then
            bridge:cancelEmote()
        end
        self.private.active = false
    end)
end

function MegaphoneClient:putDown()
    if not self.private.active then return end
    self.private.active = false

    if self.private.bridge:isEmoting() == 'megaphone' then
        self.private.bridge:cancelEmote()
    end
    TriggerServerEvent('whip_voice:server:megaphoneDown')
end

---@param on boolean
function MegaphoneClient:handleServerToggle(on)
    if not on then
        if not self.private.active then return end
        self.private.active = false
        if self.private.bridge:isEmoting() == 'megaphone' then
            self.private.bridge:cancelEmote()
        end
        return
    end

    if self.private.active then return end
    local ok, why = self.private.bridge:playEmote('megaphone')
    if not ok then
        TriggerServerEvent('whip_voice:server:megaphoneDown')
        self.private.bridge:notify(type(why) == 'string' and why or locale('megaphone_cannot_use'), 'error')
        return
    end

    self.private.active = true
    CreateThread(function()
        while self.private.active do
            Wait(watchMs)
            if self.private.active and self.private.bridge:isEmoting() ~= 'megaphone' then
                self.private.active = false
                TriggerServerEvent('whip_voice:server:megaphoneDown')
            end
        end
    end)
end

return MegaphoneClient

