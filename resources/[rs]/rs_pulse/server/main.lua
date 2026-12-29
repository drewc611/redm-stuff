local late = {}
local firing, ownerFiring, windows = {}, {}, {}
local latest

local function log(fmt, ...) print(('[rs_pulse] ' .. fmt):format(...)) end

local function alert(kind, text, data)
    log('ALERT %s', text)
    TriggerEvent('rs_pulse:alert', kind, text, data)
    local url = GetConvar('rs_pulse_webhook', '')
    if url == '' then return end
    PerformHttpRequest(url, function(status)
        if status < 200 or status >= 300 then log('Discord webhook failed with status %s', status) end
    end, 'POST', json.encode({ content = text:sub(1, 1900), allowed_mentions = { parse = {} } }),
        { ['Content-Type'] = 'application/json' })
end

local function playerLabel(id)
    return ('%s (id %s)'):format(GetPlayerName(id) or 'left the server', id)
end

local function sample()
    local result = { owners = {}, models = {}, entities = 0, max_net_id = 0, players = 0 }
    local function scan(name, handles, skipPlayers)
        local n = 0
        for _, entity in ipairs(handles) do
            if DoesEntityExist(entity) and not (skipPlayers and IsPedAPlayer(entity)) then
                n = n + 1
                result.max_net_id = math.max(result.max_net_id, NetworkGetNetworkIdFromEntity(entity))
                local owner = NetworkGetFirstEntityOwner(entity)
                if owner and owner > 0 then result.owners[owner] = (result.owners[owner] or 0) + 1 end
                local model = GetEntityModel(entity)
                result.models[model] = (result.models[model] or 0) + 1
            end
        end
        result[name] = n
        result.entities = result.entities + n
    end
    scan('peds', GetAllPeds(), true)
    scan('vehicles', GetAllVehicles())
    scan('objects', GetAllObjects())

    local ping = 0
    for _, src in ipairs(GetPlayers()) do
        result.players = result.players + 1
        ping = ping + GetPlayerPing(src)
    end
    result.average_ping = result.players > 0 and ping / result.players or 0

    for key, value in pairs(Core.hitchStats(late, Config.HitchMs)) do result[key] = value end
    late = {}
    return result
end

local function check(result)
    for _, a in ipairs(Core.evaluate(result, Config.Limits, firing)) do
        alert(a.name, ('%s is %.0f (limit %.0f) with %d players and %d entities'):format(
            a.name, a.value, a.limit, result.players, result.entities), a)
    end
    if Config.EntitiesPerPlayer then
        for owner, count in pairs(result.owners) do
            if count >= Config.EntitiesPerPlayer and not ownerFiring[owner] then
                ownerFiring[owner] = true
                alert('owner', ('%s owns %d entities'):format(playerLabel(owner), count), { owner = owner, count = count })
            elseif count < Config.EntitiesPerPlayer * 0.9 then
                ownerFiring[owner] = nil
            end
        end
    end
end

CreateThread(function()
    while true do
        local before = GetGameTimer()
        Wait(Config.ProbeMs)
        late[#late + 1] = math.max(0, GetGameTimer() - before - Config.ProbeMs)
    end
end)

CreateThread(function()
    while true do
        Wait(Config.SampleSeconds * 1000)
        local ok, err = pcall(function()
            latest = sample()
            check(latest)
        end)
        if not ok then log('sample failed: %s', err) end
    end
end)

AddEventHandler('entityCreating', function(entity)
    if not DoesEntityExist(entity) then return end
    local owner = NetworkGetEntityOwner(entity)
    if not owner or owner <= 0 then return end -- created by the server
    local count, hitAlert = Core.countSpawn(windows, owner, GetGameTimer(), Config.Spawn)
    if hitAlert then
        alert('spawn_flood', ('%s created %d entities within %d seconds'):format(playerLabel(owner), count, Config.Spawn.WindowSeconds),
            { owner = owner, count = count })
    end
    if Config.Spawn.BlockAt and count > Config.Spawn.BlockAt then CancelEvent() end
end)

AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    windows[src], ownerFiring[src] = nil, nil
end)

