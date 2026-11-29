--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local acoustics = require 'client.modules.acoustics'

local cellSize = 2.0
local heightAboveGround = 1.5
local maxStepClimb = 2.0
local maxSearchedSquares = 2000
local expandRaysCost = 18
local cacheKeepMs = 60000
local groundHeightBand = 6.0
local maxCachedEntries = 20000
local edgeBisectSteps = 6
local simplifyTolerance = 2.5
local cornerMergeDist = 4.0
local searchRangeSlack = 1.2
local gridKeyOffset = 50000

local neighbourOffsets = {
    { 1, 0, 0, false }, { 0, 1, 1, false }, { 1, 1, 2, false }, { -1, 1, 3, false },
    { -1, 0, 0, true }, { 0, -1, 1, true }, { -1, -1, 2, true }, { 1, -1, 3, true },
}

local stepLookup = {}
for _, nb in ipairs(neighbourOffsets) do
    stepLookup[nb[1] * 3 + nb[2]] = nb
end

---@class WaysModule
local ways = {}

---@type fun(from: number[], to: number[], flags: integer, ignore?: integer): boolean, boolean, vector3?, integer?
local probeFn
local grounds = {}
local joins = {}
local keptCount = 0

---@param fn fun(from: number[], to: number[], flags: integer, ignore?: integer): boolean, boolean, vector3?, integer?
function ways.setProbe(fn)
    probeFn = fn
end

---@param cx integer
---@param cy integer
---@return integer
local function cellKey(cx, cy)
    return (cx + gridKeyOffset) * 100000 + (cy + gridKeyOffset)
end

---@param a number[]
---@param b number[]
---@return number
local function dist3(a, b)
    local dx, dy, dz = a[1] - b[1], a[2] - b[2], a[3] - b[3]
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@param a number[]
---@param b number[]
---@return number
local function distFlat(a, b)
    local dx, dy = a[1] - b[1], a[2] - b[2]
    return math.sqrt(dx * dx + dy * dy)
end

---@param cx integer
---@param cy integer
---@param z number
---@return number[]
local function cellPoint(cx, cy, z)
    return { (cx + 0.5) * cellSize, (cy + 0.5) * cellSize, z + heightAboveGround }
end

---@param budget { left: integer }
---@return boolean
local function spendRay(budget)
    if budget.left < 1 then return false end
    budget.left -= 1
    return true
end

---@return number | false | nil
local function groundHeight(cx, cy, top, budget, now)
    local k = cellKey(cx, cy)
    local cached = grounds[k]
    if cached and now - cached.at < cacheKeepMs and math.abs(cached.top - top) < groundHeightBand then
        return cached.z
    end
    if not spendRay(budget) then return nil end

    local x, y = (cx + 0.5) * cellSize, (cy + 0.5) * cellSize
    local answered, hit, pos = probeFn({ x, y, top }, { x, y, top - 12.0 }, 1)
    if not answered then return nil end
    if not cached then keptCount += 1 end

    grounds[k] = { z = (hit and pos) and pos.z or false, top = top, at = now }
    return grounds[k].z
end

---@return boolean?
local function isJoined(cx, cy, nb, top, budget, now)
    local ox, oy = cx, cy
    if nb[4] then ox, oy = cx + nb[1], cy + nb[2] end

    local k = cellKey(ox, oy) * 4 + nb[3]
    local cached = joins[k]
    if cached and now - cached.at < cacheKeepMs then
        return cached.open
    end

    local za = groundHeight(cx, cy, top, budget, now)
    if za == nil then return nil end

    local zb = groundHeight(cx + nb[1], cy + nb[2], top, budget, now)
    if zb == nil then return nil end

    local open = false
    if za and zb and math.abs(za - zb) <= maxStepClimb then
        if not spendRay(budget) then return nil end
        local answered, hit = probeFn(cellPoint(cx, cy, za), cellPoint(cx + nb[1], cy + nb[2], zb), 1 + 16)
        if not answered then return nil end
        open = not hit
    end

    if not cached then keptCount += 1 end
    joins[k] = { open = open, at = now }
    return open
end

---@return boolean?
local function sees(p, q, own, budget)
    if not spendRay(budget) then return nil end
    local answered, hit, _, ent = probeFn(p, q, 1 + 16, own)
    if not answered then return nil end
    return not hit or (own ~= nil and own ~= 0 and ent == own)
end

