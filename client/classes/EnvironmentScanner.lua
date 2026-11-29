--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local acoustics = require 'client.modules.acoustics'
local ways = require 'client.modules.ways'
local envData = lib.load('data.environment')
local voiceData = lib.load('data.voice')

local doorRecheckMs = 500
local roundSteps = { 0.3, 1.0, 3.0 }
local stillDist = 0.15
local closeRaysBudget = 48
local searchRaysBudget = 64
local searchSquaresLimit = 120
local searchResetDist = 3.0
local keepMoveDist = 5.0
local sharpTurnDeg = 120
local secondWayApart = 4.0
local secondBendMinDeg = 30
local sameSideDeg = 30
local perDbWeight = 1.5
local quietLevelDb = -45

local openVehicleClasses = { [8] = true, [13] = true, [14] = true, [21] = true }

local hasInteriorRooms = GetInteriorPortalCount ~= nil
    and GetInteriorRoomCount ~= nil
    and GetInteriorRoomIndexByHash ~= nil
    and GetInteriorPortalCornerPosition ~= nil

local startShapeTest = StartExpensiveSynchronousShapeTestLosProbe or StartShapeTestLosProbe

---@param from number[]
---@param to number[]
---@param flags integer
---@param ignore? integer
---@return boolean answered
---@return boolean hit
---@return vector3? pos
---@return integer? entity
local function rayProbe(from, to, flags, ignore)
    local targetIgnore = (ignore and ignore ~= 0) and ignore or cache.ped
    local handle = startShapeTest(from[1], from[2], from[3], to[1], to[2], to[3], flags, targetIgnore, 7)
    if not handle or handle == 0 then return false, false, nil end

    local status, hit, pos, _, ent = GetShapeTestResult(handle)
    if status ~= 2 then return false, false, nil end
    return true, hit == 1 or hit == true, pos, ent
end

ways.setProbe(rayProbe)

---@param answered boolean
---@param hit boolean
---@param ent? integer
---@param own? integer
---@return boolean
local function clearRay(answered, hit, ent, own)
    return answered and (not hit or (own ~= nil and own ~= 0 and ent == own))
end

---@param a number[]
---@param b number[]
---@param metres number
---@return boolean
local function isFar(a, b, metres)
    local dx, dy, dz = a[1] - b[1], a[2] - b[2], a[3] - b[3]
    return dx * dx + dy * dy + dz * dz > metres * metres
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
---@param metres number
---@return boolean
local function isFlatFar(a, b, metres)
    local dx, dy = a[1] - b[1], a[2] - b[2]
    return dx * dx + dy * dy > metres * metres
end

---@param veh integer
---@return boolean
local function isCabinClosed(veh)
    if veh == 0 or openVehicleClasses[GetVehicleClass(veh)] then return false end
    if not DoesVehicleHaveRoof(veh) then return false end
    if IsVehicleAConvertible(veh, false) and GetConvertibleRoofState(veh) ~= 0 then return false end

    for w = 0, 1 do
        if not IsVehicleWindowIntact(veh, w) then return false end
    end

    for d = 0, 3 do
        if GetVehicleDoorAngleRatio(veh, d) > 0.1 then return false end
    end

    return true
end

---@class EnvironmentScanner : OxClass
---@field private currentInterior integer
---@field private interiors table<integer, table | false>
---@field private doors table<table, { open: boolean, at: integer }>
---@field private probes table<string, any>
---@field private rounds table<string, table>
---@field private via table<string, table>
---@field private sides table<string, table>
---@field private closeRays { left: integer }
local EnvironmentScanner = lib.class('EnvironmentScanner')

function EnvironmentScanner:constructor()
    self.private.currentInterior = 0
    self.private.interiors = {}
    self.private.doors = {}
    self.private.probes = {}
    self.private.rounds = {}
    self.private.via = {}
    self.private.sides = {}
    self.private.closeRays = { left = closeRaysBudget }
end

