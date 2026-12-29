package.path = 'tests/?.lua;' .. package.path
local Cfx, new = require('cfx'), require('bridge_env')
local test, eq, has = Cfx.test, Cfx.eq, Cfx.has
local TOKEN = ('k'):rep(32)
local AUTH = { authorization = 'Bearer ' .. TOKEN }

local function boot()
    local C = new()
    C.convars.rs_bridge_token = TOKEN
    return C
end
local function post(C, path, body) return C.request({ method = 'POST', path = path, headers = AUTH, body = body }) end

test('off without a token or with a short one', function()
    local C = new()
    eq(C.request({ method = 'GET', path = '/status', headers = { authorization = 'Bearer ' } }).status, 404)
    C.convars.rs_bridge_token = 'short'
    eq(C.request({ method = 'GET', path = '/status', headers = { authorization = 'Bearer short' } }).status, 404)
end)

test('refuses other addresses even with the right token, and wrong tokens from allowed ones', function()
    local C = boot()
    local function get(address, headers) return C.request({ method = 'GET', path = '/status', address = address, headers = headers }).status end
    eq(get('203.0.113.9:4000', AUTH), 403) eq(get('127.0.0.10:1', AUTH), 403) eq(get(false, AUTH), 200)
    eq(get('[::1]:4000', AUTH), 200) eq(get('[::ffff:127.0.0.1]:4000', AUTH), 200)
    eq(get('127.0.0.1:1', {}), 401) eq(get('127.0.0.1:1', { Authorization = 'Bearer ' .. ('j'):rep(32) }), 401)
    C.convars.rs_bridge_allow = '203.0.113.9'
    eq(get('203.0.113.9:4000', AUTH), 200) eq(get('127.0.0.1:1', AUTH), 403)
end)

test('status lists players and health', function()
    local got = boot().request({ method = 'GET', path = '/status', headers = AUTH })
    eq(got.status, 200) has(got.body, '"maxNetId":99') has(got.body, '"id":7')
end)

test('kick needs an online player, a reason and an actor', function()
    local C = boot()
    eq(post(C, '/kick', '{"id":7,"reason":"afk"}').status, 400)
    eq(post(C, '/kick', '{"id":7,"reason":" ","actorId":"5","actorName":"ada"}').status, 400)
    eq(post(C, '/kick', '{"id":8,"reason":"afk","actorId":"5","actorName":"ada"}').status, 404)
    eq(#C.dropped, 0)
    eq(post(C, '/kick', '{"id":7,"reason":"afk","actorId":"5","actorName":"ada"}').status, 200)
    eq(C.dropped[1], '7 Kicked: afk')
end)

test('the longest text the bot allows fits in any language', function()
    local C = boot()
    local who = ',"actorId":"5","actorName":"ada"}'
    local longest = ('\u{1F434}'):rep(150)
    eq(post(C, '/kick', '{"id":7,"reason":"' .. longest .. '"' .. who).status, 200)
    eq(post(C, '/announce', '{"message":"' .. longest .. '"' .. who).status, 200)
    eq(post(C, '/rollback', '{"session":"1","args":["find","' .. ('\u{1F434}'):rep(50) .. '"]' .. who).status, 200)
end)

test('rollback passes session and actor, validates args and hides errors', function()
    local C = boot()
    local who = ',"actorId":"5","actorName":"ada"}'
    has(post(C, '/rollback', '{"session":"1","args":["list","42"]' .. who).body, 'ran list 42 as ada (discord:5)')
    eq(post(C, '/rollback', '{"session":"1","args":["list",{}]' .. who).status, 400)
    local got = post(C, '/rollback', '{"session":"1","args":["boom"]' .. who)
    eq(got.status, 500) assert(not got.body:find('secret'))
    eq(#C.calls, 2)
end)

test('bad bodies, methods and paths', function()
    local C = boot()
    eq(post(C, '/kick', 'nope').status, 400) eq(post(C, '/kick', ('x'):rep(9000)).status, 413) eq(post(C, '/status', '{"actorId":"1","actorName":"a"}').status, 404)
    eq(C.request({ method = 'GET', path = '/kick', headers = AUTH }).status, 404)
end)

Cfx.finish()