---@return number[]?
local function edgeOf(eye, p, q, own, budget)
    if budget.left < edgeBisectSteps then return nil end
    local lo, hi = 0.0, 1.0
    for _ = 1, edgeBisectSteps do
        local mid = (lo + hi) / 2
        local probePt = { p[1] + (q[1] - p[1]) * mid, p[2] + (q[2] - p[2]) * mid, p[3] + (q[3] - p[3]) * mid }
        if sees(eye, probePt, own, budget) then
            lo = mid
        else
            hi = mid
        end
    end
    return { p[1] + (q[1] - p[1]) * lo, p[2] + (q[2] - p[2]) * lo, p[3] + (q[3] - p[3]) * lo }
end

---@param a number[]
---@param b number[]
---@param c number[]
---@return number
local function turnFlat(a, b, c)
    local ux, uy, vx, vy = b[1] - a[1], b[2] - a[2], c[1] - b[1], c[2] - b[2]
    local lu, lv = math.sqrt(ux * ux + uy * uy), math.sqrt(vx * vx + vy * vy)
    if lu < 1e-6 or lv < 1e-6 then return 0 end
    return math.deg(math.acos(math.max(-1, math.min(1, (ux * vx + uy * vy) / (lu * lv)))))
end

---@param way table
---@param from number[]
---@param to number[]
---@param own? integer
---@param budget { left: integer }
---@return table | false | nil
function ways.follow(way, from, to, own, budget)
    local turnFn = way.flat and turnFlat or acoustics.turn
    local pts = way.pts
    local count = #pts
    if budget.left < edgeBisectSteps + count then return nil end

    local seen = sees(from, pts[1], own, budget)
    if seen == nil then return nil end
    if not seen then return false end

    local i = 1
    while i < count - 1 do
        local nextSeen = sees(from, pts[i + 1], own, budget)
        if nextSeen == nil then return nil end
        if not nextSeen then break end
        i += 1
    end

    local corner = edgeOf(from, pts[i], pts[i + 1], own, budget)
    if not corner then return nil end

    local total = dist3(from, corner) + dist3(corner, pts[i + 1])
    local turns = { turnFn(from, corner, pts[i + 1]) }
    local prev = corner

    for j = i + 1, count - 1 do
        total += dist3(pts[j], pts[j + 1])
        turns[#turns + 1] = turnFn(prev, pts[j], pts[j + 1])
        prev = pts[j]
    end

    return {
        len = total,
        at = corner,
        d = math.max(0, total - dist3(from, to)),
        turns = turns,
        after = pts[i + 1],
        flat = way.flat,
    }
end

---@param prevAnswer any
---@param prevFrom? number[]
---@param from number[]
---@param to number[]
---@return any
function ways.moved(prevAnswer, prevFrom, from, to)
    if type(prevAnswer) ~= 'table' or not prevAnswer.at or not prevFrom then
        return prevAnswer
    end

    local total = prevAnswer.len - dist3(prevFrom, prevAnswer.at) + dist3(from, prevAnswer.at)
    local turnFn = prevAnswer.flat and turnFlat or acoustics.turn
    local turns = { prevAnswer.after and turnFn(from, prevAnswer.at, prevAnswer.after) or prevAnswer.turns[1] }

    for i = 2, #prevAnswer.turns do
        turns[i] = prevAnswer.turns[i]
    end

    return {
        len = total,
        at = prevAnswer.at,
        d = math.max(0, total - dist3(from, to)),
        turns = turns,
        after = prevAnswer.after,
        flat = prevAnswer.flat,
        found = prevAnswer.found or prevFrom,
    }
end

local function heapSwap(h, i, j)
    h.f[i], h.f[j] = h.f[j], h.f[i]
    h.k[i], h.k[j] = h.k[j], h.k[i]
    h.p[i], h.p[j] = h.p[j], h.p[i]
    h.g[i], h.g[j] = h.g[j], h.g[i]
end

local function heapPush(h, f, k, p, g)
    local i = #h.f + 1
    h.f[i], h.k[i], h.p[i], h.g[i] = f, k, p, g
    while i > 1 do
        local up = i // 2
        if h.f[up] <= h.f[i] then break end
        heapSwap(h, up, i)
        i = up
    end
end

local function heapPop(h)
    local f, k, p, g = h.f[1], h.k[1], h.p[1], h.g[1]
    local n = #h.f
    heapSwap(h, 1, n)
    h.f[n], h.k[n], h.p[n], h.g[n] = nil, nil, nil, nil
    n -= 1
    local i = 1
    while true do
        local l, r, s = i * 2, i * 2 + 1, i
        if l <= n and h.f[l] < h.f[s] then s = l end
        if r <= n and h.f[r] < h.f[s] then s = r end
        if s == i then break end
        heapSwap(h, s, i)
        i = s
    end
    return f, k, p, g
end

local function attachPoint(pos, top, own, budget, now)
    local x0, y0 = math.floor(pos[1] / cellSize - 0.5), math.floor(pos[2] / cellSize - 0.5)
    local out = {}
    for i = 0, 1 do
        for j = 0, 1 do
            local cx, cy = x0 + i, y0 + j
            local z = groundHeight(cx, cy, top, budget, now)
            if z == nil then return nil end
            if z then
                local pt = cellPoint(cx, cy, z)
                local visible = sees(pos, pt, own, budget)
                if visible == nil then return nil end
                if visible then
                    out[#out + 1] = { cx, cy, pt, dist3(pos, pt) }
                end
            end
        end
    end
    return out
end

local function offLineDist(p, a, b)
    local dx, dy = b[1] - a[1], b[2] - a[2]
    local l2 = dx * dx + dy * dy
    local t = l2 > 0 and math.max(0, math.min(1, ((p[1] - a[1]) * dx + (p[2] - a[2]) * dy) / l2)) or 0
    local qx, qy = a[1] + dx * t - p[1], a[2] + dy * t - p[2]
    return math.sqrt(qx * qx + qy * qy)
end

local function simplifyStraight(pts)
    local keep = { [1] = true, [#pts] = true }
    local todo = { { 1, #pts } }
    while #todo > 0 do
        local seg = table.remove(todo)
        local i, j = seg[1], seg[2]
        local worst, at = simplifyTolerance, nil
        for k = i + 1, j - 1 do
            local d = offLineDist(pts[k], pts[i], pts[j])
            if d > worst then worst, at = d, k end
        end
        if at then
            keep[at] = true
            todo[#todo + 1] = { i, at }
            todo[#todo + 1] = { at, j }
        end
    end
    local out = {}
    for k = 1, #pts do
        if keep[k] then out[#out + 1] = pts[k] end
    end
    return out
end

local function mergeCorners(pts)
    local v = simplifyStraight(pts)
    local out = { v[1] }
    for k = 2, #v - 1 do
        if distFlat(v[k], out[#out]) >= cornerMergeDist then
            out[#out + 1] = v[k]
        end
    end
    local last = v[#v]
    if #out > 1 and distFlat(out[#out], last) < cornerMergeDist then
        out[#out] = last
    else
        out[#out + 1] = last
    end
    return out
end

---@param from number[]
---@param to number[]
---@param own? integer
---@param maxLen? number
---@param avoid? number[][]
---@return table
function ways.start(from, to, own, maxLen, avoid)
    return {
        from = from,
        to = to,
        own = own,
        maxLen = (tonumber(maxLen) or 40) * searchRangeSlack,
        top = math.max(from[3], to[3]) + 2.0,
        stage = 'attach',
        avoid = avoid,
    }
end

local function isAvoided(state, q, p)
    local av = state.avoid
    if not av then return false end
    for i = 1, #av do
        local zone = av[i]
        local dx, dy = q[1] - zone[1], q[2] - zone[2]
        local dq = dx * dx + dy * dy
        if dq < zone[3] * zone[3] then
            local ex, ey = p[1] - zone[1], p[2] - zone[2]
            if dq <= ex * ex + ey * ey + 0.01 then
                return true
            end
        end
    end
    return false
end

---@param state table
---@param budget { left: integer }
---@param quota integer
---@return table | false | nil
function ways.step(state, budget, quota)
    if not probeFn then return false end

    local now = GetGameTimer()
    if keptCount > maxCachedEntries then
        grounds, joins, keptCount = {}, {}, 0
    end

    local from, to = state.from, state.to

    if state.stage == 'attach' then
        local starts = attachPoint(from, state.top, nil, budget, now)
        if not starts then return nil end

        local ends = attachPoint(to, state.top, state.own, budget, now)
        if not ends then return nil end
        if #starts == 0 or #ends == 0 then return false end

        state.goal = {}
        for _, e in ipairs(ends) do
            state.goal[cellKey(e[1], e[2])] = e[4]
        end

        state.g, state.parent, state.sq, state.closed = {}, {}, {}, {}
        state.heap = { f = {}, k = {}, p = {}, g = {} }
        state.best, state.looked = math.huge, 0

        for _, st in ipairs(starts) do
            local k = cellKey(st[1], st[2])
            if not state.g[k] or st[4] < state.g[k] then
                state.g[k], state.sq[k] = st[4], st
                heapPush(state.heap, st[4] + dist3(st[3], to), k, false, st[4])
            end
        end

        state.stage = 'search'
    end

    if state.stage == 'search' then
        local g, sq, closed, goal, heap = state.g, state.sq, state.closed, state.goal, state.heap
        local done = 0

        while true do
            local hf = heap.f
            if #hf == 0 or hf[1] >= state.best or hf[1] > state.maxLen or state.looked >= maxSearchedSquares then break end
            if done >= quota or budget.left < expandRaysCost then return nil end

            local f, k, pk, gk = heapPop(heap)
            if not closed[k] then
                local c = sq[k]
                local ok = true

                if pk then
                    local pc = sq[pk]
                    ok = isJoined(pc[1], pc[2], stepLookup[(c[1] - pc[1]) * 3 + (c[2] - pc[2])], state.top, budget, now)
                    if ok == nil then
                        heapPush(heap, f, k, pk, gk)
                        return nil
                    end

                    if not ok then
                        local bestKey, bestG = nil, math.huge
                        for _, nb in ipairs(neighbourOffsets) do
                            local qk = cellKey(c[1] + nb[1], c[2] + nb[2])
                            if closed[qk] and qk ~= pk then
                                local qc = sq[qk]
                                local ng = g[qk] + dist3(qc[3], c[3])
                                if ng < bestG and not isAvoided(state, c[3], qc[3])
                                    and isJoined(qc[1], qc[2], stepLookup[-nb[1] * 3 - nb[2]], state.top, budget, now) then
                                    bestKey, bestG = qk, ng
                                end
                            end
                        end
                        if bestKey then
                            g[k] = bestG
                            heapPush(heap, bestG + dist3(c[3], to), k, bestKey, bestG)
                        else
                            g[k] = nil
                        end
                    end
                end

                if ok then
                    closed[k] = true
                    state.parent[k], g[k] = pk or false, gk
                    state.looked += 1
                    done += 1

                    if goal[k] and gk + goal[k] < state.best then
                        state.best, state.bestK = gk + goal[k], k
                    end

                    local cz = c[3][3] - heightAboveGround
                    for _, nb in ipairs(neighbourOffsets) do
                        local nx, ny = c[1] + nb[1], c[2] + nb[2]
                        local nk = cellKey(nx, ny)
                        if not closed[nk] then
                            local gz = groundHeight(nx, ny, state.top, budget, now)
                            if gz and math.abs(gz - cz) <= maxStepClimb then
                                local pt = cellPoint(nx, ny, gz)
                                if not isAvoided(state, pt, c[3]) then
                                    local ng = gk + dist3(c[3], pt)
                                    if not g[nk] or ng < g[nk] then
                                        g[nk], sq[nk] = ng, { nx, ny, pt }
                                        heapPush(heap, ng + dist3(pt, to), nk, k, ng)
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        if not state.bestK then return false end

        state.path = {}
        local cursor = state.bestK
        while cursor do
            table.insert(state.path, 1, sq[cursor][3])
            cursor = state.parent[cursor]
        end
        state.stage = 'pull'
    end

    local path, m = state.path, #state.path
    if budget.left < 2 * math.ceil(math.log(m + 1, 2)) + edgeBisectSteps then return nil end

    local lo, hi = 1, m
    while lo < hi do
        local mid = (lo + hi + 1) // 2
        if sees(from, path[mid], nil, budget) then lo = mid else hi = mid - 1 end
    end
    local a = lo

    lo, hi = a, m
    while lo < hi do
        local mid = (lo + hi) // 2
        if sees(to, path[mid], state.own, budget) then hi = mid else lo = mid + 1 end
    end
    local b = lo

    if b == a then
        return { pts = { path[a], to }, flat = true }
    end

    local corner2 = edgeOf(to, path[b], path[b - 1], state.own, budget) or path[b]
    local pts = {}
    for i = a, b - 1 do
        pts[#pts + 1] = path[i]
    end
    pts[#pts + 1] = corner2
    pts[#pts + 1] = to

    return { pts = mergeCorners(pts), flat = true }
end

return ways

