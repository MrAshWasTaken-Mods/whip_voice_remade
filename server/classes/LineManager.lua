--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local VoiceLine = require 'server.classes.VoiceLine'
local soundRecipe = require 'shared.soundRecipe'

local maxMembers = 32
local maxLinesPerResource = 500

---@param fn? fun(...: any)
---@param ... any
local function dispatchCallback(fn, ...)
    if fn == nil then return end
    local args = table.pack(...)
    CreateThread(function()
        local ok, err = pcall(fn, table.unpack(args, 1, args.n))
        if not ok then
            lib.print.error(('a line callback failed: %s'):format(tostring(err)))
        end
    end)
end

---@param owner string
---@param fn? function | table
---@return function?
local function guardOwnerCallback(owner, fn)
    if fn == nil then return nil end
    return function(...)
        if GetResourceState(owner) ~= 'started' then return end
        fn(...)
    end
end

---@class LineManager : OxClass
---@field private bridge QboxBridge
---@field private registry PlayerRegistry
---@field private livekit LiveKitClient
---@field private scheduler HearingScheduler
---@field private botManager? VoiceBotManager
---@field private byId table<string, VoiceLine>
---@field private byKey table<string, string>
---@field private ofMember table<any, table<string, boolean>>
---@field private sounds table<string, SoundRecipe>
---@field private startTag string
---@field private counter integer
local LineManager = lib.class('LineManager')

