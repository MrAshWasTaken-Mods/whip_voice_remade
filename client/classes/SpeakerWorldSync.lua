--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local speakerData = lib.load('data.speaker')

local defaultModel = speakerData.model or 'ba_prop_battle_club_speaker_small'
local drawDistance = math.max(10.0, math.min(500.0, tonumber(speakerData.drawDistance) or 300.0))
local maxRange = math.max(5, math.min(300, math.floor(tonumber(speakerData.maxRange) or 100)))
local allowedLinks = speakerData.links or { 'https://r2.fivemanage.com/' }

---@param obj? integer
local function deletePropObject(obj)
    if obj and DoesEntityExist(obj) then
        exports.ox_target:removeLocalEntity(obj)
        DeleteEntity(obj)
    end
end

---@param view SpeakerView
---@return string
local function locationKeyFor(view)
    if view.net then
        return ('car:%d:%.2f:%.2f:%.2f:%.1f'):format(
            view.net,
            view.offset[1], view.offset[2], view.offset[3],
            tonumber(view.carRot and view.carRot[3]) or 0.0
        )
    end
    return ('ground:%.2f:%.2f:%.2f:%.1f'):format(
        view.coords[1], view.coords[2], view.coords[3],
        tonumber(view.rot and view.rot[3]) or 0.0
    )
end

---@class SpeakerWorldSync : OxClass
---@field private bridge QboxClientBridge
---@field private views table<integer, SpeakerView>
---@field private props table<integer, { obj: integer, key: string, net?: integer }>
---@field private syncInterval? integer
local SpeakerWorldSync = lib.class('SpeakerWorldSync')

---@param bridge QboxClientBridge
function SpeakerWorldSync:constructor(bridge)
    self.private.bridge = bridge
    self.private.views = {}
    self.private.props = {}

    RegisterNetEvent('whip_voice:client:speakers', function(views)
        self:applyViews(views)
    end)

    self.private.syncInterval = SetInterval(function()
        if next(self.private.views) ~= nil then
            self:syncProps()
        end
    end, 2000)

    bridge:onLoaded(function()
        local views = lib.callback.await('whip_voice:speakers', false)
        if type(views) == 'table' then
            self:applyViews(views)
        end
    end)

    bridge:onLogout(function()
        self:clearAll()
    end)

    AddEventHandler('onResourceStop', function(res)
        if res ~= cache.resource then return end
        if self.private.syncInterval then
            ClearInterval(self.private.syncInterval)
            self.private.syncInterval = nil
        end
        self:clearAll()
    end)
end

function SpeakerWorldSync:clearAll()
    for id, prop in pairs(self.private.props) do
        deletePropObject(prop.obj)
        self.private.props[id] = nil
    end
    table.wipe(self.private.views)
end

---@param id integer
---@param action string
---@param value? string
local function sendSpeakerAction(id, action, value)
    TriggerServerEvent('whip_voice:server:speaker', id, action, value or '')
end

---@param id integer
function SpeakerWorldSync:openMenu(id)
    local cur = self.private.views[id]
    if not cur then
        self.private.bridge:notifyLocale('speaker_gone', 'error')
        return
    end

    lib.registerContext({
        id = 'whip_voice_speaker_' .. id,
        title = cur.playing and locale('speaker_title_playing', cur.song or 'Playing') or locale('speaker_title'),
        options = {
            {
                title = cur.song and locale('speaker_menu_song_current', cur.song) or locale('speaker_menu_song'),
                icon = 'music',
                description = locale('speaker_menu_song_desc'),
                onSelect = function()
                    local input = lib.inputDialog(locale('speaker_dialog_song_title'), {
                        {
                            type = 'input',
                            label = locale('speaker_dialog_song_label'),
                            placeholder = tostring(allowedLinks[1]) .. '.../song.mp3',
                            required = true,
                        },
                    })
                    if input and input[1] then
                        local text = tostring(input[1]):match('^%s*(.-)%s*$')
                        if text ~= '' then
                            sendSpeakerAction(id, 'link', text)
                        end
                    end
                end,
            },
            {
                title = cur.playing and locale('speaker_menu_stop') or locale('speaker_menu_play'),
                icon = cur.playing and 'stop' or 'play',
                onSelect = function()
                    local latest = self.private.views[id]
                    if not latest then
                        self.private.bridge:notifyLocale('speaker_gone', 'error')
                        return
                    end
                    if not latest.playing and not latest.song then
                        self.private.bridge:notifyLocale('speaker_need_song', 'error')
                        return
                    end
                    sendSpeakerAction(id, latest.playing and 'stop' or 'play')
                end,
            },
            {
                title = locale('speaker_menu_volume', cur.volume or 100),
                icon = 'volume-high',
                onSelect = function()
                    local input = lib.inputDialog(locale('speaker_dialog_volume_title'), {
                        {
                            type = 'slider',
                            label = locale('speaker_dialog_volume_label'),
                            default = cur.volume or 100,
                            min = 0,
                            max = 200,
                            step = 5,
                        },
                    })
                    if input and input[1] then
                        sendSpeakerAction(id, 'volume', tostring(input[1]))
                    end
                end,
            },
            {
                title = locale('speaker_menu_range', cur.range or 30),
                icon = 'tower-broadcast',
                onSelect = function()
                    local input = lib.inputDialog(locale('speaker_dialog_range_title'), {
                        {
                            type = 'slider',
                            label = locale('speaker_dialog_range_label'),
                            default = cur.range or 30,
                            min = 5,
                            max = maxRange,
                            step = 5,
                        },
                    })
                    if input and input[1] then
                        sendSpeakerAction(id, 'range', tostring(input[1]))
                    end
                end,
            },
            {
                title = locale('speaker_menu_pickup'),
                icon = 'hand',
                onSelect = function()
                    sendSpeakerAction(id, 'pickup')
                end,
            },
        },
    })

    lib.showContext('whip_voice_speaker_' .. id)
