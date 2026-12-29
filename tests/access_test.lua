package.path = 'tests/?.lua;' .. package.path
local Cfx = require('cfx')
local test, eq = Cfx.test, Cfx.eq

local V = {}
V.__index = V
V.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, V) end
V.__len = function(a) return math.sqrt(a.x ^ 2 + a.y ^ 2 + a.z ^ 2) end
local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end

local function boot(saved)
    local C = Cfx.new()
    local env = C.env
    C.ui, C.nui, C.kvp, C.pos, C.shooting, C.talking = {}, {}, saved, { [1] = vec(0, 0, 0) }, {}, {}
    env.vector3 = vec
    env.GetResourceKvpString = function() return C.kvp end
    env.SetResourceKvp = function(_, v) C.kvp = v end
    env.SendNUIMessage = function(m) C.ui[#C.ui + 1] = m end
    env.RegisterNUICallback = function(n, fn) C.nui[n] = function(d) fn(d, function() end) end end
    env.SetNuiFocus = function(f) C.focus = f end
    env.GetGameplayCamRot = function() return vec(0, 0, 0) end
    env.GetEntityCoords = function(p) return C.pos[p] end
    env.DoesEntityExist = function(p) return C.pos[p] ~= nil end
    env.PlayerPedId = function() return 1 end
    env.PlayerId = function() return 1 end
    env.GetPlayerPed = function(p) return p end
    env.GetPlayerServerId = function(p) return p end
    env.IsPedShooting = function(p) return C.shooting[p] == true end
    env.MumbleIsPlayerTalking = function(p) return C.talking[p] == true end
    local function all() local l = {} for p in pairs(C.pos) do l[#l + 1] = p end return l end
    env.GetGamePool, env.GetActivePlayers = all, all
    C.load('resources/[rs]/rs_access', { 'config.lua', 'client/cues.lua', 'client/main.lua' })
    function C.count(kind) local n = 0 for _, m in ipairs(C.ui) do if m.type == kind then n = n + 1 end end return n end
    return C
end

test('directions are relative to the camera and wrap', function()
    local d = boot().env.Cues.direction
    local function name(...) return (select(2, d(...))) end
    eq(name(0, 10, 0), 'ahead') eq(name(10, 0, 0), 'right') eq(name(0, -10, 0), 'behind') eq(name(-10, 0, 0), 'left')
    eq(name(10, 10, 0), 'ahead right') eq(name(-10, 10, 0), 'ahead left')
    eq(name(-10, 0, 90), 'ahead', 'yaw 90 looks west') eq(name(0, 10, 90), 'right') eq(name(0, 10, -90), 'left')
    eq(name(-0.1, 10, 0), 'ahead') eq(name(0, 10, 359), 'ahead')
end)

test('bad saved settings fall back to defaults', function()
    for _, saved in ipairs({ '{broken', '"text"', '{"scale":99,"palette":"nope","voice":"yes"}' }) do
        local s = boot(saved).exports.GetSettings()
        eq(s.palette, 'standard') eq(s.voice, false) assert(s.scale <= 2.0)
    end
end)

test('gunfire cue: opt-in, in range only, throttled, no self cue', function()
    local C = boot()
    C.nui.ready()
    C.pos[2], C.pos[3] = vec(50, 0, 0), vec(900, 0, 0)
    C.shooting = { [1] = true, [2] = true, [3] = true }
    C.run(2000)
    eq(C.count('cue'), 0, 'off by default')
    C.nui.save({ gunfire = true })
    C.run(2000)
    local n = C.count('cue')
    assert(n >= 2 and n <= 5, 'throttled to about two a second, got ' .. n)
    for _, m in ipairs(C.ui) do if m.type == 'cue' then eq(m.label, 'Gunfire right') end end
end)

test('voice cue respects range and hides the id', function()
    local C = boot('{"voice":true}')
    C.nui.ready()
    C.pos[2], C.pos[3] = vec(0, 10, 0), vec(0, 100, 0)
    C.talking = { [2] = true, [3] = true }
    C.run(400)
    assert(C.count('cue') > 0)
    for _, m in ipairs(C.ui) do if m.type == 'cue' then eq(m.label, 'Voice ahead') end end
end)

test('captions, colours and menu focus', function()
    local C = boot()
    C.nui.ready()
    C.exports.Caption('Hello', 'Ada')
    eq(C.count('caption'), 1)
    C.nui.save({ captions = false, palette = 'contrast' })
    C.exports.Caption('Hello')
    eq(C.count('caption'), 1) eq(C.exports.GetColor('warning'), '#FFFF00')
    C.command(1, 'access') eq(C.focus, true)
    C.nui.close() eq(C.focus, false)
end)

Cfx.finish()
