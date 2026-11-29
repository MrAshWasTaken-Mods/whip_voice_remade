--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local voiceData = lib.load('data.voice')
local radioData = lib.load('data.radio')
local envData = lib.load('data.environment')
local soundBlocks = require 'shared.soundBlocks'

local tailMs = 200
local joinWaitMs = 20000
local spreadMs = 5000
local noiseKvp = 'whip_voice:noiseSuppression'
local volumeKvp = 'whip_voice:volume'
local callKvp = 'whip_voice:callVolume'

local rangeModes = { 'whisper', 'normal', 'shout' }

local micReasons = {
    none = 'no microphone yet',
    asking = "no microphone: FiveM's permission box is waiting for an answer",
    denied = 'no microphone: access was refused',
    ended = 'no microphone: device stopped',
    error = 'no microphone: device error',
}

---@class VoiceClient : OxClass
---@field private bridge QboxClientBridge
---@field private mixer AudioMixerBridge
---@field private radioClient? RadioClient
---@field private talking boolean
---@field private onRadio boolean
---@field private keys table<'voice' | 'radio', { down: boolean, open: boolean, gen: integer }>
---@field private rangeIndex integer
---@field private wantVoice boolean
---@field private connecting boolean
---@field private joining boolean
---@field private joinGen integer
---@field private joined boolean
---@field private lastError? string
---@field private volume integer
---@field private callVolume integer
---@field private probes table<integer, { secretSeen: boolean }>
local VoiceClient = lib.class('VoiceClient')

---@param bridge QboxClientBridge
---@param mixer AudioMixerBridge
function VoiceClient:constructor(bridge, mixer)
    self.private.bridge = bridge
    self.private.mixer = mixer
    self.private.talking = false
    self.private.onRadio = false
    self.private.keys = {
        voice = { down = false, open = false, gen = 0 },
        radio = { down = false, open = false, gen = 0 },
    }
    self.private.rangeIndex = 2
    self.private.wantVoice = false
    self.private.connecting = false
    self.private.joining = false
    self.private.joinGen = 0
    self.private.joined = false
    self.private.lastError = nil
    self.private.volume = math.floor(math.max(0, math.min(200, tonumber(GetResourceKvpString(volumeKvp) or '') or 100)))
    self.private.callVolume = math.floor(math.max(0, math.min(100, tonumber(GetResourceKvpString(callKvp) or '') or 100)))
    self.private.probes = {}

    math.randomseed(GetGameTimer() * 7 + cache.serverId)

    mixer:setLocalTalkingChecker(function()
        return self.private.talking
    end)

    self:registerBindingsAndEvents()
end

---@param radioClient RadioClient
function VoiceClient:setRadioClient(radioClient)
    self.private.radioClient = radioClient
end

---@return boolean
function VoiceClient:canTalk()
    if not voiceData.deadCanTalk and self.private.bridge:isDead() then
        return false
    end
    return true
end

function VoiceClient:refreshTalking()
    local radioActive = self.private.radioClient ~= nil and self.private.radioClient:canTransmit()
    local radioTalking = self.private.keys.radio.open and radioActive
    local on = self.private.keys.voice.open or radioTalking

    if on == self.private.talking and radioTalking == self.private.onRadio then return end

    local radioChanged = radioTalking ~= self.private.onRadio
    self.private.talking = on
    self.private.onRadio = radioTalking

    local mode = radioTalking and 'radio' or (on and 'voice' or false)
    LocalPlayer.state:set('whipVoiceTalking', mode, false)
    TriggerEvent('whip_voice:client:talkingChanged', on, radioTalking and 'radio' or nil)
    SendNUIMessage({ action = 'talk', on = on, radio = radioTalking })

    if radioChanged and self.private.radioClient then
        self.private.radioClient:setTalkingEmote(radioTalking)
    end
end

---@param keyName 'voice' | 'radio'
function VoiceClient:pressKey(keyName)
    local key = self.private.keys[keyName]
    key.down = true
    key.gen += 1
    if self:canTalk() then
        key.open = true
        self:refreshTalking()
    end
end

---@param keyName 'voice' | 'radio'
function VoiceClient:releaseKey(keyName)
    local key = self.private.keys[keyName]
    key.down = false
    local gen = key.gen

    SetTimeout(tailMs, function()
        if gen == key.gen and not key.down then
            key.open = false
            self:refreshTalking()
        end
    end)
