## Description

<!-- Summarize what this pull request changes and why it should be merged. -->

## Related Issues

<!-- Link issues with "Closes #123" or "Relates to #456". Use "N/A" if none. -->

## Type of Change

- [ ] Bug fix (`fix:`)
- [ ] New feature (`feat:`)
- [ ] Security hardening (`security:`)
- [ ] Refactor (`refactor:`)
- [ ] Documentation (`docs:`)
- [ ] Breaking change (`feat!:` / `BREAKING CHANGE`)

## Security & Architecture Checklist

- [ ] No global module tables introduced (`require` modules / `lib.class` / `lib.load('data.*')` only).
- [ ] All `client` -> `server` net events & callbacks go through `SecurityGuard` with bounds/finite validation and rate limiting.
- [ ] Async callbacks (`PerformHttpRequest`, `Await`) re-validate `validSource` / `isLoaded` after yielding.
- [ ] No `server/` Lua files exposed in `fxmanifest.lua` `files {}` and no `setr` secrets.
- [ ] Proper LuaLS annotations (`---@class`, `---@param`, `---@return`) and LGPL-3.0 header kept on `.lua` files.
- [ ] `camelCase` used for locals/constants/methods/fields (`PascalCase` for `lib.class` names and LuaLS types).

## Testing

<!-- Describe how you tested this on Qbox FXServer (e.g., /voicecheck, /voicestatus, /voicedebug, player tests). -->

- [ ] Tested live on a Qbox FXServer (`ox_lib`, `qbx_core`, `ox_inventory`, `ox_target`)
- [ ] PR title follows [Conventional Commits](https://www.conventionalcommits.org/)
- [ ] Updated relevant docs in `docs/` (if exports/convars/events changed)
