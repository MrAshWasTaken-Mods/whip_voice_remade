# Setting Up `whip_voice_remade`

`whip_voice_remade` runs LiveKit (WebRTC SFU) either **built-in** on the same machine as FXServer or on an **external LiveKit server / LiveKit Cloud**.

---

## 1. Requirements

- **FXServer (64-bit Windows or Linux):** FiveM Legacy (artifact `38435`+) or GTA V Enhanced.
- **Resources started before `whip_voice_remade`:**
  - `ox_lib`
  - `qbx_core`
  - `ox_inventory`
  - `ox_target`
- **No conflicting voice resource:** Do **not** run `pma-voice`, `saltychat`, `mumble-voip`, or `tokovoip_script`.
- **FiveM's native voice disabled:**
  - **Legacy:** add `set mumble_disableServer true` in `server.cfg`.
  - **GTA V Enhanced:** make sure `voice_internal` and `voice_external_connect` are **not** in `server.cfg`.

---

## 2. `server.cfg` Installation (Built-In Voice Server)

Put `whip_voice_remade` in your `resources` folder and add to `server.cfg`:

```cfg
# Disable FiveM Legacy Mumble voice (ignored on Enhanced; omit voice_internal/voice_external_connect on Enhanced)
set mumble_disableServer true

# Required so whip_voice_remade can download & spawn livekit-server and the voicebot
add_unsafe_child_process_permission whip_voice_remade

# Ensure dependencies first, then whip_voice_remade
ensure ox_lib
ensure qbx_core
ensure ox_inventory
ensure ox_target
ensure whip_voice_remade
```

> **Resource name note:** If you rename the folder back to `whip_voice`, update `add_unsafe_child_process_permission whip_voice` and `ensure whip_voice` accordingly (and update item export names in `ox_inventory/data/items.lua`).

---

## 3. Opening the Voice Ports (Built-In Mode)

Players' games send WebRTC audio directly to LiveKit over these **inbound** ports:

- **UDP `7882-7893`** — primary voice media
- **TCP `7881`** — fallback when a player's ISP/router blocks UDP

### How to open them
- **Windows Firewall:** Run `whip_voice_remade/service/Open voice ports.bat` as Administrator (or click **Allow** on both Private & Public networks when Windows prompts for `livekit-server.exe`). If you ever clicked Cancel, running `Open voice ports.bat` removes the block rule.
- **VPS / Dedicated Host Firewall:** Allow inbound **UDP `7882-7893`** and **TCP `7881`** in your host's firewall panel (OVH, Hetzner, AWS Security Groups, Azure, GCP, etc.), just like `30120`.
- **Home Router:** Port-forward UDP `7882-7893` and TCP `7881` to your server PC.
- **Linux (`ufw`):**
  ```bash
  ufw allow 7882:7893/udp
  ufw allow 7881/tcp
  ```

---

## 4. First Boot

On first start (built-in mode), `whip_voice_remade` automatically:
1. Downloads LiveKit `1.13.7` (~20 MB) into `whip_voice_remade/bin/livekit/`, verifies its SHA-256 checksum, and starts it bound to `127.0.0.1:7880` (API/signalling) with random ephemeral credentials held only in memory.
2. Downloads Node.js `22.19.0` (~30 MB) and installs `service/voicebot` npm packages (~70 MB) in the background into `whip_voice_remade/bin/` (voice works immediately while the bot installs).
3. Logs live in `whip_voice_remade/bin/logs/` (`livekit.log`, `voicebot.log`, `voicebot-install.log`).

### Player First-Join Microphone Prompt
When a player joins for the first time, FiveM's CEF browser asks for microphone access (`getUserMedia`). In FiveM, that popup **only accepts mouse clicks while the F8 console is open** (press `F8` -> click **Allow** -> close `F8`). `whip_voice_remade` notifies the player after `15` seconds if the prompt is still unanswered.

---

## 5. Optional Convars (`server.cfg`)

