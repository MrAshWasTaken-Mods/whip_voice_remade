--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local envData = lib.load('data.environment')
local megaphoneData = lib.load('data.megaphone')

local openCutoffHz = 22000
local maxMuffleDb = 45.0
local secondWayThresholdDb = 20.0
local stackFilterFactor = 0.8
local stickyPortalBonusDb = 1.5
local aloneShareThreshold = 0.02
local fullVolumeMaxShare = 0.15
local hopelessPathDb = 36 + maxMuffleDb
local leanStartDist, leanFullDist, leanMaxWeight = 20.0, 80.0, 0.5

---@class AcousticsModule
local acoustics = {}

local costs = {
    doorway = { db = 3.0, hz = 9000 },
    door = { db = 12.0, hz = 900 },
    window = { db = 12.0, hz = 1100 },
    wall = { db = 14.0, hz = 800 },
    around = { db = 6.0, hz = 3000 },
    building = { db = 22.0, hz = 450 },
    car = { db = 9.0, hz = 1300 },
    cars = { db = 16.0, hz = 850 },
    carLoud = { db = 4.0, hz = 3000 },
    carsLoud = { db = 8.0, hz = 2200 },
    underwaterListener = { db = 8.0, hz = 500 },
    underwaterSpeaker = { db = 18.0, hz = 350 },
}

for key, db in pairs(envData.muffle or {}) do
    if costs[key] then
        costs[key].db = db
    end
end
if envData.muffle and envData.muffle.car then
    costs.cars.db = envData.muffle.car * 1.8
end

local megaCar = tonumber(megaphoneData.carMuffle)
if megaCar then
    costs.carLoud.db = megaCar
    costs.carsLoud.db = megaCar * 1.8
end

acoustics.costs = costs

---@param q number[]
---@param v number[]
---@return number[]
function acoustics.rotate(q, v)
    local qx, qy, qz, qw = q[1], q[2], q[3], q[4]
    local tx = 2 * (qy * v[3] - qz * v[2])
    local ty = 2 * (qz * v[1] - qx * v[3])
    local tz = 2 * (qx * v[2] - qy * v[1])
    return {
        v[1] + qw * tx + (qy * tz - qz * ty),
        v[2] + qw * ty + (qz * tx - qx * tz),
        v[3] + qw * tz + (qx * ty - qy * tx),
    }
end

---@param q number[]
---@return number[]
function acoustics.conj(q)
    return { -q[1], -q[2], -q[3], q[4] }
end

---@param interior table
---@param v number[]
---@param conv integer
---@return number[]
function acoustics.toWorld(interior, v, conv)
    local q = conv == -1 and acoustics.conj(interior.rot) or interior.rot
    local r = acoustics.rotate(q, v)
    return { interior.pos[1] + r[1], interior.pos[2] + r[2], interior.pos[3] + r[3] }
end

---@param interior table
---@param w number[]
---@param conv integer
---@return number[]
function acoustics.toLocal(interior, w, conv)
    local q = conv == -1 and interior.rot or acoustics.conj(interior.rot)
    return acoustics.rotate(q, { w[1] - interior.pos[1], w[2] - interior.pos[2], w[3] - interior.pos[3] })
end

---@param p number[]
---@param box number[]
---@param pad? number
---@return boolean
local function isInsideBox(p, box, pad)
    pad = pad or 0.75
    return p[1] >= box[1] - pad and p[1] <= box[4] + pad
        and p[2] >= box[2] - pad and p[2] <= box[5] + pad
        and p[3] >= box[3] - pad and p[3] <= box[6] + pad
end

---@param interior table
---@param room integer
---@param worldPos number[]
---@return integer?
function acoustics.calibrate(interior, room, worldPos)
    local roomData = interior.rooms[room]
    local box = roomData and roomData.box
    if not box then return nil end

    local la = acoustics.toLocal(interior, worldPos, 1)
    local lb = acoustics.toLocal(interior, worldPos, -1)
    local a, b = isInsideBox(la, box), isInsideBox(lb, box)

    if a and b then
        local dx, dy, dz = la[1] - lb[1], la[2] - lb[2], la[3] - lb[3]
        return (dx * dx + dy * dy + dz * dz) < 0.25 and 1 or nil
    end

    if a then return 1 end
    if b then return -1 end
    return nil
