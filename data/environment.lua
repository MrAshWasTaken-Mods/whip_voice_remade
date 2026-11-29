--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@type EnvironmentDataConfig
return {
    rooms = true,
    walls = true,
    cars = true,
    water = true,
    echo = true,
    headphone3D = true,

    muffle = {
        doorway = 3.0,
        door = 12.0,
        window = 12.0,
        wall = 14.0,
        around = 6.0,
        car = 9.0,
    },

    debug = false,
}

