--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local emotes = {
    megaphone = {
        dict = 'anim@heists@humane_labs@finale@keycards',
        anim = 'ped_a_enter_loop',
        flag = 49,
    },
    radio = {
        dict = 'random@arrests',
        anim = 'generic_radio_chatter',
        flag = 49,
    },
}

local megaphoneModel = `prop_megaphone_01`

---@param ent? integer
local function deletePropEntity(ent)
    if ent and DoesEntityExist(ent) then
        DeleteEntity(ent)
    end
end

---@param list fun()[]
local function triggerList(list)
    for i = 1, #list do
        CreateThread(list[i])
    end
end

---@class QboxClientBridge : OxClass
---@field private loadedHandlers fun()[]
---@field private logoutHandlers fun()[]
---@field private diedHandlers fun()[]
---@field private wasDead boolean
---@field private activeEmote? { name: string, dict: string, anim: string }
---@field private remoteProps table<integer, integer>
---@field private sweepInterval? integer
local QboxClientBridge = lib.class('QboxClientBridge')

function QboxClientBridge:constructor()
    self.private.loadedHandlers = {}
    self.private.logoutHandlers = {}
    self.private.diedHandlers = {}
    self.private.wasDead = false
    self.private.activeEmote = nil
    self.private.remoteProps = {}

    self:registerLifecycleEvents()
end

function QboxClientBridge:registerLifecycleEvents()
    local function evaluateDeadState(dead)
        if dead and not self.private.wasDead then
            self.private.wasDead = true
            triggerList(self.private.diedHandlers)
        elseif not dead then
            self.private.wasDead = false
        end
    end

    RegisterNetEvent('QBCore:Client:OnPlayerLoaded', function()
        self.private.wasDead = self:isDead()
        triggerList(self.private.loadedHandlers)
    end)

    RegisterNetEvent('QBCore:Client:OnPlayerUnload', function()
        self.private.wasDead = false
        triggerList(self.private.logoutHandlers)
    end)

    RegisterNetEvent('QBCore:Player:SetPlayerData', function(val)
        local md = type(val) == 'table' and val.metadata
        if type(md) == 'table' then
            evaluateDeadState(md.isdead == true or md.inlaststand == true)
        end
    end)

    AddStateBagChangeHandler('deathState', ('player:%s'):format(cache.serverId), function(_, _, value)
        evaluateDeadState(value == 'dead' or value == 'laststand')
    end)

    AddStateBagChangeHandler('whipVoiceMegaphone', '', function(bagName, _, value)
        local player = GetPlayerFromStateBagName(bagName)
        if player == 0 then return end
        local ped = GetPlayerPed(player)
        if ped == 0 or not DoesEntityExist(ped) then return end
        self:attachMegaphoneProp(ped, value == true)
    end)

    self.private.sweepInterval = SetInterval(function()
        for ped, obj in pairs(self.private.remoteProps) do
            if not DoesEntityExist(ped) then
                deletePropEntity(obj)
                self.private.remoteProps[ped] = nil
            end
        end
    end, 5000)

    AddEventHandler('onResourceStop', function(res)
        if res ~= cache.resource then return end
        if self.private.sweepInterval then
            ClearInterval(self.private.sweepInterval)
            self.private.sweepInterval = nil
        end
        self:cancelEmote()
        for ped, obj in pairs(self.private.remoteProps) do
            deletePropEntity(obj)
            self.private.remoteProps[ped] = nil
        end
    end)
end

