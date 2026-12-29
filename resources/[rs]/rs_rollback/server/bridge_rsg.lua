-- Reads and writes the rsg-core `players` row. RSG keeps weapons among the items; isWeapon tells the two parts apart.
Bridges = Bridges or {}
-- rsg-inventory writes ground drops only once a minute, so a gun dropped just before leaving isn't visible sooner.
local Rsg = { name = 'rsg', resource = 'rsg-core', offlineSeconds = 75 }
Bridges.rsg = Rsg

local searchable = {}

local function decode(value)
    if type(value) == 'string' then return json.decode(value) or {} end
    return value or {}
end

local function tableExists(name)
    return MySQL.scalar.await('SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?', { name }) > 0
end

function Rsg.init()
    if not tableExists('players') then return false, 'table `players` not found' end
    searchable = {}
    if tableExists('inventories') then searchable.inventories = 'identifier' end
    if tableExists('inventory_drops') then searchable.inventory_drops = 'id' end
    Rsg.core = exports['rsg-core']:GetCoreObject()
    return true
end

function Rsg.watch(onLoaded)
    AddEventHandler('RSGCore:Server:PlayerLoaded', function(player)
        local src = player and player.PlayerData and player.PlayerData.source
        if src then onLoaded(src) end
    end)
end

local function fullName(charinfo)
    return ('%s %s'):format(charinfo.firstname or '?', charinfo.lastname or '?')
end

-- Accepts both the stored list and the live table keyed by slot.
local function readItems(raw)
    local items = {}
    for key, it in pairs(raw or {}) do
        if type(it) == 'table' and it.name then
            items[#items + 1] = {
                name = it.name, amount = tonumber(it.amount) or 1, meta = it.info or {}, slot = tonumber(it.slot) or tonumber(key),
            }
        end
    end
    table.sort(items, function(a, b) return a.slot < b.slot end)
    return items
end

