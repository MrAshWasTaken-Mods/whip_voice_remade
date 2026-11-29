--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@type RadioDataConfig
return {
    pushToTalkKey = 'CAPITAL',
    clearWithin = 500.0,
    maxRange = 1500.0,
    minFrequency = 0.01,
    maxFrequency = 999.99,
    bitrateKbps = 24,
    talkEmote = true,
    staticVolume = 0.06,
    distortion = 1.0,
    speakerRange = 8.0,
}

