--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

---@class HearingScheduler : OxClass
---@field private registry PlayerRegistry
---@field private engine AudibilityEngine
---@field private lineManager? LineManager
---@field private botManager? VoiceBotManager
---@field private sentAllow table<any, string>
---@field private sentKbps table<any, number>
---@field private sentRadio table<any, string>
---@field private nodeIds table<string, string>
---@field private opened table<integer, table<string, boolean>>
---@field private tokens table<string, string>
---@field private running boolean
---@field private nowDue boolean
---@field private tickFails integer
---@field private tickMs integer
local HearingScheduler = lib.class('HearingScheduler')

---@param registry PlayerRegistry
---@param engine AudibilityEngine
function HearingScheduler:constructor(registry, engine)
    self.private.registry = registry
    self.private.engine = engine
    self.private.sentAllow = {}
    self.private.sentKbps = {}
    self.private.sentRadio = {}
    self.private.nodeIds = {}
    self.private.opened = {}
    self.private.tokens = {}
    self.private.running = false
    self.private.nowDue = false
    self.private.tickFails = 0
    self.private.tickMs = 250

    registry:setWakeListener(function()
        self:wake()
    end)

    registry:setRangeListener(function(src)
        self:notifyRangeChanged(src)
    end)

    registry:onDrop(function(src, identity)
        self:dropIdentity(src, identity)
    end)
end

---@param lineManager LineManager
---@param botManager VoiceBotManager
function HearingScheduler:bindServices(lineManager, botManager)
    self.private.lineManager = lineManager
    self.private.botManager = botManager
end

---@param key any
---@return string?
function HearingScheduler:identityOf(key)
    local playerId = self.private.registry:getIdentity(key)
    if playerId then return playerId end
    if self.private.botManager then
        return self.private.botManager:identityOf(key)
    end
    return nil
end

---@param list any[]?
---@return string[] ids
---@return string joinedKey
function HearingScheduler:idsOf(list)
    local ids = {}
    for _, listenerKey in ipairs(list or {}) do
        local id = self:identityOf(listenerKey)
        if id then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    return ids, table.concat(ids, ',')
end

