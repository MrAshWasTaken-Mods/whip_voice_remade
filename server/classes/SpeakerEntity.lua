--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local speakerData = lib.load('data.speaker')

local rangeMin = 5
local rangeMax = math.max(5, math.min(300, math.floor(tonumber(speakerData.maxRange) or 100)))
local allowedLinks = speakerData.links or { 'https://r2.fivemanage.com/' }

---@param v number
---@return number
local function clampVolume(v)
    return math.max(0, math.min(200, math.floor(tonumber(v) or tonumber(speakerData.volume) or 100)))
end

---@param v number
---@return number
local function clampRange(v)
    return math.max(rangeMin, math.min(rangeMax, math.floor(tonumber(v) or tonumber(speakerData.range) or 30)))
end

---@param list number[]
---@return vector3
local function toVec3(list)
    return vec3(list[1] + 0.0, list[2] + 0.0, list[3] + 0.0)
end

---@class SpeakerEntity : OxClass
---@field public id integer
---@field public model string
---@field public coords number[]
---@field public rot number[]
---@field public car? SpeakerCarBinding
---@field public lastAt number[]
---@field public link? string
---@field public volume number
---@field public range number
---@field public owner? string
---@field public bucket integer
---@field public playing boolean
---@field public botKey? string
local SpeakerEntity = lib.class('SpeakerEntity')

SpeakerEntity.rangeMin = rangeMin
SpeakerEntity.rangeMax = rangeMax

---@param url unknown
---@return string? problemMessage
function SpeakerEntity.validateLink(url)
    if type(url) ~= 'string' or url == '' then return locale('speaker_link_empty') end
    if #url > 255 then return locale('speaker_link_length') end

    for _, prefix in ipairs(allowedLinks) do
        if type(prefix) == 'string' and prefix ~= '' and url:sub(1, #prefix) == prefix then
            local rest = url:sub(#prefix + 1)
            if rest == '' or not rest:match('^[%w%-%._/]+$') or rest:find('..', 1, true) then
                return locale('speaker_link_invalid')
            end
            local ext = (rest:match('%.(%w+)$') or ''):lower()
            if ext ~= 'mp3' and ext ~= 'ogg' and ext ~= 'wav' then
                return locale('speaker_link_ext')
            end
            return nil
        end
    end

    return locale('speaker_link_prefix', table.concat(allowedLinks, ' or '))
end

---@param id integer
---@param spec table
function SpeakerEntity:constructor(id, spec)
    self.id = id
    self.model = spec.model or speakerData.model or 'ba_prop_battle_club_speaker_small'
    self.coords = spec.coords
    self.rot = spec.rot
    self.car = spec.car
    self.lastAt = spec.lastAt or spec.coords
    self.link = SpeakerEntity.validateLink(spec.link) == nil and spec.link or nil
    self.volume = clampVolume(spec.volume)
    self.range = clampRange(spec.range)
    self.owner = spec.owner
    self.bucket = math.tointeger(tonumber(spec.bucket)) or 0
    self.playing = false
    self.botKey = nil
end

---@return vector3?
function SpeakerEntity:resolveWorldCoords()
    if not self.car then
        return toVec3(self.coords)
    end

    local ent = NetworkGetEntityFromNetworkId(self.car.net)
    if ent == 0 or not DoesEntityExist(ent) then
        return nil
    end

    local coords = GetEntityCoords(ent)
    self.lastAt = { coords.x, coords.y, coords.z }
    return coords
end

---@return table
function SpeakerEntity:buildPlaceSpec()
    if self.car then
        return {
            netId = self.car.net,
            offset = toVec3(self.car.offset),
            model = self.model,
        }
    end

    return {
        coords = toVec3(self.coords),
        model = self.model,
    }
end

---@return SoundRecipe | false
function SpeakerEntity:buildSoundRecipe()
    local gainRatio = self.volume / 100
    if gainRatio == 1 then return false end
    local db = gainRatio > 0.001 and 20 * math.log(gainRatio, 10) or -60
    return { { 'gain', db = db } }
end

---@param volume number
function SpeakerEntity:setVolume(volume)
    self.volume = clampVolume(volume)
end

---@param range number
function SpeakerEntity:setRange(range)
    self.range = clampRange(range)
end

---@return SpeakerView
function SpeakerEntity:toView()
    return {
        id = self.id,
        model = self.model,
        coords = self.coords,
        rot = self.rot,
        net = self.car and self.car.net or nil,
        offset = self.car and self.car.offset or nil,
        carRot = self.car and self.car.rot or nil,
        song = self.link and self.link:match('([^/]+)$') or nil,
        playing = self.playing == true,
        volume = self.volume,
        range = self.range,
    }
end

---@return SpeakerSaveRecord
function SpeakerEntity:toSaveRecord()
    return {
        model = self.model,
        coords = self.coords,
        rot = self.rot,
        onCar = self.car ~= nil or nil,
        last = self.lastAt,
        link = self.link,
        volume = self.volume,
        range = self.range,
        owner = self.owner,
        bucket = self.bucket,
    }
end

---@return table
function SpeakerEntity:toItemMetadata()
    return {
        speakerLink = self.link,
        speakerVolume = self.volume,
        speakerRange = self.range,
    }
end

return SpeakerEntity