---@param ped integer
---@param on boolean
function QboxClientBridge:attachMegaphoneProp(ped, on)
    deletePropEntity(self.private.remoteProps[ped])
    self.private.remoteProps[ped] = nil

    if not on or not DoesEntityExist(ped) then return end
    if not lib.requestModel(megaphoneModel, 3000) then return end

    if not DoesEntityExist(ped) then
        SetModelAsNoLongerNeeded(megaphoneModel)
        return
    end

    local coords = GetEntityCoords(ped)
    local obj = CreateObjectNoOffset(megaphoneModel, coords.x, coords.y, coords.z, false, false, false)
    SetModelAsNoLongerNeeded(megaphoneModel)

    if obj == 0 or not DoesEntityExist(obj) then return end

    SetEntityCollision(obj, false, false)
    local bone = GetPedBoneIndex(ped, 4154)
    AttachEntityToEntity(obj, ped, bone, 0.0, -0.02, 0.11, 0.0, 0.0, 240.0, true, true, false, true, 1, true)
    self.private.remoteProps[ped] = obj
end

---@param description string
---@param kind? NotifyKind
---@param duration? number
function QboxClientBridge:notify(description, kind, duration)
    lib.notify({
        title = locale('voice_title'),
        description = tostring(description),
        type = kind or 'info',
        duration = duration or 5000,
    })
end

---@param key string
---@param kind? NotifyKind
---@param duration? number
---@param ... any
function QboxClientBridge:notifyLocale(key, kind, duration, ...)
    self:notify(locale(key, ...), kind, duration)
end

---@return boolean
function QboxClientBridge:isLoaded()
    return LocalPlayer.state.isLoggedIn == true
end

---@return boolean
function QboxClientBridge:isDead()
    local ds = LocalPlayer.state.deathState
    if ds == 'dead' or ds == 'laststand' then return true end

    local playerData = exports.qbx_core:GetPlayerData()
    local md = type(playerData) == 'table' and playerData.metadata
    return type(md) == 'table' and (md.isdead == true or md.inlaststand == true) or false
end

---@param fn fun()
function QboxClientBridge:onLoaded(fn)
    local handlers = self.private.loadedHandlers
    handlers[#handlers + 1] = fn
    if self:isLoaded() then
        CreateThread(fn)
    end
end

---@param fn fun()
function QboxClientBridge:onLogout(fn)
    local handlers = self.private.logoutHandlers
    handlers[#handlers + 1] = fn
end

---@param fn fun()
function QboxClientBridge:onDied(fn)
    local handlers = self.private.diedHandlers
    handlers[#handlers + 1] = fn
end

---@param name 'megaphone' | 'radio'
---@return boolean ok
---@return string? reason
function QboxClientBridge:playEmote(name)
    local spec = emotes[name]
    if not spec then return false, 'unknown emote' end

    local ped = cache.ped
    if not ped or ped == 0 or not DoesEntityExist(ped) then return false, 'no ped' end
    if name == 'megaphone' and IsPedInAnyVehicle(ped, false) then
        return false, 'You cannot hold a megaphone inside a vehicle'
    end

    if self.private.activeEmote and self.private.activeEmote.name ~= name then
        self:cancelEmote()
    end

    if not lib.requestAnimDict(spec.dict, 3000) then
        return false, 'could not load animation'
    end

    TaskPlayAnim(ped, spec.dict, spec.anim, 4.0, -4.0, -1, spec.flag or 49, 0.0, false, false, false)
    self.private.activeEmote = { name = name, dict = spec.dict, anim = spec.anim }
    return true
end

---@return string?
function QboxClientBridge:isEmoting()
    local active = self.private.activeEmote
    if not active then return nil end

    local ped = cache.ped
    if not ped or ped == 0 or not DoesEntityExist(ped) then
        self.private.activeEmote = nil
        return nil
    end

    if not IsEntityPlayingAnim(ped, active.dict, active.anim, 3) then
        self.private.activeEmote = nil
        return nil
    end

    return active.name
end

function QboxClientBridge:cancelEmote()
    local active = self.private.activeEmote
    if not active then return end

    self.private.activeEmote = nil
    local ped = cache.ped
    if ped and ped ~= 0 and DoesEntityExist(ped) then
        StopAnimTask(ped, active.dict, active.anim, 2.0)
    end
    RemoveAnimDict(active.dict)
end

return QboxClientBridge

