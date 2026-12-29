local bridge
local active = {}      -- [src] = { id, account, name }
local last = {}        -- [charId] = { id, text, totals } of the last snapshot, to skip unchanged characters and spot big gains
local lastSeen = {}    -- [account] = os.time() of the last disconnect
local connecting = {}  -- [account] = os.time() of a connection that has passed our check but has not joined yet
local restoring = {}   -- [account] = true while a restore is being written
local pending = {}     -- [src or remote session] = previewed restore waiting for confirmation

local function log(fmt, ...) print(('[rs_rollback] ' .. fmt):format(...)) end

local function webhook(title, lines)
    local url = GetConvar('rs_rollback_webhook', '')
    if url == '' then return end
    PerformHttpRequest(url, function(status)
        if status < 200 or status >= 300 then log('Discord webhook failed with status %s', status) end
    end, 'POST', json.encode({
        embeds = { { title = title, description = table.concat(lines, '\n'):sub(1, 3900) } },
        allowed_mentions = { parse = {} },
    }), { ['Content-Type'] = 'application/json' })
end

local function discordOf(src)
    return (GetPlayerIdentifierByType(tostring(src), 'discord') or ''):match('^discord:(%d+)$')
end

local function identify(src)
    local who = bridge.identify(src)
    if who then who.discord = discordOf(src) end
    return who
end

local function alertGains(charId, name, before, totals)
    for wanted, limit in pairs(Config.AlertGains or {}) do
        for _, g in ipairs(Plan.gains(before.totals, totals, wanted)) do
            if g.gain >= limit then
                local text = ('%s (character %s) gained %.2f %s since snapshot %d'):format(name, charId, g.gain, g.name, before.id)
                log('ALERT %s', text)
                TriggerEvent('rs_rollback:gain', charId, g.name, g.gain, before.id)
                webhook('Unusual gain', { text, ('Was %.2f, now %.2f.'):format(g.from, g.to) })
            end
        end
    end
end

local function snapshot(charId, src, reason, pinned, discord)
    local state = bridge.read(charId)
    if not state then return nil, 'character not found' end
    if src then bridge.overlay(state, src, charId) end
    local text = Plan.canonical({ state.money, state.job, state.items, state.weapons, state.ammo or {} })
    local before = last[charId]
    if not pinned and before and before.text == text then return nil, 'unchanged' end
    local id = Store.save(bridge.name, charId, state, reason, pinned, src and discordOf(src) or discord)
    last[charId] = { id = id, text = text, totals = Plan.totals(state) }
    if before then alertGains(charId, state.name, before, last[charId].totals) end
    return id, nil, state
end

local function try(what, fn, ...)
    local result = table.pack(pcall(fn, ...))
    if not result[1] then
        log('%s failed: %s', what, result[2])
        return nil, 'internal error, see the server console'
    end
    return table.unpack(result, 2, result.n)
end

local function onLoaded(src)
    src = tonumber(src)
    CreateThread(function()
        Wait(2000) -- let the framework finish building the character
        local who = try('identify', identify, src)
        if not who or not GetPlayerName(src) then return end
        active[src] = who
        try('load snapshot', snapshot, who.id, src, 'load')
    end)
end

local function accountOnline(account)
    for _, src in ipairs(GetPlayers()) do
        for _, identifier in ipairs(GetPlayerIdentifiers(src)) do
            if identifier == account then return true end
        end
    end
    return false
end

-- A restore written while the framework holds the character in memory would be overwritten by its next save.
local function blockedReason(account, charId)
    local playing = accountOnline(account)
    for _, who in pairs(active) do playing = playing or who.id == charId end
    if playing then
        return 'the player is online. Ask them to disconnect, or kick them, then try again'
    end
    local joined = connecting[account]
    if joined and os.time() - joined < 300 then return 'the player is connecting right now' end
    local left = lastSeen[account]
    local wait = math.max(Config.OfflineSeconds, bridge.offlineSeconds or 0)
    if left and os.time() - left < wait then
        return ('the player just left. Wait %d more seconds'):format(wait - (os.time() - left))
    end
end

local function computePlan(snap, mode, parts)
    local current = bridge.read(snap.char_id)
    if not current then return nil, 'the character no longer exists' end
    local plan = Plan.build(current, snap.state, mode, parts, bridge.isWeapon)
    bridge.check(snap.char_id, plan, current)
    return plan, nil, current
end

