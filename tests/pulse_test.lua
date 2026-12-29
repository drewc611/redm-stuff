package.path = 'tests/?.lua;' .. package.path
local Cfx = require('cfx')
local test, eq, has = Cfx.test, Cfx.eq, Cfx.has

local function boot(tune)
    local C = Cfx.new()
    local env, world = C.env, {}
    C.world = world
    local function pool(kind)
        return function()
            local list = {}
            for id, e in pairs(world) do if e.kind == kind then list[#list + 1] = id end end
            return list
        end
    end
    env.GetAllPeds, env.GetAllVehicles, env.GetAllObjects = pool(1), pool(2), pool(3)
    env.DoesEntityExist = function(id) return world[id] ~= nil end
    env.IsPedAPlayer = function(id) return world[id].player == true end
    env.GetEntityType = function(id) return world[id].kind end
    env.GetEntityModel = function(id) return world[id].model or -1 end
    env.NetworkGetNetworkIdFromEntity = function(id) return world[id].net or id end
    env.NetworkGetFirstEntityOwner = function(id) return world[id].owner end
    env.NetworkGetEntityOwner = env.NetworkGetFirstEntityOwner
    env.DeleteEntity = function(id) world[id] = nil end
    env.GetPlayerPing = function() return 40 end
    env.CancelEvent = function() C.cancelled = (C.cancelled or 0) + 1 end
    env.SetHttpHandler = function(fn) C.handler = fn end
    C.convars.onesync = 'on'
    C.load('resources/[rs]/rs_pulse', { 'config.lua', 'server/core.lua' })
    if tune then tune(env.Config) end
    C.load('resources/[rs]/rs_pulse', { 'server/main.lua' })
    C.alerts = {}
    env.AddEventHandler('rs_pulse:alert', function(kind, text) C.alerts[#C.alerts + 1] = kind .. ': ' .. text end)
    return C
end

test('network id alert fires once, then re-arms after recovery', function()
    local C = boot()
    C.world[1] = { kind = 1, owner = 2, net = 8100 }
    C.run(46000)
    eq(#C.alerts, 1) has(C.alerts[1], 'max_net_id is 8100')
    C.world[1].net = 100 C.run(15000)
    C.world[1].net = 7600 C.run(15000)
    eq(#C.alerts, 2)
end)

test('sample counts entities, skips player peds, summary prints', function()
    local C = boot()
    C.players[2] = { name = 'Ada', ids = {} }
    C.world[1] = { kind = 1, owner = 2, player = true }
    C.world[2] = { kind = 1, owner = 2 }
    C.world[3] = { kind = 2, owner = 2 }
    C.world[4] = { kind = 3, owner = -1 }
    C.run(16000)
    has(C.command(0, 'pulse'), 'Entities 3 (peds 1, vehicles 1, objects 1)')
    has(C.command(0, 'pulse owners'), '2  Ada (id 2)')
    has(C.command(0, 'pulse models'), '3  model 0xFFFFFFFF')
end)

test('spawn flood alerts once and blocks only when configured', function()
    local C = boot(function(c) c.Spawn.AlertAt = 3 c.Spawn.BlockAt = 4 end)
    C.world[1] = { kind = 3, owner = 6 }
    for _ = 1, 6 do C.emit(nil, 'entityCreating', 1) end
    eq(#C.alerts, 1) eq(C.cancelled, 2)
    C.run(11000)
    C.emit(nil, 'entityCreating', 1)
    eq(C.cancelled, 2, 'new window')
    local D = boot()
    D.world[1] = { kind = 3, owner = 6 }
    for _ = 1, 500 do D.emit(nil, 'entityCreating', 1) end
    eq(D.cancelled, nil, 'blocking is off by default')
end)

test('clear deletes one owner only, never player peds, and needs its own permission', function()
    local C = boot()
    C.world[1] = { kind = 1, owner = 6, player = true }
    C.world[2] = { kind = 1, owner = 6 }
    C.world[3] = { kind = 3, owner = 6 }
    C.world[4] = { kind = 3, owner = 7 }
    C.aces['9rs_pulse.view'] = true
    has(C.command(9, 'pulse clear 6'), 'permission')
    has(C.command(0, 'pulse clear 6'), 'Deleted 2')
    assert(C.world[1] and C.world[4] and not C.world[2] and not C.world[3])
    has(C.command(0, 'pulse clear -1'), 'Usage')
end)

test('hitch statistics', function()
    local C = boot()
    local s = C.env.Core.hitchStats({ 0, 5, 200, 1500 }, 150)
    eq(s.hitches, 2) eq(s.worst_hitch_ms, 1500) eq(s.p95_late_ms, 1500)
    eq(C.env.Core.percentile({}, 0.95), 0)
end)

test('metrics endpoint is off without a token and checks it when set', function()
    local C = boot()
    local function get(path, auth)
        local got = {}
        C.handler({ path = path, method = 'GET', headers = { Authorization = auth } },
            { writeHead = function(code) got.code = code end, send = function(body) got.body = body end })
        return got
    end
    C.run(16000)
    eq(get('/metrics', 'Bearer ').code, 404)
    C.convars.rs_pulse_token = 'abc'
    eq(get('/metrics').code, 401) eq(get('/metrics', 'Bearer abd').code, 401) eq(get('/x', 'Bearer abc').code, 404)
    local ok = get('/metrics', 'Bearer abc')
    eq(ok.code, 200) has(ok.body, 'redm_entities 0\n')
end)

Cfx.finish()