All convars are optional and must use plain **`set`** (never `setr`, which leaks secrets to players) **above** `ensure whip_voice_remade`:

| Convar | Purpose | Default |
|---|---|---|
| `whip_voice_udp` | Built-in LiveKit UDP port or range | `7882-7893` |
| `whip_voice_tcp` | Built-in LiveKit TCP fallback port | `7881` |
| `whip_voice_ip` | Public IPv4 offered in ICE candidates (auto-detected if unset) | *(auto)* |
| `whip_voice_api` | LiveKit HTTP/WS API URL reached by FXServer | `http://127.0.0.1:7880` |
| `whip_voice_bot` | Set `false` to disable the built-in Voice Bot | `true` |
| `whip_voicebot_url` | Voice Bot HTTP URL | `http://127.0.0.1:7899` |
| `whip_voice_strict_radio` | Disable client `radioChannel`/`radioJam` net events (`true`/`false`) | `false` |
| `whip_platform` | Set `enhanced` if running GTA V Enhanced (`sv_voiceChat` check) | `legacy` |

### Feature & Acoustic Tuning (`data/*.lua` & `locales/en.json`)
Resource settings live in modular tables under `data/` (loaded cleanly via `lib.load` without globals):
- `data/voice.lua` — push-to-talk / cycle range keys, `whisper`/`normal`/`shout` metres, `deadCanTalk`, `maxVoices`, microphone `quality`, `crowdQuality`, `voiceBot` limits.
- `data/radio.lua` — radio PTT key, frequency bounds, clear/max range, static/distortion, speaker range.
- `data/megaphone.lua` — megaphone range multiplier & vehicle muffle.
- `data/speaker.lua` — portable speaker prop model, allowed audio prefixes, max range, limits.
- `data/environment.lua` — MLO room/wall/car/water/reverb toggles, dB muffle costs, `headphone3D`.
- `locales/en.json` — player-facing strings via `ox_lib` `locale(...)`.

### Running Two FXServers on One Machine
Give the second server separate ports:
```cfg
set whip_voice_udp    "7982-7993"
set whip_voice_tcp    "7981"
set whip_voice_api    "http://127.0.0.1:7980"
set whip_voicebot_url "http://127.0.0.1:7999"
```
And open those ports with: `"Open voice ports.bat" -Udp 7982-7993 -Tcp 7981`.

---

## 6. Using an External LiveKit Server (or LiveKit Cloud)

If your game host cannot open extra UDP ports, host LiveKit on a separate VPS (behind TLS/WSS) or use LiveKit Cloud. Set these in `server.cfg` using **`set`** (never `setr`):

```cfg
set whip_voice_url    "wss://your-project.livekit.cloud"
set whip_voice_key    "API..."
set whip_voice_secret "..."
set whip_voice_api    "https://your-project.livekit.cloud"
```

When `whip_voice_url` is set, the built-in LiveKit server stays off (and `add_unsafe_child_process_permission` is not required). If you also want NPC calls / portable speakers with an external voice server, run `service/voicebot` yourself with Node.js 22 (`npm ci --omit=dev`), create `config.json`, and set `whip_voicebot_token` / `whip_voicebot_url` in `server.cfg`.

---

## 7. Diagnostics (`/voicecheck`, `/voicestatus`, `/voicedebug`)

- **`/voicecheck`** (in-game `group.admin` or server console `voicecheck`): Checks conflicting voice resources, FiveM's Mumble/`sv_voiceChat` state, LiveKit connectivity, Windows Firewall, secret leakage (`setr`), every player's UDP vs TCP transport + RTT + mic permission, and Voice Bot health.
- **`/voicestatus`** (in-game `group.admin` or server console `voicestatus`): Lists room name and every connected player's state, mic, range, and subscribed voice count.
- **`/voicedebug`** (in-game `group.admin`): Renders live 3D acoustic occlusion labels, doorway/window portal paths, and room reverb presets.
