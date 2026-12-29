-- Pure functions: no natives, so tests/ can run them under plain Lua.
Core = {}

function Core.percentile(values, p)
    if #values == 0 then return 0 end
    local sorted = { table.unpack(values) }
    table.sort(sorted)
    return sorted[math.max(1, math.ceil(#sorted * p))]
end

function Core.hitchStats(late, limit)
    local count, worst = 0, 0
    for _, ms in ipairs(late) do
        if ms >= limit then count = count + 1 end
        if ms > worst then worst = ms end
    end
    return { hitches = count, worst_hitch_ms = worst, p95_late_ms = Core.percentile(late, 0.95) }
end

-- Returns the alerts that newly crossed their limit. `firing` carries state between calls.
function Core.evaluate(sample, limits, firing)
    local alerts = {}
    for name, limit in pairs(limits) do
        local value = sample[name]
        if limit and value then
            if value >= limit and not firing[name] then
                firing[name] = true
                alerts[#alerts + 1] = { name = name, value = value, limit = limit }
            elseif value < limit * 0.9 then
                firing[name] = nil
            end
        end
    end
    table.sort(alerts, function(a, b) return a.name < b.name end)
    return alerts
end

-- Fixed-window spawn counter. Returns the count in the window and whether this spawn is the one that hits alertAt.
function Core.countSpawn(windows, owner, now, spawn)
    local w = windows[owner]
    if not w or now - w.start >= spawn.WindowSeconds * 1000 then
        w = { start = now, count = 0 }
        windows[owner] = w
    end
    w.count = w.count + 1
    return w.count, w.count == spawn.AlertAt
end

function Core.top(counts, n)
    local list = {}
    for key, count in pairs(counts) do list[#list + 1] = { key = key, count = count } end
    table.sort(list, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return tostring(a.key) < tostring(b.key)
    end)
    for i = #list, n + 1, -1 do list[i] = nil end
    return list
end

local METRICS = {
    'players', 'average_ping', 'entities', 'peds', 'vehicles', 'objects', 'max_net_id', 'hitches', 'worst_hitch_ms', 'p95_late_ms',
}

function Core.prometheus(sample)
    local out = {}
    for _, name in ipairs(METRICS) do
        if sample[name] then
            out[#out + 1] = ('# TYPE redm_%s gauge'):format(name)
            out[#out + 1] = ('redm_%s %.10g'):format(name, sample[name])
        end
    end
    return table.concat(out, '\n') .. '\n'
end
