package.path = 'tests/?.lua;' .. package.path
local Cfx = require('cfx')
local json = require('dkjson')
local test, eq, has = Cfx.test, Cfx.eq, Cfx.has
local ROOT = 'resources/[rs]/rs_rollback'
local FILES = { 'config.lua', 'server/plan.lua', 'server/bridge_vorp.lua', 'server/bridge_rsg.lua', 'server/store.lua', 'server/main.lua' }

local DB = os.getenv('DB_NAME') or 'rs_test'
assert(DB:find('test', 1, true), 'refusing to drop tables: the database name must contain "test"')
local conn = assert(require('luasql.mysql').mysql():connect(DB, os.getenv('DB_USER') or 'root',
    os.getenv('DB_PASS') or '', os.getenv('DB_HOST') or '127.0.0.1', tonumber(os.getenv('DB_PORT') or 3306)))
local schema = assert(io.open('tests/schema.sql')):read('a'):gsub('%-%-[^\n]*', '')
local function sql(text) return assert(conn:execute(text)) end
-- Set VORP_SCHEMA_LOADED=1 to run the VORP tests against a database that already holds the full official schema.
local official = os.getenv('VORP_SCHEMA_LOADED')
local function reset()
    if official then
        for _, t in ipairs({ 'character_inventories', 'items_crafted', 'loadout', 'items', 'characters', 'users' }) do
            sql('DELETE FROM ' .. t)
            pcall(sql, ('ALTER TABLE %s AUTO_INCREMENT = 1'):format(t))
        end
        sql("INSERT INTO users (identifier) VALUES ('steam:1'), ('steam:2')")
        sql('DROP TABLE IF EXISTS rs_rollback_snapshots, rs_rollback_log')
        return
    end
    for stmt in schema:gmatch('[^;]+') do if stmt:match('%S') then sql(stmt) end end
end
local function value(text)
    local cur = sql(text)
    local row = cur:fetch({}, 'n')
    cur:close()
    return row and row[1]
end
local function ago(id, minutes) sql(('UPDATE rs_rollback_snapshots SET created_at = NOW() - INTERVAL %d MINUTE WHERE id = %d'):format(minutes, id)) end

local function boot(exports)
    local C = Cfx.new({ exports = exports })
    C.env.MySQL = Cfx.mysql(conn)
    C.load(ROOT, FILES)
    C.run(1000)
    return C
end

---------------------------------------------------------------- VORP
local function vorp()
    reset()
    sql("INSERT INTO items (item, label) VALUES ('bread', 'Bread'), ('letter', 'Letter')")
    sql([[INSERT INTO characters (identifier, firstname, lastname, money, gold, rol, job, jobgrade, joblabel, multijobs)
        VALUES ('steam:1', 'Ada', 'Moss', 100.5, 2, 0, 'doctor', 3, 'Doctor', '[]'), ('steam:2', 'Bo', 'Reed', 5, 0, 0, 'none', 0, 'None', '[]')]])
    sql([[INSERT INTO items_crafted (id, character_id, item_id, metadata, item_name, durability) VALUES (10, 1, 1, '{}', 'bread', NULL), (11, 1, 2, '{"text":"it''s mine?"}', 'letter', 42)]])
    sql("INSERT INTO character_inventories (character_id, item_crafted_id, amount, item_name, degradation, percentage) VALUES (1, 10, 5, 'bread', 1700, 80), (1, 11, 1, 'letter', NULL, NULL)")
    sql("INSERT INTO loadout (id, identifier, charidentifier, name, serial_number, label) VALUES (7, 'steam:1', 1, 'WEAPON_REVOLVER_CATTLEMAN', 'S7', 'Cattleman')")
    local live = {}
    local C = boot({ vorp_core = { GetCore = function()
        return { getUser = function(src) return live[src] and { getUsedCharacter = live[src] } end }
    end } })
    return C, live
end

local function wipe()
    sql('DELETE FROM character_inventories WHERE character_id = 1')
    sql('DELETE FROM items_crafted WHERE character_id = 1')
    sql('DELETE FROM loadout WHERE charidentifier = 1')
end

