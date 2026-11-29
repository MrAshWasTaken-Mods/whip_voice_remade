--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@param value unknown
---@param lo number
---@param hi number
---@param fallback number
---@return number
local function clampNumber(value, lo, hi, fallback)
    local n = tonumber(value)
    if not n or n ~= n or n == math.huge or n == -math.huge then
        return fallback
    end
    return math.max(lo, math.min(hi, n))
end

---@class VoiceLineMember
---@field speaker boolean
---@field muted boolean

---@class VoiceLine : OxClass
---@field public id string
---@field public owner string
---@field public key? string
---@field public order integer
---@field public token string
---@field public track 'voice' | 'radio'
---@field public recipe SoundRecipe
---@field public own boolean
---@field public rx boolean
---@field public quality? LineQualitySpec
---@field public sameWorld boolean
---@field public speakerRange number
---@field public margin number
---@field public hold number
---@field public pickup boolean
---@field public minMembers integer
---@field public members table<any, VoiceLineMember>
---@field public onEnd? fun(lineId: string, reason: string)
---@field public onLeave? fun(lineId: string, member: any, reason: string)
local VoiceLine = lib.class('VoiceLine')

---@param id string
---@param owner string
---@param order integer
---@param token string
---@param spec LineSpec
function VoiceLine:constructor(id, owner, order, token, spec)
    self.id = id
    self.owner = owner
    self.key = spec.key
    self.order = order
    self.token = token
    self.track = spec.track == 'radio' and 'radio' or 'voice'
    self.recipe = type(spec.recipe) == 'table' and spec.recipe or {}
    self.own = spec.own == true
    self.rx = spec.rx == true
    self.sameWorld = spec.sameWorld == true
    self.speakerRange = clampNumber(spec.speakerRange, 1, 30, 8)
    self.margin = clampNumber(spec.margin, 0, 15, 3)
    self.hold = clampNumber(spec.hold, 0, 3000, 1000)
    self.pickup = spec.pickup == true
    self.minMembers = math.floor(clampNumber(spec.minMembers, 1, 64, 2))
    self.members = {}
    self.onEnd = spec.onEnd
    self.onLeave = spec.onLeave

    local q = type(spec.quality) == 'table' and spec.quality or nil
    if q then
        local clear = clampNumber(q.clear, 0, 100000, 500)
        local range = clampNumber(q.range, 1, 100000, 1500)
        if range <= clear then range = clear + 1 end
        self.quality = { clear = clear, range = range }
    end
end

---@param memberKey any
---@return boolean added
function VoiceLine:addMember(memberKey)
    if self.members[memberKey] then return false end
    self.members[memberKey] = { speaker = false, muted = false }
    return true
end

---@param memberKey any
---@return boolean removed
function VoiceLine:removeMember(memberKey)
    if not self.members[memberKey] then return false end
    self.members[memberKey] = nil
    return true
end

---@param memberKey any
---@return boolean
function VoiceLine:hasMember(memberKey)
    return self.members[memberKey] ~= nil
end

---@return integer
function VoiceLine:getMemberCount()
    local count = 0
    for _ in pairs(self.members) do
        count += 1
    end
    return count
end

---@param memberKey any
---@param on boolean
---@return boolean ok
---@return string? reason
function VoiceLine:setSpeaker(memberKey, on)
    local member = self.members[memberKey]
    if not member then return false, 'not on that line' end
    member.speaker = on == true
    return true
end

---@param memberKey any
---@param on boolean
---@return boolean ok
---@return string? reason
function VoiceLine:setMuted(memberKey, on)
    local member = self.members[memberKey]
    if not member then return false, 'not on that line' end
    member.muted = on == true
    return true
end

---@param recipe SoundRecipe
function VoiceLine:setRecipe(recipe)
    self.recipe = type(recipe) == 'table' and recipe or {}
end

---@return table
function VoiceLine:toSummary()
    local members = {}
    for src, member in pairs(self.members) do
        members[src] = { speaker = member.speaker, muted = member.muted }
    end

    return {
        id = self.id,
        track = self.track,
        members = members,
        pickup = self.pickup,
        sameWorld = self.sameWorld,
        speakerRange = self.speakerRange,
        minMembers = self.minMembers,
    }
end

return VoiceLine

