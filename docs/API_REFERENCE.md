# Complete API, Events, State Bags & Reference

Every export, network/local event, state bag, command, keybind, KVP key, convar, and NUI message in `whip_voice_remade` is documented below.

---

## 1. Server Exports

### Radio Exports (`server/classes/RadioManager.lua`)
| Export | Signature | Returns | Description |
|---|---|---|---|
| `SetPlayerRadio` | `(src: number, channel: number\|false\|nil)` | `true` \| `false, reason` | Tunes `src` to `channel` (`data/radio.lua` `minFrequency..maxFrequency`, decimals allowed). Passing `0`, `false`, or `nil` leaves radio. |
| `SetPlayerRadioSpeaker` | `(src: number, on: boolean)` | `true` \| `false, reason` | Toggles 3D speaker playback for nearby players around `src`'s radio. |
| `GetPlayerRadio` | `(src: number)` | `number` \| `false` | Returns the active frequency `src` is tuned to, or `false`. |

### Voice Line Exports (`server/classes/LineManager.lua`)
Lines are owned by the calling resource and automatically closed if that resource stops.
| Export | Signature | Returns | Description |
|---|---|---|---|
| `OpenLine` | `(spec: table)` | `lineId: string` \| `false, reason` | Opens a private audio line (call, intercom, dispatch). See [LINES.md](LINES.md) for `spec` fields. |
| `CloseLine` | `(lineId: string)` | `true` \| `false, reason` | Closes a line you own immediately. |
| `AddLineMember` | `(lineId: string, src: number)` | `true` \| `false, reason` | Adds a loaded player to your line (max 32 members). |
| `RemoveLineMember` | `(lineId: string, src: number)` | `true` \| `false, reason` | Removes a player from your line; closes line if `< minMembers`. |
| `SetLineSpeaker` | `(lineId: string, src: number, on: boolean)` | `true` \| `false, reason` | Plays the line in 3D from `src`'s position for nearby players. |
| `SetLineMuted` | `(lineId: string, src: number, on: boolean)` | `true` \| `false, reason` | Mutes `src` (and speaker pickup near them) on the line. |
| `SetLineRecipe` | `(lineId: string, recipe: table\|string)` | `true` \| `false, reason` | Live-updates the DSP recipe of an open line. |
| `GetLine` | `(lineId: string)` | `table` \| `false, reason` | Returns `{ id, track, members, pickup, sameWorld, speakerRange, minMembers }`. |
| `RegisterSound` | `(name: string, recipe: table)` | `fullName: string` \| `false, reason` | Registers a named DSP preset (`'<resource>:<name>'`). |
| `IsVoiceReady` | `(src: number)` | `true` \| `false, reason` | Checks if `src` is joined to LiveKit and has a working mic (`'not connected to voice'` / `'no microphone'`). |