local function reply(src, lines)
    if src == 0 then
        for _, line in ipairs(lines) do print(line) end
    else
        TriggerClientEvent('rs_pulse:print', src, lines)
    end
end

local function clear(owner)
    local removed = 0
    for _, handles in ipairs({ GetAllPeds(), GetAllVehicles(), GetAllObjects() }) do
        for _, entity in ipairs(handles) do
            local isPlayer = GetEntityType(entity) == 1 and IsPedAPlayer(entity)
            if DoesEntityExist(entity) and not isPlayer and NetworkGetFirstEntityOwner(entity) == owner then
                DeleteEntity(entity)
                removed = removed + 1
            end
        end
    end
    return removed
end

RegisterCommand(Config.Command, function(src, args)
    local action = args[1] and args[1]:lower()
    local ace = action == 'clear' and 'rs_pulse.clear' or 'rs_pulse.view'
    if src ~= 0 and not IsPlayerAceAllowed(tostring(src), ace) then
        return reply(src, { 'You do not have permission to do that.' })
    end
    if action == 'clear' then
        local owner = math.tointeger(tonumber(args[2]))
        if not owner or owner < 1 then return reply(src, { ('Usage: /%s clear <server id>'):format(Config.Command) }) end
        local removed = clear(owner)
        log('%s cleared %d entities created by %s', src == 0 and 'console' or playerLabel(src), removed, playerLabel(owner))
        return reply(src, { ('Deleted %d entities created by %s.'):format(removed, playerLabel(owner)) })
    end
    if not latest then return reply(src, { 'No sample yet. Try again in a few seconds.' }) end

    local lines = {}
    if action == 'owners' then
        for _, row in ipairs(Core.top(latest.owners, 10)) do lines[#lines + 1] = ('%4d  %s'):format(row.count, playerLabel(row.key)) end
    elseif action == 'models' then
        for _, row in ipairs(Core.top(latest.models, 10)) do lines[#lines + 1] = ('%4d  model 0x%08X'):format(row.count, row.key & 0xFFFFFFFF) end
    elseif not action then
        lines = {
            ('Players %d, average ping %.0f ms'):format(latest.players, latest.average_ping),
            ('Entities %d (peds %d, vehicles %d, objects %d)'):format(latest.entities, latest.peds, latest.vehicles, latest.objects),
            ('Highest network id %d'):format(latest.max_net_id),
            ('Hitches %d in the last %d s, worst %d ms late'):format(latest.hitches, Config.SampleSeconds, latest.worst_hitch_ms),
        }
    else
        lines = { ('Usage: /%s [owners | models | clear <server id>]'):format(Config.Command) }
    end
    reply(src, #lines > 0 and lines or { 'Nothing to show.' })
end, false)

-- GET http://server:30120/rs_pulse/metrics with "Authorization: Bearer <rs_pulse_token>". Off until the token is set.
SetHttpHandler(function(req, res)
    local token = GetConvar('rs_pulse_token', '')
    if token == '' or req.path ~= '/metrics' or req.method ~= 'GET' then
        res.writeHead(404)
        return res.send('')
    end
    local given
    for name, value in pairs(req.headers) do
        if name:lower() == 'authorization' then given = value end
    end
    if given ~= 'Bearer ' .. token then
        res.writeHead(401)
        return res.send('')
    end
    if not latest then
        res.writeHead(503)
        return res.send('')
    end
    res.writeHead(200, { ['Content-Type'] = 'text/plain; version=0.0.4' })
    res.send(Core.prometheus(latest))
end)

exports('GetSample', function() return latest end)

if GetConvar('onesync', 'off') == 'off' then log('OneSync is off. Entity numbers will be empty.') end
