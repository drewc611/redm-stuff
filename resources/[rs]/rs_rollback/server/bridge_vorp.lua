-- Reads and writes the vorp_core / vorp_inventory tables.
-- Column names were taken from VORP_txAdmin's MariaDB.sql and both vorp_inventory versions; optional columns are checked against information_schema.
Bridges = Bridges or {}
local Vorp = { name = 'vorp', resource = 'vorp_core' }
Bridges.vorp = Vorp

local MONEY = { 'money', 'gold', 'rol' }
local JOB = { 'job', 'jobgrade', 'joblabel', 'multijobs' }
-- Live character objects use different names from the table.
local LIVE_JOB = { job = 'job', jobgrade = 'jobGrade', joblabel = 'jobLabel' }

local columns = {}

local function loadColumns(tableName)
    local set = {}
    local rows = MySQL.query.await(
        'SELECT COLUMN_NAME AS name, DATA_TYPE AS kind FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?',
        { tableName }) or {}
    for _, row in ipairs(rows) do set[row.name] = row.kind end
    return set
end

local function decode(value)
    if type(value) == 'string' then return json.decode(value) or {} end
    return value or {}
end

function Vorp.init()
    for _, name in ipairs({ 'characters', 'items', 'items_crafted', 'character_inventories', 'loadout' }) do
        columns[name] = loadColumns(name)
        if not next(columns[name]) then return false, ('table `%s` not found'):format(name) end
    end
    Vorp.core = exports.vorp_core:GetCore()
    return true
end

function Vorp.watch(onLoaded)
    AddEventHandler('vorp:SelectedCharacter', function(src) onLoaded(src) end)
end

local function liveCharacter(src)
    local user = Vorp.core.getUser(src)
    return user and user.getUsedCharacter
end

function Vorp.identify(src)
    local char = liveCharacter(src)
    if not char or not char.charIdentifier then return nil end
    return {
        id = tostring(char.charIdentifier),
        account = char.identifier,
        name = ('%s %s'):format(char.firstname or '?', char.lastname or '?'),
    }
end

-- Name columns use the case-sensitive utf8mb4_bin collation, hence LOWER on both sides.
function Vorp.find(text)
    return MySQL.query.await([[SELECT charidentifier AS id, identifier AS account, CONCAT_WS(' ', firstname, lastname) AS name
        FROM characters WHERE LOWER(CONCAT_WS(' ', firstname, lastname)) LIKE LOWER(?) LIMIT 15]], { '%' .. text .. '%' }) or {}
end