test('vorp: lost items and weapons come back exactly', function()
    local C = vorp()
    has(C.command(0, 'rb snap 1'), 'Saved snapshot 1')
    wipe()
    local out = C.command(0, 'rb restore 1')
    has(out, '+ 5x bread') has(out, '+ 1x letter') has(out, '+ weapon WEAPON_REVOLVER_CATTLEMAN')
    eq(value('SELECT COUNT(*) FROM character_inventories'), '0', 'preview must not write')
    has(C.command(0, 'rb confirm'), 'Restored.')
    eq(value("SELECT CONCAT_WS('/', amount, degradation, percentage) FROM character_inventories WHERE item_name = 'bread'"), '5/1700/80')
    eq(value([[SELECT JSON_UNQUOTE(JSON_EXTRACT(ic.metadata, '$.text')) FROM items_crafted ic JOIN character_inventories ci ON ci.item_crafted_id = ic.id WHERE ci.item_name = 'letter']]), "it's mine?")
    eq(value('SELECT CONCAT(id, serial_number, label) FROM loadout'), '7S7Cattleman')
    eq(value("SELECT durability FROM items_crafted WHERE item_name = 'letter'"), '42')
    eq(value('SELECT COUNT(*) FROM rs_rollback_log'), '1')
    has(C.command(0, 'rb restore 1'), 'Nothing to restore')
end)

test('vorp: merge returns only the shortfall and never lowers money', function()
    local C = vorp()
    C.command(0, 'rb snap 1')
    sql('UPDATE character_inventories SET amount = 2 WHERE item_crafted_id = 10')
    sql('UPDATE characters SET money = 900, gold = 0 WHERE charidentifier = 1')
    local out = C.command(0, 'rb restore 1 items,money')
    has(out, '+ 3x bread') has(out, 'gold 0.00 -> 2.00')
    assert(not out:find('900'), 'money must not be lowered in merge mode')
    C.command(0, 'rb confirm')
    eq(value("SELECT SUM(amount) FROM character_inventories WHERE item_name = 'bread'"), '5')
    eq(value('SELECT CONCAT(money, "/", gold) FROM characters WHERE charidentifier = 1'), '900.00/2.00')
end)

test('vorp: ammo follows weapons, and equal multijobs are not a change', function()
    local C = vorp()
    local function ammo(text) sql(("UPDATE characters SET ammo = '%s' WHERE charidentifier = 1"):format(text)) end
    local function stored() return json.decode(value('SELECT ammo FROM characters WHERE charidentifier = 1')) end
    ammo('{"AMMO_REVOLVER":30,"AMMO_ARROW":5}')
    sql([[UPDATE characters SET multijobs = '{"a":{"grade":1},"b":{"grade":2}}' WHERE charidentifier = 1]])
    C.command(0, 'rb snap 1')
    ammo('{"AMMO_ARROW":9,"AMMO_RIFLE":2}')
    sql([[UPDATE characters SET multijobs = '{"b":{"grade":2}, "a":{"grade":1}}' WHERE charidentifier = 1]])
    has(C.command(0, 'rb restore 1 weapons,job'), 'ammo AMMO_REVOLVER 0 -> 30')
    assert(not C.command(0, 'rb restore 1 job'):find('job restored'))
    C.command(0, 'rb restore 1') C.command(0, 'rb confirm')
    eq(stored().AMMO_REVOLVER, 30) eq(stored().AMMO_ARROW, 9) eq(stored().AMMO_RIFLE, 2)
    C.command(0, 'rb restore 1 replace') has(C.command(0, 'rb confirm'), 'Restored.')
    eq(stored().AMMO_ARROW, 5) eq(stored().AMMO_RIFLE, nil)
end)

