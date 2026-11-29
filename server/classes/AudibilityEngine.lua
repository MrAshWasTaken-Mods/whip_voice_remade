--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local voiceData = lib.load('data.voice')

---@class AudibilityEngine : OxClass
---@field public margin number
---@field public lead number
---@field public holdMs number
---@field public cap integer
---@field public stay number
---@field public ahead number
---@field public pickMargin number
---@field public pickHoldMs number
---@field public crowdBack integer
---@field private state table
local AudibilityEngine = lib.class('AudibilityEngine')

function AudibilityEngine:constructor()
    self.margin = 15.0
    self.lead = 1.0
    self.holdMs = 3000
    self.cap = tonumber(voiceData.maxVoices) or 100
    self.stay = 3.0
    self.ahead = 40.0
    self.pickMargin = 2.0
    self.pickHoldMs = 1000
    self.crowdBack = 5
    self.private.state = {}
end

---@return table
function AudibilityEngine:getState()
    return self.private.state
end

---@return number
function AudibilityEngine:getNormalReach()
    local maxReach = 0
    for _, value in pairs(voiceData.ranges or {}) do
        local num = tonumber(value)
        if num and num > maxReach then
            maxReach = num
        end
    end
    return maxReach > 0 and maxReach or 20.0
end

---@param bucket integer
---@param gx integer
---@param gy integer
---@return integer
local function cellKey(bucket, gx, gy)
    return (bucket * 4096 + (gx + 2048)) * 4096 + (gy + 2048)
end