---@param interiorId integer
---@return table?
function EnvironmentScanner:readInterior(interiorId)
    local cached = self.private.interiors[interiorId]
    if cached ~= nil then return cached or nil end
    if not hasInteriorRooms then
        self.private.interiors[interiorId] = false
        return nil
    end

    local ok, built = pcall(function()
        local px, py, pz = GetInteriorPosition(interiorId)
        local qx, qy, qz, qw = GetInteriorRotation(interiorId)
        local interior = {
            pos = { px, py, pz },
            rot = { qx, qy, qz, qw },
            conv = nil,
            rooms = {},
            portals = {},
        }

        for r = 0, GetInteriorRoomCount(interiorId) - 1 do
            local a, b, c, d, e, f = GetInteriorRoomExtents(interiorId, r)
            interior.rooms[r] = {
                box = {
                    math.min(a, d), math.min(b, e), math.min(c, f),
                    math.max(a, d), math.max(b, e), math.max(c, f),
                },
            }
        end

        for p = 0, GetInteriorPortalCount(interiorId) - 1 do
            local from, to = GetInteriorPortalRoomFrom(interiorId, p), GetInteriorPortalRoomTo(interiorId, p)
            local sx, sy, sz, lowest = 0.0, 0.0, 0.0, math.huge

            for corner = 0, 3 do
                local x, y, z = GetInteriorPortalCornerPosition(interiorId, p, corner)
                sx += x
                sy += y
                sz += z
                if z < lowest then lowest = z end
            end

            local kind
            if (GetInteriorPortalFlag(interiorId, p) & 4) ~= 0 then
                kind = 'mirror'
            else
                local room = interior.rooms[from ~= 0 and from or to]
                local floor = room and room.box[3] or lowest
                if lowest - floor > 0.6 then
                    kind = 'window'
                elseif GetInteriorPortalEntityCount(interiorId, p) > 0 then
                    kind = 'door'
                else
                    kind = 'doorway'
                end
            end

            local doorList = {}
            if kind == 'door' then
                for e = 0, GetInteriorPortalEntityCount(interiorId, p) - 1 do
                    doorList[#doorList + 1] = {
                        hash = GetInteriorPortalEntityArchetype(interiorId, p, e),
                        pos = { GetInteriorPortalEntityPosition(interiorId, p, e) },
                    }
                end
            end

            interior.portals[#interior.portals + 1] = {
                index = p,
                from = from,
                to = to,
                kind = kind,
                center = { sx / 4, sy / 4, sz / 4 },
                doors = doorList,
            }
        end

        return interior
    end)

    if not ok then
        lib.print.warn(('could not read interior %s: %s'):format(tostring(interiorId), tostring(built)))
    end

    self.private.interiors[interiorId] = ok and built or false
    return self.private.interiors[interiorId] or nil
end

---@param portal table
---@return boolean
function EnvironmentScanner:isDoorOpen(portal)
    if not portal.doors or #portal.doors == 0 or not portal.interior or not portal.interior.conv then
        return false
    end

    local now = GetGameTimer()
    local cached = self.private.doors[portal]
    if cached and now - cached.at < doorRecheckMs then
        return cached.open
    end

    local open = false
    for _, d in ipairs(portal.doors) do
        local w = acoustics.toWorld(portal.interior, d.pos, portal.interior.conv)
        local ok, _, ratio = pcall(GetStateOfClosestDoorOfType, d.hash, w[1], w[2], w[3])
        if ok and type(ratio) == 'number' and math.abs(ratio) > 0.08 then
            open = true
            break
        end
    end

    self.private.doors[portal] = { open = open, at = now }
    return open
end

---@param ped integer
---@param pos number[]
---@return table
function EnvironmentScanner:describePed(ped, pos)
    local intId, roomId = 0, 0
    if envData.rooms ~= false and hasInteriorRooms and ped ~= 0 then
        intId = GetInteriorFromEntity(ped)
        if intId ~= 0 then
            local key = GetRoomKeyFromEntity(ped)
            roomId = key ~= 0 and GetInteriorRoomIndexByHash(intId, key) or -1
            if roomId <= 0 then
                intId, roomId = 0, 0
            end
        end
    end

    local veh = ped ~= 0 and GetVehiclePedIsIn(ped, false) or 0
    return {
        int = intId,
        room = roomId,
        pos = pos,
        veh = veh,
        cabin = envData.cars ~= false and veh ~= 0 and isCabinClosed(veh) or false,
        water = envData.water ~= false and ped ~= 0 and IsPedSwimmingUnderWater(ped) or false,
    }
end

---@param described table
function EnvironmentScanner:calibrateIfNeeded(described)
    if described.int == 0 then return end
    local interior = self:readInterior(described.int)
    if interior and interior.conv == nil then
        interior.conv = acoustics.calibrate(interior, described.room, described.pos)
        if interior.conv then
            for _, p in ipairs(interior.portals) do
                p.interior = interior
            end
        end
    end
end

