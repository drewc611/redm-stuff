local KVP = 'rs_access:settings'
local stored = GetResourceKvpString(KVP)
local decoded, value = pcall(json.decode, stored or 'null')
local settings = Cues.settings(decoded and value or nil, Config.Defaults, Config.Palettes)
local uiReady, menuOpen = false, false

local function send(message)
    if uiReady then SendNUIMessage(message) end
end

local function sendSettings()
    send({ type = 'settings', settings = settings, colors = Config.Palettes[settings.palette], cueMs = Config.CueSeconds * 1000 })
end

RegisterNUICallback('ready', function(_, cb)
    uiReady = true
    sendSettings()
    cb({})
end)

RegisterNUICallback('save', function(data, cb)
    settings = Cues.settings(data, Config.Defaults, Config.Palettes)
    SetResourceKvp(KVP, json.encode(settings))
    sendSettings()
    TriggerEvent('rs_access:changed', settings, Config.Palettes[settings.palette])
    cb({})
end)

RegisterNUICallback('close', function(_, cb)
    menuOpen = false
    SetNuiFocus(false, false)
    cb({})
end)

RegisterCommand(Config.Command, function()
    if menuOpen or not uiReady then return end
    menuOpen = true
    SetNuiFocus(true, true)
    send({ type = 'open' })
end, false)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and menuOpen then SetNuiFocus(false, false) end
end)

local function caption(text, speaker, ms)
    if not settings.captions or type(text) ~= 'string' or text == '' then return end
    send({
        type = 'caption', text = text:sub(1, 400), speaker = speaker and tostring(speaker):sub(1, 60) or nil,
        ms = tonumber(ms) or Cues.captionMs(text),
    })
end

exports('Caption', caption)
exports('GetSettings', function() return settings end)
exports('GetColor', function(name) return Config.Palettes[settings.palette][name] end)
RegisterNetEvent('rs_access:caption', caption)

local function cue(kind, label, from, listener)
    local d = from - listener
    local sector, where = Cues.direction(d.x, d.y, GetGameplayCamRot(2).z)
    send({ type = 'cue', kind = kind, sector = sector, label = ('%s %s'):format(label, where) })
end

-- Lets another resource announce any sound at a position, for example a train whistle or a wolf howl.
exports('SoundCue', function(label, x, y, z)
    if not settings.gunfire then return end
    cue('sound', tostring(label):sub(1, 40), vector3(x, y, z), GetEntityCoords(PlayerPedId()))
end)

-- Peds near enough to hear, refreshed twice a second. The per-frame loop only touches this list.
local shooters = {}

CreateThread(function()
    while true do
        if settings.gunfire then
            local me = PlayerPedId()
            local here = GetEntityCoords(me)
            local list = {}
            local function consider(ped)
                if ped ~= me and DoesEntityExist(ped) and #(GetEntityCoords(ped) - here) <= Config.GunfireRange then
                    list[#list + 1] = ped
                end
            end
            if Config.IncludeNpcGunfire then
                for _, ped in ipairs(GetGamePool('CPed')) do consider(ped) end
            else
                for _, player in ipairs(GetActivePlayers()) do consider(GetPlayerPed(player)) end
            end
            shooters = list
        else
            shooters = {}
        end
        Wait(500)
    end
end)

CreateThread(function()
    local quietUntil = {}
    while true do
        if #shooters == 0 then
            quietUntil = {}
            Wait(250)
        else
            -- IsPedShooting is only true on the frames a shot is fired, so this has to run every frame.
            Wait(0)
            local now = GetGameTimer()
            for _, ped in ipairs(shooters) do
                if IsPedShooting(ped) and now >= (quietUntil[ped] or 0) then
                    quietUntil[ped] = now + 500
                    cue('gunfire', 'Gunfire', GetEntityCoords(ped), GetEntityCoords(PlayerPedId()))
                end
            end
        end
    end
end)

CreateThread(function()
    while true do
        if settings.voice then
            local here = GetEntityCoords(PlayerPedId())
            for _, player in ipairs(GetActivePlayers()) do
                if player ~= PlayerId() and MumbleIsPlayerTalking(player) then
                    local there = GetEntityCoords(GetPlayerPed(player))
                    if #(there - here) <= Config.VoiceRange then
                        local label = Config.ShowSpeakerId and ('Voice %d'):format(GetPlayerServerId(player)) or 'Voice'
                        cue('voice', label, there, here)
                    end
                end
            end
        end
        Wait(settings.voice and 300 or 1000)
    end
end)