---@param near? any[]
---@param onLines? any[]
---@return any[]
local function mergeVoiceListeners(near, onLines)
    if not onLines then return near or {} end
    local seen, out = {}, {}
    for _, lSrc in ipairs(near or {}) do
        if not seen[lSrc] then
            seen[lSrc] = true
            out[#out + 1] = lSrc
        end
    end
    for _, lSrc in ipairs(onLines) do
        if not seen[lSrc] then
            seen[lSrc] = true
            out[#out + 1] = lSrc
        end
    end
    return out
end

function HearingScheduler:sendAllows()
    local engine = self.private.engine
    local lists = engine:buildProximityAllowLists()
    local onLines = engine:buildLineAllowLists()
    local radio, voice = onLines.radio or {}, onLines.voice or {}

    local speakers = {}
    for s in pairs(lists) do speakers[s] = true end
    for s in pairs(voice) do speakers[s] = true end
    for s in pairs(radio) do speakers[s] = true end
    for s in pairs(self.private.sentAllow) do speakers[s] = true end
    for s in pairs(self.private.sentRadio) do speakers[s] = true end

    for speaker in pairs(speakers) do
        local ids, allowKey = self:idsOf(mergeVoiceListeners(lists[speaker], voice[speaker]))
        local radioIds, radioKey = self:idsOf(radio[speaker])
        local kbps = engine:getCrowdKbps(#(lists[speaker] or {}), self.private.sentKbps[speaker])

        if allowKey ~= (self.private.sentAllow[speaker] or '')
            or radioKey ~= (self.private.sentRadio[speaker] or '')
            or kbps ~= self.private.sentKbps[speaker] then
            self.private.sentAllow[speaker] = allowKey ~= '' and allowKey or nil
            self.private.sentRadio[speaker] = radioKey ~= '' and radioKey or nil
            self.private.sentKbps[speaker] = kbps

            if self.private.registry:getSession(speaker) then
                TriggerClientEvent('whip_voice:client:allow', speaker, ids, kbps, radioIds)
            elseif self.private.botManager and self.private.botManager:hasKey(speaker) then
                self.private.botManager:allow(speaker, ids, radioIds)
            end
        end
    end
end

---@param nodeKey string
---@return string?
function HearingScheduler:getOrCreateNodeId(nodeKey)
    local cached = self.private.nodeIds[nodeKey]
    if cached then return cached end

    local state = self.private.engine:getState()
    local node = state.nodes and state.nodes[nodeKey]
    local line = node and self.private.lineManager and self.private.lineManager:getLineObject(node.line)
    local id = node and self:identityOf(node.owner)
    if not (id and line) then return nil end

    local nodeId = ('spk:%s:%s'):format(id, line.token)
    self.private.nodeIds[nodeKey] = nodeId
    return nodeId
end

---@param lineId string
---@return table?
function HearingScheduler:buildOpenLinePayload(lineId)
    local line = self.private.lineManager and self.private.lineManager:getLineObject(lineId)
    if not line then return nil end

    self.private.tokens[lineId] = line.token
    return {
        line = line.token,
        track = line.track,
        recipe = line.recipe,
        own = line.own or nil,
        rx = line.rx or nil,
    }
end

---@param addsByTrack table
---@param removesByTrack table
---@param changedByTrack table
---@param reroutedByTrack table
---@param leveledByTrack table
function HearingScheduler:sendLines(addsByTrack, removesByTrack, changedByTrack, reroutedByTrack, leveledByTrack)
    local state = self.private.engine:getState()
    local listeners = {}

    for _, diffs in ipairs({ addsByTrack, removesByTrack, changedByTrack, reroutedByTrack, leveledByTrack }) do
        for _, byListener in pairs(diffs) do
            for lSrc in pairs(byListener) do
                listeners[lSrc] = true
            end
        end
    end

    for lSrc in pairs(self.private.opened) do
        listeners[lSrc] = true
    end

    for lSrc in pairs(listeners) do
        local msg = { open = {}, close = {}, add = {}, remove = {}, q = {}, via = {}, level = {} }
        local any = false

        local using = {}
        for _, routes in pairs(state.routes or {}) do
            for _, route in pairs(routes[lSrc] or {}) do
                if route.line then
                    using[route.line] = true
                end
            end
        end

        local mine = self.private.opened[lSrc]
        for lineId in pairs(using) do
            if not (mine and mine[lineId]) then
                local openPayload = self:buildOpenLinePayload(lineId)
                if openPayload then
                    mine = mine or {}
                    self.private.opened[lSrc] = mine
                    mine[lineId] = true
                    msg.open[#msg.open + 1] = openPayload
                    any = true
                end
            end
        end

        for track in pairs(addsByTrack) do
            for _, r in ipairs(removesByTrack[track][lSrc] or {}) do
                local id, tok = self:identityOf(r[1]), self.private.tokens[r[2]]
                if id and tok then
                    msg.remove[#msg.remove + 1] = { id = id, line = tok }
                    any = true
                end
            end

            for _, a in ipairs(addsByTrack[track][lSrc] or {}) do
                local id, tok = self:identityOf(a[1]), self.private.tokens[a[4]]
                if id and tok then
                    msg.add[#msg.add + 1] = {
                        id = id,
                        line = tok,
                        q = a[2],
                        via = a[3] and self:getOrCreateNodeId(a[3]) or nil,
                        level = a[5],
                    }
                    any = true
                end
            end

            local routes = state.routes and state.routes[track] and state.routes[track][lSrc] or {}
            for sSrc, q in pairs(changedByTrack[track][lSrc] or {}) do
                local id, route = self:identityOf(sSrc), routes[sSrc]
                if id and route then
                    msg.q[#msg.q + 1] = { id = id, line = self.private.tokens[route.line], q = q }
                    any = true
                end
            end

            for sSrc, via in pairs(reroutedByTrack[track][lSrc] or {}) do
                local id, route = self:identityOf(sSrc), routes[sSrc]
                if id and route then
                    msg.via[#msg.via + 1] = {
                        id = id,
                        line = self.private.tokens[route.line],
                        via = via and self:getOrCreateNodeId(via) or false,
                    }
                    any = true
                end
            end

            for sSrc, lv in pairs(leveledByTrack[track][lSrc] or {}) do
                local id, route = self:identityOf(sSrc), routes[sSrc]
                if id and route then
                    msg.level[#msg.level + 1] = { id = id, line = self.private.tokens[route.line], level = lv }
                    any = true
                end
            end
        end

        for lineId in pairs(mine or {}) do
            if not using[lineId] then
                mine[lineId] = nil
                if self.private.tokens[lineId] then
                    msg.close[#msg.close + 1] = self.private.tokens[lineId]
                    any = true
                end
            end
        end

        if mine and not next(mine) then
            self.private.opened[lSrc] = nil
        end

        if any and self.private.registry:getSession(lSrc) then
            TriggerClientEvent('whip_voice:client:line', lSrc, msg)
        end
    end

    for lineId in pairs(self.private.tokens) do
        local lineExists = self.private.lineManager and self.private.lineManager:getLineObject(lineId) ~= nil
        if not lineExists then
            local anyone = false
            for _, set in pairs(self.private.opened) do
                if set[lineId] then
                    anyone = true
                    break
                end
            end
            if not anyone then
                self.private.tokens[lineId] = nil
            end
        end
    end
end

---@param speakerKey any
---@return table
function HearingScheduler:buildHearEntry(speakerKey)
    local worldEntry = self.private.botManager and self.private.botManager:worldEntry(speakerKey)
    if worldEntry then return worldEntry end

    return {
        id = self:identityOf(speakerKey),
        src = speakerKey,
        range = self.private.registry:getRangeMetres(speakerKey),
        fx = self.private.registry:getFx(speakerKey),
    }
end

---@param nodeKey string
---@return table
function HearingScheduler:buildNodeEntry(nodeKey)
    local state = self.private.engine:getState()
    local node = state.nodes[nodeKey]
    return {
        id = self:getOrCreateNodeId(nodeKey),
        src = node.owner,
        range = node.range,
        speaker = true,
    }
end

function HearingScheduler:tick()
    local players = self.private.registry:buildHearingSnapshot()
    local now = GetGameTimer()
    local engine = self.private.engine
    local state = engine:getState()
    local botMgr = self.private.botManager

    local everyone = botMgr and botMgr:inWorld(players) or players
    local adds, removes = engine:stepProximity(everyone, now)

    local lines = self.private.lineManager and self.private.lineManager:getLineViews() or {}
    local spkAdds, spkRemoves = engine:stepNodes(players, lines, now)

    local listeners = {}
    for lSrc in pairs(adds) do listeners[lSrc] = true end
    for lSrc in pairs(removes) do listeners[lSrc] = true end
    for lSrc in pairs(spkAdds) do listeners[lSrc] = true end
    for lSrc in pairs(spkRemoves) do listeners[lSrc] = true end

    for lSrc in pairs(listeners) do
        local msg = { add = {}, remove = {} }

        for _, sKey in ipairs(adds[lSrc] or {}) do
            local entry = self:buildHearEntry(sKey)
            if entry.id then
                msg.add[#msg.add + 1] = entry
            end
        end

        for _, nodeKey in ipairs(spkAdds[lSrc] or {}) do
            local entry = self:buildNodeEntry(nodeKey)
            if entry.id then
                msg.add[#msg.add + 1] = entry
            end
        end

        for _, sKey in ipairs(removes[lSrc] or {}) do
            local id = self:identityOf(sKey)
            if id then
                msg.remove[#msg.remove + 1] = id
            end
        end

        for _, nodeKey in ipairs(spkRemoves[lSrc] or {}) do
            local id = self:getOrCreateNodeId(nodeKey)
            if id then
                msg.remove[#msg.remove + 1] = id
            end
        end

        if self.private.registry:getSession(lSrc) and (#msg.add > 0 or #msg.remove > 0) then
            TriggerClientEvent('whip_voice:client:hear', lSrc, msg)
        end
    end

    for nodeKey in pairs(self.private.nodeIds) do
        local used = state.nodes and state.nodes[nodeKey]
        if not used then
            local anyone = false
            for _, set in pairs(state.spk or {}) do
                if set[nodeKey] then
                    anyone = true
                    break
                end
            end
            if not anyone then
                self.private.nodeIds[nodeKey] = nil
            end
        end
    end

    local linePlayers = botMgr and botMgr:hasActiveBots() and botMgr:talkers(players) or players
    engine:stepLines(linePlayers, lines, now)
    engine:stepPickup(players, lines, now)
    self:sendLines(engine:computeLineRoutes())
    self:sendAllows()
end

---@return boolean
function HearingScheduler:hasWork()
    local connected = self.private.registry:getConnectedCount()
    if connected >= 2 then return true end
    return connected >= 1 and self.private.botManager ~= nil and self.private.botManager:hasActiveBots()
end

function HearingScheduler:safeTick()
    local ok, err = pcall(self.tick, self)
    if ok then return end

    self.private.tickFails += 1
    if self.private.tickFails <= 5 or self.private.tickFails % 100 == 0 then
        lib.print.error(('hearing pass failed (failure %d): %s'):format(self.private.tickFails, tostring(err)))
    end
end

function HearingScheduler:wake()
    if self.private.running or not self:hasWork() then return end
    self.private.running = true

    CreateThread(function()
        while self.private.running do
            self:safeTick()
            local okAsk, more = pcall(self.hasWork, self)
            if okAsk and not more then
                self:safeTick()
                break
            end
            Wait(self.private.tickMs)
        end
        self.private.running = false
    end)
end

function HearingScheduler:scheduleNow()
    local sessions = self.private.registry:getAllSessions()
    if next(sessions) == nil or self.private.nowDue then return end
    self.private.nowDue = true

    SetTimeout(0, function()
        self.private.nowDue = false
        if next(self.private.registry:getAllSessions()) == nil then return end
        self:safeTick()
        self:wake()
    end)
end

---@param lineId string
function HearingScheduler:reopenLine(lineId)
    for _, set in pairs(self.private.opened) do
        set[lineId] = nil
    end
    self:scheduleNow()
end

---@param src any
---@param identity string
function HearingScheduler:dropIdentity(src, identity)
    local state = self.private.engine:getState()

    for lSrc, set in pairs(state.hears or {}) do
        if set[src] then
            set[src] = nil
            if lSrc ~= src and self.private.registry:getSession(lSrc) then
                TriggerClientEvent('whip_voice:client:hear', lSrc, { add = {}, remove = { identity } })
            end
        end
    end

    if state.hears then state.hears[src] = nil end
    if state.dist then state.dist[src] = nil end

    for _, routes in pairs(state.routes or {}) do
        for lSrc, set in pairs(routes) do
            local route = set[src]
            if route then
                set[src] = nil
                local line = route.line and self.private.lineManager and self.private.lineManager:getLineObject(route.line)
                local tok = route.line and (self.private.tokens[route.line] or (line and line.token))
                if lSrc ~= src and self.private.registry:getSession(lSrc) and tok then
                    TriggerClientEvent('whip_voice:client:line', lSrc, {
                        open = {},
                        close = {},
                        add = {},
                        q = {},
                        via = {},
                        level = {},
                        remove = { { id = identity, line = tok } },
                    })
                end
            end
        end
        routes[src] = nil
    end

    self.private.opened[src] = nil

    for _, set in pairs(state.pickTo or {}) do
        set[src] = nil
    end
    if state.pickTo then state.pickTo[src] = nil end

    for _, links in pairs(state.links or {}) do
        for _, set in pairs(links) do
            set[src] = nil
        end
        links[src] = nil
    end

    local mine = {}
    for key, node in pairs(state.nodes or {}) do
        if node.owner == src then
            mine[key] = true
        end
    end
    for key, id in pairs(self.private.nodeIds) do
        if id:sub(1, 4 + #identity + 1) == 'spk:' .. identity .. ':' then
            mine[key] = true
        end
    end

    for _, routes in pairs(state.routes or {}) do
        for _, set in pairs(routes) do
            for _, route in pairs(set) do
                if route.via and mine[route.via] then
                    route.via = false
                end
            end
        end
    end

    for lSrc, set in pairs(state.spk or {}) do
        for key in pairs(mine) do
            if set[key] then
                set[key] = nil
                if state.spkDist and state.spkDist[lSrc] then
                    state.spkDist[lSrc][key] = nil
                end
                local id = self.private.nodeIds[key] or ('spk:' .. identity)
                if lSrc ~= src and self.private.registry:getSession(lSrc) then
                    TriggerClientEvent('whip_voice:client:hear', lSrc, { add = {}, remove = { id } })
                end
            end
        end
    end

    for key in pairs(mine) do
        self.private.nodeIds[key] = nil
        if state.nodes then state.nodes[key] = nil end
    end

    if state.spk then state.spk[src] = nil end
    if state.spkDist then state.spkDist[src] = nil end

    self.private.sentAllow[src] = nil
    self.private.sentKbps[src] = nil
    self.private.sentRadio[src] = nil
    self:sendAllows()
end

---@param src any
function HearingScheduler:notifyRangeChanged(src)
    local entry = self:buildHearEntry(src)
    if not entry.id then return end

    local state = self.private.engine:getState()
    for lSrc, set in pairs(state.hears or {}) do
        if set[src] and self.private.registry:getSession(lSrc) then
            TriggerClientEvent('whip_voice:client:hear', lSrc, { add = { entry }, remove = {} })
        end
    end
end

---@return table<any, integer> counts
---@return boolean isRunning
function HearingScheduler:getSummary()
    local state = self.private.engine:getState()
    local out = {}
    for lSrc, set in pairs(state.hears or {}) do
        local n = 0
        for _ in pairs(set) do n += 1 end
        out[lSrc] = n
    end
    return out, self.private.running
end

return HearingScheduler

