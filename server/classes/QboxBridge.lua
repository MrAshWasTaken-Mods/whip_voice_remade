--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@class QboxBridge : OxClass
local QboxBridge = lib.class('QboxBridge')

function QboxBridge:constructor() end

---@param src unknown
---@return integer?
function QboxBridge:validSource(src)
    local id = tonumber(src)
    if not id or id <= 0 or math.floor(id) ~= id then return nil end
    if GetPlayerName(id) == nil then return nil end
    return id
end

---@param src unknown
---@return QboxPlayer?
function QboxBridge:getPlayer(src)
    local id = self:validSource(src)
    if not id then return nil end
    return exports.qbx_core:GetPlayer(id)
end

---@param src unknown
---@return boolean
function QboxBridge:isLoaded(src)
    return self:getPlayer(src) ~= nil
end

---@param src unknown
---@return string?
function QboxBridge:getCitizenId(src)
    local player = self:getPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid or nil
end

---@param src integer
---@param player? QboxPlayer
---@return boolean
function QboxBridge:isDead(src, player)
    local p = player or self:getPlayer(src)
    local md = p and p.PlayerData and p.PlayerData.metadata
    if type(md) == 'table' and (md.isdead == true or md.inlaststand == true) then
        return true
    end

    local ds = Player(src).state.deathState
    return ds == 'dead' or ds == 'laststand'
end

---@return table<integer, { isDead: boolean, citizenid: string? }>
function QboxBridge:getLoadedPlayers()
    local out = {}
    local players = exports.qbx_core:GetQBPlayers()
    if type(players) ~= 'table' then return out end

    for k, player in pairs(players) do
        local src = tonumber(k) or (player and player.PlayerData and tonumber(player.PlayerData.source))
        if src and player then
            out[src] = {
                isDead = self:isDead(src, player),
                citizenid = player.PlayerData and player.PlayerData.citizenid or nil,
            }
        end
    end

    return out
end

---@param src integer
---@param description string
---@param kind? NotifyKind
---@param duration? number
function QboxBridge:notify(src, description, kind, duration)
    if not self:validSource(src) then return end

    TriggerClientEvent('ox_lib:notify', src, {
        title = locale('voice_title'),
        description = tostring(description),
        type = kind or 'info',
        duration = duration or 5000,
    })
end

---@param src integer
---@param key string
---@param kind? NotifyKind
---@param ... any
function QboxBridge:notifyLocale(src, key, kind, ...)
    self:notify(src, locale(key, ...), kind)
end

---@param src integer
---@return boolean
function QboxBridge:isAdmin(src)
    if src == 0 then return true end
    local id = self:validSource(src)
    if not id then return false end

    return IsPlayerAceAllowed(id, 'group.admin')
        or IsPlayerAceAllowed(id, 'command')
        or IsPlayerAceAllowed(id, 'command.voicecheck')
        or IsPlayerAceAllowed(id, 'command.voicedebug')
end

---@param src integer
---@param itemName string
---@return boolean
function QboxBridge:hasItem(src, itemName)
    local count = exports.ox_inventory:GetItemCount(src, itemName)
    return (tonumber(count) or 0) > 0
end

---@param src integer
---@param slot integer
---@return table?
function QboxBridge:getSlot(src, slot)
    if type(slot) ~= 'number' then return nil end
    return exports.ox_inventory:GetSlot(src, slot)
end

---@param src integer
---@param itemName string
---@param count? integer
---@param metadata? table
---@param slot? integer
---@return boolean
function QboxBridge:removeItem(src, itemName, count, metadata, slot)
    return exports.ox_inventory:RemoveItem(src, itemName, count or 1, metadata, slot) == true
end

---@param src integer
---@param itemName string
---@param count? integer
---@param metadata? table
---@return boolean, string?
function QboxBridge:addItem(src, itemName, count, metadata)
    local ok, why = exports.ox_inventory:AddItem(src, itemName, count or 1, metadata)
    return ok == true, why
end

---@param prefix string
---@param items table[]
---@param coords vector3
---@return boolean
function QboxBridge:createDrop(prefix, items, coords)
    local id = exports.ox_inventory:CustomDrop(prefix, items, coords, 1, 100000)
    return id ~= nil and id ~= false
end

---@param eventName string
---@param fn fun(payload: table): any
---@param options? table
---@return integer?
function QboxBridge:registerInventoryHook(eventName, fn, options)
    return exports.ox_inventory:registerHook(eventName, fn, options)
end

return QboxBridge