### Voice Bot & World Voice Exports (`server/classes/VoiceBotManager.lua`)
*(Async exports marked **WAITS** must be called inside a thread or async handler.)*
| Export | Signature | Returns | Description |
|---|---|---|---|
| `CreateVoiceBot` | `({ name, audio })` **WAITS** | `botKey, durationMs` \| `false, reason` | Creates a bot participant and decodes `@resource/file.ogg` or an `audioLinks` URL. |
| `PutVoiceBotOnLine` | `(botKey: string, lineId: string)` | `true` \| `false, reason` | Joins a voice bot onto one of your open lines. |
| `PlayVoiceBot` | `(botKey: string, onDone?: fun(key, reason))` **WAITS** | `durationMs` \| `false, reason` | Plays the bot's recording once (`onDone` gets `'done'`, `'removed'`, `'lineClosed'`, `'failed'`). |
| `RemoveVoiceBot` | `(botKey: string)` | `true` \| `false, reason` | Disconnects and cleans up a voice bot. |
| `VoiceBotStatus` | `()` **WAITS** | `{ ok, version, calls, max }` \| `false, reason` | Queries the Voice Bot HTTP health endpoint. |
| `CreateWorldVoice` | `({ name, at, range?, bucket?, music? })` **WAITS** | `key` \| `false, reason` | Creates a persistent world audio emitter at entity `netId`, fixed `coords`, or up to 32 synchronized places. |
| `PlayWorldVoice` | `(key, audio, onDone?, opts?)` **WAITS** | `durationMs` \| `false, reason` | Plays audio (`opts = { loop, music, fadeIn }`). `onDone` receives `'done'`, `'stopped'`, `'cut'`, `'removed'`, `'failed'`. |
| `StopWorldVoice` | `(key, fadeMs?)` **WAITS** | `true` \| `false, reason` | Stops playback immediately or fades out over `fadeMs` (up to `30000` ms). |
| `MoveWorldVoice` | `(key, at)` | `true` \| `false, reason` | Updates the entity/coords places of a world voice. |
| `SetWorldVoiceRange` | `(key, range, fullWithin?)` | `true` \| `false, reason` | Updates audible range (`2–300` m) and full-volume radius. |
| `SetWorldVoiceSound` | `(key, recipe\|false)` | `true` \| `false, reason` | Sets or clears a DSP recipe on a world voice. |
| `SetWorldVoiceMegaphone` | `(key, on: boolean)` | `true` \| `false, reason` | Toggles bullhorn DSP and megaphone range multiplier on a world voice. |
| `SetWorldVoiceRadio` | `(key, frequency\|false)` | `true` \| `false, reason` | Broadcasts a world voice onto a radio frequency (`minFrequency..maxFrequency`) or takes it off (`false`). |
| `RemoveWorldVoice` | `(key)` | `true` \| `false, reason` | Removes a world voice. |

### `ox_inventory` Item Exports (`server/modules/items.lua`)
- `exports.whip_voice_remade:useMegaphone(event, item, inventory)`
- `exports.whip_voice_remade:useSpeaker(event, item, inventory, slot)`

---

## 2. Client Exports

| Export | Resource File | Returns | Description |
|---|---|---|---|
| `IsTalking` | `client/classes/VoiceClient.lua` | `boolean` | `true` while local player is transmitting on proximity or radio. |
| `IsTalkingOnRadio` | `client/classes/VoiceClient.lua` | `boolean` | `true` while local player is transmitting on radio. |
| `GetVoiceRange` | `client/classes/VoiceClient.lua` | `{ index, mode, label, distance }` | Current proximity range (`whisper` / `normal` / `shout`). |
| `HearsEntity` | `client/classes/VoiceClient.lua` | `hears: boolean, talking: boolean` | Whether local client hears a world voice on `netId` and whether audio is currently active. |
| `SetRadioChannel` | `client/classes/RadioClient.lua` | `nil` | Client trigger to join `channel` (`0` = leave). |
| `SetRadioEnabled` | `client/classes/RadioClient.lua` | `nil` | Enables/disables radio transmission & audio (`false` leaves channel). |
| `SetRadioJammed` | `client/classes/RadioClient.lua` | `nil` | Pauses/resumes radio TX & RX server-side while preserving tuned channel. |
| `SetRadioVolume` | `client/classes/RadioClient.lua` | `nil` | Sets radio volume (`0`–`100`), persisted in client KVP. |
| `SetRadioSpeaker` | `client/classes/RadioClient.lua` | `nil` | Toggles radio speaker mode (`true`/`false`). |
| `GetRadioChannel` | `client/classes/RadioClient.lua` | `number` | Current tuned radio frequency (`0` if off). |
| `IsRadioOn` | `client/classes/RadioClient.lua` | `boolean` | `true` if radio is active and not jammed. |

---

## 3. State Bags