---@param a table
---@param b table
---@return number
local function distanceBetween(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@param keys number[]
---@param srcs any[]
---@param vals any[]
---@param count integer
---@param limit integer
local function nearestFirst(keys, srcs, vals, count, limit)
    local lo, hi = 1, count
    while lo < hi do
        local pivot = keys[(lo + hi) // 2]
        local i, j = lo, hi
        while i <= j do
            while keys[i] < pivot do i += 1 end
            while keys[j] > pivot do j -= 1 end
            if i <= j then
                keys[i], keys[j] = keys[j], keys[i]
                srcs[i], srcs[j] = srcs[j], srcs[i]
                vals[i], vals[j] = vals[j], vals[i]
                i += 1
                j -= 1
            end
        end
        if limit <= j then
            hi = j
        elseif limit >= i then
            lo = i
        else
            return
        end
    end
end

---@param owner any
---@param lineId string
---@return string
function AudibilityEngine:makeNodeKey(owner, lineId)
    return ('%s/%s'):format(tostring(owner), tostring(lineId))
end

---@param distMetres number
---@param clear number
---@param range number
---@return number
function AudibilityEngine:computeSignal(distMetres, clear, range)
    if distMetres <= clear then return 1 end
    if distMetres >= range then return 0 end
    local q = 1 - (distMetres - clear) / (range - clear)
    return math.floor(q * 20 + 0.5) / 20
end

---@param lines? table<string, table>
---@return table[]
local function linesInOrder(lines)
    local list = {}
    for _, line in pairs(lines or {}) do
        list[#list + 1] = line
    end
    table.sort(list, function(a, b)
        return a.order < b.order
    end)
    return list
end

---@param listener table
---@param bySrc table<any, table>
---@param grid table<integer, table[]>
---@param far table[]
---@param size number
---@param dt? number
---@param now integer
---@param nearSrc any[]
---@param nearKey number[]
---@param nearVal any[]
---@return table addsMap
---@return table removesMap
function AudibilityEngine:solveListenerProximity(listener, bySrc, grid, far, size, dt, now, nearSrc, nearKey, nearVal)
    local state = self.private.state
    local had = state.hears[listener.src] or {}
    local prevDist = state.dist[listener.src] or {}
    local nextDist = {}
    local mark = {}
    local count = 0

    local function consider(speaker)
        if speaker.seenBy == mark then return end
        speaker.seenBy = mark
        if speaker.src == listener.src or speaker.bucket ~= listener.bucket or not speaker.speaks then return end

        local d = distanceBetween(listener, speaker)
        nextDist[speaker.src] = d

        local closing = 0.0
        if dt and prevDist[speaker.src] then
            closing = math.max(0.0, (prevDist[speaker.src] - d) / dt)
        end

        local cur = had[speaker.src]
        local val
        if d <= speaker.range + self.margin + closing * self.lead then
            val = true
        elseif cur then
            if d <= speaker.range + self.margin then
                val = true
            else
                local since = cur == true and now or cur
                if now - since < self.holdMs then
                    val = since
                end
            end
        end

        if val then
            count += 1
            nearSrc[count] = speaker.src
            nearKey[count] = cur and d - self.stay or d
            nearVal[count] = val
        end
    end

    local gx, gy = math.floor(listener.x / size), math.floor(listener.y / size)
    for x = gx - 1, gx + 1 do
        for y = gy - 1, gy + 1 do
            local cell = grid[cellKey(listener.bucket, x, y)]
            if cell then
                for i = 1, #cell do
                    consider(cell[i])
                end
            end
        end
    end

    for i = 1, #far do
        consider(far[i])
    end

    for src in pairs(had) do
        local speaker = bySrc[src]
        if speaker then
            consider(speaker)
        end
    end

    if count > self.cap then
        nearestFirst(nearKey, nearSrc, nearVal, count, self.cap)
    end

    local current = {}
    for i = 1, math.min(count, self.cap) do
        current[nearSrc[i]] = nearVal[i]
    end

    local added, removed = {}, {}
    for src in pairs(current) do
        if not had[src] then
            added[#added + 1] = src
        end
    end
    for src in pairs(had) do
        if not current[src] then
            removed[#removed + 1] = src
        end
    end

    state.hears[listener.src] = current
    state.dist[listener.src] = nextDist
    return added, removed
end

---@param players table[]
---@param now integer
---@return table<any, any[]> adds
---@return table<any, any[]> removes
function AudibilityEngine:stepProximity(players, now)
    local state = self.private.state
    state.hears = state.hears or {}
    state.dist = state.dist or {}

    local dt = state.at and math.max(0.05, (now - state.at) / 1000) or nil
    state.at = now

    local adds, removes = {}, {}
    local present, bySrc = {}, {}
    local gridReach = self:getNormalReach()
    local reach, far = 0, {}

    for _, p in ipairs(players) do
        present[p.src] = true
        bySrc[p.src] = p
        if p.speaks then
            if p.range > gridReach then
                far[#far + 1] = p
            elseif p.range > reach then
                reach = p.range
            end
        end
    end

    local size = reach + self.margin + self.ahead
    local grid = {}
    for _, p in ipairs(players) do
        if p.speaks and p.range <= gridReach then
            local key = cellKey(p.bucket, math.floor(p.x / size), math.floor(p.y / size))
            local cell = grid[key]
            if not cell then
                cell = {}
                grid[key] = cell
            end
            cell[#cell + 1] = p
        end
    end

    local nearSrc, nearKey, nearVal = {}, {}, {}
    for _, listener in ipairs(players) do
        if not listener.bot then
            local a, r = self:solveListenerProximity(listener, bySrc, grid, far, size, dt, now, nearSrc, nearKey, nearVal)
            if #a > 0 then adds[listener.src] = a end
            if #r > 0 then removes[listener.src] = r end
        end
    end

    for listenerSrc, had in pairs(state.hears) do
        if not present[listenerSrc] then
            state.hears[listenerSrc] = nil
            state.dist[listenerSrc] = nil
            local gone = {}
            for src in pairs(had) do
                gone[#gone + 1] = src
            end
            if #gone > 0 then
                removes[listenerSrc] = gone
            end
        end
    end

    return adds, removes
end

---@param players table[]
---@param lines table<string, table>
---@param now integer
function AudibilityEngine:stepLines(players, lines, now)
    local state = self.private.state
    local bySrc = {}
    for _, p in ipairs(players) do
        bySrc[p.src] = p
    end

    local old = state.links or {}
    local links = {}

    for _, line in ipairs(linesInOrder(lines)) do
        local track = line.track
        local oldTrack = old[track] or {}
        local trackMap = links[track]
        if not trackMap then
            trackMap = {}
            links[track] = trackMap
        end

        local here = {}
        for src, member in pairs(line.members) do
            local player = bySrc[src]
            if player then
                here[#here + 1] = { player = player, member = member }
            end
        end

        local quality = line.quality
        for _, lEntry in ipairs(here) do
            local listener = lEntry.player
            if not listener.bot then
                local had = oldTrack[listener.src] or {}
                for _, sEntry in ipairs(here) do
                    local speaker = sEntry.player
                    local nowhere = speaker.bot and not speaker.placed
                    if speaker ~= listener and speaker.speaks and not sEntry.member.muted
                        and (nowhere or not line.sameWorld or speaker.bucket == listener.bucket) then
                        local cur = had[speaker.src]
                        local link

                        if quality and not nowhere then
                            local d = distanceBetween(listener, speaker)
                            if d <= quality.range then
                                link = { q = self:computeSignal(d, quality.clear, quality.range) }
                            elseif cur and cur.line == line.id then
                                local since = cur.outSince or now
                                if now - since < line.hold then
                                    link = { q = 0, outSince = since }
                                end
                            end
                        else
                            link = { q = 1 }
                        end

                        if link then
                            link.line = line.id
                            local mine = trackMap[listener.src]
                            if not mine then
                                mine = {}
                                trackMap[listener.src] = mine
                            end
                            local prev = mine[speaker.src]
                            if not prev or (cur and cur.line == line.id and prev.line ~= line.id) then
                                mine[speaker.src] = link
                            end
                        end
                    end
                end
            end
        end
    end

    state.links = links
end

---@param players table[]
---@param lines table<string, table>
---@param now integer
---@return table<any, string[]> adds
---@return table<any, string[]> removes
function AudibilityEngine:stepNodes(players, lines, now)
    local state = self.private.state
    local old = state.spk or {}
    local bySrc = {}
    for _, p in ipairs(players) do
        bySrc[p.src] = p
    end

    local nodes, reach = {}, 1
    for _, line in pairs(lines or {}) do
        for src, member in pairs(line.members) do
            if member.speaker and bySrc[src] then
                local key = self:makeNodeKey(src, line.id)
                local r = line.speakerRange + line.margin
                nodes[key] = {
                    owner = src,
                    line = line.id,
                    track = line.track,
                    range = line.speakerRange,
                    reach = r,
                    hold = line.hold,
                }
                if r > reach then reach = r end
            end
        end
    end

    local near, dists = {}, {}
    if next(nodes) then
        local grid = {}
        for _, p in ipairs(players) do
            local k = cellKey(p.bucket, math.floor(p.x / reach), math.floor(p.y / reach))
            local cell = grid[k]
            if not cell then
                cell = {}
                grid[k] = cell
            end
            cell[#cell + 1] = p
        end

        local heldBy = {}
        for lSrc, set in pairs(old) do
            for key in pairs(set) do
                local list = heldBy[key]
                if not list then
                    list = {}
                    heldBy[key] = list
                end
                list[#list + 1] = lSrc
            end
        end

        for key, node in pairs(nodes) do
            local owner = bySrc[node.owner]
            local seen = {}

            local function consider(listener)
                if seen[listener.src] then return end
                seen[listener.src] = true
                if listener.src == node.owner or listener.bucket ~= owner.bucket then return end

                local d = distanceBetween(listener, owner)
                local cur = old[listener.src] and old[listener.src][key]
                local val

                if d <= node.reach then
                    val = true
                elseif cur then
                    local since = cur == true and now or cur
                    if now - since < node.hold then
                        val = since
                    end
                end

                if val then
                    near[listener.src] = near[listener.src] or {}
                    near[listener.src][key] = val
                    dists[listener.src] = dists[listener.src] or {}
                    dists[listener.src][key] = d
                end
            end

            local gx, gy = math.floor(owner.x / reach), math.floor(owner.y / reach)
            for x = gx - 1, gx + 1 do
                for y = gy - 1, gy + 1 do
                    local cell = grid[cellKey(owner.bucket, x, y)]
                    if cell then
                        for i = 1, #cell do
                            consider(cell[i])
                        end
                    end
                end
            end

            for _, lSrc in ipairs(heldBy[key] or {}) do
                local listener = bySrc[lSrc]
                if listener then consider(listener) end
            end
        end
    end

    local adds, removes = {}, {}
    for lSrc, set in pairs(near) do
        local had = old[lSrc] or {}
        for key in pairs(set) do
            if not had[key] then
                adds[lSrc] = adds[lSrc] or {}
                table.insert(adds[lSrc], key)
            end
        end
    end

    for lSrc, had in pairs(old) do
        local set = near[lSrc] or {}
        for key in pairs(had) do
            if not set[key] then
                removes[lSrc] = removes[lSrc] or {}
                table.insert(removes[lSrc], key)
            end
        end
    end

    state.spk, state.spkDist, state.nodes = near, dists, nodes
    return adds, removes
end

---@param players table[]
---@param lines table<string, table>
---@param now integer
function AudibilityEngine:stepPickup(players, lines, now)
    local state = self.private.state
    local nodes, old = state.nodes or {}, state.pick or {}
    local bySrc = {}
    for _, p in ipairs(players) do
        bySrc[p.src] = p
    end

    local margin = self.pickMargin
    local pick = {}
    local size = 30 + margin
    local grid

    for key, node in pairs(nodes) do
        local line = lines and lines[node.line]
        local owner = line and line.members[node.owner]
        if line and line.pickup and owner and not owner.muted then
            if not grid then
                grid = {}
                for _, p in ipairs(players) do
                    if p.speaks then
                        local k = cellKey(p.bucket, math.floor(p.x / size), math.floor(p.y / size))
                        local cell = grid[k]
                        if not cell then
                            cell = {}
                            grid[k] = cell
                        end
                        cell[#cell + 1] = p
                    end
                end
            end

            local anchor = bySrc[node.owner]
            local was = old[line.id] or {}
            local mine = pick[line.id]

            local function consider(talker)
                if talker.src == anchor.src or talker.bucket ~= anchor.bucket or line.members[talker.src] then return end
                local reach = math.min(talker.range, node.range)
                local d = distanceBetween(talker, anchor)
                local cur = was[talker.src]
                local val

                if d <= reach + margin then
                    val = { d = d }
                elseif cur and cur.key == key then
                    local since = cur.since or now
                    if now - since < self.pickHoldMs then
                        val = { d = d, since = since }
                    end
                end

                if not val then return end
                if not mine then
                    mine = {}
                    pick[line.id] = mine
                end

                local prev = mine[talker.src]
                if prev and prev.d <= d then return end

                val.key = key
                val.level = d <= reach and math.max(0.1, math.floor((1 - d / reach) * 10 + 0.5) / 10) or 0
                mine[talker.src] = val
            end

            local gx, gy = math.floor(anchor.x / size), math.floor(anchor.y / size)
            for x = gx - 1, gx + 1 do
                for y = gy - 1, gy + 1 do
                    local cell = grid[cellKey(anchor.bucket, x, y)]
                    if cell then
                        for i = 1, #cell do
                            consider(cell[i])
                        end
                    end
                end
            end

            for tSrc, cur in pairs(was) do
                if cur.key == key and bySrc[tSrc] and bySrc[tSrc].speaks then
                    consider(bySrc[tSrc])
                end
            end
        end
    end

    local pickTo = {}
    for _, line in ipairs(linesInOrder(lines)) do
        local set = pick[line.id]
        if set then
            for tSrc, info in pairs(set) do
                local holder = nodes[info.key] and nodes[info.key].owner
                for lSrc in pairs(line.members) do
                    if bySrc[lSrc] and lSrc ~= holder and lSrc ~= tSrc then
                        local to = pickTo[lSrc]
                        if not to then
                            to = {}
                            pickTo[lSrc] = to
                        end
                        if not to[tSrc] then
                            to[tSrc] = { line = line.id, key = info.key, level = info.level }
                        end
                    end
                end
            end
        end
    end

    state.pick, state.pickTo = pick, pickTo
end

---@return table adds
---@return table removes
---@return table changed
---@return table rerouted
---@return table leveled
function AudibilityEngine:computeLineRoutes()
    local state = self.private.state
    local links, spk, dists, nodes = state.links or {}, state.spk or {}, state.spkDist or {}, state.nodes or {}
    local oldAll = state.routes or {}
    local routesAll = {}
    local addsByTrack, removesByTrack, changedByTrack, reroutedByTrack, leveledByTrack = {}, {}, {}, {}, {}

    local tracks = {}
    for t in pairs(links) do tracks[t] = true end
    for t in pairs(oldAll) do tracks[t] = true end
    if state.pickTo and next(state.pickTo) then
        tracks.voice = true
    end

    for track in pairs(tracks) do
        local direct, old = links[track] or {}, oldAll[track] or {}
        local routes = {}
        for lSrc, set in pairs(direct) do
            routes[lSrc] = set
        end

        local bestVia, bestD, bestHeard, bestLink = {}, {}, {}, {}
        for lSrc, set in pairs(spk) do
            local own, was = direct[lSrc] or {}, old[lSrc] or {}
            local any = false

            for key in pairs(set) do
                local node = nodes[key]
                if node and node.track == track then
                    local d = dists[lSrc] and dists[lSrc][key] or math.huge
                    for sSrc, link in pairs(direct[node.owner] or {}) do
                        if link.line == node.line and sSrc ~= lSrc and not own[sSrc] then
                            local heard = d <= node.range and link.q > 0
                            local best = bestVia[sSrc]
                            local keep = was[sSrc] and was[sSrc].via
                            local take

                            if not best then
                                take = true
                            elseif heard ~= bestHeard[sSrc] then
                                take = heard
                            elseif key == keep then
                                take = true
                            elseif best == keep then
                                take = false
                            else
                                take = d < bestD[sSrc]
                            end

                            if take then
                                bestVia[sSrc], bestD[sSrc], bestHeard[sSrc], bestLink[sSrc] = key, d, heard, link
                            end
                            any = true
                        end
                    end
                end
            end

            if any then
                local mine = {}
                for sSrc, link in pairs(own) do mine[sSrc] = link end
                for sSrc, key in pairs(bestVia) do
                    mine[sSrc] = { q = bestLink[sSrc].q, via = key, line = bestLink[sSrc].line }
                end
                routes[lSrc] = mine
                for sSrc in pairs(bestVia) do
                    bestVia[sSrc], bestD[sSrc], bestHeard[sSrc], bestLink[sSrc] = nil, nil, nil, nil
                end
            end
        end

        if track == 'voice' then
            for lSrc, set in pairs(state.pickTo or {}) do
                local mine, copied = routes[lSrc], false
                for tSrc, info in pairs(set) do
                    if not (mine and mine[tSrc]) then
                        if not copied then
                            local clone = {}
                            for sSrc, route in pairs(mine or {}) do clone[sSrc] = route end
                            mine, copied = clone, true
                            routes[lSrc] = mine
                        end
                        mine[tSrc] = { q = 1, line = info.line, level = info.level, pick = info.key }
                    end
                end
            end
        end

        local adds, removes, changed, rerouted, leveled = {}, {}, {}, {}, {}
        for lSrc, mine in pairs(routes) do
            local had = old[lSrc] or {}
            for sSrc, route in pairs(mine) do
                local was = had[sSrc]
                if not was or was.line ~= route.line then
                    if was then
                        removes[lSrc] = removes[lSrc] or {}
                        table.insert(removes[lSrc], { sSrc, was.line })
                    end
                    adds[lSrc] = adds[lSrc] or {}
                    table.insert(adds[lSrc], { sSrc, route.q, route.via, route.line, route.level })
                else
                    if was.q ~= route.q then
                        changed[lSrc] = changed[lSrc] or {}
                        changed[lSrc][sSrc] = route.q
                    end
                    if was.via ~= route.via then
                        rerouted[lSrc] = rerouted[lSrc] or {}
                        rerouted[lSrc][sSrc] = route.via or false
                    end
                    if was.level ~= route.level then
                        leveled[lSrc] = leveled[lSrc] or {}
                        leveled[lSrc][sSrc] = route.level or 1
                    end
                end
            end
        end

        for lSrc, had in pairs(old) do
            local mine = routes[lSrc] or {}
            for sSrc, was in pairs(had) do
                if not mine[sSrc] then
                    removes[lSrc] = removes[lSrc] or {}
                    table.insert(removes[lSrc], { sSrc, was.line })
                end
            end
        end

        routesAll[track] = routes
        addsByTrack[track] = adds
        removesByTrack[track] = removes
        changedByTrack[track] = changed
        reroutedByTrack[track] = rerouted
        leveledByTrack[track] = leveled
    end

    state.routes = routesAll
    return addsByTrack, removesByTrack, changedByTrack, reroutedByTrack, leveledByTrack
end

---@return table<string, table<any, any[]>>
function AudibilityEngine:buildLineAllowLists()
    local state = self.private.state
    local out = {}
    for track, routes in pairs(state.routes or state.links or {}) do
        local trackOut = {}
        out[track] = trackOut
        for lSrc, set in pairs(routes) do
            for sSrc in pairs(set) do
                trackOut[sSrc] = trackOut[sSrc] or {}
                table.insert(trackOut[sSrc], lSrc)
            end
        end
    end
    return out
end

---@return table<any, any[]>
function AudibilityEngine:buildProximityAllowLists()
    local state = self.private.state
    local out = {}
    for lSrc, set in pairs(state.hears or {}) do
        for sSrc in pairs(set) do
            out[sSrc] = out[sSrc] or {}
            table.insert(out[sSrc], lSrc)
        end
    end
    return out
end

---@param listenerCount integer
---@param currentKbps? number
---@return number?
function AudibilityEngine:getCrowdKbps(listenerCount, currentKbps)
    local want
    for _, step in ipairs(voiceData.crowdQuality or {}) do
        local n, kbps = tonumber(step.listeners), tonumber(step.bitrateKbps)
        if n and kbps then
            local holds = listenerCount >= n or (currentKbps == kbps and listenerCount >= n - self.crowdBack)
            if holds and (not want or kbps < want) then
                want = kbps
            end
        end
    end
    return want
end

return AudibilityEngine