---@param bridge QboxBridge
---@param registry PlayerRegistry
---@param livekit LiveKitClient
---@param scheduler HearingScheduler
function LineManager:constructor(bridge, registry, livekit, scheduler)
    self.private.bridge = bridge
    self.private.registry = registry
    self.private.livekit = livekit
    self.private.scheduler = scheduler
    self.private.byId = {}
    self.private.byKey = {}
    self.private.ofMember = {}
    self.private.sounds = {}
    self.private.startTag = livekit:randomIdentity():sub(1, 8)
    self.private.counter = 0

    AddEventHandler('playerDropped', function()
        self:leaveAll(source, 'left')
    end)

    AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
        local target = tonumber(src) or source
        if target then
            self:leaveAll(target, 'logout')
        end
    end)

    AddEventHandler('onResourceStop', function(res)
        if res == cache.resource then return end

        for _, id in ipairs(self:getOwnedLineIds(res)) do
            self:close(id, 'ownerStopped', true)
        end

        local prefix = res .. ':'
        for key in pairs(self.private.sounds) do
            if key:sub(1, #prefix) == prefix then
                self.private.sounds[key] = nil
            end
        end
    end)
end

---@param botManager VoiceBotManager
function LineManager:setBotManager(botManager)
    self.private.botManager = botManager
end

---@return string
function LineManager:nextId()
    self.private.counter += 1
    return ('%s-%d'):format(self.private.startTag, self.private.counter)
end

---@param lineId string
---@return VoiceLine?
function LineManager:getLineObject(lineId)
    return self.private.byId[lineId]
end

---@return table<string, VoiceLine>
function LineManager:getLineViews()
    return self.private.byId
end

---@param key string
---@return string?
function LineManager:getLineIdByKey(key)
    return self.private.byKey[key]
end

---@param owner string
---@return string[]
function LineManager:getOwnedLineIds(owner)
    local ids = {}
    for id, line in pairs(self.private.byId) do
        if line.owner == owner then
            ids[#ids + 1] = id
        end
    end
    return ids
end

---@return table<string, VoiceLine>
function LineManager:getAllLines()
    return self.private.byId
end

---@param owner string
---@param rawRecipe unknown
---@return SoundRecipe?
---@return string?
function LineManager:resolveRecipe(owner, rawRecipe)
    if type(rawRecipe) == 'string' then
        local found = self.private.sounds[rawRecipe] or self.private.sounds[owner .. ':' .. rawRecipe]
        if not found then
            return nil, 'there is no sound called ' .. rawRecipe
        end
        return found
    end

    if rawRecipe == nil then
        return {}
    end

    return soundRecipe.validate(rawRecipe)
end

---@param owner string
---@param spec LineSpec
---@return string | false
---@return string?
function LineManager:open(owner, spec)
    if type(spec) ~= 'table' then return false, 'a line is a table' end

    local id = self:nextId()
    local token = self.private.livekit:randomIdentity()
    local line = VoiceLine:new(id, owner, self.private.counter, token, spec)

    self.private.byId[id] = line
    if line.key then
        self.private.byKey[line.key] = id
    end

    for _, memberKey in ipairs(type(spec.members) == 'table' and spec.members or {}) do
        self:join(id, memberKey)
    end

    self.private.scheduler:wake()
    return id
end

---@param key string
---@param buildSpec fun(): LineSpec
---@return string | false
---@return string?
function LineManager:openShared(key, buildSpec)
    local existing = self.private.byKey[key]
    if existing and self.private.byId[existing] then
        return existing
    end

    local spec = buildSpec()
    spec.key = key
    spec.own = true
    return self:open(cache.resource, spec)
end

---@param lineId string
---@param reason? string
---@param quiet? boolean
---@return boolean
---@return string?
function LineManager:close(lineId, reason, quiet)
    local line = self.private.byId[lineId]
    if not line then return false, 'no such line' end

    self.private.byId[lineId] = nil
    if line.key and self.private.byKey[line.key] == lineId then
        self.private.byKey[line.key] = nil
    end

    local bots = {}
    for memberKey in pairs(line.members) do
        local mine = self.private.ofMember[memberKey]
        if mine then
            mine[lineId] = nil
            if not next(mine) then
                self.private.ofMember[memberKey] = nil
            end
        end
        if self.private.botManager and self.private.botManager:hasKey(memberKey) then
            bots[#bots + 1] = memberKey
        end
    end

    table.wipe(line.members)

    for _, botKey in ipairs(bots) do
        self.private.botManager:remove(botKey, 'lineClosed')
    end

    self.private.scheduler:scheduleNow()
    if not quiet then
        dispatchCallback(line.onEnd, lineId, reason or 'closed')
    end

    return true
end

---@param lineId string
---@param memberKey any
---@return boolean
---@return string?
function LineManager:join(lineId, memberKey)
    local line = self.private.byId[lineId]
    if not line then return false, 'no such line' end

    local key = type(memberKey) == 'string' and memberKey or tonumber(memberKey)
    if not key then return false, 'not a player' end

    if line:addMember(key) then
        self.private.ofMember[key] = self.private.ofMember[key] or {}
        self.private.ofMember[key][lineId] = true
    end

    self.private.scheduler:wake()
    return true
end

---@param lineId string
---@param memberKey any
---@param reason? string
---@return boolean
---@return string?
function LineManager:leave(lineId, memberKey, reason)
    local line = self.private.byId[lineId]
    if not line or not line:removeMember(memberKey) then
        return false, 'not on that line'
    end

    local mine = self.private.ofMember[memberKey]
    if mine then
        mine[lineId] = nil
        if not next(mine) then
            self.private.ofMember[memberKey] = nil
        end
    end

    dispatchCallback(line.onLeave, lineId, memberKey, reason or 'removed')

    if line:getMemberCount() < line.minMembers then
        self:close(lineId, 'empty')
    else
        self.private.scheduler:scheduleNow()
    end

    return true
end

---@param memberKey any
---@param reason? string
function LineManager:leaveAll(memberKey, reason)
    local mine = self.private.ofMember[memberKey]
    if not mine then return end

    local ids = {}
    for id in pairs(mine) do
        ids[#ids + 1] = id
    end

    for _, id in ipairs(ids) do
        self:leave(id, memberKey, reason)
    end
end

---@param lineId string
---@param memberKey any
---@param on boolean
---@return boolean
---@return string?
function LineManager:setSpeaker(lineId, memberKey, on)
    local line = self.private.byId[lineId]
    if not line then return false, 'no such line' end

    local ok, why = line:setSpeaker(memberKey, on)
    if not ok then return false, why end

    if on == true then
        self.private.scheduler:wake()
    else
        self.private.scheduler:scheduleNow()
    end

    return true
end

---@param lineId string
---@param memberKey any
---@param on boolean
---@return boolean
---@return string?
function LineManager:setMuted(lineId, memberKey, on)
    local line = self.private.byId[lineId]
    if not line then return false, 'no such line' end

    local ok, why = line:setMuted(memberKey, on)
    if not ok then return false, why end

    if on == true then
        self.private.scheduler:scheduleNow()
    else
        self.private.scheduler:wake()
    end

    return true
end

---@param lineId string
---@param recipe SoundRecipe
---@return boolean
---@return string?
function LineManager:setRecipe(lineId, recipe)
    local line = self.private.byId[lineId]
    if not line then return false, 'no such line' end

    line:setRecipe(recipe)
    self.private.scheduler:reopenLine(lineId)
    return true
end

---@param owner string
---@param lineId unknown
---@return VoiceLine | false
---@return string?
function LineManager:getOwnedLine(owner, lineId)
    local line = type(lineId) == 'string' and self.private.byId[lineId] or nil
    if not line then return false, 'no such line (closed?)' end
    if line.owner ~= owner then return false, 'that line is not yours' end
    return line
end

function LineManager:registerExports()
    local resource = cache.resource

    exports('OpenLine', function(spec)
        local owner = GetInvokingResource()
        if not owner or owner == resource then return false, 'call it from another resource' end
        if type(spec) ~= 'table' or soundRecipe.isFuncRef(spec) then
            return false, 'a line is a table: { members, recipe, ... }'
        end

        local track = rawget(spec, 'track')
        if track ~= nil and track ~= 'voice' and track ~= 'radio' then
            return false, "track is 'voice' or 'radio'"
        end

        local recipe, why = self:resolveRecipe(owner, rawget(spec, 'recipe'))
        if not recipe then return false, 'recipe: ' .. tostring(why) end

        local onEnd, onLeave = rawget(spec, 'onEnd'), rawget(spec, 'onLeave')
        if onEnd ~= nil and not soundRecipe.isCallable(onEnd) then return false, 'onEnd is a function' end
        if onLeave ~= nil and not soundRecipe.isCallable(onLeave) then return false, 'onLeave is a function' end

        local rawMembers = rawget(spec, 'members')
        if rawMembers ~= nil and (type(rawMembers) ~= 'table' or soundRecipe.isFuncRef(rawMembers)) then
            return false, 'members is a list of server ids'
        end

        local members = {}
        for i = 1, rawMembers and #rawMembers or 0 do
            local src = tonumber(rawget(rawMembers, i))
            if not src or not self.private.bridge:isLoaded(src) then
                return false, ('member %s is not a player with a character loaded'):format(tostring(rawget(rawMembers, i)))
            end
            members[#members + 1] = src
        end

        if #members > maxMembers then return false, ('at most %d members'):format(maxMembers) end
        if #self:getOwnedLineIds(owner) >= maxLinesPerResource then
            return false, ('at most %d lines open at once'):format(maxLinesPerResource)
        end

        local q = rawget(spec, 'quality')
        if q ~= nil and (type(q) ~= 'table' or soundRecipe.isFuncRef(q)
            or not tonumber(rawget(q, 'clear')) or not tonumber(rawget(q, 'range'))) then
            return false, 'quality is { clear = metres, range = metres }'
        end

        return self:open(owner, {
            members = members,
            track = track or 'voice',
            recipe = recipe,
            quality = q and { clear = tonumber(rawget(q, 'clear')), range = tonumber(rawget(q, 'range')) } or nil,
            sameWorld = rawget(spec, 'sameWorld') == true,
            pickup = rawget(spec, 'pickup') == true,
            speakerRange = tonumber(rawget(spec, 'speakerRange')) or 8,
            minMembers = tonumber(rawget(spec, 'minMembers')) or 2,
            margin = 3,
            hold = 1000,
            onEnd = guardOwnerCallback(owner, onEnd),
            onLeave = guardOwnerCallback(owner, onLeave),
        })
    end)

    exports('CloseLine', function(lineId)
        local owner = GetInvokingResource()
        if not owner then return false, 'call it from another resource' end
        if type(lineId) == 'string' and not self.private.byId[lineId] then return true end
        local line, why = self:getOwnedLine(owner, lineId)
        if not line then return false, why end
        return self:close(lineId, 'closed', true)
    end)

    exports('AddLineMember', function(lineId, src)
        local owner = GetInvokingResource()
        if not owner then return false, 'call it from another resource' end
        local line, why = self:getOwnedLine(owner, lineId)
        if not line then return false, why end

        local targetSrc = tonumber(src)
        if not targetSrc or not self.private.bridge:isLoaded(targetSrc) then
            return false, 'not a player with a character loaded'
        end

        if not line:hasMember(targetSrc) and line:getMemberCount() >= maxMembers then
            return false, ('at most %d members'):format(maxMembers)
        end

        return self:join(lineId, targetSrc)
    end)

    exports('RemoveLineMember', function(lineId, src)
        local owner = GetInvokingResource()
        if not owner then return false, 'call it from another resource' end
        local line, why = self:getOwnedLine(owner, lineId)
        if not line then return false, why end

        local targetSrc = tonumber(src)
        if not (targetSrc and line:hasMember(targetSrc)) then return true end
        return self:leave(lineId, targetSrc, 'removed')
    end)

    exports('SetLineSpeaker', function(lineId, src, on)
        local owner = GetInvokingResource()
        if not owner then return false, 'call it from another resource' end
        local line, why = self:getOwnedLine(owner, lineId)
        if not line then return false, why end
        return self:setSpeaker(lineId, tonumber(src), on == true)
    end)

    exports('SetLineMuted', function(lineId, src, on)
        local owner = GetInvokingResource()
        if not owner then return false, 'call it from another resource' end
        local line, why = self:getOwnedLine(owner, lineId)
        if not line then return false, why end
        return self:setMuted(lineId, tonumber(src), on == true)
    end)

    exports('SetLineRecipe', function(lineId, recipe)
        local owner = GetInvokingResource()
        if not owner then return false, 'call it from another resource' end
        local line, why = self:getOwnedLine(owner, lineId)
        if not line then return false, why end

        local resolved, rWhy = self:resolveRecipe(owner, recipe)
        if not resolved then return false, 'recipe: ' .. tostring(rWhy) end
        return self:setRecipe(lineId, resolved)
    end)

    exports('GetLine', function(lineId)
        local owner = GetInvokingResource()
        if not owner then return false, 'call it from another resource' end
        local line, why = self:getOwnedLine(owner, lineId)
        if not line then return false, why end
        return line:toSummary()
    end)

    exports('RegisterSound', function(name, recipe)
        local owner = GetInvokingResource()
        if not owner then return false, 'call it from another resource' end
        if type(name) ~= 'string' or not name:match('^[%w_%-]+$') or #name > 32 then
            return false, "a sound's name is letters, digits, - and _"
        end

        local validated, why = soundRecipe.validate(recipe)
        if not validated then return false, 'recipe: ' .. tostring(why) end

        local key = owner .. ':' .. name
        self.private.sounds[key] = validated
        return key
    end)

    exports('IsVoiceReady', function(src)
        local session = self.private.registry:getSession(tonumber(src) or -1)
        if not session or not session.joined then return false, 'not connected to voice' end
        if not session.speaking then return false, 'no microphone' end
        return true
    end)
end

return LineManager