---@param from number[]
---@param to number[]
---@param hitAt vector3
---@param own? integer
---@return number[] | false | nil
function EnvironmentScanner:findCloseWayRound(from, to, hitAt, own)
    local dx, dy, dz = to[1] - from[1], to[2] - from[2], to[3] - from[3]
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d < 0.01 then return false end

    local ux, uy, uz = dx / d, dy / d, dz / d
    local flat = math.sqrt(ux * ux + uy * uy)
    local sx, sy = 1.0, 0.0
    if flat > 0.01 then sx, sy = -uy / flat, ux / flat end

    local bx, by, bz = hitAt.x - ux * 0.25, hitAt.y - uy * 0.25, hitAt.z - uz * 0.25
    local closeRays = self.private.closeRays

    local function probeCandidate(side, step)
        if side == 1 then return { bx + sx * step, by + sy * step, bz } end
        if side == 2 then return { bx - sx * step, by - sy * step, bz } end
        return { bx, by, bz + step }
    end

    local function reaches(w)
        if closeRays.left < 2 then return nil end
        closeRays.left -= 1
        local a1, h1, _, e1 = rayProbe(from, w, 1 + 16, own)
        if not clearRay(a1, h1, e1, own) then return false end

        closeRays.left -= 1
        local a2, h2, _, e2 = rayProbe(w, to, 1 + 16, own)
        return clearRay(a2, h2, e2, own) and true or false
    end

    for _, step in ipairs(roundSteps) do
        for side = 1, 3 do
            local candidate = probeCandidate(side, step)
            local got = reaches(candidate)
            if got == nil then return nil end
            if got then return candidate end
        end
    end

    return false
end

---@param id string
---@param from number[]
---@param to number[]
---@param own? integer
---@param range number
---@param pass table
---@return boolean | table
function EnvironmentScanner:solveLineOfSight(id, from, to, own, range, pass)
    local answered, hit, pos, ent = rayProbe(from, to, 1 + 16, own)
    if not answered then return self.private.probes[id] or false end

    if clearRay(answered, hit, ent, own) then
        self.private.probes[id] = false
        local r = self.private.rounds[id]
        if r then
            r.way, r.settled, r.way2, r.settled2, r.none2, r.prev = nil, false, nil, false, nil, nil
        end
        return false
    end

    local r = self.private.rounds[id]
    if not r then
        r = {}
        self.private.rounds[id] = r
    end

    local function answer(val, settled)
        r.last, r.lastFrom, r.lastTo, r.settled = val, from, to, settled
        self.private.probes[id] = val
        return val
    end

    local function lastHere()
        return ways.moved(r.last, r.lastFrom, from, to)
    end

    if r.settled and r.last ~= nil and not isFar(r.lastFrom, from, stillDist) and not isFar(r.lastTo, to, stillDist) then
        self.private.probes[id] = r.last
        return r.last
    end

    local sharp
    local closeRays = self.private.closeRays
    if r.way and not r.way.close and not isFar(r.wayTo, to, stillDist) and not isFar(r.wayFrom, from, keepMoveDist) then
        local followed = ways.follow(r.way, from, to, own, closeRays)
        if followed == nil then return answer(lastHere() or true, false) end
        if followed then
            if (followed.turns[1] or 0) <= sharpTurnDeg then return answer(followed, true) end
            sharp = followed
        end
    end

    if r.way then r.prev = { way = r.way, to = r.wayTo } end
    r.way = nil

    local closePt = pos and self:findCloseWayRound(from, to, pos, own) or false
    if closePt == nil and pos then return answer(sharp or lastHere() or true, false) end
    if closePt then
        r.way, r.wayTo, r.wayFrom = { pts = { closePt, to }, close = true }, to, from
        local followed = ways.follow(r.way, from, to, own, closeRays)
        if followed then return answer(followed, true) end
        r.way = nil
    end

    if r.search and (isFar(r.search.from, from, searchResetDist) or isFar(r.search.to, to, stillDist)) then
        r.search = nil
    end

    if not pass.searched then
        pass.searched = true
        r.search = r.search or ways.start(from, to, own, range)
        local found = ways.step(r.search, pass.search, searchSquaresLimit)
        if found ~= nil then
            r.search = nil
            if not found then return answer(true, true) end
            r.way, r.wayTo, r.wayFrom = found, to, from
            local followed = ways.follow(found, from, to, own, pass.search)
            if followed then return answer(followed, true) end
            if followed == false then r.way = nil end
        end
    end

    return answer(sharp or lastHere() or true, false)
end

