# whip_voice_remade: Voice Lines, Voice Bots & World Voices

Your resources can use `whip_voice_remade` without adding any code inside `whip_voice_remade`. A **line** is a server-managed group of players who hear each other anywhere on the map through a chosen sound recipe (phone calls, intercoms, dispatch channels, or radio frequencies).

Everything here is **server-side**: only the server decides who is on a line, so a modified client cannot join one or eavesdrop.

---

## The Short Version

```lua
-- A phone call between two players:
local lineId, why = exports.whip_voice_remade:OpenLine({
    members = { callerSrc, calleeSrc },
    recipe  = {
        { 'band', low = 300, high = 3400 },          -- telephone bandwidth
        { 'compress', threshold = -24, ratio = 4 },
        { 'noise', kind = 'pink', level = 0.008 },
    },
    pickup  = true,                                   -- on speaker, people near the phone are heard too
    onLeave = function(lineId, src, why) end,         -- member left ('left', 'logout', 'removed')
    onEnd   = function(lineId, why) end,              -- line closed automatically ('empty')
})
if not lineId then print('no call: ' .. why) end

exports.whip_voice_remade:SetLineSpeaker(lineId, calleeSrc, true)   -- callee's phone on speaker
exports.whip_voice_remade:SetLineMuted(lineId, callerSrc, true)     -- mute caller on the line
exports.whip_voice_remade:CloseLine(lineId)                         -- hang up
```

---

## How a Line Sounds and Works

- **Push to talk:** A `'voice'` line carries what each member says with their normal talk key (people nearby still hear them normally). A `'radio'` line carries the radio PTT key instead.
- **Direct audio:** Each member hears the others in stereo through your recipe, at their own call/radio volume.
- **On speaker (`SetLineSpeaker`):** The line also plays in 3D from that member's head for nearby players (walls, doors, and distance apply). It is not louder for its owner.
- **Speaker both ways (`pickup = true`):** People near a member's device on speaker are heard by remote line members too:
  - only within their own voice range of the device and within `speakerRange`;
  - attenuated by distance from the device;
  - picked up by the nearest speakerphone if near two.
- **Muted (`SetLineMuted`):** The line stops hearing that member and anyone near their speakerphone (nearby proximity voice still hears them).
- **Downed members:** Stay on and hear, but cannot talk unless `Config.DeadCanTalk = true`. A downed member's speakerphone keeps playing.
- **Across routing buckets:** Members hear each other across buckets unless `sameWorld = true`.
- **With distance (`quality = { clear = 500, range = 1500 }`):** Clear up to `clear` metres apart, degrading/breaking up beyond, silent past `range`.
- **No double-hearing:** A pair of players on two lines of the same track hear each other once (through the active/oldest line).

---

## Line Exports

Every export returns its value (or `true`), or `false, reason`.

| Export | What it does |
|---|---|
| `OpenLine(spec)` | Opens a line owned by your resource. Returns `lineId` (string) or `false, why`. |
| `CloseLine(lineId)` | Closes a line immediately. |
| `AddLineMember(lineId, src)` / `RemoveLineMember(lineId, src)` | Adds or removes a loaded player (`QBCore` character). |
| `SetLineSpeaker(lineId, src, on)` | Toggles 3D speaker playback around `src`. |
| `SetLineMuted(lineId, src, on)` | Mutes or unmutes `src` on the line. |
| `SetLineRecipe(lineId, recipe)` | Updates the line's DSP recipe live. |
| `GetLine(lineId)` | `{ id, track, members = { [src] = { speaker, muted } }, pickup, sameWorld, speakerRange, minMembers }`. |
| `RegisterSound(name, recipe)` | Registers a named preset: `'<your resource>:<name>'`. |
| `IsVoiceReady(src)` | `true` when connected to voice with a mic; else `false, 'not connected to voice'` or `'no microphone'`. |

**`OpenLine` spec:**

| Field | Default | Description |
|---|---|---|
| `members` | `{}` | Server IDs of loaded players (max 32). |
| `track` | `'voice'` | `'voice'` (talk key) or `'radio'` (radio key). |
| `recipe` | `{}` | List of DSP blocks or registered sound name. |
| `speakerRange` | `8` | Metres a speakerphone carries (`1..30`). |
| `pickup` | `false` | Two-way pickup of nearby players when on speaker. |
| `quality` | `nil` | `{ clear = metres, range = metres }`: signal degrades with distance. |
| `sameWorld` | `false` | Restrict hearing to matching routing buckets. |
| `minMembers` | `2` | Line auto-closes (`onEnd`, `'empty'`) if member count drops below this. |
| `onEnd(lineId, why)` | `nil` | Called when line auto-closes. |
| `onLeave(lineId, src, why)` | `nil` | Called when a member leaves (`'left'`, `'logout'`, `'removed'`). |

**Lifecycle & Ownership:**
- Only the resource that opened a line can modify/close it; stopping that resource closes all its lines automatically (up to 500 open lines per resource).
- If `whip_voice_remade` stops/restarts, handle `onResourceStop` / `onResourceStart` for `whip_voice_remade` to clear/re-open lines if needed.

---

## Voice Bots (Recordings on a Line)

Requires the Voice Bot service (`service/voicebot`, auto-started in built-in mode; check with `/voicecheck`). A voice bot plays an MP3/OGG/WAV recording into a line as if a participant were speaking.

