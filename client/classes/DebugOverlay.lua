--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local headBone = 31086
local openingRange = 25.0

local kindColour = {
    door = { 255, 150, 40 },
    window = { 80, 200, 255 },
    doorway = { 120, 255, 120 },
    mirror = { 150, 150, 150 },
}

---@param x number
---@param y number
---@param z number
---@param line string
---@param r integer
---@param g integer
---@param b integer
local function drawText3D(x, y, z, line, r, g, b)
    SetDrawOrigin(x, y, z, 0)
    SetTextScale(0.0, 0.3)
    SetTextFont(4)
    SetTextCentre(true)
    SetTextOutline()
    SetTextColour(r or 255, g or 255, b or 255, 230)
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(line)
    EndTextCommandDisplayText(0.0, 0.0)
    ClearDrawOrigin()
end

---@param x number
---@param y number
---@param line string
local function drawText2D(x, y, line)
    SetTextScale(0.0, 0.32)
    SetTextFont(4)
    SetTextOutline()
    SetTextColour(255, 255, 255, 230)
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(line)
    EndTextCommandDisplayText(x, y)
end

---@class DebugOverlay : OxClass
---@field private mixer AudioMixerBridge
---@field private envScanner EnvironmentScanner
---@field private enabled boolean
---@field private lastLocate integer
local DebugOverlay = lib.class('DebugOverlay')

---@param mixer AudioMixerBridge
---@param envScanner EnvironmentScanner
function DebugOverlay:constructor(mixer, envScanner)
    self.private.mixer = mixer
    self.private.envScanner = envScanner
    self.private.enabled = false
    self.private.lastLocate = 0

    RegisterCommand('voicedebug', function()
        self:toggle()
    end, false)

    AddEventHandler('onResourceStop', function(res)
        if res == cache.resource then
            self.private.enabled = false
        end
    end)
end

function DebugOverlay:toggle()
    CreateThread(function()
        if not self.private.enabled and not lib.callback.await('whip_voice:canDebug', false) then
            return
        end

        self.private.enabled = not self.private.enabled
        lib.print.info('voice debug ' .. (self.private.enabled and 'on' or 'off'))

        while self.private.enabled do
            self:renderFrame()
            Wait(0)
        end
    end)
end

function DebugOverlay:renderFrame()
    local snapshot = self.private.mixer:getDebugSnapshot()
    local env = snapshot.env

    if env then
        for id, acoustic in pairs(env.v or {}) do
            local ped = snapshot.peds[id]
            local x, y, z, isProp = nil, nil, nil, false

            if ped and DoesEntityExist(ped) and IsEntityAPed(ped) then
                local head = GetPedBoneCoords(ped, headBone, 0.0, 0.0, 0.0)
                x, y, z = head.x, head.y, head.z
            else
                local pos = snapshot.positions[id]
                if pos then
                    x, y, z, isProp = pos[1], pos[2], pos[3], true
                end
            end

            if x and y and z then
                local clear = acoustic.g == 0
                if isProp then
                    DrawMarker(28, x, y, z, 0, 0, 0, 0, 0, 0, 0.1, 0.1, 0.1, 255, 90, 200, 200,
                        false, false, 2, false, (nil) --[[@as string]], (nil) --[[@as string]], false)
                end

                drawText3D(
                    x, y, z + 0.45,
                    ('%s  %+d dB  %s Hz'):format(
                        acoustic.why or '?',
                        math.floor(acoustic.g + 0.5),
                        acoustic.f >= 22000 and 'open' or tostring(acoustic.f)
                    ),
                    clear and 140 or 255,
                    clear and 255 or 200,
                    clear and 140 or 90
                )

                if acoustic.at then
                    DrawLine(x, y, z, acoustic.at[1], acoustic.at[2], acoustic.at[3], 255, 220, 60, 200)
                    DrawMarker(28, acoustic.at[1], acoustic.at[2], acoustic.at[3], 0, 0, 0, 0, 0, 0,
                        0.15, 0.15, 0.15, 255, 220, 60, 160,
                        false, false, 2, false, (nil) --[[@as string]], (nil) --[[@as string]], false)
                end
            end
        end

        drawText2D(0.015, 0.72, 'voice echo here: ' .. tostring(env.rv or 'none'))
    else
        drawText2D(0.015, 0.72, 'voice: nobody in range yet')
    end

    local myPed = cache.ped
    local me = GetEntityCoords(myPed)
    local now = GetGameTimer()

    if now - self.private.lastLocate > 500 then
        self.private.lastLocate = now
        local head = GetPedBoneCoords(myPed, headBone, 0.0, 0.0, 0.0)
        self.private.envScanner:locate({ ped = myPed, head = { head.x, head.y, head.z } })
    end

    local openings = self.private.envScanner:getOpeningsHere()
    if openings then
        local counts = { door = 0, window = 0, doorway = 0, mirror = 0 }
        for _, o in ipairs(openings) do
            counts[o.kind] = (counts[o.kind] or 0) + 1
            local a = o.at
            local dx, dy, dz = a[1] - me.x, a[2] - me.y, a[3] - me.z
            if dx * dx + dy * dy + dz * dz < openingRange * openingRange then
                local c = kindColour[o.kind] or { 255, 255, 255 }
                DrawMarker(28, a[1], a[2], a[3], 0, 0, 0, 0, 0, 0, 0.12, 0.12, 0.12, c[1], c[2], c[3], 180,
                    false, false, 2, false, (nil) --[[@as string]], (nil) --[[@as string]], false)
                local label = o.kind
                if o.kind == 'door' then
                    label = o.open and 'door (open)' or 'door (closed)'
                end
                if o.to == 0 or o.from == 0 then
                    label = label .. ', to outside'
                end
                drawText3D(a[1], a[2], a[3] + 0.25, label, c[1], c[2], c[3])
            end
        end

        drawText2D(0.015, 0.75, ('this building: %d doors, %d windows, %d doorways, %d mirrors'):format(
            counts.door, counts.window, counts.doorway, counts.mirror
        ))
    elseif GetInteriorFromEntity(myPed) ~= 0 then
        drawText2D(0.015, 0.75, 'this building: calibrating rotation - walk into another room')
    end
end

return DebugOverlay