end

---@param id integer
---@param view SpeakerView
function SpeakerWorldSync:spawnProp(id, view)
    local hash = joaat(view.model or defaultModel)
    if not lib.requestModel(hash, 3000) then return end

    if not self.private.views[id] then
        SetModelAsNoLongerNeeded(hash)
        return
    end

    local obj
    if view.net then
        if not NetworkDoesNetworkIdExist(view.net) then
            SetModelAsNoLongerNeeded(hash)
            return
        end
        local veh = NetworkGetEntityFromNetworkId(view.net)
        if veh == 0 or not DoesEntityExist(veh) then
            SetModelAsNoLongerNeeded(hash)
            return
        end

        local vc = GetEntityCoords(veh)
        obj = CreateObjectNoOffset(hash, vc.x, vc.y, vc.z, false, false, false)
        if obj ~= 0 and DoesEntityExist(obj) then
            SetEntityCollision(obj, false, false)
            AttachEntityToEntity(
                obj, veh, 0,
                view.offset[1] + 0.0, view.offset[2] + 0.0, view.offset[3] + 0.0,
                (view.carRot and view.carRot[1] or 0.0) + 0.0,
                (view.carRot and view.carRot[2] or 0.0) + 0.0,
                (view.carRot and view.carRot[3] or 0.0) + 0.0,
                true, true, false, false, 2, true
            )
        end
    else
        obj = CreateObjectNoOffset(hash, view.coords[1] + 0.0, view.coords[2] + 0.0, view.coords[3] + 0.0, false, false, false)
        if obj ~= 0 and DoesEntityExist(obj) then
            SetEntityRotation(
                obj,
                (view.rot and view.rot[1] or 0.0) + 0.0,
                (view.rot and view.rot[2] or 0.0) + 0.0,
                (view.rot and view.rot[3] or 0.0) + 0.0,
                2, true
            )
            FreezeEntityPosition(obj, true)
        end
    end

    SetModelAsNoLongerNeeded(hash)
    if not obj or obj == 0 or not DoesEntityExist(obj) then return end

    SetEntityAsMissionEntity(obj, true, true)
    exports.ox_target:addLocalEntity(obj, {
        {
            name = 'whip_voice_speaker_' .. id,
            icon = 'fa-solid fa-volume-high',
            label = locale('speaker_target_label'),
            distance = 2.5,
            onSelect = function()
                self:openMenu(id)
            end,
        },
    })

    self.private.props[id] = { obj = obj, key = locationKeyFor(view), net = view.net }
end

function SpeakerWorldSync:syncProps()
    local myPos = GetEntityCoords(cache.ped)

    for id, prop in pairs(self.private.props) do
        local view = self.private.views[id]
        if not view or prop.key ~= locationKeyFor(view) or not DoesEntityExist(prop.obj) then
            deletePropObject(prop.obj)
            self.private.props[id] = nil
        elseif #(GetEntityCoords(prop.obj) - myPos) > drawDistance + 20.0 then
            deletePropObject(prop.obj)
            self.private.props[id] = nil
        end
    end

    for id, view in pairs(self.private.views) do
        if not self.private.props[id] then
            local targetPos
            if view.net and NetworkDoesNetworkIdExist(view.net) then
                local veh = NetworkGetEntityFromNetworkId(view.net)
                if veh ~= 0 and DoesEntityExist(veh) then
                    targetPos = GetEntityCoords(veh)
                end
            elseif view.coords then
                targetPos = vec3(view.coords[1], view.coords[2], view.coords[3])
            end

            if targetPos and #(targetPos - myPos) <= drawDistance then
                CreateThread(function()
                    self:spawnProp(id, view)
                end)
            end
        end
    end
end

---@param views unknown
function SpeakerWorldSync:applyViews(views)
    local nextViews = {}
    for _, v in ipairs(type(views) == 'table' and views or {}) do
        if type(v) == 'table' and v.id then
            nextViews[v.id] = v
        end
    end
    self.private.views = nextViews
    self:syncProps()
end

return SpeakerWorldSync