end

function VoiceClient:stopTalking()
    for _, key in pairs(self.private.keys) do
        key.down = false
        key.open = false
        key.gen += 1
    end
    self:refreshTalking()
end

---@return { index: integer, mode: VoiceRangeName, label: string, distance: number }
function VoiceClient:getCurrentRange()
    local mode = rangeModes[self.private.rangeIndex] or 'normal'
    local distance = (voiceData.ranges and voiceData.ranges[mode]) or 8.0
    local labelKey = 'range_' .. mode
    return {
        index = self.private.rangeIndex,
        mode = mode,
        label = locale(labelKey),
        distance = distance,
    }
end

---@param notifyPlayer boolean
function VoiceClient:publishRange(notifyPlayer)
    local info = self:getCurrentRange()
    LocalPlayer.state:set('whipVoiceRange', info, false)
    TriggerEvent('whip_voice:client:rangeChanged', info)

    if self.private.joined then
        TriggerServerEvent('whip_voice:server:setRange', info.mode)
    end

    if notifyPlayer then
        self.private.bridge:notify(('%s (%.0f m)'):format(locale('voice_range_changed', info.label), info.distance), 'info', 2000)
    end
end

---@return boolean
function VoiceClient:getDefaultNoise()
    return not (voiceData.quality and voiceData.quality.noiseSuppression == false)
end

---@return boolean
function VoiceClient:isNoiseSuppressed()
    local saved = GetResourceKvpString(noiseKvp)
    if saved == 'on' then return true end
    if saved == 'off' then return false end
    return self:getDefaultNoise()
end

---@param on boolean
function VoiceClient:setNoiseSuppression(on)
    local enabled = on == true
    if enabled == self:getDefaultNoise() then
        DeleteResourceKvp(noiseKvp)
    else
        SetResourceKvp(noiseKvp, enabled and 'on' or 'off')
    end
    SendNUIMessage({ action = 'noiseSuppression', on = enabled })
end

---@param level number
function VoiceClient:setVolume(level)
    self.private.volume = math.floor(math.max(0, math.min(200, tonumber(level) or self.private.volume)) + 0.5)
    SetResourceKvp(volumeKvp, tostring(self.private.volume))
    SendNUIMessage({ action = 'volume', level = self.private.volume / 100 })
end

---@param level number
function VoiceClient:setCallVolume(level)
    self.private.callVolume = math.floor(math.max(0, math.min(100, tonumber(level) or self.private.callVolume)) + 0.5)
    SetResourceKvp(callKvp, tostring(self.private.callVolume))
    SendNUIMessage({ action = 'callVolume', level = self.private.callVolume / 100 })
end

function VoiceClient:connect()
    if self.private.connecting or self.private.joining or not self.private.wantVoice then return end
    self.private.connecting = true

    CreateThread(function()
        local data, why = lib.callback.await('whip_voice:token', false)
        self.private.connecting = false

        if type(data) ~= 'table' or not data.token then
            self.private.lastError = 'no voice token: ' .. tostring(why or data)
            lib.print.warn(('could not join voice: %s (retrying in 10-15s)'):format(tostring(why or data)))
            self:scheduleConnect(10000)
            return
        end

        self.private.joining = true
        self.private.joinGen += 1
        local gen = self.private.joinGen

        SendNUIMessage({
            action = 'connect',
            url = data.url,
            token = data.token,
            quality = voiceData.quality,
            noiseSuppression = self:isNoiseSuppressed(),
            fullWithin = voiceData.fullVolumeWithin,
            radioKbps = radioData.bitrateKbps,
            sound = {
                headphone3D = envData.headphone3D ~= false,
                sideDb = voiceData.sideSeparation,
            },
            blocks = soundBlocks.blocks,
            blockLimits = soundBlocks.limits,
        })

        SetTimeout(joinWaitMs, function()
            if self.private.joining and gen == self.private.joinGen then
                self.private.joining = false
                lib.print.warn('voice page timed out during connect; retrying')
                self:scheduleConnect(0)
            end
        end)
    end)
end