local function restore(request, actorName)
    local snap = request.snap
    -- The account the character belongs to now, which can differ from the one in the snapshot.
    local owner = bridge.read(snap.char_id)
    if not owner then return nil, 'the character no longer exists' end
    local account = owner.account
    local reason = blockedReason(account, snap.char_id)
    if reason then return nil, reason end
    if restoring[account] then return nil, 'another restore is already running for this account' end
    restoring[account] = true

    local undoId, err = try('restore', function()
        local plan, problem, current = computePlan(snap, request.mode, request.parts)
        if not plan then return nil, problem end
        if current.account ~= account then return nil, 'the character just moved to another account' end
        if table.concat(Plan.describe(plan), '\n') ~= request.preview then
            return nil, 'the character changed since the preview. Run /rb restore again'
        end
        local undo, failed = snapshot(snap.char_id, nil, 'pre_restore', true)
        if not undo then return nil, failed end
        local queries = bridge.queries(snap.char_id, plan, current)
        queries[#queries + 1] = Store.logQuery(snap.id, undo, snap.char_id, actorName, Plan.describe(plan))
        reason = blockedReason(account, snap.char_id)
        if reason then return nil, reason end
        if not MySQL.transaction.await(queries) then
            return nil, 'the database rejected the restore. Nothing was changed'
        end
        last[snap.char_id] = nil
        -- So /rb gains compares with the state after the restore.
        try('post-restore snapshot', snapshot, snap.char_id, nil, 'post_restore')
        return undo
    end)
    restoring[account] = nil
    return undoId, err
end

AddEventHandler('playerConnecting', function(_, _, deferrals)
    local src = source
    local ids = GetPlayerIdentifiers(src)
    local function busy()
        for _, id in ipairs(ids) do
            if restoring[id] then return true end
        end
        return false
    end
    for _, id in ipairs(ids) do connecting[id] = os.time() end
    if not busy() then return end
    deferrals.defer()
    Wait(0)
    deferrals.update('A character restore is being written. One moment.')
    while busy() do Wait(250) end
    deferrals.done()
end)

AddEventHandler('playerJoining', function()
    for _, id in ipairs(GetPlayerIdentifiers(source)) do connecting[id] = nil end
end)

AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    for _, id in ipairs(GetPlayerIdentifiers(src)) do
        connecting[id] = nil
        lastSeen[id] = os.time()
    end
    pending[src] = nil
    local who = active[src]
    active[src] = nil
    if not who then return end
    CreateThread(function()
        Wait(Config.DropDelayMs)
        try('drop snapshot', snapshot, who.id, nil, 'drop', false, who.discord)
        for _, other in pairs(active) do
            if other.id == who.id then return end
        end
        last[who.id] = nil
    end)
end)

local function allowed(src, action)
    return src == 0 or IsPlayerAceAllowed(tostring(src), 'rs_rollback.' .. action)
end

