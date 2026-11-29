# whip_voice_remade

[![License: LGPL v3](https://img.shields.io/badge/License-LGPL_v3-blue.svg)](COPYING.LESSER)
[![Framework: Qbox](https://img.shields.io/badge/Framework-Qbox-orange.svg)](https://github.com/Qbox-project/qbx_core)
[![Library: ox_lib](https://img.shields.io/badge/ox__lib-%3E%3D3.30.0-teal.svg)](https://github.com/overextended/ox_lib)

LiveKit WebRTC 3D voice chat for **Qbox** (`qbx_core`, `ox_lib`, `ox_inventory`, `ox_target`), refactored with `ox_lib` `lib.class` OOP modules, single-entry CfxLua 5.4 architecture, LuaLS type annotations, and strict server-side security boundaries.

> **Upstream Attribution & Trademark Notice:**
> `whip_voice_remade` is a modified derivative of [`WHIPFX/whip_voice`](https://github.com/WHIPFX/whip_voice) (`Copyright (c) 2026 Whippy`), modified on **2026-11-29** to remove `whip_core`, switch to native `qbx_core` / `ox_*` integrations, and adopt Overextended's modular OOP Lua patterns.
> It is an **independent community port** and is not affiliated with, endorsed by, or sponsored by **WHIP** or **Whippy**. See [NOTICE.md](NOTICE.md).

---

## Features

- **3D Spatial Voice & Realistic MLO Acoustics**
  - Listener-side Web Audio DSP + GTA MLO interior portal graph BFS routing: voices come through open doorways and windows rather than bleeding through walls.
  - Attenuation and low-pass filtering for closed doors, windows, outdoor walls, closed vehicle cabins, and underwater submersion.
  - Size-based interior convolution reverb (`small`, `room`, `hall`, `large`) and outdoor A* corner diffraction.
- **Built-In or External LiveKit SFU**
  - **Zero-config Built-In Mode:** Automatically downloads and manages `livekit-server` (`1.13.7`) + relays signalling over FiveM if `whip_voice_url` is unset.
  - **External Mode:** Connects directly to self-hosted LiveKit or LiveKit Cloud via `server.cfg` convars.
- **Headless Radio Transport & DSP**
  - Multi-decimal frequency support (`0.01`–`999.99`), distance-based RF static/garble, TX/RX roger beeps, optional speakerphone relay, and server-side jammer pause/resume (`SetPlayerRadio`, `SetRadioJammed`) designed to power your own external Qbox radio UI.
- **Voice Lines (`OpenLine`)**
  - Server-authoritative voice channels for phone scripts, dispatch, and intercoms with 24-block Web Audio DSP recipes, live recipe hot-swapping, and two-way speakerphone mic pickup (`pickup = true`).
- **Voice Bots & World Voices**
  - Server-side Node audio bot (`service/voicebot`) that streams `.mp3` / `.ogg` / `.wav` recordings from resource paths (`@resource/audio/clip.ogg`) or allowlisted URLs onto phone lines or moving/fixed 3D world entities.
- **Qbox / `ox_inventory` Items**
  - **Megaphone (`useMegaphone`):** `6x` voice projection, bullhorn DSP, replicated `prop_megaphone_01` hand prop, reactive inventory swap/drop enforcement.
  - **Portable Speaker (`useSpeaker`):** Raycast ground or vehicle placement, `ox_target` + `ox_lib` controls, speed-of-sound Doppler shift, dual-path corner diffraction, and KVP restart recovery.
- **Security-First Design**
  - Ephemeral cryptographic participant identities and server-authoritative LiveKit track subscription permissions (`UpdateSubscriptions`).
  - `SecurityGuard` net event/callback boundary with rate limiting (cleaned on disconnect), finite/bounds schema checks, routing-bucket isolation for speakers, and server-authoritative Qbox/qbx_medical `deathState` enforcement.

---

## Requirements

- **FXServer (64-bit Windows or Linux):** FiveM Legacy (artifact `38435`+) or GTA V Enhanced.
- **Required Resources (must start before this resource):**
  - [`ox_lib`](https://github.com/overextended/ox_lib) (`>= 3.30.0`, including `require`)
  - [`qbx_core`](https://github.com/Qbox-project/qbx_core)
  - [`ox_inventory`](https://github.com/overextended/ox_inventory)
  - [`ox_target`](https://github.com/overextended/ox_target)
- **Disable FiveM Native Voice:** Do not run `pma-voice`, `saltychat`, `mumble-voip`, or `tokovoip_script`, and disable Mumble (`set mumble_disableServer true` on Legacy; omit `voice_internal`/`voice_external_connect` on Enhanced).

---

## Quick Start

1. Place the resource in your server's `resources` directory and ensure dependencies start first in `server.cfg`:
   ```cfg
   set mumble_disableServer true
   add_unsafe_child_process_permission whip_voice_remade

   ensure ox_lib
   ensure qbx_core
   ensure ox_inventory
   ensure ox_target
   ensure whip_voice_remade
   ```
   *(If you rename the folder, update `add_unsafe_child_process_permission`, `ensure`, and your item/script export names to match.)*

2. Open inbound voice ports for LiveKit (built-in mode):
   - **UDP `7882-7893`** (primary WebRTC audio)
   - **TCP `7881`** (fallback when UDP is blocked)
   - Windows helper: run [`service/Open voice ports.bat`](service/Open%20voice%20ports.bat) as Administrator.

3. Add `megaphone` and `speaker` items to `ox_inventory/data/items.lua` and copy icons from [`html/img/items/`](html/img/items/) — see [docs/QBOX_SETUP.md](docs/QBOX_SETUP.md).

4. Run `voicecheck` in txAdmin/server console (or `/voicecheck` in-game as `group.admin`) to verify LiveKit, firewall ports, client UDP/TCP transport, and VoiceBot health.

---

## Architecture

```text
whip_voice_remade/
├── fxmanifest.lua             # Single-entry client/init.lua & server/init.lua + strict NUI mode
├── .luarc.json                # Lua 5.4 / CfxLua LuaLS settings
├── data/                      # Static configuration tables loaded via lib.load('data.*')
│   ├── voice.lua              # PTT/range keys, distances, mic quality, crowd scaling, bot caps
│   ├── radio.lua              # Radio PTT key, frequencies, breakup range, DSP static/distortion
│   ├── speaker.lua            # Speaker model, allowed audio prefixes, range/placement caps
│   ├── megaphone.lua          # Range multiplier & vehicle muffle
│   └── environment.lua        # MLO rooms/walls/cars/water/echo toggles & dB muffle values
├── locales/en.json            # Player-facing strings for ox_lib locale(...)
├── shared/                    # Pure DSP block catalog & recipe validator
├── types/voice.lua            # Shared LuaLS ---@meta class & interface annotations
├── server/
│   ├── init.lua               # Server bootstrap & dependency wiring
│   ├── builtin.js             # Built-in LiveKit + relay + VoiceBot process manager
│   ├── modules/               # Server-only config/convars, HS256 JWT/SHA-256, ox_inventory items
│   └── classes/               # SecurityGuard, QboxBridge, LiveKitClient, PlayerRegistry,
│                              # AudibilityEngine, HearingScheduler, LineManager, VoiceBotManager,
│                              # RadioManager, MegaphoneManager, SpeakerManager, VoiceDiagnostics
├── client/
│   ├── init.lua               # Client bootstrap & export registration
│   ├── modules/               # Pure indoor portal acoustics & outdoor A* corner diffraction
│   └── classes/               # QboxClientBridge, EnvironmentScanner, AudioMixerBridge,
│                              # VoiceClient, RadioClient, MegaphoneClient, SpeakerPlacer,
│                              # SpeakerWorldSync, DebugOverlay
├── html/                      # Headless NUI WebRTC + Web Audio 3D/DSP mixer
└── service/                   # Windows firewall helper & standalone VoiceBot Node service
```

---

## Commands & Keybinds

| Command | Side | Description |
|---|---|---|
| `/voicevolume [0-200]` | Client | Get/set proximity voice volume (%). |
| `/callvolume [0-100]` | Client | Get/set phone call / line volume (%). |
| `/radiovolume [0-100]` | Client | Get/set radio audio volume (%). |
| `/voicenoise [on\|off]` | Client | Toggle microphone background noise suppression. |
| `/voicesettings` | Client | Open `ox_lib` voice audio settings menu. |
| `/voicecheck` | Admin / Console | Full LiveKit, firewall, secret-leak, client transport & VoiceBot diagnostic. |
| `/voicestatus` | Admin / Console | Print active voice room and connected player stats. |
| `/voicedebug` | Admin | Toggle 3D MLO portal, occlusion, and echo overlay. |

Default rebindable keys (GTA Settings -> Key Bindings -> FiveM): `N` (Push-to-Talk), `Caps Lock` (Radio PTT), `Z` (Cycle Range: `Whisper` -> `Normal` -> `Shout`).

---

## Documentation

- [docs/SETUP.md](docs/SETUP.md) — Server setup, ports/firewalls, built-in vs external LiveKit, convars (`whip_voice_strict_radio`), VoiceBot, and `/voicecheck`.
- [docs/QBOX_SETUP.md](docs/QBOX_SETUP.md) — `ox_inventory` items, wiring external radio resources, HUD events/state bags, phone calls, and ACE permissions.
- [docs/API_REFERENCE.md](docs/API_REFERENCE.md) — Complete reference of every export (`29` server, `11` client), event, state bag, callback, command, keybind, and KVP key.
- [docs/LINES.md](docs/LINES.md) — Developer guide for Voice Lines (`OpenLine`), Voice Bots, World Voices, and 24-block DSP recipes.

---

## License

Licensed under the **GNU Lesser General Public License v3.0** ([COPYING.LESSER](COPYING.LESSER)), incorporating the **GNU General Public License v3.0** ([COPYING](COPYING)).
Third-party software and branding disclaimers are listed in [NOTICE.md](NOTICE.md).
