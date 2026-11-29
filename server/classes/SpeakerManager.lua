--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local SpeakerEntity = require 'server.classes.SpeakerEntity'
local speakerData = lib.load('data.speaker')

local defaultModel = speakerData.model or 'ba_prop_battle_club_speaker_small'
local maxPerPlayer = math.max(1, math.floor(tonumber(speakerData.maxPerPlayer) or 3))
local maxPlaced = math.max(1, math.floor(tonumber(speakerData.maxPlaced) or 64))
local kvpActive = 'whip_voice_speakers'
local kvpPending = 'whip_voice_speakers_pending'
local interactReach = 3.5
local placeReach = 12.0
local carSlack = 5.0
local pendingExpireSec = 300
local carMissingDropMs = 10000

---@class SpeakerPendingPlacement
---@field slot integer
---@field uid any
---@field at integer
---@field citizenId string
---@field bucket integer

---@class SpeakerManager : OxClass
---@field private bridge QboxBridge
---@field private botManager VoiceBotManager
---@field private registry PlayerRegistry
---@field private speakers table<integer, SpeakerEntity>
---@field private pending table<integer, SpeakerPendingPlacement>
---@field private pendingReturns table<string, table[]>
---@field private nextId integer
---@field private carInterval? integer
---@field private restored boolean
local SpeakerManager = lib.class('SpeakerManager')

---@param bridge QboxBridge
---@param botManager VoiceBotManager
---@param registry PlayerRegistry
function SpeakerManager:constructor(bridge, botManager, registry)
    self.private.bridge = bridge
    self.private.botManager = botManager
    self.private.registry = registry
    self.private.speakers = {}
    self.private.pending = {}
    self.private.pendingReturns = {}
    self.private.nextId = 0
    self.private.carInterval = nil
    self.private.restored = false

    AddEventHandler('playerDropped', function()
        self.private.pending[source] = nil
    end)

    AddEventHandler('QBCore:Server:OnPlayerUnload', function(src)
        local target = tonumber(src) or source
        if target then
            self.private.pending[target] = nil
        end
    end)

    AddEventHandler('QBCore:Server:PlayerLoaded', function(player)
        local src = (type(player) == 'table' and player.PlayerData and player.PlayerData.source) or source
        local cid = (type(player) == 'table' and player.PlayerData and player.PlayerData.citizenid)
            or (src and self.private.bridge:getCitizenId(src))

        if src and cid then
            self:deliverPendingReturns(src, cid)
        end

        if src and self.private.bridge:validSource(src) then
            local bucket = GetPlayerRoutingBucket(src)
            TriggerClientEvent('whip_voice:client:speakers', src, self:getBucketViews(bucket))
        end
    end)

    AddEventHandler('onResourceStop', function(res)
        if res ~= cache.resource then return end
        if self.private.carInterval then
            ClearInterval(self.private.carInterval)
            self.private.carInterval = nil
        end
    end)
end

---@param citizenId string
---@return integer
function SpeakerManager:countByOwner(citizenId)
    local count = 0
    for _, spk in pairs(self.private.speakers) do
        if spk.owner == citizenId then
            count += 1
        end
    end
    return count
end

---@return integer
function SpeakerManager:totalCount()
    local count = 0
    for _ in pairs(self.private.speakers) do
        count += 1
    end
    return count
end

