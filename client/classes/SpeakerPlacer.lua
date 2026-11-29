--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local speakerData = lib.load('data.speaker')

local defaultModel = speakerData.model or 'ba_prop_battle_club_speaker_small'

---@param dist number
---@param ignore integer
---@return boolean hit
---@return vector3 coords
---@return integer entity
local function raycastFromCamera(dist, ignore)
    local camPos = GetFinalRenderedCamCoord()
    local camRot = GetFinalRenderedCamRot(2)
    local rx, rz = math.rad(camRot.x), math.rad(camRot.z)
    local cosX = math.cos(rx)
    local dir = vec3(-math.sin(rz) * cosX, math.cos(rz) * cosX, math.sin(rx))
    local dest = camPos + dir * dist
    local handle = StartShapeTestLosProbe(camPos.x, camPos.y, camPos.z, dest.x, dest.y, dest.z, 1 + 2 + 16, ignore, 4)

    local status, hit, coords, _, entity = GetShapeTestResult(handle)
    while status == 1 do
        Wait(0)
        status, hit, coords, _, entity = GetShapeTestResult(handle)
    end

    if hit == 1 or hit == true then
        return true, coords, entity
    end

    return false, dest, 0
end

---@class SpeakerPlacer : OxClass
---@field private bridge QboxClientBridge
---@field private placing boolean
local SpeakerPlacer = lib.class('SpeakerPlacer')

---@param bridge QboxClientBridge
function SpeakerPlacer:constructor(bridge)
    self.private.bridge = bridge
    self.private.placing = false

    RegisterNetEvent('whip_voice:client:placeSpeaker', function(modelName)
        self:start(modelName)
    end)

    local function cancel()
        self.private.placing = false
    end

    bridge:onDied(cancel)
    bridge:onLogout(cancel)

    AddEventHandler('onResourceStop', function(res)
        if res ~= cache.resource then return end
        if self.private.placing then
            self.private.placing = false
            lib.hideTextUI()
        end
    end)
end

---@param modelName? string
function SpeakerPlacer:start(modelName)
    if self.private.placing then return end
    self.private.placing = true

    CreateThread(function()
        local hash = joaat(type(modelName) == 'string' and modelName or defaultModel)
        if not lib.requestModel(hash, 5000) then
            self.private.placing = false
            self.private.bridge:notifyLocale('speaker_model_load_failed', 'error')
            return
        end

        local ped = cache.ped
        local pedPos = GetEntityCoords(ped)
        local obj = CreateObjectNoOffset(hash, pedPos.x, pedPos.y, pedPos.z, false, false, false)
        SetModelAsNoLongerNeeded(hash)

        if obj == 0 or not DoesEntityExist(obj) then
            self.private.placing = false
            return
        end

        SetEntityCollision(obj, false, false)
        SetEntityAlpha(obj, 180, false)
        FreezeEntityPosition(obj, true)

        local heading = (GetEntityHeading(ped) + 180.0) % 360.0
        local zOffset = 0.0
        lib.showTextUI(locale('speaker_controls'), { position = 'bottom-center' })

        local confirmed = false
        local finalCoords, finalRot, finalNet, finalOff, finalOffRot

        while self.private.placing do
            Wait(0)
            DisableControlAction(0, 24, true)
            DisableControlAction(0, 25, true)
            DisableControlAction(0, 14, true)
            DisableControlAction(0, 15, true)
            DisableControlAction(0, 38, true)
            DisableControlAction(0, 177, true)

            if IsDisabledControlPressed(0, 14) then heading = (heading - 6.0) % 360.0 end
            if IsDisabledControlPressed(0, 15) then heading = (heading + 6.0) % 360.0 end
            if IsControlPressed(0, 172) then zOffset = math.min(2.0, zOffset + 0.02) end
            if IsControlPressed(0, 173) then zOffset = math.max(-1.0, zOffset - 0.02) end

            local hit, hitCoords, hitEnt = raycastFromCamera(10.0, obj)
            local curPedPos = GetEntityCoords(cache.ped)
            local pos = hit and hitCoords or (curPedPos + GetEntityForwardVector(cache.ped) * 2.0)

            if #(pos - curPedPos) > 10.0 then
                local dir = pos - curPedPos
                pos = curPedPos + dir / #dir * 10.0
            end

            local placePos = vec3(pos.x, pos.y, pos.z + zOffset)
            SetEntityCoordsNoOffset(obj, placePos.x, placePos.y, placePos.z, false, false, false)
            SetEntityRotation(obj, 0.0, 0.0, heading, 2, true)

            if IsDisabledControlJustPressed(0, 177) or IsControlJustPressed(0, 200) then
                break
            end

            if IsDisabledControlJustPressed(0, 38) or IsDisabledControlJustPressed(0, 24) then
                finalCoords = placePos
                finalRot = vec3(0.0, 0.0, heading)

                if hit and hitEnt ~= 0 and DoesEntityExist(hitEnt)
                    and IsEntityAVehicle(hitEnt) and NetworkGetEntityIsNetworked(hitEnt) then
                    finalNet = NetworkGetNetworkIdFromEntity(hitEnt)
                    finalOff = GetOffsetFromEntityGivenWorldCoords(hitEnt, placePos.x, placePos.y, placePos.z)
                    local vehRot = GetEntityRotation(hitEnt, 2)
                    finalOffRot = vec3(0.0, 0.0, (heading - vehRot.z) % 360.0)
                else
                    finalNet = 0
                    finalOff = vec3(0.0, 0.0, 0.0)
                    finalOffRot = vec3(0.0, 0.0, 0.0)
                end

                confirmed = true
                break
            end
        end

        lib.hideTextUI()
        if DoesEntityExist(obj) then
            DeleteEntity(obj)
        end
        self.private.placing = false

        if confirmed and finalCoords then
            TriggerServerEvent(
                'whip_voice:server:placeSpeaker',
                finalCoords.x, finalCoords.y, finalCoords.z,
                finalRot.x, finalRot.y, finalRot.z,
                finalNet, finalOff.x, finalOff.y, finalOff.z,
                finalOffRot.x, finalOffRot.y, finalOffRot.z
            )
        end
    end)
end

return SpeakerPlacer