local function withoutMoney(items)
    local out = {}
    for _, item in ipairs(items) do
        if not Config.RsgMoneyItems[item.name] then out[#out + 1] = item end
    end
    return out
end

function Rsg.isWeapon(item) return item.name:lower():find('^weapon_') ~= nil end

function Rsg.identify(src)
    local player = Rsg.core.Functions.GetPlayer(src)
    if not player then return nil end
    local data = player.PlayerData
    return { id = data.citizenid, account = data.license, name = fullName(data.charinfo or {}) }
end

function Rsg.find(text)
    -- Text taken out of JSON compares case-sensitively, hence LOWER on both sides.
    local rows = MySQL.query.await([[SELECT citizenid AS id, license AS account, charinfo FROM players
        WHERE LOWER(CONCAT_WS(' ', JSON_UNQUOTE(JSON_EXTRACT(charinfo, '$.firstname')),
            JSON_UNQUOTE(JSON_EXTRACT(charinfo, '$.lastname')))) LIKE LOWER(?) LIMIT 15]],
        { '%' .. text .. '%' }) or {}
    for _, row in ipairs(rows) do row.name = fullName(decode(row.charinfo)) end
    return rows
end

function Rsg.read(charId)
    local row = MySQL.single.await('SELECT * FROM players WHERE citizenid = ?', { charId })
    if not row then return nil end
    local all = readItems(decode(row.inventory))
    return {
        account = row.license,
        name = fullName(decode(row.charinfo)),
        money = decode(row.money),
        job = { job = decode(row.job), gang = decode(row.gang) },
        items = withoutMoney(all),
        weapons = {},
        slots = tonumber(row.slots) or 25,
        allItems = all, -- includes money items; needed to rebuild the column, stripped before storage
    }
end

function Rsg.overlay(state, src, charId)
    local player = Rsg.core.Functions.GetPlayer(src)
    if not player or player.PlayerData.citizenid ~= charId then return end
    local data = player.PlayerData
    state.money = data.money or state.money
    state.job = { job = data.job or state.job.job, gang = data.gang or state.job.gang }
    if data.items then state.items = withoutMoney(readItems(data.items)) end
end

local function escapeLike(s) return (s:gsub('[\\%%_]', '\\%0')) end

local function serialHolder(charId, serial)
    -- Online players first: their row in the database can be minutes old.
    for _, src in ipairs(GetPlayers()) do
        local player = Rsg.core.Functions.GetPlayer(tonumber(src))
        for _, item in pairs(player and player.PlayerData.items or {}) do
            if type(item) == 'table' and item.info and item.info.serie == serial then
                return ('serial %s now held by %s'):format(serial, player.PlayerData.citizenid)
            end
        end
    end
    -- Quoted so serial "AB1" does not match "AB12".
    local pattern = '%' .. escapeLike(json.encode(tostring(serial))) .. '%'
    local owner = MySQL.scalar.await('SELECT citizenid FROM players WHERE citizenid <> ? AND inventory LIKE ? LIMIT 1', { charId, pattern })
    if owner then return ('serial %s now held by %s'):format(serial, owner) end
    for tableName, key in pairs(searchable) do
        local place = MySQL.scalar.await(('SELECT `%s` FROM `%s` WHERE items LIKE ? LIMIT 1'):format(key, tableName), { pattern })
        if place then return ('serial %s now in %s "%s"'):format(serial, tableName, place) end
    end
end

function Rsg.check(charId, plan, current)
    local used = {}
    for _, item in ipairs(current.allItems) do used[item.slot] = true end
    for _, e in ipairs(plan.items.remove) do
        if e.amount >= e.item.amount then used[e.item.slot] = nil end
    end

    local function skip(e, reason)
        plan.skipped[#plan.skipped + 1] = { name = e.item.name, reason = reason }
    end

    -- Original slots first, so a displaced item cannot take a slot another restored item belongs in.
    local allowed = {}
    for _, e in ipairs(plan.items.add) do
        local holder = e.item.meta.serie and serialHolder(charId, e.item.meta.serie)
        if holder then
            skip(e, holder)
        else
            allowed[#allowed + 1] = e
            if not used[e.item.slot] then
                used[e.item.slot] = true
                e.slot = e.item.slot
            end
        end
    end

    local keep, free = {}, 1
    for _, e in ipairs(allowed) do
        if not e.slot then
            while used[free] do free = free + 1 end
            if free <= current.slots then
                used[free] = true
                e.slot = free
            end
        end
        if e.slot then keep[#keep + 1] = e else skip(e, 'no free slot') end
    end
    plan.items.add = keep
end

function Rsg.queries(charId, plan, current)
    local sets, values = {}, {}
    local function set(column, value)
        sets[#sets + 1] = ('`%s` = ?'):format(column)
        values[#values + 1] = json.encode(value)
    end

    if #plan.items.add > 0 or #plan.items.remove > 0 then
        local taken = {}
        for _, e in ipairs(plan.items.remove) do taken[e.item.slot] = e.amount end
        local list = {}
        for _, item in ipairs(current.allItems) do
            local amount = item.amount - (taken[item.slot] or 0)
            if amount > 0 then
                list[#list + 1] = { name = item.name, amount = amount, info = item.meta, slot = item.slot }
            end
        end
        for _, e in ipairs(plan.items.add) do
            list[#list + 1] = { name = e.item.name, amount = e.amount, info = e.item.meta, slot = e.slot }
        end
        set('inventory', list)
    end

    if #plan.money > 0 then
        local money = {}
        for kind, amount in pairs(current.money) do money[kind] = amount end
        for _, m in ipairs(plan.money) do money[m.kind] = m.to end
        set('money', money)
    end
    if plan.job then
        set('job', plan.job.job)
        set('gang', plan.job.gang)
    end
    if #sets == 0 then return {} end
    values[#values + 1] = charId
    return { { query = ('UPDATE players SET %s WHERE citizenid = ?'):format(table.concat(sets, ', ')), values = values } }
end

function Rsg.notes(plan)
    for _, e in ipairs(plan.items.add) do
        if e.item.meta.serie then
            return { 'A gun in a stash that was changed in the last few minutes, or on the ground if drops are not saved, cannot be seen from here.' }
        end
    end
    return {}
end