function SpeakerManager:saveActive()
    local list = {}
    for _, spk in pairs(self.private.speakers) do
        list[#list + 1] = spk:toSaveRecord()
    end
    SetResourceKvp(kvpActive, json.encode(list))
end

function SpeakerManager:savePendingReturns()
    SetResourceKvp(kvpPending, json.encode(self.private.pendingReturns))
end

---@param bucket integer
---@return SpeakerView[]
function SpeakerManager:getBucketViews(bucket)
    local out = {}
    for _, spk in pairs(self.private.speakers) do
        if spk.bucket == bucket then
            out[#out + 1] = spk:toView()
        end
    end
    return out
end

function SpeakerManager:broadcastBuckets()
    local byBucket = {}
    for _, rawSrc in ipairs(GetPlayers()) do
        local src = tonumber(rawSrc)
        if src and self.private.bridge:isLoaded(src) then
            local bucket = GetPlayerRoutingBucket(src)
            local views = byBucket[bucket]
            if not views then
                views = self:getBucketViews(bucket)
                byBucket[bucket] = views
            end
            TriggerClientEvent('whip_voice:client:speakers', src, views)
        end
    end
end

---@param itemOrEntity SpeakerEntity | table
---@return table
local function extractItemMetadata(itemOrEntity)
    if type(itemOrEntity.toItemMetadata) == 'function' then
        return itemOrEntity:toItemMetadata()
    end
    return {
        speakerLink = itemOrEntity.link,
        speakerVolume = itemOrEntity.volume,
        speakerRange = itemOrEntity.range,
    }
end

---@param spk SpeakerEntity | table
---@param coords table | vector3
---@return boolean
function SpeakerManager:dropOnGround(spk, coords)
    local vec = type(coords) == 'vector3' and coords or vec3(coords[1] + 0.0, coords[2] + 0.0, coords[3] + 0.0)
    local ok = self.private.bridge:createDrop('Speaker', {
        { 'speaker', 1, extractItemMetadata(spk) },
    }, vec)
    if not ok then
        lib.print.warn(('could not drop speaker %s as ground item'):format(tostring(spk.id)))
    end
    return ok
end

---@param spk SpeakerEntity
function SpeakerManager:silenceSpeaker(spk)
    spk.playing = false
    if spk.botKey then
        local key = spk.botKey
        spk.botKey = nil
        self.private.botManager:remove(key, 'removed')
    end
end

---@param spk SpeakerEntity
---@return boolean
---@return string?
function SpeakerManager:startPlayback(spk)
    if not spk.link then return false, locale('speaker_need_song') end

    if not spk.botKey then
        local key, err = self.private.botManager:createWorld(cache.resource, {
            name = 'Speaker',
            at = spk:buildPlaceSpec(),
            range = spk.range,
            bucket = spk.bucket,
            music = true,
        })
        if not key then return false, tostring(err) end

        if not self.private.speakers[spk.id] then
            self.private.botManager:remove(key, 'removed')
            return false, locale('speaker_gone')
        end
        spk.botKey = key
    end

    self.private.botManager:setWorldSound(spk.botKey, spk:buildSoundRecipe())

    local id, key = spk.id, spk.botKey
    local duration, playErr = self.private.botManager:say(spk.botKey, spk.link, function(_, reason)
        local current = self.private.speakers[id]
        if reason ~= 'cut' and current and current.botKey == key and current.playing then
            current.playing = false
            self:broadcastBuckets()
        end
    end, { loop = true, music = true, fadeIn = 600 })

    if not duration then return false, tostring(playErr) end
    spk.playing = true
    return true
end

---@param src integer
---@param player QboxPlayer
---@param slot integer
---@return boolean
function SpeakerManager:beginPlacement(src, player, slot)
    local citizenId = player and player.PlayerData and player.PlayerData.citizenid
    if not citizenId then return false end

    if self.private.registry:isDead(src) or self.private.bridge:isDead(src, player) then
        return false
    end

    if self:countByOwner(citizenId) >= maxPerPlayer then
        self.private.bridge:notifyLocale(src, 'speaker_limit_player', 'error', maxPerPlayer)
        return false
    end

    if self:totalCount() >= maxPlaced then
        self.private.bridge:notifyLocale(src, 'speaker_limit_server', 'error')
        return false
    end

    local item = self.private.bridge:getSlot(src, slot)
    if type(item) ~= 'table' or item.name ~= 'speaker' then
        return false
    end

    local md = type(item.metadata) == 'table' and item.metadata or {}
    self.private.pending[src] = {
        slot = slot,
        uid = md.uid,
        at = os.time(),
        citizenId = citizenId,
        bucket = GetPlayerRoutingBucket(src),
    }

    TriggerClientEvent('whip_voice:client:placeSpeaker', src, defaultModel)
    return false
end

---@param src integer
---@param x number
---@param y number
---@param z number
---@param rx number
---@param ry number
---@param rz number
---@param netId integer
---@param ox number
---@param oy number
---@param oz number
---@param orx number
---@param ory number
---@param orz number
---@return boolean
---@return string?
function SpeakerManager:completePlacement(src, x, y, z, rx, ry, rz, netId, ox, oy, oz, orx, ory, orz)
    local pending = self.private.pending[src]
    self.private.pending[src] = nil

    if not pending or os.time() - pending.at > pendingExpireSec then
        return false, locale('speaker_use_again')
    end

    local bucket = GetPlayerRoutingBucket(src)
    if bucket ~= pending.bucket then
        return false, locale('speaker_use_again')
    end

    local ped = GetPlayerPed(src)
    if ped == 0 then return false, locale('speaker_too_far_place') end

    local pedCoords = GetEntityCoords(ped)
    local spot = vec3(x, y, z)
    if #(pedCoords - spot) > placeReach then
        return false, locale('speaker_too_far_place')
    end

    local carBinding
    if netId > 0 then
        local veh = NetworkGetEntityFromNetworkId(netId)
        if veh == 0 or not DoesEntityExist(veh) or GetEntityType(veh) ~= 2 then
            return false, locale('speaker_car_gone')
        end
        if GetEntityRoutingBucket(veh) ~= bucket then
            return false, locale('speaker_car_bucket_mismatch')
        end
        if #(GetEntityCoords(veh) - pedCoords) > placeReach + carSlack then
            return false, locale('speaker_too_far_place')
        end
        if math.sqrt(ox * ox + oy * oy + oz * oz) > 6.0 then
            return false, locale('speaker_not_on_car')
        end
        carBinding = { net = netId, offset = { ox, oy, oz }, rot = { orx, ory, orz } }
    end

    if self:countByOwner(pending.citizenId) >= maxPerPlayer then
        return false, locale('speaker_limit_player', maxPerPlayer)
    end
    if self:totalCount() >= maxPlaced then
        return false, locale('speaker_limit_server')
    end

    local item = self.private.bridge:getSlot(src, pending.slot)
    if type(item) ~= 'table' or item.name ~= 'speaker' then
        return false, locale('speaker_item_moved')
    end

    local md = type(item.metadata) == 'table' and item.metadata or {}
    if pending.uid ~= nil and md.uid ~= pending.uid then
        return false, locale('speaker_item_moved')
    end

    if not self.private.bridge:removeItem(src, 'speaker', 1, nil, pending.slot) then
        return false, locale('speaker_take_failed')
    end

    self.private.nextId += 1
    local entity = SpeakerEntity:new(self.private.nextId, {
        model = defaultModel,
        coords = { x, y, z },
        rot = { rx, ry, rz },
        car = carBinding,
        lastAt = { x, y, z },
        link = md.speakerLink,
        volume = md.speakerVolume,
        range = md.speakerRange,
        owner = pending.citizenId,
        bucket = bucket,
    })

    self.private.speakers[entity.id] = entity
    self:saveActive()
    self:broadcastBuckets()

    if carBinding then
        self:ensureCarWatcher()
    end

    return true
end

---@param src integer
---@param spk SpeakerEntity
---@return boolean
function SpeakerManager:isPlayerNearSpeaker(src, spk)
    if GetPlayerRoutingBucket(src) ~= spk.bucket then return false end

    local at = spk:resolveWorldCoords()
    if not at then return false end

    local ped = GetPlayerPed(src)
    if ped == 0 then return false end

    return #(GetEntityCoords(ped) - at) <= interactReach + (spk.car and carSlack or 0.0)
end

---@param src integer
---@param spk SpeakerEntity
---@return boolean
function SpeakerManager:pickUp(src, spk)
    self:silenceSpeaker(spk)
    self.private.speakers[spk.id] = nil
    self:saveActive()
    self:broadcastBuckets()

    local ok, why = self.private.bridge:addItem(src, 'speaker', 1, spk:toItemMetadata())
    if not ok then
        self.private.speakers[spk.id] = spk
        self:saveActive()
        self:broadcastBuckets()
        self.private.bridge:notify(src, tostring(why or locale('speaker_inventory_full')), 'error')
        return false
    end

    return true
end

---@param src integer
---@param id integer
---@param action string
---@param value string
---@return boolean
---@return string?
function SpeakerManager:handleAction(src, id, action, value)
    local spk = self.private.speakers[id]
    if not spk then return false, locale('speaker_gone') end
    if not self:isPlayerNearSpeaker(src, spk) then return false, locale('speaker_too_far_interact') end

    if action == 'pickup' then
        return self:pickUp(src, spk)
    end

    if action == 'link' then
        local url = value:match('^%s*(.-)%s*$')
        local bad = SpeakerEntity.validateLink(url)
        if bad then
            self.private.bridge:notify(src, bad, 'error')
            return false, bad
        end

        spk.link = url
        self:saveActive()

        if spk.playing then
            CreateThread(function()
                local ok, err = self:startPlayback(spk)
                if not ok then
                    self.private.bridge:notifyLocale(src, 'speaker_play_failed', 'error', tostring(err))
                end
                self:broadcastBuckets()
            end)
        end

        self:broadcastBuckets()
        return true
    end

    if action == 'play' then
        if not spk.link then
            self.private.bridge:notifyLocale(src, 'speaker_need_song', 'error')
            return false, locale('speaker_need_song')
        end

        spk.playing = true
        self:broadcastBuckets()

        CreateThread(function()
            local ok, err = self:startPlayback(spk)
            if not ok then
                spk.playing = false
                self.private.bridge:notifyLocale(src, 'speaker_play_failed', 'error', tostring(err))
            end
            self:broadcastBuckets()
        end)

        return true
    end

    if action == 'stop' then
        if not spk.playing then return true end
        spk.playing = false
        self:broadcastBuckets()

        if spk.botKey then
            local key = spk.botKey
            CreateThread(function()
                self.private.botManager:stop(key, 1200)
            end)
        end
        return true
    end

    if action == 'volume' then
        local num = tonumber(value)
        if not num or num ~= num then return false, locale('speaker_volume_invalid') end
        spk:setVolume(num)
        if spk.botKey then
            self.private.botManager:setWorldSound(spk.botKey, spk:buildSoundRecipe())
        end
        self:saveActive()
        self:broadcastBuckets()
        return true
    end

    if action == 'range' then
        local num = tonumber(value)
        if not num or num ~= num then
            return false, locale('speaker_range_invalid', SpeakerEntity.rangeMin, SpeakerEntity.rangeMax)
        end
        spk:setRange(num)
        if spk.botKey then
            self.private.botManager:setWorldRange(spk.botKey, spk.range)
        end
        self:saveActive()
        self:broadcastBuckets()
        return true
    end

    return false, 'Unknown action'
end

function SpeakerManager:ensureCarWatcher()
    if self.private.carInterval then return end

    local missingSince = {}
    self.private.carInterval = SetInterval(function()
        local any, moved = false, false
        local now = GetGameTimer()

        for id, spk in pairs(self.private.speakers) do
            if spk.car then
                any = true
                local before = spk.lastAt
                if spk:resolveWorldCoords() then
                    missingSince[id] = nil
                    local cur = spk.lastAt
                    if not before or (before[1] - cur[1]) ^ 2 + (before[2] - cur[2]) ^ 2 > 25 then
                        moved = true
                    else
                        spk.lastAt = before
                    end
                else
                    missingSince[id] = missingSince[id] or now
                    if now - missingSince[id] >= carMissingDropMs then
                        missingSince[id] = nil
                        self:silenceSpeaker(spk)
                        self.private.speakers[id] = nil
                        self:saveActive()
                        self:broadcastBuckets()
                        self:dropOnGround(spk, spk.lastAt)
                    end
                end
            end
        end

        if moved then
            self:saveActive()
        end

        if not any and self.private.carInterval then
            ClearInterval(self.private.carInterval)
            self.private.carInterval = nil
        end
    end, 5000)
end

---@param src integer
---@param citizenId string
function SpeakerManager:deliverPendingReturns(src, citizenId)
    local list = citizenId and self.private.pendingReturns[citizenId]
    if not list or #list == 0 then return end

    self.private.pendingReturns[citizenId] = nil
    self:savePendingReturns()

    for _, item in ipairs(list) do
        local ok = self.private.bridge:addItem(src, 'speaker', 1, {
            speakerLink = item.link,
            speakerVolume = item.volume,
            speakerRange = item.range,
        })
        if not ok then
            local ped = GetPlayerPed(src)
            local coords = ped ~= 0 and GetEntityCoords(ped) or item.last
            if coords then
                self:dropOnGround(item, coords)
            end
        end
    end

    self.private.bridge:notifyLocale(src, 'speaker_returned_restart', 'info', #list)
end

function SpeakerManager:restoreSaved()
    if self.private.restored then return end
    self.private.restored = true

    local rawPend = GetResourceKvpString(kvpPending)
    local okP, pendList = pcall(json.decode, rawPend or '{}')
    if okP and type(pendList) == 'table' then
        self.private.pendingReturns = pendList
    end

    local raw = GetResourceKvpString(kvpActive)
    local ok, list = pcall(json.decode, raw or '[]')
    if not ok or type(list) ~= 'table' or #list == 0 then return end

    local left = {}
    for i, r in ipairs(list) do left[i] = r end

    local returned, queued, dropped = 0, 0, 0
    local onlineByCid = {}
    for src, info in pairs(self.private.bridge:getLoadedPlayers()) do
        if info.citizenid then
            onlineByCid[info.citizenid] = src
        end
    end

    for _, rec in ipairs(list) do
        table.remove(left, 1)
        SetResourceKvp(kvpActive, json.encode(left))

        if type(rec) == 'table' and type(rec.coords) == 'table' then
            local fallbackVol = math.max(0, math.min(200, math.floor(tonumber(rec.volume) or tonumber(speakerData.volume) or 100)))
            local fallbackRng = math.max(SpeakerEntity.rangeMin, math.min(SpeakerEntity.rangeMax,
                math.floor(tonumber(rec.range) or tonumber(speakerData.range) or 30)))

            local savedItem = {
                link = SpeakerEntity.validateLink(rec.link) == nil and rec.link or nil,
                volume = fallbackVol,
                range = fallbackRng,
                last = type(rec.last) == 'table' and rec.last or rec.coords,
            }

            local cid = type(rec.owner) == 'string' and rec.owner or nil
            local onlineSrc = cid and onlineByCid[cid]
            if onlineSrc and self.private.bridge:addItem(onlineSrc, 'speaker', 1, {
                speakerLink = savedItem.link,
                speakerVolume = savedItem.volume,
                speakerRange = savedItem.range,
            }) then
                returned += 1
            elseif cid then
                self.private.pendingReturns[cid] = self.private.pendingReturns[cid] or {}
                table.insert(self.private.pendingReturns[cid], savedItem)
                self:savePendingReturns()
                queued += 1
            else
                self:dropOnGround(savedItem, savedItem.last)
                dropped += 1
            end
        end
    end

    self:saveActive()
    if returned > 0 or queued > 0 or dropped > 0 then
        lib.print.info(('%d speaker(s) returned, %d queued for login, %d dropped on ground'):format(
            returned, queued, dropped
        ))
    end
end

---@param guard SecurityGuard
function SpeakerManager:registerEvents(guard)
    self:restoreSaved()

    guard:registerNetEvent('whip_voice:server:placeSpeaker', {
        rateLimit = 500,
        burst = 2,
        params = {
            { 'x', 'number', -20000, 20000 },
            { 'y', 'number', -20000, 20000 },
            { 'z', 'number', -500, 3000 },
            { 'rx', 'number', -360, 360 },
            { 'ry', 'number', -360, 360 },
            { 'rz', 'number', -360, 360 },
            { 'net', 'int', 0, 65535, 0 },
            { 'ox', 'number', -10, 10, 0 },
            { 'oy', 'number', -10, 10, 0 },
            { 'oz', 'number', -10, 10, 0 },
            { 'orx', 'number', -360, 360, 0 },
            { 'ory', 'number', -360, 360, 0 },
            { 'orz', 'number', -360, 360, 0 },
        },
    }, function(src, _, ...)
        self:completePlacement(src, ...)
    end)

    guard:registerNetEvent('whip_voice:server:speaker', {
        rateLimit = 250,
        burst = 4,
        params = {
            { 'id', 'id' },
            { 'what', 'enum', { 'link', 'play', 'stop', 'volume', 'range', 'pickup' } },
            { 'value', 'string', 255, '' },
        },
    }, function(src, _, id, action, value)
        self:handleAction(src, id, action, value)
    end)

    guard:registerCallback('whip_voice:speakers', {
        rateLimit = 500,
        burst = 4,
        whileDead = true,
    }, function(src)
        return self:getBucketViews(GetPlayerRoutingBucket(src))
    end)

    self:broadcastBuckets()
    if next(self.private.speakers) ~= nil then
        self:ensureCarWatcher()
    end
end

return SpeakerManager
