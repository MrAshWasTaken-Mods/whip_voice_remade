--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local radioData = lib.load('data.radio')

local minFreq = tonumber(radioData.minFrequency) or 0.01
local maxFreq = tonumber(radioData.maxFrequency) or 999.99
local volumeKvp = 'whip_voice:radioVolume'

---@param freq unknown
---@return number?
local function clampFreq(freq)
    local n = tonumber(freq)
    if not n or n ~= n or n < minFreq or n > maxFreq then return nil end
    return math.floor(n * 100 + 0.5) / 100
end

---@class RadioClient : OxClass
---@field private bridge QboxClientBridge
---@field private voiceClient VoiceClient
---@field private state RadioStateSnapshot
---@field private volume integer
---@field private emoteMine boolean
local RadioClient = lib.class('RadioClient')

---@param bridge QboxClientBridge
---@param voiceClient VoiceClient
function RadioClient:constructor(bridge, voiceClient)
    self.private.bridge = bridge
    self.private.voiceClient = voiceClient
    self.private.state = {
        on = false,
        freq = nil,
        speaker = false,
        jammed = false,
    }
    self.private.volume = math.floor(math.max(0, math.min(100, tonumber(GetResourceKvpString(volumeKvp) or '') or 80)))
    self.private.emoteMine = false

    RegisterNetEvent('whip_voice:client:radioState', function(incoming)
        if type(incoming) ~= 'table' then return end
        local st = self.private.state
        st.on = incoming.on == true
        st.freq = (st.on or incoming.jammed) and clampFreq(incoming.freq) or nil
        st.speaker = st.on and incoming.speaker == true
        st.jammed = incoming.jammed == true

        TriggerEvent('whip_voice:client:radioChanged', st)
        self.private.voiceClient:refreshTalking()
    end)
end

---@return boolean
function RadioClient:canTransmit()
    local st = self.private.state
    return st.on and not st.jammed
end

---@return integer
function RadioClient:getVolume()
    return self.private.volume
end

---@param level number
function RadioClient:setVolume(level)
    self.private.volume = math.floor(math.max(0, math.min(100, tonumber(level) or self.private.volume)) + 0.5)
    SetResourceKvp(volumeKvp, tostring(self.private.volume))
    SendNUIMessage({ action = 'radioVolume', level = self.private.volume / 100 })
end

function RadioClient:onVoiceJoined()
    SendNUIMessage({ action = 'radioVolume', level = self.private.volume / 100 })
end

---@param on boolean
function RadioClient:setTalkingEmote(on)
    if radioData.talkEmote ~= true and radioData.talkEmote ~= 'radio' then return end

    if on then
        if self.private.bridge:isEmoting() then return end
        self.private.emoteMine = self.private.bridge:playEmote('radio') == true
    elseif self.private.emoteMine then
        self.private.emoteMine = false
        if self.private.bridge:isEmoting() == 'radio' then
            self.private.bridge:cancelEmote()
        end
    end
end

function RadioClient:registerExports()
    exports('SetRadioChannel', function(channel)
        local ch = tonumber(channel) or 0
        if ch <= 0 then
            self.private.state.on = false
            self.private.state.freq = nil
            self.private.voiceClient:refreshTalking()
        end
        TriggerServerEvent('whip_voice:server:radioChannel', ch)
    end)

    exports('SetRadioEnabled', function(on)
        if not on then
            self.private.state.on = false
            self.private.state.freq = nil
            self.private.voiceClient:refreshTalking()
            TriggerServerEvent('whip_voice:server:radioChannel', 0)
        elseif self.private.state.freq and self.private.state.freq > 0 then
            TriggerServerEvent('whip_voice:server:radioChannel', self.private.state.freq)
        end
    end)

    exports('SetRadioJammed', function(jammed)
        self.private.state.jammed = jammed == true
        self.private.voiceClient:refreshTalking()
        TriggerServerEvent('whip_voice:server:radioJam', self.private.state.jammed)
    end)

    exports('SetRadioVolume', function(level)
        self:setVolume(level)
    end)

    exports('SetRadioSpeaker', function(on)
        TriggerServerEvent('whip_voice:server:radioSpeaker', on == true)
    end)

    exports('GetRadioChannel', function()
        return self.private.state.freq or 0
    end)

    exports('IsRadioOn', function()
        return self:canTransmit()
    end)
end

return RadioClient