---@return table?
function EnvironmentScanner:solveSecondWay(id, from, to, own, range, pass, first)
    local r = self.private.rounds[id]
    if not r then return nil end

    local c1 = first.at
    local bend = 0
    for _, t in ipairs(first.turns or {}) do bend += t end
    if not c1 or bend < secondBendMinDeg then
        r.way2, r.none2, r.last2, r.settled2 = nil, nil, nil, false
        return nil
    end

    if r.settled2 and not isFar(r.last2From, from, stillDist) and not isFar(r.last2To, to, stillDist) then
        return r.last2
    end

    local function answer2(f, settled)
        r.last2, r.last2From, r.last2To, r.settled2 = f, from, to, settled
        return f
    end

    local function last2Here()
        local f = ways.moved(r.last2, r.last2From, from, to)
        if type(f) ~= 'table' or not f.at then return nil end
        if (f.found and isFar(f.found, from, 2 * keepMoveDist)) or not isFlatFar(f.at, c1, secondWayApart) then return nil end
        return f
    end

    local closeRays = self.private.closeRays
    if r.way2 and not isFar(r.way2To, to, stillDist) and not isFar(r.way2From, from, keepMoveDist) then
        local f = ways.follow(r.way2, from, to, own, closeRays)
        if f == nil then return answer2(last2Here(), false) end
        if f and f.at and isFlatFar(f.at, c1, secondWayApart) then return answer2(f, true) end
    end
    r.way2 = nil

    local prev = r.prev
    r.prev = nil
    if prev and not isFar(prev.to, to, stillDist) then
        local f = ways.follow(prev.way, from, to, own, closeRays)
        if f and f.at and isFlatFar(f.at, c1, secondWayApart) then
            r.way2, r.way2To, r.way2From = prev.way, to, from
            return answer2(f, true)
        end
    end

    local none = r.none2
    if none and not isFar(none.from, from, keepMoveDist) and not isFar(none.to, to, stillDist) and not isFlatFar(none.c1, c1, secondWayApart) then
        return answer2(nil, true)
    end

    if not isFlatFar(c1, to, secondWayApart) then return answer2(nil, true) end

    local search = r.search2
    if search and (isFar(search.from, from, searchResetDist) or isFar(search.to, to, stillDist) or isFlatFar(search.avoid[1], c1, secondWayApart)) then
        search = nil
    end
    r.search2 = search

    if pass.searched then return answer2(last2Here(), false) end
    pass.searched = true

    search = search or ways.start(from, to, own, range, { { c1[1], c1[2], secondWayApart } })
    r.search2 = search

    local found = ways.step(search, pass.search, searchSquaresLimit)
    if found == nil then return answer2(last2Here(), false) end
    r.search2 = nil

    if not found then
        r.none2 = { from = from, to = to, c1 = c1 }
        return answer2(nil, true)
    end

    r.way2, r.way2To, r.way2From = found, to, from
    local f = ways.follow(found, from, to, own, pass.search)
    if f and f.at and isFlatFar(f.at, c1, secondWayApart) then return answer2(f, true) end

    r.way2 = nil
    return answer2(nil, true)
end

function EnvironmentScanner:stabilizeMusicSides(id, a, head, ear, slope)
    local k = self.private.sides[id]
    local A, B = a.at, a.at2
    local quiet = false

    local function apart(x, y)
        x, y = x or head, y or head
        local a1 = math.atan(x[2] - ear[2], x[1] - ear[1])
        local a2 = math.atan(y[2] - ear[2], y[1] - ear[1])
        return math.deg(math.abs(((a2 - a1 + math.pi) % (2 * math.pi)) - math.pi))
    end

    local straight = dist3(head, ear)
    local function level(g, p) return (g or 0) - slope * (p or straight) end
    local lA, lB = level(a.g, a.p), B and level(a.g2, a.p2) or nil

    if k then
        local P1, P2 = k.at, k.at2
        local function cost(x, lx, P, lP, free)
            if free then return 0 end
            return apart(x, P) + perDbWeight * math.abs(lx - lP)
        end

        if A and B then
            local stay = cost(A, lA, P1, k.l1, k.quiet) + cost(B, lB, P2, k.l2, not P2)
            local cross = cost(B, lB, P1, k.l1, k.quiet) + cost(A, lA, P2, k.l2, not P2)
            if cross + 5 < stay then
                a.g, a.f, a.at, a.p, a.g2, a.f2, a.at2, a.p2 = a.g2, a.f2, a.at2, a.p2, a.g, a.f, a.at, a.p
            end
        elseif A and P2 and apart(A, P2) < sameSideDeg and (k.quiet or cost(A, lA, P2, k.l2) < cost(A, lA, P1, k.l1)) then
            a.g2, a.f2, a.at2, a.p2 = a.g, a.f, a.at, a.p
            a.g, a.f, a.at, a.p = quietLevelDb, k.f, P1, k.p
            quiet = true
        end
    end

    self.private.sides[id] = {
        at = a.at,
        p = a.p,
        f = a.f,
        at2 = a.at2,
        quiet = quiet,
        l1 = level(a.g, a.p),
        l2 = a.at2 and level(a.g2, a.p2) or nil,
    }
    return a