test('remote: a preview is confirmed only by its own session, and the actor is logged', function()
    local C = vorp()
    local run = C.exports.Run
    C.command(0, 'rb snap 1')
    sql('DELETE FROM loadout')
    local lines, waiting = run('100', 'ada (discord:5)', { 'restore', '1' })
    eq(waiting, true) has(table.concat(lines, '\n'), 'Confirm within')
    lines, waiting = run('101', 'ada (discord:5)', { 'confirm' })
    eq(waiting, false) has(lines[1], 'Nothing to confirm') eq(value('SELECT COUNT(*) FROM loadout'), '0')
    has(C.command(0, 'rb confirm'), 'Nothing to confirm')
    lines, waiting = run('100', 'ada (discord:5)', { 'confirm' })
    eq(waiting, false) has(lines[1], 'Restored.') eq(value('SELECT COUNT(*) FROM loadout'), '1')
    eq(value('SELECT actor FROM rs_rollback_log'), 'ada (discord:5)')
    eq(run('102', 'x', { 'nope' })[1], 'Unknown action.')
end)

test('vorp: gains ranks who grew most, and names the snapshot to go back to', function()
    local C = vorp()
    C.command(0, 'rb snap 1') C.command(0, 'rb snap 2')
    ago(1, 60 * 30) ago(2, 60 * 30)
    sql('UPDATE characters SET money = 600.5 WHERE charidentifier = 1') sql('UPDATE characters SET money = 5005, gold = 1 WHERE charidentifier = 2')
    sql('UPDATE character_inventories SET amount = 905 WHERE item_crafted_id = 10')
    C.command(0, 'rb snap 1') C.command(0, 'rb snap 2')
    local out = C.command(0, 'rb gains')
    has(out, '+5000.00  (5.00 -> 5005.00)  Bo Reed, character 2, since snapshot 2')
    assert(out:find('+5000.00', 1, true) < out:find('+500.00', 1, true), 'biggest first')
    assert(not out:find('bread'), 'items only when asked')
    out = C.command(0, 'rb gains 24 BREAD')
    has(out, '+900.00  (5.00 -> 905.00)  Ada Moss, character 1, since snapshot 1') assert(not out:find('Bo Reed'))
    has(C.command(0, 'rb gains 24 letter'), 'Nobody gained')
    has(C.command(0, 'rb gains zero'), 'Usage')
    ago(3, 60 * 48) ago(4, 60 * 48)
    has(C.command(0, 'rb gains 24'), 'Nobody gained')
    C.aces['9rs_rollback.view'] = true
    has(C.command(9, 'rb gains 100'), 'Ada Moss')
end)

test('vorp: a Discord account leads to its characters, also after they left', function()
    local C, live = vorp()
    live[4] = { charIdentifier = 1, identifier = 'steam:1', firstname = 'Ada', lastname = 'Moss', money = 100.5, gold = 2, rol = 0, job = 'doctor' }
    C.players[4] = { name = 'ada', ids = { 'steam:1', 'discord:77' } }
    C.emit(nil, 'vorp:SelectedCharacter', 4) C.run(3000)
    sql('UPDATE characters SET money = 90 WHERE charidentifier = 1')
    C.emit(4, 'playerDropped') C.players[4] = nil C.run(10000)
    eq(value("SELECT COUNT(*) FROM rs_rollback_snapshots WHERE discord = '77'"), '2')
    eq(C.command(0, 'rb find discord:77'), '1  Ada Moss')
    has(C.command(0, 'rb find discord:7'), 'No character found')
    C.command(0, 'rb snap 2') eq(value('SELECT discord FROM rs_rollback_snapshots WHERE char_id = 2'), nil)
end)

