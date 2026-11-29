--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local serverConfig = require 'server.modules.config'

local probeTimeoutMs = 4000
local conflictingResources = { 'pma-voice', 'saltychat', 'mumble-voip', 'tokovoip_script', 'whip_voice' }
local chatTones = { ok = '^2', bad = '^1', warn = '^3', fix = '^7', head = '^5' }

---@class VoiceDiagnostics : OxClass
---@field private bridge QboxBridge
---@field private builtin BuiltinServer
---@field private livekit LiveKitClient
---@field private registry PlayerRegistry
---@field private scheduler HearingScheduler
---@field private asks table<integer, table<integer, table>>
---@field private lastNonce integer
local VoiceDiagnostics = lib.class('VoiceDiagnostics')

---@param bridge QboxBridge
---@param builtin BuiltinServer
---@param livekit LiveKitClient
---@param registry PlayerRegistry
---@param scheduler HearingScheduler
function VoiceDiagnostics:constructor(bridge, builtin, livekit, registry, scheduler)
    self.private.bridge = bridge
    self.private.builtin = builtin
    self.private.livekit = livekit
    self.private.registry = registry
    self.private.scheduler = scheduler
    self.private.asks = {}
    self.private.lastNonce = 0
end

---@return string? problem
---@return string? fix
function VoiceDiagnostics:checkFiveMVoice()
    if GetConvar('whip_platform', 'legacy'):lower() == 'enhanced' then
        local on = GetConvar('sv_voiceChat', 'false'):lower()
        if on == 'true' or on == '1' then
            return "FiveM's own voice is on (voice_internal / voice_external_connect)",
                'remove voice_internal or voice_external_connect from server.cfg and restart'
        end
        return nil
    end

    local disabled = GetConvar('mumble_disableServer', 'false'):lower()
    if disabled ~= 'true' and disabled ~= '1' then
        return "FiveM's own voice (Mumble) is enabled alongside whip_voice_remade",
            'add "set mumble_disableServer true" to server.cfg and restart'
    end

    return nil
end

---@param ms integer
---@param fn fun(done: fun(...: any))
---@return any ...
local function awaitTimeout(ms, fn)
    local p, done = promise.new(), false
    fn(function(...)
        if not done then
            done = true
            p:resolve(table.pack(...))
        end
    end)
    SetTimeout(ms, function()
        if not done then
            done = true
            p:resolve(nil)
        end
    end)

    local res = Citizen.Await(p)
    if res then
        return table.unpack(res, 1, res.n)
    end
    return nil
end

---@param src integer
---@param nonce integer
---@param transport string
---@param rtt integer
---@param secretSeen boolean
---@param joined boolean
---@param why string
function VoiceDiagnostics:recordProbeAnswer(src, nonce, transport, rtt, secretSeen, joined, why)
    local bucket = self.private.asks[nonce]
    if not bucket or bucket[src] then return end

    local sanitized = tostring(why or ''):gsub('%c', ' '):gsub('%^%d', '')
    bucket[src] = {
        transport = transport,
        rtt = rtt,
        secretSeen = secretSeen,
        joined = joined,
        why = sanitized,
    }
end

---@param portsText string
---@return string
function VoiceDiagnostics:formatPortsAdvice(portsText)
    if self.private.builtin.enabled then
        return ('allow %s inbound in Windows Firewall (run service\\Open voice ports.bat) and your host panel'):format(portsText)
    end
    return ('allow %s inbound on your voice server firewall'):format(portsText)
end

