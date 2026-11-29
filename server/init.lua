--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

if not lib.checkDependency('ox_lib', '3.30.0', true) then return end

local QboxBridge = require 'server.classes.QboxBridge'
local SecurityGuard = require 'server.classes.SecurityGuard'
local BuiltinServer = require 'server.classes.BuiltinServer'
local LiveKitClient = require 'server.classes.LiveKitClient'
local PlayerRegistry = require 'server.classes.PlayerRegistry'
local AudibilityEngine = require 'server.classes.AudibilityEngine'
local HearingScheduler = require 'server.classes.HearingScheduler'
local LineManager = require 'server.classes.LineManager'
local VoiceBotManager = require 'server.classes.VoiceBotManager'
local RadioManager = require 'server.classes.RadioManager'
local MegaphoneManager = require 'server.classes.MegaphoneManager'
local SpeakerManager = require 'server.classes.SpeakerManager'
local VoiceDiagnostics = require 'server.classes.VoiceDiagnostics'
local itemsModule = require 'server.modules.items'

local bridge = QboxBridge:new()
local guard = SecurityGuard:new(bridge)
local builtin = BuiltinServer:new()
local livekit = LiveKitClient:new(builtin)
local registry = PlayerRegistry:new(bridge, livekit)

guard:setDeadChecker(function(src)
    return registry:isDead(src)
end)

local engine = AudibilityEngine:new()
local scheduler = HearingScheduler:new(registry, engine)
local lineManager = LineManager:new(bridge, registry, livekit, scheduler)
local botManager = VoiceBotManager:new(builtin, livekit, registry, scheduler, lineManager)

scheduler:bindServices(lineManager, botManager)
lineManager:setBotManager(botManager)

local radioManager = RadioManager:new(bridge, engine, scheduler, lineManager)
botManager:setRadioManager(radioManager)

local megaphoneManager = MegaphoneManager:new(bridge, registry, scheduler)
local speakerManager = SpeakerManager:new(bridge, botManager, registry)
local diagnostics = VoiceDiagnostics:new(bridge, builtin, livekit, registry, scheduler)

---@return nil
local function openVoiceRoom()
    livekit:check(function(ok, why)
        lib.print.info(why)
        if not ok then return end

        local roomSuffix = livekit:randomIdentity():sub(1, 8)
        local roomName = 'whipvoice-' .. roomSuffix
        registry:setRoom(roomName)
        botManager:removeAll('failed')

        livekit:call('ListRooms', nil, function(listed, reply)
            if not listed or type(reply) ~= 'table' or type(reply.rooms) ~= 'table' then return end
            for _, room in ipairs(reply.rooms) do
                if type(room.name) == 'string' and room.name:find('^whipvoice%-') and room.name ~= roomName then
                    livekit:call('DeleteRoom', { room = room.name })
                end
            end
        end)

        livekit:call('CreateRoom', {
            name = roomName,
            empty_timeout = 600,
            departure_timeout = 60,
        }, function(created, err)
            if not created then
                lib.print.error('could not open voice room: ' .. tostring(err))
                return
            end
            lib.print.info('voice room ' .. roomName .. ' open')
            TriggerClientEvent('whip_voice:client:reconnect', -1)
        end)
    end)
end

if builtin.enabled then
    builtin:whenReady(openVoiceRoom)
else
    CreateThread(openVoiceRoom)
end

---@return nil
local function bootstrapServer()
    local ownErr, ownFix = diagnostics:checkFiveMVoice()
    if ownErr then
        lib.print.error(('%s. Fix: %s'):format(ownErr, tostring(ownFix)))
    end

    builtin:start()

    guard:registerCallback('whip_voice:token', {
        rateLimit = 500,
        burst = 4,
        whileDead = true,
    }, function(src)
        return registry:issueToken(src)
    end)

    guard:registerCallback('whip_voice:canDebug', {
        rateLimit = 500,
        burst = 4,
        whileDead = true,
        allowUnloaded = true,
    }, function(src)
        return bridge:isAdmin(src)
    end)

    guard:registerNetEvent('whip_voice:server:state', {
        rateLimit = 250,
        burst = 6,
        whileDead = true,
        params = {
            { 'joined', 'bool' },
            { 'speaking', 'bool' },
        },
    }, function(src, _, joined, speaking)
        registry:setState(src, joined, speaking)
    end)

    guard:registerNetEvent('whip_voice:server:setRange', {
        rateLimit = 150,
        burst = 6,
        whileDead = true,
        params = {
            { 'range', 'enum', { 'whisper', 'normal', 'shout' } },
        },
    }, function(src, _, range)
        registry:setRange(src, range)
    end)

    lineManager:registerExports()
    botManager:registerExports()
    radioManager:registerEvents(guard)
    radioManager:registerExports()
    megaphoneManager:registerEvents(guard)
    speakerManager:registerEvents(guard)
    diagnostics:register(guard)
    itemsModule.register(bridge, megaphoneManager, speakerManager)

    registry:seedLoaded()
end

CreateThread(bootstrapServer)