test('vorp: gain alerts are opt-in, name the snapshot, and stay quiet after a restore', function()
    local C = vorp()
    local seen = {}
    C.env.AddEventHandler('rs_rollback:gain', function(...) seen[#seen + 1] = table.concat({ ... }, ' ') end)
    local function set(money) sql('UPDATE characters SET money = ' .. money .. ' WHERE charidentifier = 1') end
    C.command(0, 'rb snap 1') set(9000) C.command(0, 'rb snap 1')
    eq(#seen, 0, 'off by default')
    C.env.Config.AlertGains = { money = 500, bread = 10 }
    C.convars.rs_rollback_webhook = 'https://example.invalid'
    set(9400) C.command(0, 'rb snap 1') eq(#seen, 0, 'below the limit')
    set(9900) sql('UPDATE character_inventories SET amount = 50 WHERE item_crafted_id = 10')
    C.command(0, 'rb snap 1')
    table.sort(seen) eq((table.concat(seen, '|'):gsub('%.0', '')), '1 bread 45 3|1 money 500 3') eq(#C.http, 2)
    C.command(0, 'rb restore 1 replace money') C.command(0, 'rb confirm') C.command(0, 'rb restore 4 replace money') C.command(0, 'rb confirm')
    C.command(0, 'rb snap 1') eq(#seen, 2, 'restores do not alert')
end)

test('vorp: a gun that was dropped and picked up again has a new id, and is not duplicated', function()
    local C = vorp()
    C.command(0, 'rb snap 1')
    sql("UPDATE loadout SET id = 8 WHERE id = 7")
    has(C.command(0, 'rb restore 1'), 'Nothing to restore')
    has(C.command(0, 'rb restore 1 replace'), 'Nothing to restore')
    sql("UPDATE loadout SET identifier = 'steam:2', charidentifier = 2 WHERE id = 8")
    has(C.command(0, 'rb restore 1'), 'character 2')
    C.command(0, 'rb confirm') eq(value('SELECT COUNT(*) FROM loadout'), '1')
    -- Guns without a serial are still matched by id only.
    sql("UPDATE loadout SET serial_number = ''") sql("UPDATE rs_rollback_snapshots SET payload = REPLACE(payload, '\"S7\"', '\"\"')")
    has(C.command(0, 'rb restore 1'), '+ weapon WEAPON_REVOLVER_CATTLEMAN')
end)

test('vorp: a gun taken with subWeapon counts as lost and can be restored', function()
    local C = vorp()
    C.command(0, 'rb snap 1')
    sql("UPDATE loadout SET identifier = '' WHERE id = 7")
    has(C.command(0, 'rb restore 1'), '+ weapon WEAPON_REVOLVER_CATTLEMAN')
    has(C.command(0, 'rb confirm'), 'Restored.')
    eq(value("SELECT CONCAT(COUNT(*), identifier, MAX(id)) FROM loadout GROUP BY identifier"), '1steam:17')
end)

test('vorp: a character moved to another account is checked and restored under that account', function()
    local C = vorp()
    C.command(0, 'rb snap 1') wipe()
    if official then sql("INSERT INTO users (identifier) VALUES ('steam:9')") end
    sql("UPDATE characters SET identifier = 'steam:9' WHERE charidentifier = 1")
    C.players[4] = { name = 'ada', ids = { 'steam:9' } }
    has(C.command(0, 'rb restore 1'), 'the player is online') has(C.command(0, 'rb confirm'), 'Not restored')
    C.players[4] = nil
    has(C.command(0, 'rb confirm'), 'Restored.') eq(value('SELECT identifier FROM loadout'), 'steam:9')
end)

test('vorp: gains stop naming someone whose gain was rolled back', function()
    local C = vorp()
    C.command(0, 'rb snap 1') ago(1, 60 * 30)
    sql('UPDATE characters SET money = 9000 WHERE charidentifier = 1') C.command(0, 'rb snap 1')
    has(C.command(0, 'rb gains'), 'Ada Moss')
    C.command(0, 'rb restore 1 replace money') has(C.command(0, 'rb confirm'), 'Restored.')
    has(C.command(0, 'rb gains'), 'Nobody gained')
end)

test('vorp: a framework error or restart does not stop periodic snapshots', function()
    local C, live = vorp()
    live[4] = { charIdentifier = 1, identifier = 'steam:1', firstname = 'Ada', lastname = 'Moss', money = 100, gold = 2, rol = 0, job = 'doctor' }
    C.players[4] = { name = 'ada', ids = { 'steam:1' } }
    C.emit(nil, 'vorp:SelectedCharacter', 4) C.run(3000)
    local core = C.env.Bridges.vorp.core
    C.env.Bridges.vorp.core = { getUser = function() error('stale reference') end }
    C.run(16 * 60000)
    live[4].money = 500
    C.emit(nil, 'onServerResourceStart', 'vorp_core')
    assert(C.env.Bridges.vorp.core ~= core and pcall(C.env.Bridges.vorp.core.getUser, 4), 'core is fetched again')
    C.run(16 * 60000)
    eq(value('SELECT COUNT(*) FROM rs_rollback_snapshots'), '2')
end)

test('vorp: items and guns that moved elsewhere are not duplicated', function()
    local C = vorp()
    C.command(0, 'rb snap 1')
    sql("UPDATE character_inventories SET inventory_type = 'stash_1' WHERE item_crafted_id = 11")
    sql("UPDATE loadout SET charidentifier = 2, identifier = 'steam:2' WHERE id = 7")
    local out = C.command(0, 'rb restore 1')
    has(out, 'skipped letter: now in "stash_1"') has(out, 'skipped WEAPON_REVOLVER_CATTLEMAN: now in "default" (character 2)')
    has(out, 'Nothing to restore')
end)

test('vorp: replace removes gains, and the undo snapshot reverses it', function()
    local C = vorp()
    C.command(0, 'rb snap 1')
    sql('UPDATE character_inventories SET amount = 50 WHERE item_crafted_id = 10')
    sql("INSERT INTO loadout (id, identifier, charidentifier, name) VALUES (8, 'steam:1', 1, 'WEAPON_DUPED')")
    sql("UPDATE characters SET money = 99999, job = 'marshal' WHERE charidentifier = 1")
    local out = C.command(0, 'rb restore 1 replace items,weapons,money,job')
    has(out, '- 45x bread') has(out, '- weapon WEAPON_DUPED') has(out, 'job restored') has(out, 'until it restarts')
    has(C.command(0, 'rb confirm'), 'rb restore 2 replace')
    eq(value('SELECT CONCAT_WS("/", money, job, jobgrade) FROM characters WHERE charidentifier = 1'), '100.50/doctor/3')
    eq(value('SELECT COUNT(*) FROM loadout'), '1')
    C.command(0, 'rb restore 2 replace items,weapons,money,job')
    has(C.command(0, 'rb confirm'), 'Restored.')
    eq(value('SELECT CONCAT_WS("/", money, job) FROM characters WHERE charidentifier = 1'), '99999.00/marshal')
    eq(value("SELECT SUM(amount) FROM character_inventories WHERE item_name = 'bread'"), '50')
    eq(value('SELECT COUNT(*) FROM loadout'), '2')
end)

test('vorp: refuses while online, connecting or just disconnected', function()
    local C, live = vorp()
    C.command(0, 'rb snap 1')
    wipe()
    C.players[4] = { name = 'ada', ids = { 'license:x', 'steam:1' } }
    C.command(0, 'rb restore 1')
    has(C.command(0, 'rb confirm'), 'the player is online')
    live[4] = nil
    C.emit(4, 'playerDropped', 'quit') C.players[4] = nil
    has(C.command(0, 'rb confirm'), 'just left')
    C.run(16000)
    C.players[99] = { name = 'ada', ids = { 'steam:1' } }
    C.emit(99, 'playerConnecting', 'ada', nil, {}) C.players[99] = nil
    has(C.command(0, 'rb confirm'), 'connecting right now')
    eq(value('SELECT COUNT(*) FROM loadout'), '0')
end)

test('vorp: confirm fails if the character changed after the preview', function()
    local C = vorp()
    C.command(0, 'rb snap 1')
    sql('UPDATE character_inventories SET amount = 2 WHERE item_crafted_id = 10')
    C.command(0, 'rb restore 1')
    sql('UPDATE character_inventories SET amount = 4 WHERE item_crafted_id = 10')
    has(C.command(0, 'rb confirm'), 'changed since the preview')
    eq(value("SELECT SUM(amount) FROM character_inventories WHERE item_name = 'bread'"), '4')
end)

test('vorp: a failed transaction changes nothing', function()
    local C = vorp()
    C.command(0, 'rb snap 1')
    wipe()
    C.command(0, 'rb restore 1')
    C.env.MySQL.failNext = true
    has(C.command(0, 'rb confirm'), 'Nothing was changed')
    eq(value('SELECT COUNT(*) FROM character_inventories'), '0')
    eq(value('SELECT COUNT(*) FROM rs_rollback_log'), '0')
end)

test('vorp: automatic snapshots use live money, skip unchanged, respect retention', function()
    local C, live = vorp()
    C.env.Config.KeepPerCharacter = 2
    live[3] = { charIdentifier = 1, identifier = 'steam:1', firstname = 'Ada', lastname = 'Moss', money = 321, gold = 2, rol = 0, job = 'doctor', jobGrade = 3, jobLabel = 'Doctor' }
    C.players[3] = { name = 'ada', ids = { 'steam:1' } }
    C.emit(nil, 'vorp:SelectedCharacter', 3) C.run(3000)
    has(C.command(0, 'rb list #3'), 'money 321.00')
    C.run(31 * 60000)
    eq(value('SELECT COUNT(*) FROM rs_rollback_snapshots'), '1', 'unchanged character')
    C.command(0, 'rb snap 1')
    for i = 1, 4 do live[3].money = 321 + i C.run(15 * 60000 + 1000) end
    eq(value('SELECT COUNT(*) FROM rs_rollback_snapshots WHERE pinned = 0'), '2')
    eq(value('SELECT COUNT(*) FROM rs_rollback_snapshots WHERE pinned = 1'), '1')
    ago(value('SELECT MIN(id) FROM rs_rollback_snapshots WHERE pinned = 0'), 60 * 24 * 15)
    C.run(15 * 60000 + 1000)
    eq(value('SELECT COUNT(*) FROM rs_rollback_snapshots WHERE pinned = 0'), '1', 'aged out')
end)

test('permissions: view does not allow restore', function()
    local C = vorp()
    C.players[5] = { name = 'mod', ids = { 'license:m' } }
    has(C.command(5, 'rb list 1'), 'permission')
    C.aces['5rs_rollback.view'] = true
    has(C.command(5, 'rb find moss'), '1  Ada Moss')
    has(C.command(5, 'rb restore 1'), 'permission')
    has(C.command(5, 'rb confirm'), 'permission')
end)

if official then Cfx.finish() end

---------------------------------------------------------------- RSG
local function rsg()
    reset()
    local inv = json.encode({
        { name = 'bread', amount = 5, info = { quality = 90 }, slot = 1 },
        { name = 'weapon_revolver', amount = 1, info = { serie = 'AB1', quality = 50 }, slot = 2 },
        { name = 'dollar', amount = 40, info = {}, slot = 3 },
        { name = 'satchel', amount = 1, info = {}, slot = 4 }, { name = 'satchel', amount = 1, info = {}, slot = 5 },
    })
    local function add(cid, license, first, items)
        sql(([[INSERT INTO players (citizenid, license, name, money, charinfo, job, gang, position, metadata, inventory, slots)
            VALUES ('%s', '%s', 'x', '{"cash":40,"bank":10}', '{"firstname":"%s","lastname":"Hale"}', '{"name":"vallaw","grade":{"level":2}}', '{"name":"none"}', '{}', '{}', '%s', 6)]])
            :format(cid, license, first, conn:escape(items)))
    end
    add('C1', 'license:1', 'Cy', inv)
    add('C2', 'license:2', 'Di', '[]')
    return boot({ ['rsg-core'] = { GetCoreObject = function() return { Functions = { GetPlayer = function() end } } end } })
end
local function inventory(cid)
    local bySlot = {}
    for _, it in ipairs(json.decode(value(("SELECT inventory FROM players WHERE citizenid = '%s'"):format(cid)))) do bySlot[it.slot] = it end
    return bySlot
end

test('rsg: restores items to their slots and leaves money items alone', function()
    local C = rsg()
    has(C.command(0, 'rb find cy hale'), 'C1  Cy Hale')
    C.command(0, 'rb snap C1')
    sql([[UPDATE players SET inventory = '[{"name":"dollar","amount":7,"info":[],"slot":1}]' WHERE citizenid = 'C1']])
    local out = C.command(0, 'rb restore 1')
    assert(not out:find('dollar'), 'money items belong to the money part')
    has(C.command(0, 'rb confirm'), 'Restored.')
    local inv = inventory('C1')
    eq(inv[1].name, 'dollar') eq(inv[1].amount, 7)
    eq(inv[2].info.serie, 'AB1') eq(inv[2].info.quality, 50)
    eq(inv[3].name, 'bread', 'slot 1 was taken, so bread uses the first slot nobody else needs')
    eq(inv[4].name, 'satchel') eq(inv[5].name, 'satchel')
end)

test('rsg: weapons and items are separate parts', function()
    local C = rsg()
    C.command(0, 'rb snap C1') sql("UPDATE players SET inventory = '[]' WHERE citizenid = 'C1'")
    local guns = C.command(0, 'rb restore 1 weapons')
    has(guns, 'weapon_revolver') assert(not guns:find('bread'))
    local items = C.command(0, 'rb restore 1 items')
    has(items, 'bread') assert(not items:find('weapon_revolver'))
end)

test('rsg: a gun held by an online player is seen before it is saved', function()
    local C = rsg()
    C.command(0, 'rb snap C1') sql("UPDATE players SET inventory = '[]' WHERE citizenid = 'C1'")
    C.players[2] = { name = 'di', ids = { 'license:2' } }
    C.env.Bridges.rsg.core.Functions.GetPlayer = function(src)
        return src == 2 and { PlayerData = { citizenid = 'C2', items = { [3] = { name = 'weapon_revolver', info = { serie = 'AB1' } } } } } or nil
    end
    has(C.command(0, 'rb restore 1 weapons'), 'serial AB1 now held by C2')
end)

test('rsg: a snapshot right after a character switch never mixes two characters', function()
    local C = rsg()
    local id = 'C1'
    C.players[3] = { name = 'cy', ids = { 'license:1' } }
    C.env.Bridges.rsg.core.Functions.GetPlayer = function(src)
        return src == 3 and { PlayerData = { citizenid = id, license = 'license:1', money = { cash = id == 'C1' and 40 or 9000 }, items = {} } } or nil
    end
    C.emit(nil, 'RSGCore:Server:PlayerLoaded', { PlayerData = { source = 3 } }) C.run(3000)
    id = 'C2'
    C.command(0, 'rb snap #3')
    eq(value("SELECT COUNT(*) FROM rs_rollback_snapshots WHERE char_id = 'C1' AND payload LIKE '%9000%'"), '0')
end)

test('rsg: a weapon serial held elsewhere is skipped, similar serials are not', function()
    local C = rsg()
    C.command(0, 'rb snap C1')
    sql("UPDATE players SET inventory = '[]' WHERE citizenid = 'C1'")
    sql([[UPDATE players SET inventory = '[{"name":"weapon_revolver","amount":1,"info":{"serie":"AB12"},"slot":1}]' WHERE citizenid = 'C2']])
    has(C.command(0, 'rb restore 1'), '+ 1x weapon_revolver')
    sql([[INSERT INTO inventories (identifier, items) VALUES ('stash_9', '[{"name":"weapon_revolver","info":{"serie":"AB1"},"slot":1}]')]])
    has(C.command(0, 'rb restore 1'), 'serial AB1 now in inventories "stash_9"')
end)

test('rsg: full inventory reports what did not fit', function()
    local C = rsg()
    C.command(0, 'rb snap C1')
    local full = {}
    for i = 1, 6 do full[i] = { name = 'rock', amount = 1, info = {}, slot = i } end
    sql(("UPDATE players SET inventory = '%s' WHERE citizenid = 'C1'"):format(json.encode(full)))
    has(C.command(0, 'rb restore 1'), 'skipped bread: no free slot')
end)

test('rsg: replace resets money, job and gang', function()
    local C = rsg()
    C.command(0, 'rb snap C1')
    sql([[UPDATE players SET money = '{"cash":5000,"bank":10}', job = '{"name":"none"}', gang = '{"name":"lemoyne"}' WHERE citizenid = 'C1']])
    has(C.command(0, 'rb restore 1 replace money,job'), 'cash 5000.00 -> 40.00')
    C.command(0, 'rb confirm')
    eq(json.decode(value("SELECT money FROM players WHERE citizenid = 'C1'")).cash, 40)
    eq(json.decode(value("SELECT job FROM players WHERE citizenid = 'C1'")).name, 'vallaw')
    eq(json.decode(value("SELECT gang FROM players WHERE citizenid = 'C1'")).name, 'none')
end)

Cfx.finish()
