--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@class ServerVoiceConfig
---@field url string
---@field key string
---@field secret string
---@field api string
---@field isBuiltin boolean
---@field strictRadio boolean
---@field botServiceUrl string
---@field botServiceToken string
---@field botsEnabled boolean
local serverConfig = {}

---@param convarName string
---@param defaultValue string
---@return string
local function readTrimmed(convarName, defaultValue)
    return (GetConvar(convarName, defaultValue)):match('^%s*(.-)%s*$') or ''
end

---Read current server-only voice convars (never replicated to clients).
---@return ServerVoiceConfig
function serverConfig.get()
    local url = readTrimmed('whip_voice_url', '')
    local api = (readTrimmed('whip_voice_api', 'http://127.0.0.1:7880')):gsub('/+$', '')
    local botsConvar = readTrimmed('whip_voice_bots', readTrimmed('whip_voice_bot', 'true')):lower()
    local strictRadio = readTrimmed('whip_voice_strict_radio', 'false'):lower()

    return {
        url = url,
        key = readTrimmed('whip_voice_key', ''),
        secret = readTrimmed('whip_voice_secret', ''),
        api = api,
        isBuiltin = url == '',
        strictRadio = strictRadio == 'true' or strictRadio == '1',
        botServiceUrl = (readTrimmed('whip_voicebot_url', '')):gsub('/+$', ''),
        botServiceToken = readTrimmed('whip_voicebot_token', ''),
        botsEnabled = botsConvar ~= 'false' and botsConvar ~= '0',
    }
end

return serverConfig