-- src is a server id, 0 for the console, or a remote actor: { session, name, lines }.
local function reply(src, lines)
    if type(lines) == 'string' then lines = { lines } end
    if type(src) == 'table' then
        for _, line in ipairs(lines) do src.lines[#src.lines + 1] = line end
    elseif src == 0 then
        for _, line in ipairs(lines) do print(line) end
    else
        TriggerClientEvent('rs_rollback:print', src, lines)
    end
end

local function keyOf(src) return type(src) == 'table' and src.session or src end

-- "#12" is an online server id, anything else is a character id.
local function resolve(text)
    if not text then return nil end
    local serverId = text:match('^#(%d+)$')
    if serverId then
        local who = active[tonumber(serverId)]
        return who and who.id, tonumber(serverId)
    end
    for src, who in pairs(active) do
        if who.id == text then return text, src end
    end
    return text
end

local commands = {}

function commands.find(src, args)
    local text = table.concat(args, ' ', 2)
    if #text < 2 then return reply(src, 'Usage: /rb find <part of character name, or discord:id>') end
    local lines = {}
    local discord = text:match('^discord:(%d+)$')
    for _, row in ipairs(discord and Store.byDiscord(bridge.name, discord) or bridge.find(text)) do lines[#lines + 1] = ('%s  %s'):format(row.id, row.name) end
    reply(src, #lines > 0 and lines or 'No character found.')
end

function commands.list(src, args)
    local charId = resolve(args[2])
    if not charId then return reply(src, 'Usage: /rb list <character id or #server id>') end
    local lines = {}
    for _, row in ipairs(Store.list(bridge.name, charId)) do
        local state = json.decode(row.payload)
        local money = {}
        for kind, amount in pairs(state.money) do money[#money + 1] = ('%s %.2f'):format(kind, tonumber(amount) or 0) end
        table.sort(money)
        lines[#lines + 1] = ('[%d] %dh%02dm ago, %s, %d items, %d weapons, %s'):format(
            row.id, row.age // 60, row.age % 60, row.reason, #state.items, #state.weapons, table.concat(money, ', '))
    end
    reply(src, #lines > 0 and lines or 'No snapshots for that character.')
end

function commands.gains(src, args)
    local hours = math.tointeger(tonumber(args[2] or 24))
    if not hours or hours < 1 or hours > 24 * Config.KeepPinnedDays then
        return reply(src, 'Usage: /rb gains [hours, default 24] [balance, item or weapon name]')
    end
    local pairsFound, byName = {}, {}
    for _, row in ipairs(Store.window(bridge.name, hours)) do
        if row.newest ~= row.oldest then pairsFound[#pairsFound + 1] = row end
    end
    for first = 1, #pairsFound, 50 do -- in batches, so a busy server doesn't load every inventory at once
        local ids = {}
        for i = first, math.min(first + 49, #pairsFound) do
            ids[#ids + 1] = pairsFound[i].oldest
            ids[#ids + 1] = pairsFound[i].newest
        end
        local states = Store.states(ids)
        for i = first, math.min(first + 49, #pairsFound) do
            local row = pairsFound[i]
            local before, after = states[row.oldest], states[row.newest]
            for _, gain in ipairs(before and after and Plan.gains(Plan.totals(before), Plan.totals(after), args[3]) or {}) do
                gain.line = ('  +%.2f  (%.2f -> %.2f)  %s, character %s, since snapshot %d'):format(
                    gain.gain, gain.from, gain.to, after.name, row.char_id, row.oldest)
                byName[gain.name] = byName[gain.name] or {}
                table.insert(byName[gain.name], gain)
            end
        end
        if first + 50 <= #pairsFound then Wait(0) end
    end
    local names, lines = {}, {}
    for name in pairs(byName) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        table.sort(byName[name], function(a, b) return a.gain > b.gain end)
        lines[#lines + 1] = ('%s, biggest gains in %d hours:'):format(name, hours)
        for i = 1, math.min(#byName[name], args[3] and 15 or 5) do lines[#lines + 1] = byName[name][i].line end
    end
    reply(src, #lines > 0 and lines or ('Nobody gained that in the last %d hours.'):format(hours))
end

function commands.snap(src, args)
    local charId, online = resolve(args[2])
    if not charId then return reply(src, 'Usage: /rb snap <character id or #server id>') end
    local id, err = snapshot(charId, online, 'manual', true)
    reply(src, id and ('Saved snapshot %d.'):format(id) or ('Not saved: ' .. err))
end

function commands.restore(src, args)
    local snapId = math.tointeger(tonumber(args[2]))
    if not snapId then return reply(src, 'Usage: /rb restore <snapshot id> [merge|replace] [items,weapons,money,job]') end
    local mode, parts, err = Plan.parseOptions(args, 3)
    if not mode then return reply(src, err) end
    local snap = Store.get(bridge.name, snapId)
    if not snap then return reply(src, 'No snapshot with that id.') end
    local plan, problem, current = computePlan(snap, mode, parts)
    if not plan then return reply(src, 'Cannot restore: ' .. problem) end

    local changes = Plan.describe(plan)
    local lines = { ('Preview: %s, snapshot %d, mode %s'):format(snap.char_name, snap.id, mode) }
    for _, line in ipairs(changes) do lines[#lines + 1] = line end
    if Plan.isEmpty(plan) then
        lines[#lines + 1] = 'Nothing to restore.'
        return reply(src, lines)
    end
    for _, note in ipairs(bridge.notes(plan)) do lines[#lines + 1] = 'NOTE: ' .. note end
    local blocked = blockedReason(current.account, snap.char_id)
    if blocked then lines[#lines + 1] = 'Not possible yet: ' .. blocked .. '.' end
    lines[#lines + 1] = type(src) == 'table' and ('Confirm within %d seconds to apply.'):format(Config.ConfirmSeconds)
        or ('Type /%s confirm within %d seconds to apply.'):format(Config.Command, Config.ConfirmSeconds)
    for key, request in pairs(pending) do
        if os.time() > request.expires then pending[key] = nil end
    end
    pending[keyOf(src)] = {
        snap = snap, mode = mode, parts = parts, preview = table.concat(changes, '\n'), expires = os.time() + Config.ConfirmSeconds,
    }
    reply(src, lines)
end

function commands.confirm(src)
    local key = keyOf(src)
    local request = pending[key]
    if not request or os.time() > request.expires then
        pending[key] = nil
        return reply(src, 'Nothing to confirm. Run /rb restore first.')
    end
    local remote = type(src) == 'table'
    local actor = remote and src.name or src == 0 and 'console'
        or ('%s (%s)'):format(GetPlayerName(src), GetPlayerIdentifierByType(tostring(src), 'license') or '?')
    local undoId, err = restore(request, actor)
    if not undoId then return reply(src, 'Not restored: ' .. err .. '.') end
    pending[key] = nil
    log('%s restored snapshot %d for character %s, undo snapshot %d', actor, request.snap.id, request.snap.char_id, undoId)
    webhook('Character restored', {
        'By: ' .. ((remote or src == 0) and actor or GetPlayerName(src)),
        ('Character: %s (%s)'):format(request.snap.char_name, request.snap.char_id),
        ('Snapshot %d, mode %s, undo with snapshot %d'):format(request.snap.id, request.mode, undoId),
        request.preview,
    })
    if remote then return reply(src, ('Restored. To undo, restore snapshot %d with mode replace and all parts.'):format(undoId)) end
    reply(src, ('Restored. To undo: /%s restore %d replace items,weapons,money,job'):format(Config.Command, undoId))
end

local NEEDS = { find = 'view', list = 'view', gains = 'view', snap = 'restore', restore = 'restore', confirm = 'restore' }

local function start()
    RegisterCommand(Config.Command, function(src, args)
        local name = (args[1] or ''):lower()
        if not allowed(src, NEEDS[name] or 'view') then return reply(src, 'You do not have permission to do that.') end
        if not commands[name] then return reply(src, ('Usage: /%s find | list | gains | snap | restore | confirm'):format(Config.Command)) end
        CreateThread(function()
            local ok, err = pcall(commands[name], src, args)
            if not ok then
                log('/%s %s failed: %s', Config.Command, name, err)
                reply(src, 'That failed. See the server console.')
            end
        end)
    end, false)

    exports('CreateSnapshot', function(charId, reason)
        local id, online = resolve(tostring(charId))
        if not id then return nil, 'character not online' end
        return try('exported snapshot', snapshot, id, online, tostring(reason or 'export'):sub(1, 40), true)
    end)

    -- For trusted server resources that check permissions themselves, such as rs_bridge.
    -- A preview is confirmed only by the same session. Returns the reply lines and whether a preview is waiting.
    exports('Run', function(session, actorName, args)
        local actor = { session = 'remote:' .. tostring(session), name = tostring(actorName):sub(1, 160), lines = {} }
        local name = tostring(args[1] or ''):lower()
        if not commands[name] then return { 'Unknown action.' }, false end
        local ok, err = pcall(commands[name], actor, args)
        if not ok then
            log('remote %s failed: %s', name, err)
            return { 'That failed. See the server console.' }, false
        end
        return actor.lines, pending[actor.session] ~= nil
    end)

    -- A restarted framework hands out a new core object; the old one's functions are dead.
    AddEventHandler('onServerResourceStart', function(name)
        if name == bridge.resource then try('reconnect to ' .. name, bridge.init) end
    end)
    bridge.watch(onLoaded)
    for _, src in ipairs(GetPlayers()) do onLoaded(src) end -- resource restarted with players online

    CreateThread(function()
        while true do
            Wait(Config.IntervalMinutes * 60000)
            local list = {}
            for src in pairs(active) do list[#list + 1] = src end
            for _, src in ipairs(list) do
                -- Ask the framework again: the player may have switched character.
                local who = active[src] and try('identify', identify, src)
                if who then
                    active[src] = who
                    try('periodic snapshot', snapshot, who.id, src, 'periodic')
                end
                Wait(100)
            end
            try('prune', Store.prune)
        end
    end)
end

CreateThread(function()
    local order = Config.Framework == 'auto' and { 'vorp', 'rsg' } or { Config.Framework }
    while not bridge do
        for _, name in ipairs(order) do
            local candidate = Bridges[name]
            if not candidate then return log('unknown framework "%s" in config.lua', name) end
            if GetResourceState(candidate.resource) == 'started' then bridge = candidate break end
        end
        if not bridge then Wait(1000) end
    end
    while GetResourceState('oxmysql') ~= 'started' do Wait(500) end
    local ok, err = bridge.init()
    if not ok then return log('disabled: %s', err) end
    Store.init()
    Store.prune()
    start()
    log('ready, using %s', bridge.name)
end)
