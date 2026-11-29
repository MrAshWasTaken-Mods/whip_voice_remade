--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

if not lib.checkDependency('ox_lib', '3.30.0', true) then return end

local QboxClientBridge = require 'client.classes.QboxClientBridge'
local EnvironmentScanner = require 'client.classes.EnvironmentScanner'
local AudioMixerBridge = require 'client.classes.AudioMixerBridge'
local VoiceClient = require 'client.classes.VoiceClient'
local RadioClient = require 'client.classes.RadioClient'
local MegaphoneClient = require 'client.classes.MegaphoneClient'
local SpeakerPlacer = require 'client.classes.SpeakerPlacer'
local SpeakerWorldSync = require 'client.classes.SpeakerWorldSync'
local DebugOverlay = require 'client.classes.DebugOverlay'

---@return nil
local function bootstrapClient()
    local bridge = QboxClientBridge:new()
    local envScanner = EnvironmentScanner:new()
    local mixer = AudioMixerBridge:new(envScanner)
    local voiceClient = VoiceClient:new(bridge, mixer)
    local radioClient = RadioClient:new(bridge, voiceClient)

    voiceClient:setRadioClient(radioClient)

    MegaphoneClient:new(bridge)
    SpeakerPlacer:new(bridge)
    SpeakerWorldSync:new(bridge)
    DebugOverlay:new(mixer, envScanner)

    voiceClient:registerExports()
    radioClient:registerExports()
end

bootstrapClient()
