package.path = 'tests/?.lua;' .. package.path
local Cfx = require('cfx')
local test, eq, has = Cfx.test, Cfx.eq, Cfx.has

local function boot(tune)
    local world = { reply = { find = 'No character found.', gains = 'Nobody gained', snap = 'Saved snapshot 5.', restore = 'Nothing to restore.' }, badToken = 401 }
    local exports = {
        vorp_core = {}, rs_bridge = {},
        rs_rollback = { Run = function(_, _, _, args) return { world.reply[args[1]] } end },
        rs_pulse = { GetSample = function() return world.sample end },
    }
    world.exports, world.sample = exports, { entities = 1, max_net_id = 2 }
    if tune then tune(world) end
    local C = Cfx.new({ exports = exports })
    local env = C.env
    C.convars.onesync, C.convars.rs_bridge_token = 'on', ('t'):rep(32)
    C.players[3] = { name = 'Ada', ids = {} }
    env.MySQL = { scalar = { await = function(_, p) return p[1] end }, transaction = { await = function() return true end } }
    env.promise = { new = function() return { resolve = function(self, v) self.value = v end } end }
    env.Citizen = { Await = function(p) return p.value end }
    env.PerformHttpRequest = function(url, cb, _, _, headers)
        eq(url, 'http://127.0.0.1:30120/rs_bridge/status')
        cb(headers.Authorization == 'Bearer ' .. ('t'):rep(32) and 200 or world.badToken, '{}')
    end
    C.load('resources/[rs]/rs_selftest', { 'main.lua' })
    return C
end

test('all checks pass on a healthy server', function() has(boot().command(0, 'rs_selftest'), '8 passed, 0 failed, 0 skipped') end)

test('problems fail, missing pieces skip', function()
    local out = boot(function(w)
        w.badToken, w.sample, w.reply.restore, w.exports.vorp_core = 200, nil, '+ 1x bread', {}
        w.reply.gains = 'That failed. See the server console.'
    end).command(0, 'rs_selftest')
    has(out, 'FAIL  a live character reads the same twice') has(out, 'expected 200 and 401, got 200 and 200')
    has(out, 'SKIP  rs_pulse takes samples') has(out, 'FAIL  rs_rollback gains')
    has(boot(function(w) w.exports.rs_rollback = nil end).command(0, 'rs_selftest'), '5 passed, 0 failed, 3 skipped')
end)

test('players cannot run it', function() eq(boot().command(3, 'rs_selftest'), '') end)
Cfx.finish()