---@param reply fun(text: string, tone?: string)
function VoiceDiagnostics:runVoiceCheck(reply)
    local resource = cache.resource
    local problems = 0

    local function good(msg) reply('OK    ' .. msg, 'ok') end
    local function bad(msg, fix)
        problems += 1
        reply('FAIL  ' .. msg, 'bad')
        if fix then reply('      Fix: ' .. fix, 'fix') end
    end
    local function warn(msg, fix)
        reply('WARN  ' .. msg, 'warn')
        if fix then reply('      Fix: ' .. fix, 'fix') end
    end

    reply(('%s: checking voice stack'):format(resource), 'head')

    local conflictFound = false
    for _, res in ipairs(conflictingResources) do
        if res ~= resource and GetResourceState(res) == 'started' then
            conflictFound = true
            bad(('%s is running alongside %s'):format(res, resource),
                ('remove "ensure %s" from server.cfg and restart'):format(res))
        end
    end
    if not conflictFound then
        good(('no conflicting voice resource running alongside %s'):format(resource))
    end

    local ownErr, ownFix = self:checkFiveMVoice()
    if ownErr then bad(ownErr, ownFix) end

    local settings = self.private.livekit:getSettings()
    local lkOk, lkWhy = awaitTimeout(15000, function(done)
        self.private.livekit:check(done)
    end)

    if lkOk == nil then
        bad('voice server did not respond within 15s', 'check server console logs and whip_voice_api')
    elseif lkOk then
        good(tostring(lkWhy))
    else
        bad(tostring(lkWhy), 'verify server.cfg voice credentials and docs/SETUP.md')
    end

    if settings.builtin and self.private.builtin:isReady() then
        local fw = awaitTimeout(20000, function(done)
            self.private.builtin:checkFirewall(done)
        end)
        if type(fw) == 'table' and fw.on then
            if fw.blocked then
                bad('Windows Firewall blocks the built-in voice server', 'run service\\Open voice ports.bat as Administrator')
            elseif not fw.open then
                bad(('Windows Firewall ports closed: %s'):format(self.private.builtin:getPorts()),
                    'run service\\Open voice ports.bat as Administrator')
            else
                good('Windows Firewall lets voices in')
            end
        end
    end

    local loaded = self.private.bridge:getLoadedPlayers()
    local list = {}
    for src in pairs(loaded) do
        if self.private.bridge:validSource(src) then
            list[#list + 1] = src
        end
    end

    if #list == 0 then
        warn('no loaded players in game to probe')
    else
        self.private.lastNonce += 1
        local nonce = self.private.lastNonce
        self.private.asks[nonce] = {}

        for _, src in ipairs(list) do
            TriggerClientEvent('whip_voice:client:probe', src, nonce)
        end

        Wait(probeTimeoutMs)
        local answers = self.private.asks[nonce] or {}
        self.private.asks[nonce] = nil

        local udp, tcp, unknown, silent, leaked, nomic = {}, {}, {}, {}, 0, {}
        for _, src in ipairs(list) do
            local ans = answers[src]
            local label = ('%s (id %d)'):format(GetPlayerName(src) or '?', src)
            if not ans then
                silent[#silent + 1] = label
            else
                if ans.secretSeen then leaked += 1 end
                if not ans.joined then
                    bad(('%s not connected: %s'):format(label, ans.why ~= '' and ans.why or 'no reason'),
                        self:formatPortsAdvice(self.private.builtin:getPorts()))
                elseif ans.why ~= '' then
                    nomic[#nomic + 1] = ('%s: %s'):format(label, ans.why)
                elseif ans.transport == 'udp' then
                    udp[#udp + 1] = ('%s %d ms'):format(label, ans.rtt or 0)
                elseif ans.transport == 'tcp' or ans.transport == 'relay' then
                    tcp[#tcp + 1] = label
                else
                    unknown[#unknown + 1] = label
                end
            end
        end

        if #udp > 0 then good(('%d on UDP: %s'):format(#udp, table.concat(udp, ', '))) end
        if #tcp > 0 then
            local ports = self.private.builtin:getPorts()
            if #udp == 0 then
                bad(('all %d on TCP/relay (%s blocked)'):format(#tcp, ports), self:formatPortsAdvice(ports))
            else
                warn(('%d on TCP instead of UDP: %s'):format(#tcp, table.concat(tcp, ', ')))
            end
        end
        if #unknown > 0 then warn(('unknown transport: %s'):format(table.concat(unknown, ', '))) end
        if #nomic > 0 then warn(('can hear, no mic: %s'):format(table.concat(nomic, '; '))) end
        if #silent > 0 then warn(('did not answer probe: %s'):format(table.concat(silent, ', '))) end

        if leaked > 0 then
            bad(('%d player(s) can read whip_voice_secret (server.cfg used setr instead of set!)'):format(leaked),
                'change setr to set in server.cfg, rotate secret, and restart')
        elseif next(answers) ~= nil then
            good('no client can read whip_voice_secret')
        end
    end

    local cfg = serverConfig.get()
    local botUrl = cfg.botServiceUrl ~= '' and cfg.botServiceUrl or 'http://127.0.0.1:7899'
    if settings.builtin then
        local url, token = self.private.builtin:getBotEndpoint()
        if not url then
            warn(self.private.builtin:getBotWhy())
        else
            local st, body = awaitTimeout(6000, function(done)
                PerformHttpRequest(url .. '/health', function(status, text) done(status, text) end, 'GET', '', {
                    Authorization = 'Bearer ' .. tostring(token),
                })
            end)
            local okH, data = pcall(json.decode, body or '')
            if st == 200 and okH and type(data) == 'table' and data.ok then
                good(('voice bot running (v%s, %d/%d calls)'):format(
                    tostring(data.version), tonumber(data.calls) or 0, tonumber(data.max) or 0))
            else
                bad('voice bot health check failed', 'inspect bin/logs/voicebot.log')
            end
        end
    elseif cfg.botServiceToken == '' then
        warn(('no whip_voicebot_token configured (bot URL %s)'):format(botUrl))
    else
        local st, body = awaitTimeout(6000, function(done)
            PerformHttpRequest(botUrl .. '/health', function(status, text) done(status, text) end, 'GET', '', {
                Authorization = 'Bearer ' .. cfg.botServiceToken,
            })
        end)
        local okH, data = pcall(json.decode, body or '')
        if st == 200 and okH and type(data) == 'table' and data.ok then
            good(('voice bot running (v%s, %d/%d calls)'):format(
                tostring(data.version), tonumber(data.calls) or 0, tonumber(data.max) or 0))
        else
            bad(('voice bot unreachable at %s (HTTP %s)'):format(botUrl, tostring(st)))
        end
    end

    reply(problems == 0 and 'Everything checked is OK.' or ('%d problem(s) found.'):format(problems), 'head')
end

---@param reply fun(text: string)
function VoiceDiagnostics:runVoiceStatus(reply)
    local settings = self.private.livekit:getSettings()
    if settings.builtin then
        local st = self.private.builtin:getStateSnapshot()
        reply(('built-in server: %s (LiveKit %s); ports %s'):format(
            tostring(st.phase), tostring(st.version or '?'), self.private.builtin:getPorts()))
        local bot = st.bot or {}
        reply(('voice bot: %s%s'):format(tostring(bot.phase), bot.why and (' (' .. tostring(bot.why) .. ')') or ''))
    else
        reply(('livekit url: %s'):format(settings.url ~= '' and settings.url or '(unset)'))
    end

    reply(('api endpoint: %s'):format(settings.api))
    reply(('room: %s'):format(self.private.registry:getRoom() or '(not open)'))

    self.private.livekit:call('ListRooms', nil, function(ok, res)
        if not ok then
            reply('status check failed: ' .. tostring(res))
            return
        end

        local hears, running = self.private.scheduler:getSummary()
        local count = 0
        for src, session in pairs(self.private.registry:getAllSessions()) do
            count += 1
            reply(('  %s (id %d): %s, mic %s, range %s, hearing %d'):format(
                GetPlayerName(src) or '?',
                src,
                session.joined and 'joined' or 'connecting',
                session.speaking and 'live' or 'off',
                session.range,
                hears[src] or 0
            ))
        end

        reply(('%d connected; hearing loop is %s'):format(count, running and 'active' or 'idle'))
    end)
end

---@param guard SecurityGuard
function VoiceDiagnostics:register(guard)
    guard:registerNetEvent('whip_voice:server:probe', {
        rateLimit = 500,
        burst = 3,
        whileDead = true,
        params = {
            { 'nonce', 'id', 1, 2147483647 },
            { 'transport', 'enum', { 'udp', 'tcp', 'relay', 'none', 'unknown' } },
            { 'rtt', 'int', 0, 60000 },
            { 'secretSeen', 'bool' },
            { 'joined', 'bool' },
            { 'why', 'string', 160, '' },
        },
    }, function(src, _, nonce, transport, rtt, secretSeen, joined, why)
        self:recordProbeAnswer(src, nonce, transport, rtt, secretSeen, joined, why)
    end)

    lib.addCommand('voicecheck', {
        help = 'Check voice server, firewall, and player connections',
        restricted = 'group.admin',
    }, function(src)
        self:runVoiceCheck(function(text, tone)
            if src == 0 then
                print('[whip_voice_remade] ' .. text)
            else
                TriggerClientEvent('chat:addMessage', src, {
                    args = { (chatTones[tone] or '^7') .. '[voice]^7 ' .. text },
                })
            end
        end)
    end)

    lib.addCommand('voicestatus', {
        help = 'Show whip_voice_remade server and connected players status',
        restricted = 'group.admin',
    }, function(src)
        self:runVoiceStatus(function(line)
            if src == 0 then
                print('[whip_voice_remade] ' .. line)
            else
                TriggerClientEvent('chat:addMessage', src, { args = { '^5[voice]^0 ' .. line } })
            end
        end)
    end)
end

return VoiceDiagnostics

