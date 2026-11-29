--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@type VoiceDataConfig
return {
    pushToTalkKey = 'N',
    cycleRangeKey = 'Z',

    ranges = {
        whisper = 3.0,
        normal = 8.0,
        shout = 20.0,
    },

    fullVolumeWithin = 1.0,
    sideSeparation = 6.0,
    deadCanTalk = false,
    maxVoices = 100,

    quality = {
        bitrateKbps = 64,
        noiseSuppression = true,
        autoGain = false,
        echoCancellation = false,
        packetLossProtection = false,
        silentWhenQuiet = false,
    },

    crowdQuality = {
        { listeners = 40, bitrateKbps = 40 },
        { listeners = 80, bitrateKbps = 24 },
    },

    voiceBot = {
        waitSeconds = 5,
        maxCalls = 30,
        audioLinks = { 'https://r2.fivemanage.com/' },
        maxSeconds = 120,
        maxMB = 15,
    },
}

