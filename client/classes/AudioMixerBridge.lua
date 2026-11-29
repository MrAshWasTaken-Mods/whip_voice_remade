--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local headBone = 31086
local beatMs = 33
local allHeadsEveryMs = 250
local envLiveMs = 200
local envQuietMs = 1000
local faceEveryMs = 500

---@param src table
---@return integer?
local function findFixedSpotObject(src)
    if not src.model then return nil end
    local obj = src.obj
    if obj and DoesEntityExist(obj) then return obj end
    obj = GetClosestObjectOfType(src.at[1] + 0.0, src.at[2] + 0.0, src.at[3] + 0.0, 1.5, src.model, false, false, false)
    src.obj = obj ~= 0 and obj or nil
    return src.obj
end

---@param ent integer
---@return vector3
local function getEntityMiddle(ent)
    local lo, hi = GetModelDimensions(GetEntityModel(ent))
    return GetOffsetFromEntityInWorldCoords(ent, (lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
end

---@param ent integer
---@param src table
---@return vector3
---@return integer?
local function getRidingLocation(ent, src)
    local off = src.off
    local spot = GetOffsetFromEntityInWorldCoords(ent, off[1] + 0.0, off[2] + 0.0, off[3] + 0.0)
    if not src.model then return spot, nil end

    local obj = src.obj
    if obj and DoesEntityExist(obj) and #(GetEntityCoords(obj) - spot) < 1.5 then
        return spot, obj
    end

    obj = GetClosestObjectOfType(spot.x, spot.y, spot.z, 1.5, src.model, false, false, false)
    src.obj = obj ~= 0 and obj or nil
    return spot, src.obj
end

---@param src integer | table
---@return integer?
local function resolveSourceEntity(src)
    if type(src) == 'table' then
        if src.at then return findFixedSpotObject(src) end
        if not src.ent or not NetworkDoesNetworkIdExist(src.ent) then return nil end
        local ent = NetworkGetEntityFromNetworkId(src.ent)
        if ent == 0 or not DoesEntityExist(ent) then return nil end
        return ent
    end

    local player = GetPlayerFromServerId(src)
    if player == -1 then return nil end
    local ped = GetPlayerPed(player)
    if ped == 0 or not DoesEntityExist(ped) then return nil end
    return ped
end

---@class AudioMixerBridge : OxClass
---@field private envScanner EnvironmentScanner
---@field private heard table<string, integer | table>
---@field private heardRange table<string, number>
---@field private heardFx table<string, string | table>
---@field private heardMu table<string, boolean>
---@field private placesOf table<string, string[]>
---@field private talkers table<string, boolean>
---@field private live table<string, boolean>
---@field private pedOf table<string, integer>
---@field private atOf table<string, number[]>
---@field private envCache table<string, AcousticResult>
---@field private envAt table<string, integer>
---@field private talkingEnts table<integer, boolean>
---@field private facing table<integer, boolean>
---@field private lastEnvSnapshot? { rv?: string, v: table<string, AcousticResult> }
---@field private isLocalTalkingFn? fun(): boolean
---@field private poseRunning boolean
---@field private anyTalkers boolean
---@field private anyLive boolean
---@field private lastFace integer
---@field private lastAll integer
---@field private lastEcho integer
local AudioMixerBridge = lib.class('AudioMixerBridge')

---@param envScanner EnvironmentScanner
function AudioMixerBridge:constructor(envScanner)
    self.private.envScanner = envScanner
    self.private.heard = {}
    self.private.heardRange = {}
    self.private.heardFx = {}
    self.private.heardMu = {}
    self.private.placesOf = {}
    self.private.talkers = {}
    self.private.live = {}
    self.private.pedOf = {}
    self.private.atOf = {}
    self.private.envCache = {}
    self.private.envAt = {}
    self.private.talkingEnts = {}
    self.private.facing = {}
    self.private.lastEnvSnapshot = nil
    self.private.poseRunning = false
    self.private.anyTalkers = false
    self.private.anyLive = false
    self.private.lastFace = 0
    self.private.lastAll = 0
    self.private.lastEcho = 0

    RequestAnimDict('mp_facial')
    RequestAnimDict('facials@gen_male@variations@normal')
end

---@param fn fun(): boolean
function AudioMixerBridge:setLocalTalkingChecker(fn)
    self.private.isLocalTalkingFn = fn
end

function AudioMixerBridge:emitEntityTalkingEvents()
    local now = {}
    for id in pairs(self.private.talkers) do
        local src = self.private.heard[id]
        if type(src) == 'table' and src.ent then
            now[src.ent] = true
        end
    end

    for ent in pairs(now) do
        if not self.private.talkingEnts[ent] then
            TriggerEvent('whip_voice:entityTalking', ent, true)
        end
    end

    for ent in pairs(self.private.talkingEnts) do
        if not now[ent] then
            TriggerEvent('whip_voice:entityTalking', ent, false)
        end
    end

    self.private.talkingEnts = now
end

---@param netId unknown
---@return boolean hears
---@return boolean talking
function AudioMixerBridge:hearsEntity(netId)
    local target = tonumber(netId)
    if not target then return false, false end

    for _, src in pairs(self.private.heard) do
        if type(src) == 'table' and src.ent == target then
            return true, self.private.talkingEnts[target] == true
        end
    end

    return false, false
end

---@param id string
function AudioMixerBridge:forgetOne(id)
    self.private.heard[id] = nil
    self.private.heardRange[id] = nil
    self.private.heardFx[id] = nil
    self.private.heardMu[id] = nil
    self.private.talkers[id] = nil
    self.private.live[id] = nil
    self.private.pedOf[id] = nil
    self.private.atOf[id] = nil
    self.private.envCache[id] = nil
    self.private.envAt[id] = nil
end

function AudioMixerBridge:forgetAll()
    table.wipe(self.private.heard)
    table.wipe(self.private.heardRange)
    table.wipe(self.private.heardFx)
    table.wipe(self.private.heardMu)
    table.wipe(self.private.placesOf)
    table.wipe(self.private.talkers)
    table.wipe(self.private.live)
    table.wipe(self.private.pedOf)
    table.wipe(self.private.atOf)
    table.wipe(self.private.envCache)
    table.wipe(self.private.envAt)
    self.private.anyTalkers = false
    self.private.anyLive = false
    self:emitEntityTalkingEvents()
end

---@param ids string[]
---@param liveIds string[]
function AudioMixerBridge:handleTalkers(ids, liveIds)
    local nowTalkers = {}
    for _, id in ipairs(type(ids) == 'table' and ids or {}) do
        nowTalkers[id] = true
    end
    self.private.talkers = nowTalkers
    self.private.anyTalkers = next(nowTalkers) ~= nil
    self:emitEntityTalkingEvents()

    local nowLive = {}
    for _, id in ipairs(type(liveIds) == 'table' and liveIds or {}) do
        nowLive[id] = true
        if not self.private.live[id] then
            self.private.envAt[id] = nil
        end
    end
    self.private.live = nowLive
    self.private.anyLive = next(nowLive) ~= nil
end

---@param msg table
function AudioMixerBridge:applyHearDiff(msg)
    for _, entry in ipairs(msg.add or {}) do
        if type(entry.pts) == 'table' then
            for _, pid in ipairs(self.private.placesOf[entry.id] or {}) do
                self:forgetOne(pid)
            end
            local list = table.create(#entry.pts, 0)
            for i, p in ipairs(entry.pts) do
                local pid = ('%s#%d'):format(entry.id, i)
                self.private.heard[pid] = p.ent
                    and { ent = p.ent, off = p.off, model = p.off and p.model or nil }
                    or { at = p.at, model = p.model }
                self.private.heardRange[pid] = entry.range
                self.private.heardFx[pid] = entry.fx
                self.private.heardMu[pid] = entry.mu == true or nil
                list[i] = pid
            end
            self.private.placesOf[entry.id] = list
        else
            self.private.heard[entry.id] = entry.ent and { ent = entry.ent } or entry.src
            self.private.heardRange[entry.id] = entry.range
            self.private.heardFx[entry.id] = entry.fx
            self.private.heardMu[entry.id] = entry.mu == true or nil
        end
    end

    for _, id in ipairs(msg.remove or {}) do
        self:forgetOne(id)
        for _, pid in ipairs(self.private.placesOf[id] or {}) do
            self:forgetOne(pid)
        end
        self.private.placesOf[id] = nil
    end

    self.private.anyTalkers = next(self.private.talkers) ~= nil
    self.private.anyLive = next(self.private.live) ~= nil

    if msg.remove and #msg.remove > 0 then
        self:emitEntityTalkingEvents()
    end

    SendNUIMessage({ action = 'hear', add = msg.add or {}, remove = msg.remove or {} })
    self:ensurePoseLoop()
end

---@param now integer
function AudioMixerBridge:updateFacialAnims(now)
    if now - self.private.lastFace < faceEveryMs then return end
    self.private.lastFace = now

    local talkingPeds = {}
    for id in pairs(self.private.talkers) do
        local ped = self.private.pedOf[id]
        if ped then
            talkingPeds[ped] = true
        end
    end

    local localPed = cache.ped
    if localPed and localPed ~= 0 and self.private.isLocalTalkingFn and self.private.isLocalTalkingFn() then
        talkingPeds[localPed] = true
    end

    if HasAnimDictLoaded('mp_facial') then
        for ped in pairs(talkingPeds) do
            if IsEntityAPed(ped) then
                PlayFacialAnim(ped, 'mic_chatter', 'mp_facial')
            end
        end
    end

    if HasAnimDictLoaded('facials@gen_male@variations@normal') then
        for ped in pairs(self.private.facing) do
            if not talkingPeds[ped] and DoesEntityExist(ped) and IsEntityAPed(ped) then
                PlayFacialAnim(ped, 'mood_normal_1', 'facials@gen_male@variations@normal')
            end
        end
    end

    self.private.facing = talkingPeds
end

function AudioMixerBridge:ensurePoseLoop()
    if self.private.poseRunning or next(self.private.heard) == nil then return end
    self.private.poseRunning = true

    CreateThread(function()
        while next(self.private.heard) ~= nil do
            local now = GetGameTimer()
            local all = now - self.private.lastAll >= allHeadsEveryMs
            local localTalking = self.private.isLocalTalkingFn and self.private.isLocalTalkingFn() or false

            if all or self.private.anyLive or self.private.anyTalkers or localTalking then
                if all then self.private.lastAll = now end

                local cam, rot = GetFinalRenderedCamCoord(), GetFinalRenderedCamRot(2)
                local myPed = cache.ped
                local meHead = GetPedBoneCoords(myPed, headBone, 0.0, 0.0, 0.0)
                local where, due = {}, {}

                for id, src in pairs(self.private.heard) do
                    if all or self.private.live[id] or self.private.talkers[id] then
                        local ped = resolveSourceEntity(src)
                        local spot = type(src) == 'table' and src.at or nil
                        local ride, rider = nil, nil

                        if ped and type(src) == 'table' and src.off then
                            ride, rider = getRidingLocation(ped, src)
                            if rider then ped = rider end
                        end

                        self.private.pedOf[id] = ped
                        if ped or spot then
                            ---@cast spot -nil
                            local head
                            if not ped then
                                head = vec3(spot[1] + 0.0, spot[2] + 0.0, spot[3] + 0.0)
                            elseif IsEntityAPed(ped) then
                                head = GetPedBoneCoords(ped, headBone, 0.0, 0.0, 0.0)
                            elseif ride then
                                head = rider and getEntityMiddle(rider) or ride
                            elseif spot then
                                head = getEntityMiddle(ped)
                            else
                                head = GetOffsetFromEntityInWorldCoords(ped, 0.0, 0.0, 0.5)
                            end

                            local posArr = { head.x, head.y, head.z }
                            where[id] = posArr
                            self.private.atOf[id] = posArr

                            local every = (self.private.live[id] or self.private.talkers[id]) and envLiveMs or envQuietMs
                            if not self.private.envAt[id] or now - self.private.envAt[id] >= every then
                                due[id] = {
                                    ped = ped or 0,
                                    head = posArr,
                                    range = self.private.heardRange[id],
                                    loud = self.private.heardFx[id] ~= nil,
                                    mu = self.private.heardMu[id],
                                }
                            end
                        else
                            where[id] = false
                            self.private.atOf[id] = nil
                        end
                    end
                end

                local msg = {
                    action = 'pose',
                    c = { cam.x, cam.y, cam.z, rot.x, rot.z },
                    h = { meHead.x, meHead.y, meHead.z },
                    s = where,
                    all = all,
                }

                if next(due) ~= nil or now - self.private.lastEcho >= envLiveMs then
                    self.private.lastEcho = now
                    local env = self.private.envScanner:update(
                        { ped = myPed, head = { meHead.x, meHead.y, meHead.z } },
                        due,
                        self.private.heard
                    )
                    if env then
                        local v = {}
                        for id, acoustic in pairs(env.v) do
                            self.private.envCache[id] = acoustic
                            self.private.envAt[id] = now
                            v[id] = {
                                g = acoustic.g,
                                f = acoustic.f,
                                at = acoustic.at,
                                p = acoustic.p,
                                g2 = acoustic.g2,
                                f2 = acoustic.f2,
                                at2 = acoustic.at2,
                                p2 = acoustic.p2,
                            }
                        end
                        msg.e = { rv = env.rv or false, v = v }
                        self.private.lastEnvSnapshot = { rv = env.rv, v = self.private.envCache }
                    end
                end

                SendNUIMessage(msg)
                self:updateFacialAnims(now)
            end

            Wait(beatMs)
        end

        self.private.poseRunning = false
    end)
end

---@return { env?: { rv?: string, v: table<string, AcousticResult> }, peds: table<string, integer>, positions: table<string, number[]> }
function AudioMixerBridge:getDebugSnapshot()
    return {
        env = self.private.lastEnvSnapshot,
        peds = self.private.pedOf,
        positions = self.private.atOf,
    }
end

return AudioMixerBridge

