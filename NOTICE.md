# whip_voice_remade: licence notice

Original work Copyright (c) 2026 Whippy (`WHIPFX/whip_voice`).
Modified (2026-11-29) as `whip_voice_remade` to remove `whip_core` and integrate with Qbox (`qbx_core`, `ox_lib`, `ox_inventory`, `ox_target`).

`whip_voice_remade` is licensed under the **GNU Lesser General Public License 3.0** (`COPYING.LESSER`), with the **GNU General Public License 3.0** it builds on in `COPYING`. The licence covers the resource's code: not the WHIP name and logo, not Rockstar Games material (game names, data, and `.ydr`/animation references), and not the third-party parts listed below, which keep their own licences.

`whip_voice_remade` is an independent Qbox port and is not affiliated with, endorsed by, or sponsored by WHIP or Whippy.

## Third-party parts in this resource

- **LiveKit JavaScript client 2.22.3** (`html/js/vendor/livekit-client.umd.js`), Apache 2.0:
  `html/js/vendor/livekit-client.LICENSE.txt`, with third-party notices in
  `html/js/vendor/livekit-client.NOTICE.txt`.
- **Downloaded when the server first starts (not shipped in repo):**
  - **LiveKit Server** (`livekit-server`), Apache 2.0.
  - **Node.js**, MIT (with notices inside its download).
- **Installed when the server first starts (not shipped in repo):**
  - **VoiceBot npm packages** (`service/voicebot/package-lock.json`), each under its own licence (MIT, Apache 2.0, BSD, ISC, LGPL 3.0 for `codec-parser`, and LGPL 2.1 for `mpg123` inside `@audio/decode-mp3`).