| Export | What it does |
|---|---|
| `CreateVoiceBot({ name, audio })` | **WAITS.** Joins room and decodes `audio` (`"@my_story/audio/line.ogg"` or allowed URL). Returns `botKey, durationMs` or `false, why`. |
| `PutVoiceBotOnLine(botKey, lineId)` | Places bot onto your line (counts toward `minMembers`). |
| `PlayVoiceBot(botKey, onDone)` | **WAITS.** Plays once. `onDone(botKey, why)`: `'done'`, `'removed'`, `'lineClosed'`, `'failed'`. |
| `RemoveVoiceBot(botKey)` | Disconnects and removes the bot. |
| `VoiceBotStatus()` | **WAITS.** Returns `{ ok, version, calls, max }` or `false, why`. |

---

## World Voices (NPCs & Spatial Speakers)

A world voice plays recordings from an entity (`netId`), a fixed spot (`coords`), or up to 32 synchronized spots, heard in 3D through walls/doors/vehicles (or on a radio frequency).

| Export | Returns | Description |
|---|---|---|
| `CreateWorldVoice({ name, at, range, bucket, music })` | `key` | **WAITS.** Creates world voice (`range` 2–300 m, default 12; `music = true` enables speed-of-sound delay, Doppler, air treble cut, and dual-path diffraction). |
| `PlayWorldVoice(key, audio, onDone, opts)` | `durationMs` | **WAITS.** Plays recording (`opts = { loop, music, fadeIn }`), cutting off any current playback (`'cut'`). |
| `StopWorldVoice(key, fadeMs)` | `true` | **WAITS.** Stops playback (`fadeMs` up to 30000). |
| `MoveWorldVoice(key, at)` | `true` | Moves world voice places. |
| `SetWorldVoiceRange(key, range, fullWithin)` | `true` | Sets range (2–300 m) and full-volume radius. |
| `SetWorldVoiceSound(key, recipe)` | `true` | Sets DSP recipe or `false` to clear. |
| `SetWorldVoiceMegaphone(key, on)` | `true` | Toggles megaphone bullhorn DSP & range multiplier. |
| `SetWorldVoiceRadio(key, frequency)` | `true` | Broadcasts on radio frequency (`minFrequency..maxFrequency`) or `false` to leave. |
| `RemoveWorldVoice(key)` | `true` | Removes world voice. |

**Place formats for `at`:**
- `{ netId = n }` — follows an entity
- `{ netId = n, offset = vector3(x, y, z), model = 'prop_speaker_06' }` — rides an entity at a local offset
- `{ coords = vector3(x, y, z), model = 'prop_speaker_06' }` — fixed spot (up to 32 places in an array)

---

## Recipes: Sound as Data (`shared/soundBlocks.lua` & `shared/soundRecipe.lua`)

A recipe is a list of up to **24** blocks (at most **4** sound-generating source blocks: `noise`, `hum`, `breakup`, `radio`, `chorus`, `vibrato`, `tremolo`, `ringmod`, `reverb`), validated on both server and client and always ending in a safety limiter for third-party lines.

| Block | Settings | What it does |
|---|---|---|
| `gain` | `db` (-60..24) | Louder or quieter. |
| `lowpass` / `highpass` | `hz`, `q` | Cuts highs above or lows below `hz`. |
| `bandpass` / `notch` | `hz`, `q` | Keeps only or cuts a band around `hz`. |
| `peak` | `hz`, `q`, `db` (-30..30) | Boosts or cuts a band. |
| `lowshelf` / `highshelf` | `hz`, `db` | Adjusts lows or highs. |
| `band` | `low`, `high`, `q` | Keeps `low`..`high` (e.g. telephone `300..3400`). |
| `drive` | `k` (1..50), `oversample` (`none`, `2x`, `4x`) | Soft clipping saturation. |
| `crush` | `steps` (2..256) | Bitcrusher quantization steps. |
| `compress` | `threshold`, `knee`, `ratio`, `attack`, `release` | Dynamic range compressor. |
| `noise` | `kind` (`white`, `pink`, `brown`), `level` (0..0.3), `hz`, `q` | Background hiss while talking. |
| `hum` | `hz` (20..400), `level` (0..0.3) | Mains hum (50/60 Hz) while talking. |
| `breakup` | `static` (0..1) | Quality-based dropouts filled with static. |
| `beeps` | `up`, `down`, `down2` (Hz; 0 = off), `level` | PTT start/stop beeps. |
| `pan` | `to` (-1..1) | Stereo pan left/right. |
| `echo` | `time` (0.02..2 s), `feedback` (0..0.9), `mix` | Delay feedback echo. |
| `chorus` | `rate`, `depth`, `mix` | Modulated stereo chorus. |
| `vibrato` | `rate`, `depth` | Pitch vibrato. |
| `tremolo` | `rate`, `depth` | Amplitude modulation. |
| `ringmod` | `hz`, `mix` | Ring modulator (robotic voice). |
| `reverb` | `size` (0.1..4 s), `mix` | Convolution room reverb while talking. |
| `radio` | `static`, `distortion` | Walkie-talkie bandwidth, drive/crush, and distance dropouts. |

---

## Examples

```lua
-- An intercom between a visitor at a door and a resident inside:
local intercom = exports.whip_voice_remade:OpenLine({
    members = { visitorSrc, residentSrc },
    recipe = {
        { 'band', low = 400, high = 3000 },
        { 'drive', k = 2 },
        { 'gain', db = -3 },
        { 'reverb', size = 0.4, mix = 0.15 },
    },
    minMembers = 2,
    onLeave = function(id) exports.whip_voice_remade:CloseLine(id) end,
})
```

```lua
-- A dispatch channel using the radio track without distance falloff:
local dispatch = exports.whip_voice_remade:OpenLine({
    track = 'radio',
    minMembers = 1,
    recipe = { { 'radio', static = 0 }, { 'beeps' } },
})
exports.whip_voice_remade:AddLineMember(dispatch, officerSrc)
exports.whip_voice_remade:RemoveLineMember(dispatch, officerSrc)
```