end

---@param me { ped: integer, head: number[] }
---@param speakers table<string, table>
---@param heard? table<string, any>
---@return { rv?: string, v: table<string, AcousticResult> }
function EnvironmentScanner:update(me, speakers, heard)
    heard = heard or speakers
    local listenerDesc = self:describePed(me.ped, me.head)
    self:calibrateIfNeeded(listenerDesc)
    self.private.currentInterior = listenerDesc.int

    local out = { rv = nil, v = {} }
    if envData.echo ~= false and not listenerDesc.water then
        out.rv = acoustics.reverbFor(self.private.interiors[listenerDesc.int] or nil, listenerDesc.room)
    end

    local pass = {}
    self.private.closeRays.left = closeRaysBudget
    local outside = { searched = false, search = { left = searchRaysBudget } }
    local indoors = { searched = true }

    local doorCheck = function(portal)
        return self:isDoorOpen(portal)
    end

    for id, s in pairs(speakers) do
        local speakerDesc = self:describePed(s.ped, s.head)
        speakerDesc.loud = s.loud == true
        self:calibrateIfNeeded(speakerDesc)

        local mapped = (listenerDesc.int ~= 0 or speakerDesc.int ~= 0)
            and (listenerDesc.int == 0 or self.private.interiors[listenerDesc.int])
            and (speakerDesc.int == 0 or self.private.interiors[speakerDesc.int])

        local isBlocked = false
        if envData.walls ~= false and not mapped then
            local open = listenerDesc.int == 0 and speakerDesc.int == 0
            isBlocked = self:solveLineOfSight(id, me.head, s.head, s.ped, s.range, open and outside or indoors)
            if s.mu and open and type(isBlocked) == 'table' then
                isBlocked.second = self:solveSecondWay(id, me.head, s.head, s.ped, s.range, outside, isBlocked)
            end
        end

        local ints = {}
        if listenerDesc.int ~= 0 then ints[listenerDesc.int] = self.private.interiors[listenerDesc.int] or nil end
        if speakerDesc.int ~= 0 then ints[speakerDesc.int] = self.private.interiors[speakerDesc.int] or nil end

        local slope = acoustics.slope(s.range, voiceData.fullVolumeWithin)
        local result = acoustics.voice(listenerDesc, speakerDesc, ints, doorCheck, isBlocked, slope, self.private.via[id], pass)
        if s.mu then
            result = self:stabilizeMusicSides(id, result, s.head, me.head, slope)
        end

        out.v[id] = result
        self.private.via[id] = result.via
    end

    for id in pairs(self.private.probes) do if not heard[id] then self.private.probes[id] = nil end end
    for id in pairs(self.private.rounds) do if not heard[id] then self.private.rounds[id] = nil end end
    for id in pairs(self.private.sides) do if not heard[id] then self.private.sides[id] = nil end end
    for id in pairs(self.private.via) do if not heard[id] then self.private.via[id] = nil end end

    return out
end

---@param me { ped: integer, head: number[] }
function EnvironmentScanner:locate(me)
    local desc = self:describePed(me.ped, me.head)
    self:calibrateIfNeeded(desc)
    self.private.currentInterior = desc.int
end

---@return table[]?
function EnvironmentScanner:getOpeningsHere()
    local interior = self.private.currentInterior ~= 0 and self.private.interiors[self.private.currentInterior] or nil
    if not interior or not interior.conv then return nil end

    local out = {}
    for _, portal in ipairs(interior.portals) do
        local open = nil
        if portal.kind == 'door' then
            open = self:isDoorOpen(portal) == true
        end
        out[#out + 1] = {
            kind = portal.kind,
            at = acoustics.toWorld(interior, portal.center, interior.conv),
            open = open,
            to = portal.to,
            from = portal.from,
        }
    end

    return out
end

return EnvironmentScanner

