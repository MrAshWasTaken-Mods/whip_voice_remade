--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@class ServerItemsModule
local itemsModule = {}

---@param bridge QboxBridge
---@param megaphoneManager MegaphoneManager
---@param speakerManager SpeakerManager
function itemsModule.register(bridge, megaphoneManager, speakerManager)
    exports('useMegaphone', function(event, _, inventory)
        if event ~= 'usingItem' then return end
        local src = inventory and inventory.id
        if not src then return false end
        return megaphoneManager:toggle(src)
    end)

    exports('useSpeaker', function(event, _, inventory, slot)
        if event ~= 'usingItem' then return end
        local src = inventory and inventory.id
        if not src then return false end
        local player = bridge:getPlayer(src)
        if not player then return false end
        return speakerManager:beginPlacement(src, player, slot)
    end)

    bridge:registerInventoryHook('swapItems', function(payload)
        if type(payload) ~= 'table' then return end
        local src = tonumber(payload.fromInventory)
        if not src or payload.fromInventory == payload.toInventory then return end
        if not megaphoneManager:isActive(src) then return end

        SetTimeout(0, function()
            if megaphoneManager:isActive(src) and not bridge:hasItem(src, 'megaphone') then
                megaphoneManager:set(src, false)
            end
        end)
    end, { itemFilter = { megaphone = true } })
end

return itemsModule

