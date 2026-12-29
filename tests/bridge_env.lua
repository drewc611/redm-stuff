-- Loads the real rs_bridge into the fake runtime. Used by bridge_test.lua and, over stdin, by the bots' tests.
local Cfx = require('cfx')
return function()
    local calls = {}
    local C = Cfx.new({ exports = {
        rs_pulse = { GetSample = function()
            return {
                entities = 10, peds = 5, vehicles = 3, objects = 2, max_net_id = 99,
                hitches = 1, worst_hitch_ms = 160, average_ping = 40.5, owners = { [2] = 9 },
            }
        end },
        rs_rollback = { Run = function(_, session, actor, args)
            calls[#calls + 1] = { session = session, actor = actor, args = args }
            if args[1] == 'boom' then error('secret detail') end
            return { 'ran ' .. table.concat(args, ' ') .. ' as ' .. actor }, args[1] == 'restore'
        end },
    } })
    C.calls, C.dropped = calls, {}
    C.players[7] = { name = 'Ada `Moss`', ids = {} }
    C.env.GetPlayerPing = function() return 40 end
    C.env.DropPlayer = function(id, reason) C.dropped[#C.dropped + 1] = id .. ' ' .. reason end
    C.env.SetHttpHandler = function(fn) C.handler = fn end
    C.load('resources/[rs]/rs_bridge', { 'server/main.lua' })
    function C.request(r)
        local got = {}
        C.handler({
            method = r.method, path = r.path, headers = r.headers or {}, address = r.address or '127.0.0.1:5000',
            setDataHandler = function(fn) fn(r.body or '') end,
        }, { writeHead = function(code) got.status = code end, send = function(body) got.body = body end })
        return got
    end
    return C
end