| Bag & Key | Writer | Scope | Value & Purpose |
|---|---|---|---|
| `Player(src).state.whipVoiceMegaphone` | **Server** (`server/classes/MegaphoneManager.lua`) | Replicated (`true`) | `true` while player holds megaphone up; `nil` when down. Clients attach/delete local `prop_megaphone_01` props in `client/classes/QboxClientBridge.lua`. |
| `LocalPlayer.state.whipVoiceTalking` | **Client** (`client/classes/VoiceClient.lua`) | Local (`false`) | `false` \| `'voice'` \| `'radio'` — for HUD talking indicators. |
| `LocalPlayer.state.whipVoiceRange` | **Client** (`client/classes/VoiceClient.lua`) | Local (`false`) | `{ index = 1..3, mode = 'whisper'\|'normal'\|'shout', label = string, distance = number }` — for HUD range indicator. |
| `Player(src).state.deathState` *(Read)* | External (`qbx_medical`) | Replicated | Read server-side in `server/classes/PlayerRegistry.lua` & `client/classes/QboxClientBridge.lua` (`'dead'` / `'laststand'`) to enforce `data/voice.lua` `deadCanTalk`. |

---

## 4. Events Reference

### Public Local Client Events (Safe to Listen In Your HUD / Scripts)
| Event | Payload | Fired When |
|---|---|---|
| `whip_voice:client:talkingChanged` | `(talking: boolean, mode: 'radio'\|nil)` | Local player starts/stops transmitting voice or radio. |
| `whip_voice:client:rangeChanged` | `({ index, mode, label, distance })` | Local player cycles voice range (`Z`). |
| `whip_voice:client:radioChanged` | `({ on, freq, speaker, jammed })` | Server updates local player's radio state. |
| `whip_voice:entityTalking` | `(netId: number, on: boolean)` | A world voice on `netId` starts or stops outputting audible sound (used for NPC subtitles). |

### Internal Client -> Server Net Events
| Event | Validation (`SecurityGuard` / JS) | Purpose |
|---|---|---|
| `whip_voice:server:state` | `(joined: bool, speaking: bool)` | Client reports LiveKit room join and mic track live status. |
| `whip_voice:server:setRange` | `(range: enum)` | Client reports cycled voice range (`whisper`, `normal`, `shout`). |
| `whip_voice:server:sig` | JS rate-limited (`50/s`, `300` burst) | Built-in LiveKit WebSocket signalling relay chunks (`sock`, `op`, `data`). |
| `whip_voice:server:probe` | `(nonce, transport, rtt, secretSeen, joined, why)` | `/voicecheck` client WebRTC ICE transport & mic probe reply. |
| `whip_voice:server:megaphoneDown` | Rate-limited | Client reports megaphone emote was interrupted (car, weapon, fall, `X`). |
| `whip_voice:server:radioChannel` | `(channel: number 0..999.99)` | Client requests joining/leaving a radio frequency (disabled if `whip_voice_strict_radio` is `"true"`). |
| `whip_voice:server:radioJam` | `(jammed: bool)` | Client toggles server-enforced jammer mute (disabled if `whip_voice_strict_radio` is `"true"`). |
| `whip_voice:server:radioSpeaker` | `(on: bool)` | Client toggles radio speaker mode. |
| `whip_voice:server:placeSpeaker` | Clamped coords/rot/net/offset + bucket | Client confirms raycast speaker placement. |
| `whip_voice:server:speaker` | `(id, what, value)` + distance + bucket check | Client acts on a placed speaker (`link`, `play`, `stop`, `volume`, `range`, `pickup`). |

### Internal Server -> Client Net Events
| Event | Payload | Purpose |
|---|---|---|
| `whip_voice:client:reconnect` | *(none)* | Tells loaded clients to rejoin after server/room restart. |
| `whip_voice:client:sig` | `(sock, op, data)` | Relays LiveKit signalling frames back to `html/js/relay.js`. |
| `whip_voice:client:hear` | `({ add, remove })` | Differential list of nearby player/speaker/world voices & ranges/effects. |
| `whip_voice:client:allow` | `(ids, kbps, radioIds)` | Authoritative LiveKit track subscription permissions + adaptive `crowdQuality` bitrate. |
| `whip_voice:client:line` | `({ open, close, add, remove, q, via, level })` | Differential voice line memberships, signal quality, speaker routing, and pickup levels. |
| `whip_voice:client:probe` | `(nonce)` | Requests WebRTC stats probe for `/voicecheck`. |
| `whip_voice:client:megaphone` | `(on: bool)` | Starts/stops megaphone animation on owner client. |
| `whip_voice:client:radioState` | `({ on, freq, speaker, jammed })` | Syncs authoritative radio state to client. |
| `whip_voice:client:placeSpeaker` | `(model)` | Enters raycast placement mode for speaker item. |
| `whip_voice:client:speakers` | `(views[])` | Syncs routing-bucket-scoped ground/vehicle speakers for local prop + `ox_target` creation. |