end

---@param portal table
---@param doorOpen? fun(portal: table): boolean
---@return { db: number, hz: number }
---@return string
local function portalCost(portal, doorOpen)
    if portal.kind == 'door' then
        if doorOpen and doorOpen(portal) then
            return costs.doorway, 'open door'
        end
        return costs.door, 'closed door'
    end

    if portal.kind == 'window' then
        return costs.window, 'window'
    end

    return costs.doorway, 'doorway'
end

---@param a number[]
---@param b number[]
---@return number
local function distance3(a, b)
    local dx, dy, dz = a[1] - b[1], a[2] - b[2], a[3] - b[3]
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@param range? number
---@param fullWithin? number
---@return number
function acoustics.slope(range, fullWithin)
    local r = tonumber(range) or 8.0
    local full = math.min(tonumber(fullWithin) or 1.0, r * fullVolumeMaxShare)
    return 30.0 / math.max(1.0, r - full)
end

---@param interior? table
---@param portal? table
---@return number[]?
local function portalWorldPos(interior, portal)
    if not interior or not interior.conv or not portal or not portal.center then return nil end
    return acoustics.toWorld(interior, portal.center, interior.conv)
end

---@param interior? table
---@param pos number[]
---@param slope number
---@return (fun(portal: table): number)?
local function nearestScorer(interior, pos, slope)
    if not interior or not interior.conv then return nil end
    return function(portal)
        local w = portalWorldPos(interior, portal)
        return w and distance3(w, pos) * slope or 0
    end
end

---@param interior table
---@param a integer
---@param b integer
---@param doorOpen? fun(portal: table): boolean
---@param pick? fun(portal: table): number
---@return table?
function acoustics.route(interior, a, b, doorOpen, pick)
    if a == b then
        return { db = 0, hz = openCutoffHz, n = 0, portals = {}, kinds = {} }
    end

    local best, prev, done = { [a] = 0 }, {}, {}
    while true do
        local room, low = nil, math.huge
        for r, d in pairs(best) do
            if not done[r] and d < low then
                room, low = r, d
            end
        end

        if room == nil then return nil end
        if room == b then break end
        done[room] = true

        for _, portal in ipairs(interior.portals) do
            if portal.kind ~= 'mirror' then
                local other = (portal.from == room and portal.to) or (portal.to == room and portal.from) or nil
                if other and not done[other] then
                    local cost = portalCost(portal, doorOpen)
                    local extra = (other == b and b == 0 and pick) and pick(portal) or 0
                    local d = low + cost.db + extra
                    if best[other] == nil or d < best[other] then
                        best[other] = d
                        prev[other] = portal
                    end
                end
            end
        end
    end

    local out = { db = 0, hz = openCutoffHz, n = 0, portals = {}, kinds = {} }
    local cursor = b
    while cursor ~= a do
        local p = prev[cursor]
        local c, kind = portalCost(p, doorOpen)
        out.db += c.db
        out.hz = math.min(out.hz, c.hz)
        out.n += 1
        table.insert(out.portals, 1, p)
        table.insert(out.kinds, 1, kind)
        cursor = (p.from == cursor) and p.to or p.from
    end

    return out
end

local function createMuffle()
    return { db = 0, hz = openCutoffHz, n = 0, why = {} }
end

