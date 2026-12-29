-- A small stand-in for the Cfx server runtime: scheduler with a fake clock, events, commands, exports, oxmysql.
local json = require('dkjson')
local Cfx = {}

function Cfx.new(opts)
    opts = opts or {}
    local C = { now = 0, epoch = 1700000000, threads = {}, handlers = {}, commands = {}, exports = {}, printed = {}, client = {}, players = {}, aces = {}, convars = {}, http = {} }
    local env = setmetatable({}, { __index = _G })
    C.env = env

    env.json = { encode = function(v) return json.encode(v) end, decode = function(s) return (json.decode(s)) end }
    env.os = setmetatable({ time = function() return C.epoch + C.now // 1000 end }, { __index = os })
    env.print = function(...) C.printed[#C.printed + 1] = table.concat({ ... }, ' ') end
    env.Wait = function(ms) coroutine.yield(ms or 0) end
    local function resume(t)
        local ok, ms = coroutine.resume(t.co)
        if not ok then error(debug.traceback(t.co, ms), 0) end
        t.at = C.now + math.max(ms or 0, 1)
    end
    env.CreateThread = function(fn)
        local t = { co = coroutine.create(fn), at = C.now }
        C.threads[#C.threads + 1] = t
        resume(t)
    end
    env.AddEventHandler = function(name, fn)
        C.handlers[name] = C.handlers[name] or {}
        table.insert(C.handlers[name], fn)
    end
    env.RegisterNetEvent = function(name, fn) if fn then env.AddEventHandler(name, fn) end end
    env.TriggerEvent = function(name, ...) C.emit(nil, name, ...) end
    env.TriggerClientEvent = function(name, src, data) C.client[#C.client + 1] = { name = name, src = src, data = data } end
    env.RegisterCommand = function(name, fn) C.commands[name] = fn end
    env.exports = setmetatable({}, {
        __call = function(_, name, fn) C.exports[name] = fn end,
        __index = function(_, resource) return opts.exports and opts.exports[resource] end,
    })
    env.GetPlayers = function()
        local list = {}
        for id in pairs(C.players) do list[#list + 1] = tostring(id) end
        return list
    end
    env.GetPlayerName = function(id) local p = C.players[tonumber(id)] return p and p.name end
    env.GetPlayerIdentifiers = function(id) local p = C.players[tonumber(id)] return p and p.ids or {} end
    env.GetPlayerIdentifierByType = function(id, kind)
        for _, v in ipairs(env.GetPlayerIdentifiers(id)) do if v:match('^' .. kind .. ':') then return v end end
    end
    env.IsPlayerAceAllowed = function(id, ace) return C.aces[id .. ace] == true end
    env.GetConvar = function(name, default) return C.convars[name] or default end
    env.GetResourceState = function(name) return (name == 'oxmysql' or (opts.exports and opts.exports[name])) and 'started' or 'missing' end
    env.GetCurrentResourceName = function() return 'test' end
    env.GetGameTimer = function() return C.now end
    env.PerformHttpRequest = function(url, cb, _, body) C.http[#C.http + 1] = { url = url, body = body } cb(204) end

    function C.emit(source, name, ...)
        env.source = source
        for _, fn in ipairs(C.handlers[name] or {}) do
            local args = table.pack(...)
            env.CreateThread(function() fn(table.unpack(args, 1, args.n)) end)
        end
    end
    -- Advance the fake clock, running threads in time order.
    function C.run(ms)
        local stop = C.now + ms
        while true do
            local nextThread
            for i = #C.threads, 1, -1 do
                local t = C.threads[i]
                if coroutine.status(t.co) == 'dead' then table.remove(C.threads, i)
                elseif t.at <= stop and (not nextThread or t.at < nextThread.at) then nextThread = t end
            end
            if not nextThread then break end
            C.now = math.max(C.now, nextThread.at)
            resume(nextThread)
        end
        C.now = stop
    end
    function C.command(src, line)
        local args = {}
        for w in line:gmatch('%S+') do args[#args + 1] = w end
        local name = table.remove(args, 1)
        C.printed, C.client = {}, {}
        C.commands[name](src, args)
        C.run(0)
        local out = { table.unpack(C.printed) }
        for _, e in ipairs(C.client) do for _, l in ipairs(e.data) do out[#out + 1] = l end end
        return table.concat(out, '\n')
    end
    function C.load(root, files)
        for _, f in ipairs(files) do assert(loadfile(root .. '/' .. f, 't', env))() end
    end
    return C
end

-- oxmysql's await API over a real connection.
function Cfx.mysql(conn)
    local function fill(sql, params)
        local i, count = 0, select(2, sql:gsub('%?', ''))
        params = params or {}
        assert(#params == count, ('expected %d parameters, got %d: %s'):format(count, #params, sql))
        return (sql:gsub('%?', function()
            i = i + 1
            local v = params[i]
            if type(v) == 'number' then return (('%.17g'):format(v)) end
            if type(v) == 'boolean' then return v and '1' or '0' end
            assert(type(v) == 'string', 'cannot bind ' .. type(v))
            return "'" .. conn:escape(v) .. "'"
        end))
    end
    local function query(sql, params)
        local cur = assert(conn:execute(fill(sql, params)))
        if type(cur) == 'number' then return cur end
        local types, names, rows = cur:getcoltypes(), cur:getcolnames(), {}
        local row = cur:fetch({}, 'n')
        while row do
            local out = {}
            for i, name in ipairs(names) do
                local numeric = types[i]:match('^number') or types[i]:match('^int') or types[i]:match('^real')
                out[name] = numeric and row[i] and (math.tointeger(tonumber(row[i])) or tonumber(row[i])) or row[i]
            end
            rows[#rows + 1] = out
            row = cur:fetch({}, 'n')
        end
        cur:close()
        return rows
    end
    local M = { failNext = false }
    M.query = { await = query }
    M.single = { await = function(s, p) return query(s, p)[1] end }
    M.scalar = { await = function(s, p) local r = query(s, p)[1] return r and select(2, next(r)) end }
    M.insert = { await = function(s, p) query(s, p) return math.tointeger(tonumber(conn:getlastautoid())) end }
    M.transaction = { await = function(list)
        conn:execute('START TRANSACTION')
        local ok, err = pcall(function()
            for _, q in ipairs(list) do query(q.query, q.values) end
            if M.failNext then M.failNext = false error('forced failure') end
        end)
        conn:execute(ok and 'COMMIT' or 'ROLLBACK')
        M.lastError = err
        return ok
    end }
    return M
end

local passed, failed = 0, 0
function Cfx.test(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if ok then passed = passed + 1 else failed = failed + 1 end
    print((ok and 'ok   ' or 'FAIL ') .. name .. (ok and '' or '\n' .. err))
end
function Cfx.eq(got, want, what)
    if got ~= want then error(('%s: got %s, want %s'):format(what or 'value', tostring(got), tostring(want)), 2) end
end
function Cfx.has(text, part)
    if not text:find(part, 1, true) then error(('expected "%s" in:\n%s'):format(part, text), 2) end
end
function Cfx.finish()
    print(('%d passed, %d failed'):format(passed, failed))
    os.exit(failed == 0 and 0 or 1)
end
return Cfx