### `ox_lib` Server Callbacks
- `whip_voice:token` — Issues an ephemeral LiveKit JWT `{ url, token }` for a loaded Qbox player.
- `whip_voice:canDebug` — Returns `QboxBridge:isAdmin(src)` for `/voicedebug`.
- `whip_voice:speakers` — Returns routing-bucket-filtered speaker views on player load.

### Internal Server-Local Events (`BuiltinServer.lua` <-> `builtin.js`)
- `whip_voice:builtin:start` — Starts built-in LiveKit and Voice Bot subprocesses.
- `whip_voice:builtin:state` — Publishes LiveKit/VoiceBot phases, ephemeral API keys, ports, and firewall check results.
- `whip_voice:builtin:firewall` — Triggers on-demand `service/firewall.ps1` read for `/voicecheck`.

### Framework Events Consumed (`qbx_core` / `ox_inventory` / `qbx_medical`)
- **Server:** `QBCore:Server:PlayerLoaded`, `QBCore:Server:OnPlayerUnload`, `hospital:server:SetDeathStatus`, `hospital:server:SetLaststandStatus`, `qbx_medical:server:playerDied`, `qbx_medical:server:playerRevived`, `playerDropped`, `onResourceStop`, `ox_inventory` `swapItems` hook.
- **Client:** `QBCore:Client:OnPlayerLoaded`, `QBCore:Client:OnPlayerUnload`, `QBCore:Player:SetPlayerData`, `ox_inventory:updateInventory`, `onResourceStop`.

---

## 5. Commands, Keybinds & Client KVP

### Commands
| Command | Side | Permission | Description |
|---|---|---|---|
| `/voicevolume [0-200]` | Client | Everyone | Gets/sets proximity voice volume (%). |
| `/callvolume [0-100]` | Client | Everyone | Gets/sets phone call / line volume (%). |
| `/radiovolume [0-100]` | Client | Everyone | Gets/sets radio audio volume (%). |
| `/voicenoise [on\|off]` | Client | Everyone | Toggles microphone background noise suppression. |
| `/voicesettings` | Client | Everyone | Opens `ox_lib` menu for all voice volumes and noise suppression. |
| `/voicecheck` | Server/Console | `group.admin` | Full diagnostic check of voice server, firewall, ports, and connected clients. |
| `/voicestatus` | Server/Console | `group.admin` | Prints room status and connected player voice stats. |
| `/voicedebug` | Client | `QboxBridge:isAdmin` | Toggles 3D acoustic occlusion, portal, and room reverb overlay. |

### Keybinds (Rebindable in GTA Settings > Key Bindings > FiveM)
| Command | Default Key | Config Key (`data/*.lua`) | Action |
|---|---|---|---|
| `+whip_voice_talk` / `-whip_voice_talk` | `N` | `data/voice.lua` (`pushToTalkKey`) | Proximity & call push-to-talk (with `200` ms tail) |
| `+whip_voice_radio` / `-whip_voice_radio` | `CAPITAL` (Caps Lock) | `data/radio.lua` (`pushToTalkKey`) | Radio push-to-talk (while radio is on & unjammed) |
| `whip_voice_cycle_range` | `Z` | `data/voice.lua` (`cycleRangeKey`) | Cycle `whisper` -> `normal` -> `shout` |

### Persistent KVP Storage
- **Client KVPs:** `whip_voice:volume`, `whip_voice:callVolume`, `whip_voice:radioVolume`, `whip_voice:noiseSuppression`.
- **Server KVPs:** `whip_voice_speakers` (active placed speakers across restarts), `whip_voice_speakers_pending` (speakers queued by `citizenid` to return on next login).