---@param afterMs integer
function VoiceClient:scheduleConnect(afterMs)
    SetTimeout((afterMs or 0) + math.random(0, spreadMs), function()
        if self.private.wantVoice and not self.private.joined then
            self:connect()
        end
    end)
end

function VoiceClient:openSettingsMenu()
    local noiseOn = self:isNoiseSuppressed()
    local radioVol = self.private.radioClient and self.private.radioClient:getVolume() or 80

    lib.registerContext({
        id = 'whip_voice_settings',
        title = 'Voice Settings',
        options = {
            {
                title = ('Proximity Voice Volume (%d%%)'):format(self.private.volume),
                description = 'Adjust how loud nearby players are (0 - 200%)',
                onSelect = function()
                    local input = lib.inputDialog('Proximity Voice Volume', {
                        { type = 'slider', label = 'Volume (%)', default = self.private.volume, min = 0, max = 200, step = 5 },
                    })
                    if input and input[1] then
                        self:setVolume(input[1])
                        self.private.bridge:notify(('Voice volume: %d%%'):format(self.private.volume), 'success')
                    end
                end,
            },
            {
                title = ('Phone Call Volume (%d%%)'):format(self.private.callVolume),
                description = 'Adjust phone call / line volume (0 - 100%)',
                onSelect = function()
                    local input = lib.inputDialog('Phone Call Volume', {
                        { type = 'slider', label = 'Volume (%)', default = self.private.callVolume, min = 0, max = 100, step = 5 },
                    })
                    if input and input[1] then
                        self:setCallVolume(input[1])
                        self.private.bridge:notify(('Call volume: %d%%'):format(self.private.callVolume), 'success')
                    end
                end,
            },
            {
                title = ('Radio Volume (%d%%)'):format(radioVol),
                description = 'Adjust radio audio volume (0 - 100%)',
                onSelect = function()
                    local input = lib.inputDialog('Radio Volume', {
                        { type = 'slider', label = 'Volume (%)', default = radioVol, min = 0, max = 100, step = 5 },
                    })
                    if input and input[1] and self.private.radioClient then
                        self.private.radioClient:setVolume(input[1])
                        self.private.bridge:notify(('Radio volume: %d%%'):format(self.private.radioClient:getVolume()), 'success')
                    end
                end,
            },
            {
                title = ('Background Noise Suppression: %s'):format(noiseOn and 'ON' or 'OFF'),
                description = 'Toggle microphone noise suppression',
                onSelect = function()
                    self:setNoiseSuppression(not noiseOn)
                    self.private.bridge:notify(('Background noise suppression: %s'):format(
                        self:isNoiseSuppressed() and 'ON' or 'OFF'
                    ), 'info')
                end,
            },
        },
    })

    lib.showContext('whip_voice_settings')
end

