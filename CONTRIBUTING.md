# Contributing to `whip_voice_remade`

Thank you for contributing! To keep the codebase clean, secure, and consistent with Overextended (`ox_lib`) and Qbox standards, please follow these guidelines.

---

## Reporting Bugs

Before opening an issue:
1. Check existing [issues](https://github.com/MrAshWasTaken-Mods/whip_voice_remade/issues) to avoid duplicates.
2. Confirm you are running the latest release tag.
3. Run `/voicecheck` (or `voicecheck` in the server console) and attach the output in your bug report.

---

## Pull Request Process

1. Fork the repository and create a topic branch from `main` (e.g. `fix/speaker-bucket-check`, `feat/radio-submix-preset`).
2. Keep each PR focused on one change.
3. Follow [Conventional Commits](https://www.conventionalcommits.org/) for your PR title and commits:
   - `feat:` new capability
   - `fix:` bug fix
   - `security:` security hardening
   - `refactor:` internal restructuring without behavior change
   - `docs:` documentation updates
   - `chore:` maintenance / CI updates
4. Update relevant files in [`docs/`](docs/) if you add or modify exports, events, state bags, or convars.
5. Verify your changes pass CI checks (`lint.yml` and `pr-check.yml`) and test them live on a Qbox FXServer.

---

## Coding Standards

- **Modules & Classes:** One entry script per side (`client/init.lua`, `server/init.lua`), `ox_lib` `lib.class`, `require` for modules/classes, and `lib.load` for `data/*.lua`. Never expose `server/` files in `fxmanifest.lua` `files {}`.
- **Naming:** `PascalCase` for `lib.class` definitions and LuaLS type aliases; `camelCase` everywhere for locals, constants, functions, methods, fields, and dotless filenames.
- **No Globals:** Do not introduce global module tables or cross-file globals.
- **LuaLS Annotations:** Annotate every new class, field, parameter, and return type (`---@class`, `---@param`, `---@return`, `---@type`).
- **Security First:** Never trust client parameters, coordinates, or states on server events/callbacks. Route every client-to-server handler through `SecurityGuard`, capture `source` before yielding, re-check loaded/player existence after async waits, and enforce routing-bucket isolation where entities/locations are shared.
- **File Headers & License:** Keep the LGPL-3.0 attribution header on every `.lua` file.

---

## License Agreement

All contributions to `whip_voice_remade` are licensed under the **GNU Lesser General Public License v3.0** ([COPYING.LESSER](COPYING.LESSER)), building on [COPYING](COPYING), and must be your own original work or properly licensed compatible material.
