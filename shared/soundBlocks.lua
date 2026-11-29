--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@class SoundBlocksModule
---@field blocks table<string, table<string, SoundParamSpec>>
---@field limits SoundRecipeLimits
local soundBlocks = {
    blocks = {
        -- Level and tone
        gain = { db = { -60, 24, 0 } },
        lowpass = { hz = { 20, 20000, 3000 }, q = { 0.1, 30, 0.7 } },
        highpass = { hz = { 20, 20000, 300 }, q = { 0.1, 30, 0.7 } },
        bandpass = { hz = { 20, 20000, 1200 }, q = { 0.1, 30, 0.7 } },
        notch = { hz = { 20, 20000, 1000 }, q = { 0.1, 30, 0.7 } },
        peak = { hz = { 20, 20000, 1500 }, q = { 0.1, 30, 1 }, db = { -30, 30, 0 } },
        lowshelf = { hz = { 20, 20000, 250 }, db = { -30, 30, 0 } },
        highshelf = { hz = { 20, 20000, 4000 }, db = { -30, 30, 0 } },
        band = { low = { 20, 20000, 300 }, high = { 20, 20000, 3400 }, q = { 0.1, 30, 0.7 } },

        -- Grit
        drive = { k = { 1, 50, 2.5 }, oversample = { 'none', '2x', '4x' } },
        crush = { steps = { 2, 256, 32 } },
        compress = {
            threshold = { -100, 0, -24 },
            knee = { 0, 40, 6 },
            ratio = { 1, 20, 4 },
            attack = { 0, 1, 0.003 },
            release = { 0, 1, 0.12 },
        },

        -- Additive effects
        noise = {
            kind = { 'white', 'pink', 'brown' },
            level = { 0, 0.3, 0.02 },
            hz = { 20, 20000, 2500 },
            q = { 0.1, 30, 0.7 },
        },
        breakup = { static = { 0, 1, 0.06 } },
        beeps = {
            up = { 0, 5000, 1250 },
            down = { 0, 5000, 1900 },
            down2 = { 0, 5000, 1450 },
            level = { 0, 0.2, 0.05 },
        },
        pan = { to = { -1, 1, 0 } },
        hum = { hz = { 20, 400, 50 }, level = { 0, 0.3, 0.02 } },

        -- Movement and space
        echo = { time = { 0.02, 2, 0.25 }, feedback = { 0, 0.9, 0.35 }, mix = { 0, 1, 0.3 } },
        chorus = { rate = { 0.05, 8, 1.2 }, depth = { 0, 0.02, 0.004 }, mix = { 0, 1, 0.5 } },
        vibrato = { rate = { 0.1, 12, 5 }, depth = { 0, 0.01, 0.002 } },
        tremolo = { rate = { 0.1, 20, 5 }, depth = { 0, 1, 0.5 } },
        ringmod = { hz = { 1, 2000, 50 }, mix = { 0, 1, 1 } },
        reverb = { size = { 0.1, 4, 1.2 }, mix = { 0, 1, 0.25 } },

        -- Radio composite
        radio = { static = { 0, 1, 0.06 }, distortion = { 0, 1.5, 1 } },
    },

    limits = {
        blocks = 24,
        sources = 4,
        depth = 8,
        sourceBlocks = {
            noise = true,
            breakup = true,
            radio = true,
            hum = true,
            chorus = true,
            vibrato = true,
            tremolo = true,
            ringmod = true,
            reverb = true,
        },
    },
}

return soundBlocks