function VoiceClient:registerBindingsAndEvents()
    RegisterCommand('+whip_voice_talk', function() self:pressKey('voice') end, false)
    RegisterCommand('-whip_voice_talk', function() self:releaseKey('voice') end, false)
    RegisterKeyMapping('+whip_voice_talk', 'Voice: push to talk', 'keyboard', voiceData.pushToTalkKey or 'N')

    RegisterCommand('+whip_voice_radio', function() self:pressKey('radio') end, false)
    RegisterCommand('-whip_voice_radio', function() self:releaseKey('radio') end, false)
    RegisterKeyMapping('+whip_voice_radio', 'Voice: radio push to talk', 'keyboard', radioData.pushToTalkKey or 'CAPITAL')

    RegisterCommand('whip_voice_cycle_range', function()
        self.private.rangeIndex = self.private.rangeIndex % #rangeModes + 1
        self:publishRange(true)
    end, false)
    RegisterKeyMapping('whip_voice_cycle_range', 'Voice: cycle voice range', 'keyboard', voiceData.cycleRangeKey or 'Z')

    RegisterCommand('voicevolume', function(_, args)
        local n = tonumber(args[1] or '')
        if not n then
            self.private.bridge:notify(('Voice volume is %d%%. Usage: /voicevolume <0-200>'):format(self.private.volume), 'info', 6000)
            return
        end
        self:setVolume(n)
        self.private.bridge:notify(('Voice volume: %d%%'):format(self.private.volume), 'success')
    end, false)

    RegisterCommand('callvolume', function(_, args)
        local n = tonumber(args[1] or '')
        if not n then
            self.private.bridge:notify(('Call volume is %d%%. Usage: /callvolume <0-100>'):format(self.private.callVolume), 'info', 5000)
            return
        end
        self:setCallVolume(n)
        self.private.bridge:notify(('Call volume: %d%%'):format(self.private.callVolume), 'success')
    end, false)

    RegisterCommand('radiovolume', function(_, args)
        if not self.private.radioClient then return end
        local n = tonumber(args[1] or '')
        if not n then
            self.private.bridge:notify(('Radio volume is %d%%. Usage: /radiovolume <0-100>'):format(
                self.private.radioClient:getVolume()), 'info', 5000)
            return
        end
        self.private.radioClient:setVolume(n)
        self.private.bridge:notify(('Radio volume: %d%%'):format(self.private.radioClient:getVolume()), 'success')
    end, false)

    RegisterCommand('voicenoise', function(_, args)
        local arg = tostring(args[1] or ''):lower()
        if arg == 'on' or arg == 'true' or arg == '1' then
            self:setNoiseSuppression(true)
        elseif arg == 'off' or arg == 'false' or arg == '0' then
            self:setNoiseSuppression(false)
        else
            self:setNoiseSuppression(not self:isNoiseSuppressed())
        end
        self.private.bridge:notify(('Background noise suppression: %s'):format(
            self:isNoiseSuppressed() and 'ON' or 'OFF'
        ), 'info')
    end, false)

    RegisterCommand('voicesettings', function()
        self:openSettingsMenu()
    end, false)

    RegisterNUICallback('state', function(d, cb)
        self.private.joined = type(d) == 'table' and d.joined == true
        self.private.joining = false
        TriggerServerEvent('whip_voice:server:state', self.private.joined, type(d) == 'table' and d.speaking == true)

        if self.private.joined then
            self.private.lastError = nil
            self:publishRange(false)
            SendNUIMessage({ action = 'volume', level = self.private.volume / 100 })
            SendNUIMessage({ action = 'callVolume', level = self.private.callVolume / 100 })
            if self.private.radioClient then
                self.private.radioClient:onVoiceJoined()
            end
        end

        cb('ok')
    end)

    RegisterNUICallback('sig', function(d, cb)
        if type(d) == 'table' and type(d.items) == 'table' then
            for _, item in ipairs(d.items) do
                if type(item) == 'table' and type(item[1]) == 'number' and type(item[2]) == 'string' then
                    TriggerServerEvent('whip_voice:server:sig', item[1], item[2], type(item[3]) == 'string' and item[3] or '')
                end
            end
        end
        cb('ok')
    end)

    RegisterNUICallback('disconnected', function(d, cb)
        self.private.joined = false
        self.private.joining = false
        self.private.mixer:forgetAll()
        self.private.lastError = tostring(type(d) == 'table' and d.reason or 'disconnected')
        lib.print.warn(('voice connection lost: %s (reconnecting)'):format(self.private.lastError))
        self:scheduleConnect(3000)
        cb('ok')
    end)

    RegisterNUICallback('probe', function(d, cb)
        local nonce = type(d) == 'table' and math.tointeger(tonumber(d.nonce)) or nil
        local pending = nonce and self.private.probes[nonce]
        if nonce and pending then
            self.private.probes[nonce] = nil
            local transport = d.transport
            if transport ~= 'udp' and transport ~= 'tcp' and transport ~= 'relay' then
                transport = 'unknown'
            end
            local reason = d.mic ~= 'granted' and (micReasons[d.mic] or micReasons.none) or ''
            TriggerServerEvent('whip_voice:server:probe', nonce, transport, math.floor(tonumber(d.rtt) or 0),
                pending.secretSeen, true, reason:sub(1, 150))
        end
        cb('ok')
    end)

    RegisterNUICallback('mic', function(d, cb)
        if type(d) ~= 'table' then return cb('ok') end
        if d.state == 'waiting' then
            self.private.bridge:notify(
                'FiveM is asking to use your microphone. Open the F8 console and click Allow.',
                'info', 10000
            )
        elseif d.state == 'denied' then
            self.private.bridge:notify(
                'No microphone access: you can hear but not talk. Allow mic in FiveM settings and reconnect.',
                'error', 8000
            )
        elseif d.state == 'ended' or d.state == 'error' then
            self.private.bridge:notify('Your microphone stopped: ' .. tostring(d.detail), 'error')
        end
        cb('ok')
    end)

    RegisterNUICallback('talkers', function(d, cb)
        if type(d) == 'table' then
            self.private.mixer:handleTalkers(d.ids, d.live)
        end
        cb('ok')
    end)

    RegisterNetEvent('whip_voice:client:reconnect', function()
        if self.private.wantVoice then
            self:scheduleConnect(0)
        end
    end)

    RegisterNetEvent('whip_voice:client:sig', function(sock, op, data)
        SendNUIMessage({ action = 'sig', sock = sock, op = op, data = data })
    end)

    RegisterNetEvent('whip_voice:client:probe', function(rawNonce)
        local nonce = math.tointeger(tonumber(rawNonce))
        if not nonce or nonce < 1 then return end

        local secretSeen = GetConvar('whip_voice_secret', '') ~= ''
        if not self.private.joined then
            local msg = self.private.lastError or (self.private.joining and 'still joining') or 'not connected'
            TriggerServerEvent('whip_voice:server:probe', nonce, 'none', 0, secretSeen, false, tostring(msg):sub(1, 150))
            return
        end

        self.private.probes[nonce] = { secretSeen = secretSeen }
        SendNUIMessage({ action = 'probe', nonce = nonce })
        SetTimeout(3000, function()
            local p = self.private.probes[nonce]
            if p then
                self.private.probes[nonce] = nil
                TriggerServerEvent('whip_voice:server:probe', nonce, 'unknown', 0, p.secretSeen, true, 'voice page timeout')
            end
        end)
    end)

    RegisterNetEvent('whip_voice:client:hear', function(msg)
        if type(msg) ~= 'table' then return end
        self.private.mixer:applyHearDiff(msg)
    end)

    RegisterNetEvent('whip_voice:client:allow', function(ids, kbps, radioIds)
        SendNUIMessage({
            action = 'allow',
            ids = type(ids) == 'table' and ids or {},
            kbps = tonumber(kbps),
            radio = type(radioIds) == 'table' and radioIds or {},
        })
    end)

    RegisterNetEvent('whip_voice:client:line', function(msg)
        if type(msg) ~= 'table' then return end
        SendNUIMessage({
            action = 'line',
            open = msg.open or {},
            close = msg.close or {},
            add = msg.add or {},
            remove = msg.remove or {},
            q = msg.q or {},
            via = msg.via or {},
            level = msg.level or {},
        })
    end)

    self.private.bridge:onLoaded(function()
        self.private.wantVoice = true
        LocalPlayer.state:set('whipVoiceRange', self:getCurrentRange(), false)
        if not self.private.joined then
            self:scheduleConnect(0)
        end

        TriggerEvent('chat:addSuggestion', '/voicevolume', "How loud other players' voices are", {
            { name = 'percent', help = '0 to 200 (100 is normal)' },
        })
        TriggerEvent('chat:addSuggestion', '/callvolume', 'How loud phone calls are', {
            { name = 'percent', help = '0 to 100 (100 is normal)' },
        })
        TriggerEvent('chat:addSuggestion', '/radiovolume', 'How loud the radio is', {
            { name = 'percent', help = '0 to 100 (80 is default)' },
        })
        TriggerEvent('chat:addSuggestion', '/voicesettings', 'Open voice volume and microphone settings')
    end)

    self.private.bridge:onDied(function()
        if not voiceData.deadCanTalk then
            self:stopTalking()
        end
    end)

    self.private.bridge:onLogout(function()
        self.private.wantVoice = false
        self:stopTalking()
        LocalPlayer.state:set('whipVoiceTalking', false, false)
    end)
end

function VoiceClient:registerExports()
    exports('IsTalking', function()
        return self.private.talking
    end)

    exports('IsTalkingOnRadio', function()
        return self.private.onRadio
    end)

    exports('GetVoiceRange', function()
        return self:getCurrentRange()
    end)

    exports('HearsEntity', function(netId)
        return self.private.mixer:hearsEntity(netId)
    end)
end

return VoiceClient

