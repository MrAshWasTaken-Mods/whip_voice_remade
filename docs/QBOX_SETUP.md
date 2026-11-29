# Qbox (`qbx_core` + `ox_*`) Integration Guide

This guide covers everything needed to wire `whip_voice_remade` into your Qbox server, `ox_inventory`, your existing `resources/radio` script, your HUD, and phone scripts.

---

## 1. `ox_inventory` Items (`ox_inventory/data/items.lua`)

Copy the item icons from `whip_voice_remade/html/img/items/` (`megaphone.png`, `speaker.webp`) into `ox_inventory/web/images/`, then add these entries to `ox_inventory/data/items.lua`:

```lua
['megaphone'] = {
    label = 'Megaphone',
    weight = 1200,
    stack = false,
    close = true,
    description = 'Hold it up and speak to project your voice 6x further.',
    server = {
        export = 'whip_voice_remade.useMegaphone',
    },
},

['speaker'] = {
    label = 'Portable Speaker',
    weight = 6000,
    stack = false,
    close = true,
    description = 'Place on the ground or on a vehicle to play music in 3D.',
    server = {
        export = 'whip_voice_remade.useSpeaker',
    },
},
```

> **Note:** Your existing `radio` item in `ox_inventory` remains owned by your `resources/radio` resource.

---

## 2. Wiring Your Existing Radio Resource (`remade_master_lib/resources/radio`)

Your `resources/radio` resource already handles its own NUI, `ox_inventory` item checks, job/duty/gang channel restrictions, `currentradio` metadata persistence, and radio jammers. `whip_voice_remade` handles the radio voice channel (`'radio'` track), distance static/garble, TX/RX roger beeps, and `Caps Lock` radio push-to-talk.

Swap the `pma-voice` calls in your `resources/radio` files as follows:

### In `resources/radio/server/main.lua`
Inside `RegisterNetEvent('remade_radio_mrashwastaken:server:setRadioChannel', ...)`:
```lua
    if channelNum > 0 and not canPlayerAccessChannel(src, channelNum) then
        channelNum = 0
    end

    -- Sync player onto whip_voice_remade's server-authoritative radio line (0 leaves radio)
    exports.whip_voice_remade:SetPlayerRadio(src, channelNum)
```
*(Remove `exports['pma-voice']:setPlayerRadio(src, 0)`.)*

### In `resources/radio/client/main.lua`
Replace the `exports['pma-voice']` calls with `exports.whip_voice_remade`:

1. **Power toggle / connect / leave:**
   - Remove `exports['pma-voice']:setVoiceProperty('radioEnabled', true/false)` and `exports['pma-voice']:setRadioChannel(...)` in `connectToRadio`, `leaveRadio`, `handleTogglePower`, `OnPlayerUnload`, and `onResourceStop` — or call:
     - When disconnecting / unloading / stopping: `exports.whip_voice_remade:SetRadioChannel(0)` (or `SetRadioEnabled(false)`).
     - When connecting: your server event `remade_radio_mrashwastaken:server:setRadioChannel` already calls `exports.whip_voice_remade:SetPlayerRadio(src, channel)`, which pushes `whip_voice:client:radioState` immediately! (Or call `exports.whip_voice_remade:SetRadioChannel(channel)` on client.)
2. **Jammer callback (`jammer.setCallback`):**
   - When `isJammed == true`:
     ```lua
     exports.whip_voice_remade:SetRadioJammed(true)
     ```
   - When `isJammed == false`:
     ```lua
     exports.whip_voice_remade:SetRadioJammed(false)
     ```
   *(Using `SetRadioJammed` pauses/resumes radio TX & RX server-side without losing `currentradio`!)*
3. **Volume (`handleVolume`):**
   ```lua
   exports.whip_voice_remade:SetRadioVolume(radio.volume) -- 0 to 100
   ```

---

## 3. HUD Integration (`qbx_hud` / Custom HUD)

Because FiveM's native Mumble is disabled, `MumbleIsPlayerTalking(PlayerId())` will always return `false`. Update your HUD to read `whip_voice_remade`'s state bags, events, or exports:

### Option A: Events (Recommended, zero polling)
```lua
-- Talking state changed: talking (boolean), mode ('radio' | nil)
AddEventHandler('whip_voice:client:talkingChanged', function(talking, mode)
    -- talking == true & mode == 'radio' -> radio talking color
    -- talking == true & mode == nil     -> normal voice talking color
    -- talking == false                  -> idle
end)

-- Voice range changed via Z key: info = { index = 1..3, mode = 'whisper'|'normal'|'shout', label = 'Whisper'|'Normal'|'Shout', distance = number }
AddEventHandler('whip_voice:client:rangeChanged', function(info)
    -- Update HUD proximity indicator (e.g. 20% / 50% / 100% or info.label)
end)
```

### Option B: Client State Bags & Exports
- `LocalPlayer.state.whipVoiceTalking` → `false` | `'voice'` | `'radio'`
- `LocalPlayer.state.whipVoiceRange` → `{ index = 1..3, mode = 'whisper'|'normal'|'shout', label = string, distance = number }`
- `exports.whip_voice_remade:IsTalking()` → `boolean`
- `exports.whip_voice_remade:IsTalkingOnRadio()` → `boolean`
- `exports.whip_voice_remade:GetVoiceRange()` → `{ index, mode, label, distance }`

---

## 4. Phone Script Integration (`OpenLine`)

Replace `pma-voice` call channels in your phone script (e.g. `npwd`, `lb-phone`, `yseries`, `qbx_phone`) with server-side `whip_voice_remade` Voice Lines:

```lua
-- Server-side when a phone call connects:
local lineId, err = exports.whip_voice_remade:OpenLine({
    members = { callerSrc, calleeSrc },
    track = 'voice',
    recipe = {
        { 'band', low = 300, high = 3400 },
        { 'compress', threshold = -24, ratio = 4 },
        { 'noise', kind = 'pink', level = 0.008 },
    },
    pickup = true, -- allows nearby players to be heard if speakerphone is on
    onLeave = function(id, src, why) end,
    onEnd = function(id, why) end,
})

-- Toggle speakerphone for a participant:
exports.whip_voice_remade:SetLineSpeaker(lineId, src, true)

-- Mute a participant on the call (proximity voice nearby still hears them):
exports.whip_voice_remade:SetLineMuted(lineId, src, true)

-- Hang up:
exports.whip_voice_remade:CloseLine(lineId)
```

See [docs/LINES.md](LINES.md) for the complete Voice Lines & Sound Recipe reference.

---

## 5. Permissions (`server.cfg`)

Admin commands (`/voicecheck`, `/voicestatus`, `/voicedebug`) are gated via `ox_lib`'s `restricted = 'group.admin'` / `QboxBridge:isAdmin`:
```cfg
add_principal identifier.fivem:YOUR_ID group.admin
```
Or grant individual ACE permissions:
```cfg
add_ace group.admin command.voicecheck allow
add_ace group.admin command.voicestatus allow
add_ace group.admin command.voicedebug allow
```

