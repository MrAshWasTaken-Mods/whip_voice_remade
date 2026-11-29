--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local serverConfig = require 'server.modules.config'
local voiceData = lib.load('data.voice')

local whyPhases = {
    off = 'the built-in voice server has not started yet',
    starting = 'the built-in voice server is starting',
    downloading = 'the built-in voice server is being downloaded (the first start only)',
}

---@class BuiltinServer : OxClass
---@field public enabled boolean
---@field public url string
---@field private state table
---@field private readyListeners fun()[]
---@field private botRestartListeners fun()[]
---@field private firewallWaiters fun(firewall: table?)[]
---@field private lastGen integer
---@field private lastBotGen integer
---@field private lastFirewallN integer
local BuiltinServer = lib.class('BuiltinServer')

function BuiltinServer:constructor()
    self.enabled = serverConfig.get().isBuiltin
    self.url = 'wss://whip-voice.invalid'
    self.private.state = { phase = 'off', bot = { phase = 'off' } }
    self.private.readyListeners = {}
    self.private.botRestartListeners = {}
    self.private.firewallWaiters = {}
    self.private.lastGen = 0
    self.private.lastBotGen = 0
    self.private.lastFirewallN = 0

    AddEventHandler('whip_voice:builtin:state', function(incoming)
        self:handleStateUpdate(incoming)
    end)
end

---@param incoming unknown
function BuiltinServer:handleStateUpdate(incoming)
    if type(incoming) ~= 'table' then return end
    if type(incoming.bot) ~= 'table' then
        incoming.bot = { phase = 'off' }
    end

    self.private.state = incoming

    local gen = tonumber(incoming.gen) or 0
    if incoming.phase == 'ready' and gen ~= self.private.lastGen then
        self.private.lastGen = gen
        for _, fn in ipairs(self.private.readyListeners) do
            fn()
        end
    end

    local botGen = tonumber(incoming.bot.gen) or 0
    if botGen > 0 and botGen ~= self.private.lastBotGen then
        if self.private.lastBotGen > 0 then
            for _, fn in ipairs(self.private.botRestartListeners) do
                fn()
            end
        end
        self.private.lastBotGen = botGen
    end

    local fwN = tonumber(incoming.firewallN) or 0
    if fwN ~= self.private.lastFirewallN then
        self.private.lastFirewallN = fwN
        local waiters = self.private.firewallWaiters
        self.private.firewallWaiters = {}
        for _, done in ipairs(waiters) do
            done(incoming.firewall)
        end
    end
end

function BuiltinServer:start()
    if not self.enabled then return end
    local botCfg = voiceData.voiceBot or {}
    TriggerEvent('whip_voice:builtin:start', {
        bot = {
            maxCalls = botCfg.maxCalls,
            audioLinks = botCfg.audioLinks,
            maxSeconds = botCfg.maxSeconds,
            maxMB = botCfg.maxMB,
        },
    })
end

---@param fn fun()
function BuiltinServer:whenReady(fn)
    local listeners = self.private.readyListeners
    listeners[#listeners + 1] = fn
end

---@param fn fun()
function BuiltinServer:onBotRestart(fn)
    local listeners = self.private.botRestartListeners
    listeners[#listeners + 1] = fn
end

---@param done fun(firewall: table?)
function BuiltinServer:checkFirewall(done)
    local waiters = self.private.firewallWaiters
    waiters[#waiters + 1] = done
    TriggerEvent('whip_voice:builtin:firewall')
end

---@return boolean
function BuiltinServer:isReady()
    return self.enabled and self.private.state.phase == 'ready'
end

---@return string?
function BuiltinServer:getWhy()
    local s = self.private.state
    if s.phase == 'ready' then return nil end
    if s.phase == 'failed' then
        return 'the built-in voice server could not run: ' .. tostring(s.why)
    end
    if s.phase == 'restarting' then
        return 'the built-in voice server stopped and is starting again: ' .. tostring(s.why)
    end
    return whyPhases[s.phase] or tostring(s.why or s.phase)
end

---@return string
function BuiltinServer:getPorts()
    local s = self.private.state
    return ('UDP %s (TCP %s when UDP is blocked)'):format(
        tostring(s.udp or '7882-7893'),
        tostring(s.tcp or '7881')
    )
end

---@return table
function BuiltinServer:getStateSnapshot()
    return self.private.state
end

---@return string?, string?
function BuiltinServer:getCredentials()
    local s = self.private.state
    if type(s.key) == 'string' and type(s.secret) == 'string' and s.key ~= '' and s.secret ~= '' then
        return s.key, s.secret
    end
    return nil, nil
end

---@return string?
function BuiltinServer:getApiUrl()
    return self.private.state.api
end

---@return string?, string?
function BuiltinServer:getBotEndpoint()
    local bot = self.private.state.bot
    if bot and bot.phase == 'ready' and bot.url and bot.token then
        return bot.url, bot.token
    end
    return nil, nil
end

---@return string
function BuiltinServer:getBotWhy()
    local bot = self.private.state.bot or {}
    if bot.phase == 'ready' then return 'the voice bot is running' end
    if bot.phase == 'off' then return 'the voice bot is ' .. tostring(bot.why or 'not started') end
    if bot.phase == 'installing' then
        return 'the voice bot is still being set up (the first start downloads it)'
    end
    return 'the voice bot is not running: ' .. tostring(bot.why or bot.phase)
end

return BuiltinServer