function Vorp.read(charId)
    local id = tonumber(charId)
    if not id then return nil end
    local row = MySQL.single.await('SELECT * FROM characters WHERE charidentifier = ?', { id })
    if not row then return nil end

    local state = {
        account = row.identifier,
        name = ('%s %s'):format(row.firstname or '?', row.lastname or '?'),
        money = {}, job = {}, items = {}, weapons = {},
    }
    for _, c in ipairs(MONEY) do state.money[c] = tonumber(row[c]) end
    for _, c in ipairs(JOB) do state.job[c] = row[c] end
    if row.multijobs then state.job.multijobs = decode(row.multijobs) end
    if columns.characters.ammo then state.ammo = decode(row.ammo) end

    local extra = ''
    for _, c in ipairs({ 'degradation', 'percentage' }) do
        if columns.character_inventories[c] then extra = extra .. ', ci.' .. c end
    end
    if columns.items_crafted.durability then extra = extra .. ', ic.durability' end
    local rows = MySQL.query.await(([[SELECT ic.id, i.item AS name, ci.amount, ic.metadata%s
        FROM character_inventories ci
        JOIN items_crafted ic ON ic.id = ci.item_crafted_id
        JOIN items i ON i.id = ic.item_id
        WHERE ci.character_id = ? AND ci.inventory_type = 'default' ORDER BY ic.id]]):format(extra), { id }) or {}
    for _, item in ipairs(rows) do
        state.items[#state.items + 1] = {
            id = item.id, name = item.name, amount = tonumber(item.amount) or 0, meta = decode(item.metadata),
            degradation = item.degradation, percentage = item.percentage, durability = item.durability,
        }
    end

    -- The subWeapon export only blanks `identifier`. vorp_inventory no longer shows such a gun, so it isn't held.
    local weapons = MySQL.query.await([[SELECT * FROM loadout
        WHERE charidentifier = ? AND identifier = ? AND curr_inv = 'default' AND dropped = 0 ORDER BY id]], { id, row.identifier }) or {}
    for _, w in ipairs(weapons) do
        local kept = {}
        for column, value in pairs(w) do
            local kind = columns.loadout[column]
            if kind ~= 'timestamp' and kind ~= 'datetime' then kept[column] = value end
        end
        state.weapons[#state.weapons + 1] = kept
    end
    return state
end

-- VORP writes items immediately but balances only every savePlayersTimer minutes, so use live balances when online.
function Vorp.overlay(state, src, charId)
    local char = liveCharacter(src)
    if not char or tostring(char.charIdentifier) ~= tostring(charId) then return end
    for _, c in ipairs(MONEY) do state.money[c] = tonumber(char[c]) or state.money[c] end
    for column, field in pairs(LIVE_JOB) do state.job[column] = char[field] or state.job[column] end
    if char.multiJobs and state.job.multijobs then state.job.multijobs = char.multiJobs end
end

local function marks(n) return ('?'):rep(n, ', ') end

-- Drops anything from the plan that would create a second copy or cannot be stored.
function Vorp.check(charId, plan)
    local id = tonumber(charId)
    local function skip(name, reason) plan.skipped[#plan.skipped + 1] = { name = name, reason = reason } end

    if #plan.items.add > 0 then
        local ids, names = {}, {}
        for _, e in ipairs(plan.items.add) do
            ids[#ids + 1] = e.item.id
            names[#names + 1] = e.item.name
        end
        local params = { table.unpack(ids) }
        params[#params + 1] = id
        local elsewhere, known = {}, {}
        for _, r in ipairs(MySQL.query.await(([[SELECT item_crafted_id AS id, character_id, inventory_type FROM character_inventories
            WHERE item_crafted_id IN (%s) AND NOT (character_id <=> ? AND inventory_type = 'default')]]):format(marks(#ids)), params) or {}) do
            elsewhere[r.id] = ('now in "%s" (character %s)'):format(r.inventory_type, tostring(r.character_id))
        end
        for _, r in ipairs(MySQL.query.await(('SELECT id, item FROM items WHERE item IN (%s)'):format(marks(#names)), names) or {}) do
            known[r.item] = r.id
        end
        local keep = {}
        for _, e in ipairs(plan.items.add) do
            if elsewhere[e.item.id] then
                skip(e.item.name, elsewhere[e.item.id])
            elseif not known[e.item.name] then
                skip(e.item.name, 'item no longer exists in the items table')
            else
                e.itemId = known[e.item.name]
                keep[#keep + 1] = e
            end
        end
        plan.items.add = keep
    end

    if #plan.weapons.add > 0 then
        local keep = {}
        for _, w in ipairs(plan.weapons.add) do
            local serial = w.serial_number or ''
            local taken
            -- A gun removed with subWeapon leaves a row nobody owns. It isn't a second copy, and queries() replaces it.
            for _, r in ipairs(MySQL.query.await([[SELECT id, charidentifier, curr_inv, dropped FROM loadout
                WHERE (id = ? OR (? <> '' AND serial_number = ? AND name = ?))
                AND NOT (identifier = '' AND curr_inv = 'default' AND dropped = 0)]], { w.id, serial, serial, w.name }) or {}) do
                taken = (r.dropped == true or tonumber(r.dropped) == 1) and 'dropped in the world'
                    or ('now in "%s" (character %s)'):format(r.curr_inv, tostring(r.charidentifier))
            end
            if taken then skip(w.name, taken) else keep[#keep + 1] = w end
        end
        plan.weapons.add = keep
    end
end

-- Column names (sorted) and matching values, limited to columns this database actually has.
local function pairsFor(tableName, values)
    local names, params = {}, {}
    for name in pairs(values) do
        if columns[tableName][name] then names[#names + 1] = name end
    end
    table.sort(names)
    for i, name in ipairs(names) do params[i] = values[name] end
    return names, params
end

function Vorp.queries(charId, plan, current)
    local id = tonumber(charId)
    local out = {}
    local function push(query, values) out[#out + 1] = { query = query, values = values } end

    for _, e in ipairs(plan.items.remove) do
        if e.amount >= e.item.amount then
            push("DELETE FROM character_inventories WHERE character_id = ? AND item_crafted_id = ? AND inventory_type = 'default'", { id, e.item.id })
            push('DELETE FROM items_crafted WHERE id = ?', { e.item.id })
        else
            push("UPDATE character_inventories SET amount = amount - ? WHERE character_id = ? AND item_crafted_id = ? AND inventory_type = 'default'",
                { e.amount, id, e.item.id })
        end
    end

    -- Restored items get a new crafted id. LAST_INSERT_ID() is safe because oxmysql runs a transaction on one connection.
    for _, e in ipairs(plan.items.add) do
        local names, params = pairsFor('items_crafted', {
            character_id = id, item_id = e.itemId, item_name = e.item.name, metadata = json.encode(e.item.meta),
            durability = e.item.durability,
        })
        push(('INSERT INTO items_crafted (`%s`) VALUES (%s)'):format(table.concat(names, '`, `'), marks(#names)), params)
        names, params = pairsFor('character_inventories', {
            character_id = id, inventory_type = 'default', amount = e.amount, item_name = e.item.name,
            degradation = e.item.degradation, percentage = e.item.percentage,
        })
        push(('INSERT INTO character_inventories (`%s`, `item_crafted_id`) VALUES (%s, LAST_INSERT_ID())')
            :format(table.concat(names, '`, `'), marks(#names)), params)
    end

    for _, w in ipairs(plan.weapons.remove) do
        push("DELETE FROM loadout WHERE id = ? AND charidentifier = ? AND curr_inv = 'default'", { w.id, id })
    end
    for _, w in ipairs(plan.weapons.add) do
        push("DELETE FROM loadout WHERE id = ? AND identifier = '' AND curr_inv = 'default' AND dropped = 0", { w.id })
        local values = {}
        for column, value in pairs(w) do values[column] = value end
        values.identifier = current.account -- the character may have moved to another account since the snapshot
        local names, params = pairsFor('loadout', values)
        push(('INSERT INTO loadout (`%s`) VALUES (%s)'):format(table.concat(names, '`, `'), marks(#names)), params)
    end

    local values = {}
    for _, m in ipairs(plan.money) do values[m.kind] = m.to end
    for column, value in pairs(plan.job or {}) do
        values[column] = type(value) == 'table' and json.encode(value) or value
    end
    if plan.ammo then values.ammo = json.encode(plan.ammo.result) end
    local names, params = pairsFor('characters', values)
    if #names > 0 then
        params[#params + 1] = id
        push(('UPDATE characters SET `%s` = ? WHERE charidentifier = ?'):format(table.concat(names, '` = ?, `')), params)
    end
    return out
end

function Vorp.notes(plan)
    if #plan.weapons.remove > 0 then
        return { 'vorp_inventory can keep removed weapons in memory until it restarts. Restart the server before the player returns.' }
    end
    return {}
end