local function addCost(m, cost, reason)
    if not cost then return end
    m.db += cost.db
    m.hz = math.min(m.hz, cost.hz)
    m.n += 1
    if reason then
        m.why[#m.why + 1] = reason
    end
end

local function addRoute(m, route)
    if not route then return end
    m.db += route.db
    m.hz = math.min(m.hz, route.hz)
    m.n += route.n
    for _, kind in ipairs(route.kinds) do
        m.why[#m.why + 1] = kind
    end
end

---@param intId integer
---@param roomId integer
---@return string
local function placeKey(intId, roomId)
    if intId == 0 or roomId == 0 then return 'out' end
    return ('%d:%d'):format(intId, roomId)
end

local function getOpeningsOf(id, interior)
    local cached = interior.openings
    if cached and cached.conv == interior.conv then return cached end

    cached = { conv = interior.conv, list = {} }
    for _, portal in ipairs(interior.portals) do
        if portal.kind ~= 'mirror' and portal.center then
            cached.list[#cached.list + 1] = {
                p = portal,
                at = acoustics.toWorld(interior, portal.center, interior.conv),
                a = placeKey(id, portal.from),
                b = placeKey(id, portal.to),
            }
        end
    end

    interior.openings = cached
    return cached
end

local function buildOpeningMap(ids, interiors)
    local map = { nodes = {}, byPlace = {}, index = {} }
    for _, id in ipairs(ids) do
        for _, node in ipairs(getOpeningsOf(id, interiors[id]).list) do
            local idx = #map.nodes + 1
            map.nodes[idx] = node
            map.index[node.p] = idx
            map.byPlace[node.a] = map.byPlace[node.a] or {}
            table.insert(map.byPlace[node.a], idx)
            if node.b ~= node.a then
                map.byPlace[node.b] = map.byPlace[node.b] or {}
                table.insert(map.byPlace[node.b], idx)
            end
        end
    end
    return map
end

local function heapPush(hc, hi, c, i)
    local n = #hc + 1
    hc[n], hi[n] = c, i
    while n > 1 do
        local up = n // 2
        if hc[up] <= hc[n] then break end
        hc[up], hc[n], hi[up], hi[n] = hc[n], hc[up], hi[n], hi[up]
        n = up
    end
end

local function heapPop(hc, hi)
    local n = #hc
    if n == 0 then return nil end
    local c, i = hc[1], hi[1]
    hc[1], hi[1] = hc[n], hi[n]
    hc[n], hi[n] = nil, nil
    n -= 1
    local k = 1
    while true do
        local l, r, m = k * 2, k * 2 + 1, k
        if l <= n and hc[l] < hc[m] then m = l end
        if r <= n and hc[r] < hc[m] then m = r end
        if m == k then break end
        hc[m], hc[k], hi[m], hi[k] = hc[k], hc[m], hi[k], hi[m]
        k = m
    end
    return c, i
end

local function outwardSearch(map, from, seeds, slope, doorOpen)
    local d, nxt, done = {}, {}, {}
    local hc, hi = {}, {}
    local cut = false

    for _, i in ipairs(seeds) do
        local node = map.nodes[i]
        local cost = slope * distance3(from, node.at) + portalCost(node.p, doorOpen).db
        if cost > hopelessPathDb then
            cut = true
        elseif d[i] == nil or cost < d[i] then
            d[i], nxt[i] = cost, 0
            heapPush(hc, hi, cost, i)
        end
    end

    while true do
        local cost, u = heapPop(hc, hi)
        if not cost or not u then break end
        if not done[u] then
            done[u] = true
            local nu = map.nodes[u]
            for side = 1, (nu.b ~= nu.a) and 2 or 1 do
                for _, j in ipairs(map.byPlace[side == 1 and nu.a or nu.b]) do
                    if not done[j] then
                        local nj = map.nodes[j]
                        local nextCost = cost + slope * distance3(nu.at, nj.at) + portalCost(nj.p, doorOpen).db
                        if nextCost > hopelessPathDb then
                            cut = true
                        elseif d[j] == nil or nextCost < d[j] then
                            d[j], nxt[j] = nextCost, u
                            heapPush(hc, hi, nextCost, j)
                        end
                    end
                end
            end
        end
    end

    return { d = d, next = nxt, cut = cut }
end

local function arriveBest(map, search, speaker, startPlace, slope)
    local best, bestIdx = math.huge, nil
    for _, i in ipairs(map.byPlace[startPlace] or {}) do
        local di = search.d[i]
        if di then
            local total = di + slope * distance3(speaker.pos, map.nodes[i].at)
            if total < best then
                best, bestIdx = total, i
            end
        end
    end
    return best, bestIdx
end

---@return table?
function acoustics.through(listener, speaker, interiors, doorOpen, slope, keep, pass)
    local li, si = listener.int or 0, speaker.int or 0
    local ids = {}
    for _, id in ipairs({ li, si }) do
        if id ~= 0 and ids[#ids] ~= id then
            local interior = interiors[id]
            if not interior or not interior.conv then return nil end
            ids[#ids + 1] = id
        end
    end

    pass = pass or {}
    local key = slope .. '|' .. table.concat(ids, ',')
    local map = pass['map|' .. key] or buildOpeningMap(ids, interiors)
    pass['map|' .. key] = map

    local startPlace, goalPlace = placeKey(si, speaker.room), placeKey(li, listener.room)
    local search = pass[key] or outwardSearch(map, listener.pos, map.byPlace[goalPlace] or {}, slope, doorOpen)
    pass[key] = search

    local best, bi = arriveBest(map, search, speaker, startPlace, slope)

    if keep and bi then
        local root = bi
        while search.next[root] ~= 0 do
            root = search.next[root]
        end
        local ki = map.index[keep]
        local kn = ki and map.nodes[ki]
        if ki ~= root and kn and (kn.a == goalPlace or kn.b == goalPlace) then
            local sk = pass[key .. '|' .. ki] or outwardSearch(map, listener.pos, { ki }, slope, doorOpen)
            pass[key .. '|' .. ki] = sk
            local kb, kbi = arriveBest(map, sk, speaker, startPlace, slope)
            if kbi and kb - stickyPortalBonusDb <= best then
                search, best, bi = sk, kb, kbi
            end
        end
    end

    if (bi and best > hopelessPathDb) or (not bi and search.cut) then
        return { db = maxMuffleDb, hz = costs.building.hz, n = 1, kinds = { 'too far round' }, length = 1e4 }
    end
    if not bi then return nil end

    local out = { db = 0, hz = openCutoffHz, n = 0, kinds = {}, length = 0 }
    local from, idx = speaker.pos, bi
    while idx ~= 0 do
        local node = map.nodes[idx]
        local cost, kind = portalCost(node.p, doorOpen)
        out.db += cost.db
        out.hz = math.min(out.hz, cost.hz)
        out.n += 1
        out.kinds[#out.kinds + 1] = kind
        out.length += distance3(from, node.at)
        out.last, out.via = node.at, node.p
        from, idx = node.at, search.next[idx]
    end
    out.length += distance3(from, listener.pos)
    return out
end

---@param a number[]
---@param b number[]
---@param c number[]
---@return number
function acoustics.turn(a, b, c)
    local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
    local vx, vy, vz = c[1] - b[1], c[2] - b[2], c[3] - b[3]
    local lu, lv = math.sqrt(ux * ux + uy * uy + uz * uz), math.sqrt(vx * vx + vy * vy + vz * vz)
    if lu < 1e-6 or lv < 1e-6 then return 0 end
    local cos = (ux * vx + uy * vy + uz * vz) / (lu * lv)
    return math.deg(math.acos(math.max(-1, math.min(1, cos))))
end

---@param turns number | number[]
---@return { db: number, hz: number }
function acoustics.around(turns)
    if type(turns) ~= 'table' then turns = { turns } end
    local db, total = 0, 0
    for _, t in ipairs(turns) do
        local deg = math.max(0, tonumber(t) or 0)
        total += deg
        db += costs.around.db * (1 - math.exp(-deg / 45)) / (1 - math.exp(-2))
    end
    local k = math.log((openCutoffHz - costs.wall.hz) / math.max(1, costs.around.hz - costs.wall.hz)) / 90
    return {
        db = math.min(costs.wall.db, db),
        hz = costs.wall.hz + (openCutoffHz - costs.wall.hz) * math.exp(-k * total),
    }
end

---@param listenerPos number[]
---@param a number[]
---@param b number[]
---@param share number
---@return number[]
function acoustics.between(listenerPos, a, b, share)
    local ax, ay = a[1] - listenerPos[1], a[2] - listenerPos[2]
    local bx, by = b[1] - listenerPos[1], b[2] - listenerPos[2]
    local ra, rb = math.sqrt(ax * ax + ay * ay), math.sqrt(bx * bx + by * by)
    if ra < 0.01 or rb < 0.01 then return a end

    local wa, wb = share * share, (1 - share) * (1 - share)
    local x, y = wa * ax / ra + wb * bx / rb, wa * ay / ra + wb * by / rb
    if x * x + y * y < 1e-6 then return a end

    local n = math.sqrt(x * x + y * y)
    return { listenerPos[1] + ra * x / n, listenerPos[2] + ra * y / n, a[3] }
end

---@param listenerPos number[]
---@param at? number[]
---@param speakerPos number[]
---@return number[]?
function acoustics.lean(listenerPos, at, speakerPos)
    if not at then return nil end
    local sx, sy = speakerPos[1] - listenerPos[1], speakerPos[2] - listenerPos[2]
    local straight = math.sqrt(sx * sx + sy * sy)
    if straight <= leanStartDist then return at end

    local ax, ay = at[1] - listenerPos[1], at[2] - listenerPos[2]
    local r = math.sqrt(ax * ax + ay * ay)
    if r < 0.01 then return at end

    local a1 = math.atan(ay, ax)
    local turn = ((math.atan(sy, sx) - a1 + math.pi) % (2 * math.pi)) - math.pi
    local w = leanMaxWeight * math.min(1, (straight - leanStartDist) / (leanFullDist - leanStartDist))
    w *= math.min(1, (math.pi - math.abs(turn)) / (math.pi / 4))
    local angle = a1 + turn * w
    return { listenerPos[1] + r * math.cos(angle), listenerPos[2] + r * math.sin(angle), at[3] }
end

---@param listener table
---@param speaker table
---@param interiors table<integer, table>
---@param doorOpen fun(portal: table): boolean
---@param blocked boolean | table
---@param slope? number
---@param keep? table
---@param pass? table
---@return table
function acoustics.voice(listener, speaker, interiors, doorOpen, blocked, slope, keep, pass)
    slope = slope or acoustics.slope(8, 3)
    local m = createMuffle()
    local at, p, via, second = nil, nil, nil, nil
    local li, si = listener.int or 0, speaker.int or 0
    local LI, SI = interiors[li], interiors[si]

    local inside = li ~= 0 or si ~= 0
    local sameRoom = li ~= 0 and li == si and listener.room == speaker.room
    local journey = inside and not sameRoom and acoustics.through(listener, speaker, interiors, doorOpen, slope, keep, pass) or nil

    if journey then
        addRoute(m, journey)
        at, p, via = journey.last, journey.length, journey.via
    elseif sameRoom then
        -- Clear line inside the same interior room.
    elseif li ~= 0 and li == si then
        if listener.room ~= speaker.room then
            local r = LI and acoustics.route(LI, speaker.room, listener.room, doorOpen)
            if r then
                addRoute(m, r)
                at = portalWorldPos(LI, r.portals[#r.portals])
            elseif blocked then
                addCost(m, costs.wall, 'wall')
            end
        end
    elseif si ~= 0 and li == 0 then
        local r = SI and acoustics.route(SI, speaker.room, 0, doorOpen, nearestScorer(SI, listener.pos, slope))
        if r then
            addRoute(m, r)
            at = portalWorldPos(SI, r.portals[#r.portals])
        else
            addCost(m, blocked and costs.building or costs.doorway, 'inside a building')
        end
    elseif li ~= 0 and si == 0 then
        local r = LI and acoustics.route(LI, listener.room, 0, doorOpen, nearestScorer(LI, speaker.pos, slope))
        if r then
            addRoute(m, r)
            at = portalWorldPos(LI, r.portals[1])
        else
            addCost(m, blocked and costs.building or costs.doorway, 'you are inside')
        end
    elseif li ~= 0 and si ~= 0 then
        local outRoute = SI and acoustics.route(SI, speaker.room, 0, doorOpen, nearestScorer(SI, listener.pos, slope))
        local inRoute = LI and acoustics.route(LI, listener.room, 0, doorOpen, nearestScorer(LI, speaker.pos, slope))
        if outRoute then addRoute(m, outRoute) else addCost(m, costs.building, 'their building') end
        if inRoute then
            addRoute(m, inRoute)
            at = portalWorldPos(LI, inRoute.portals[1])
        else
            addCost(m, costs.building, 'your building')
        end
    elseif type(blocked) == 'table' then
        local c = acoustics.around(blocked.turns)
        local straight = distance3(speaker.pos, listener.pos)
        local wall = costs.wall
        local len = blocked.len or straight
        local roundDb, wallDb = len * slope + c.db, straight * slope + wall.db
        local share = 1 / (1 + 10 ^ ((roundDb - wallDb) / 10))
        local level = -10 * math.log(10 ^ (-roundDb / 10) + 10 ^ (-wallDb / 10), 10)

        if share <= aloneShareThreshold then
            addCost(m, wall, 'wall')
        else
            local whole = share >= 1 - aloneShareThreshold
            local path = whole and len or straight + (len - straight) * share
            local totalDeg = 0
            for _, t in ipairs(blocked.turns or {}) do totalDeg += t end
            local why = ('round it, %d deg, +%.1f m'):format(math.floor(totalDeg + 0.5), blocked.d or 0)
            local db = math.max(0, level - path * slope)

            if whole then
                if db >= 0.05 then addCost(m, { db = db, hz = c.hz }, why) end
            else
                local hz = 2 ^ (share * math.log(c.hz, 2) + (1 - share) * math.log(wall.hz, 2))
                addCost(m, { db = db, hz = hz }, why .. (', wall %d%%'):format(math.floor((1 - share) * 100 + 0.5)))
            end

            if blocked.at then
                at = whole and blocked.at or acoustics.between(listener.pos, blocked.at, speaker.pos, share)
                at, p = acoustics.lean(listener.pos, at, speaker.pos), path
            end
        end

        local s2 = blocked.second
        if type(s2) == 'table' and s2.at then
            local c2 = acoustics.around(s2.turns)
            if (s2.len or straight) * slope + c2.db - level <= secondWayThresholdDb then
                second = {
                    db = c2.db,
                    hz = c2.hz,
                    at = acoustics.lean(listener.pos, s2.at, speaker.pos),
                    p = s2.len,
                }
            end
        end
    elseif blocked then
        addCost(m, costs.wall, 'wall')
    end

    if at and not p then
        p = distance3(speaker.pos, at) + distance3(at, listener.pos)
    end

    local also = createMuffle()
    local function addBoth(cost, reason)
        addCost(m, cost, reason)
        addCost(also, cost)
    end

    if not (listener.veh and listener.veh ~= 0 and listener.veh == speaker.veh) then
        local closed = (listener.cabin and 1 or 0) + (speaker.cabin and 1 or 0)
        if closed == 1 then
            addBoth(speaker.loud and costs.carLoud or costs.car, speaker.loud and 'car (megaphone)' or 'car')
        elseif closed == 2 then
            addBoth(speaker.loud and costs.carsLoud or costs.cars, speaker.loud and 'two cars (megaphone)' or 'two cars')
        end
    end

    if listener.water then
        addBoth(costs.underwaterListener, 'you are underwater')
    elseif speaker.water then
        addBoth(costs.underwaterSpeaker, 'they are underwater')
    end

    if second then
        local hz2, n2 = math.min(second.hz, also.hz), 1 + also.n
        if n2 > 1 then hz2 *= (stackFilterFactor ^ (n2 - 1)) end
        second.g = -math.min(second.db + also.db, maxMuffleDb)
        second.f = math.max(200, math.floor(hz2))
    end

    local hz = m.hz
    if m.n > 1 then hz *= (stackFilterFactor ^ (m.n - 1)) end

    return {
        g = -math.min(m.db, maxMuffleDb),
        f = m.n > 0 and math.max(200, math.floor(hz)) or openCutoffHz,
        at = at,
        p = p,
        via = via,
        why = #m.why > 0 and table.concat(m.why, ' + ') or 'clear',
        g2 = second and second.g or nil,
        f2 = second and second.f or nil,
        at2 = second and second.at or nil,
        p2 = second and second.p or nil,
    }
end

---@param interior? table
---@param room? integer
---@return 'small' | 'room' | 'hall' | 'large' | nil
function acoustics.reverbFor(interior, room)
    if not interior or not room or room <= 0 then return nil end
    local r = interior.rooms[room]
    if not r or not r.box then return nil end

    local b = r.box
    local height = math.abs(b[6] - b[3])
    local volume = math.abs((b[4] - b[1]) * (b[5] - b[2])) * height

    if volume < 35 then return 'small' end
    if volume < 300 then return 'room' end
    if volume >= 3000 and height > 6 then return 'large' end
    return 'hall'
end

return acoustics

