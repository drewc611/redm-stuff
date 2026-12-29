-- Console only: ensure rs_selftest, then rs_selftest. It changes no player data.
-- With a VORP player online it saves one extra snapshot, to check that a character reads the same twice.
local function running(resource) return GetResourceState(resource) == 'started' end

local function get(url, token)
    local result = promise.new()
    PerformHttpRequest(url, function(status, body) result:resolve({ status = status, body = body }) end, 'GET', '',
        { Authorization = 'Bearer ' .. token })
    return Citizen.Await(result)
end

local function rollback(...)
    local lines = exports.rs_rollback:Run('selftest', 'rs_selftest', { ... })
    return table.concat(lines, '\n')
end

-- Each check returns true, or false and what to do about it, or nil and why it was skipped.
local checks = {
    { 'OneSync is on', function()
        return GetConvar('onesync', 'off') ~= 'off', 'turn OneSync on in txAdmin or with +set onesync on'
    end },
    { 'database answers', function()
        if not running('oxmysql') then return false, 'oxmysql is not started' end
        return MySQL.scalar.await('SELECT ?', { 7 }) == 7, 'unexpected answer from oxmysql'
    end },
    { 'database transactions work', function()
        return MySQL.transaction.await({ { query = 'SELECT ?', values = { 1 } } }) == true, 'oxmysql refused a transaction'
    end },
    { 'rs_rollback is ready', function()
        if not running('rs_rollback') then return nil, 'not started' end
        local ok, text = pcall(rollback, 'find', 'zz')
        return ok and not text:find('failed'), 'look for [rs_rollback] lines at startup: ' .. tostring(text)
    end },
    { 'rs_rollback gains query runs', function()
        if not running('rs_rollback') then return nil, 'not started' end
        local text = rollback('gains', '24')
        return not text:find('failed'), text
    end },
    { 'a live character reads the same twice', function()
        if not running('rs_rollback') or not running('vorp_core') then return nil, 'needs rs_rollback and VORP' end
        local src = GetPlayers()[1]
        if not src then return nil, 'join with a character and run this again' end
        local id = rollback('snap', '#' .. src):match('Saved snapshot (%d+)')
        if not id then return nil, 'player ' .. src .. ' has no character loaded yet' end
        local text = rollback('restore', id)
        return text:find('Nothing to restore', 1, true) ~= nil, 'a snapshot taken just now differs from the database:\n' .. text
    end },
    { 'rs_pulse takes samples', function()
        if not running('rs_pulse') then return nil, 'not started' end
        local sample = exports.rs_pulse:GetSample()
        if not sample then return nil, 'no sample yet, wait 15 seconds and run this again' end
        return type(sample.entities) == 'number' and type(sample.max_net_id) == 'number', 'the sample is incomplete'
    end },
    { 'rs_bridge answers its token and nobody else', function()
        if not running('rs_bridge') then return nil, 'not started' end
        local token = GetConvar('rs_bridge_token', '')
        if #token < 32 then return nil, 'rs_bridge_token is not set, or shorter than 32 characters' end
        local url = ('http://127.0.0.1:%s/rs_bridge/status'):format(GetConvar('netPort', '30120'))
        local good, bad = get(url, token), get(url, ('x'):rep(#token))
        if good.status == 403 then return false, '127.0.0.1 is not in rs_bridge_allow, or the server sees this request from another address' end
        return good.status == 200 and bad.status == 401, ('expected 200 and 401, got %s and %s from %s'):format(good.status, bad.status, url)
    end },
}

RegisterCommand('rs_selftest', function(src)
    if src ~= 0 then return end
    CreateThread(function()
        local count = { PASS = 0, FAIL = 0, SKIP = 0 }
        for _, check in ipairs(checks) do
            local ran, ok, note = pcall(check[2])
            if not ran then ok, note = false, ok end
            local result = ok and 'PASS' or ok == nil and 'SKIP' or 'FAIL'
            count[result] = count[result] + 1
            print(('%s  %s%s'):format(result, check[1], result == 'PASS' and '' or ': ' .. tostring(note)))
        end
        print(('%d passed, %d failed, %d skipped'):format(count.PASS, count.FAIL, count.SKIP))
    end)
end, true)
print('Type rs_selftest in this console to run the checks.')
