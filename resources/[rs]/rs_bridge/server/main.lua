-- http://127.0.0.1:30120/rs_bridge/... for the staff bot. Off until rs_bridge_token is set.
-- Whoever holds the token can kick players and restore characters, so requests must also come from an allowed address.
local MIN_TOKEN = 32
local MAX_BODY = 8192
-- In bytes. The bot allows 150 characters, and a character can take 4 bytes.
local MAX_TEXT = 600
local started = GetGameTimer()

local function log(fmt, ...) print(('[rs_bridge] ' .. fmt):format(...)) end

-- Compares every byte, so timing doesn't reveal how much of a guess was right.
local function same(a, b)
    if #a ~= #b then return false end
    local diff = 0
    for i = 1, #a do diff = diff | (a:byte(i) ~ b:byte(i)) end
    return diff == 0
end

local function addressAllowed(address)
    local host = tostring(address or ''):gsub(':%d+$', ''):gsub('[%[%]]', ''):gsub('^::ffff:', '')
    for allowed in GetConvar('rs_bridge_allow', '127.0.0.1,::1'):gmatch('[^,%s]+') do
        if host == allowed then return true end
    end
    return false
end

local function header(req, wanted)
    for name, value in pairs(req.headers or {}) do
        if name:lower() == wanted then return tostring(value) end
    end
    return ''
end

local function running(resource) return GetResourceState(resource) == 'started' end

local function text(value, max)
    if type(value) ~= 'string' then return nil end
    value = value:gsub('%c', ' '):match('^%s*(.-)%s*$')
    if value == '' or #value > max then return nil end
    return value
end

local function actorOf(body)
    local name, id = text(body.actorName, 100), text(body.actorId, 32)
    return name and id and id:match('^%d+$') and ('%s (discord:%s)'):format(name, id)
end

local routes = {}

routes['GET /status'] = function()
    local players = {}
    for _, src in ipairs(GetPlayers()) do
        players[#players + 1] = { id = tonumber(src), name = GetPlayerName(src) or '?', ping = GetPlayerPing(src) }
    end
    table.sort(players, function(a, b) return a.id < b.id end)
    local pulse
    if running('rs_pulse') then
        local ok, sample = pcall(function() return exports.rs_pulse:GetSample() end)
        if ok and sample then
            pulse = {
                entities = sample.entities, peds = sample.peds, vehicles = sample.vehicles, objects = sample.objects,
                maxNetId = sample.max_net_id, hitches = sample.hitches, worstHitchMs = sample.worst_hitch_ms, averagePing = sample.average_ping,
            }
        end
    end
    return 200, {
        players = players, maxPlayers = tonumber(GetConvar('sv_maxclients', '0')) or 0,
        uptimeSeconds = (GetGameTimer() - started) // 1000, pulse = pulse, rollback = running('rs_rollback'),
    }
end

routes['POST /kick'] = function(body, actor)
    local id, reason = math.tointeger(tonumber(body.id)), text(body.reason, MAX_TEXT)
    if not id or id < 1 or not reason then return 400, { error = 'id and reason are required' } end
    local name = GetPlayerName(id)
    if not name then return 404, { error = 'no player with that id is online' } end
    DropPlayer(tostring(id), 'Kicked: ' .. reason)
    log('%s kicked %s (id %d): %s', actor, name, id, reason)
    return 200, { name = name }
end

routes['POST /announce'] = function(body, actor)
    local message = text(body.message, MAX_TEXT)
    if not message then return 400, { error = 'message is required, up to 600 bytes' } end
    TriggerClientEvent('chat:addMessage', -1, { color = { 224, 170, 80 }, args = { 'Announcement', message } })
    log('%s announced: %s', actor, message)
    return 200, { players = #GetPlayers() }
end

routes['POST /rollback'] = function(body, actor)
    if not running('rs_rollback') then return 503, { error = 'rs_rollback is not running' } end
    local session, args = text(body.session, 40), {}
    if not session or type(body.args) ~= 'table' then return 400, { error = 'session and args are required' } end
    for i, value in ipairs(body.args) do
        args[i] = text(value, 256)
        if not args[i] or i > 8 then return 400, { error = 'invalid args' } end
    end
    local lines, waiting = exports.rs_rollback:Run(session, actor, args)
    return 200, { lines = lines, waiting = waiting == true }
end

SetHttpHandler(function(req, res)
    local function send(code, data)
        res.writeHead(code, { ['Content-Type'] = 'application/json' })
        res.send(json.encode(data))
    end
    local token = GetConvar('rs_bridge_token', '')
    if #token < MIN_TOKEN then return send(404, { error = 'not found' }) end
    if not addressAllowed(req.address) then return send(403, { error = 'address not allowed' }) end
    if not same(header(req, 'authorization'), 'Bearer ' .. token) then return send(401, { error = 'wrong token' }) end
    local route = routes[('%s %s'):format(req.method, req.path)]
    if not route then return send(404, { error = 'not found' }) end

    local function run(...)
        local args = table.pack(...)
        CreateThread(function()
            local result = table.pack(pcall(route, table.unpack(args, 1, args.n)))
            if result[1] then return send(result[2], result[3]) end
            log('%s %s failed: %s', req.method, req.path, result[2])
            send(500, { error = 'internal error, see the server console' })
        end)
    end
    if req.method == 'GET' then return run() end
    req.setDataHandler(function(raw)
        if #raw > MAX_BODY then return send(413, { error = 'too large' }) end
        local ok, body = pcall(json.decode, raw)
        if not ok or type(body) ~= 'table' then return send(400, { error = 'invalid JSON' }) end
        local actor = actorOf(body)
        if not actor then return send(400, { error = 'actorId and actorName are required' }) end
        run(body, actor)
    end)
end)

local length = #GetConvar('rs_bridge_token', '')
if length == 0 then log('disabled: rs_bridge_token is not set')
elseif length < MIN_TOKEN then log('disabled: rs_bridge_token must be at least %d characters', MIN_TOKEN) end
