-- Pure functions: no natives and no database, so tests/ can run them under plain Lua.
Plan = {}

-- Stable text form of any JSON-like value. Key order never matters and 1 equals 1.0.
function Plan.canonical(v)
    local t = type(v)
    if t == 'table' then
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b)
            return tostring(a) < tostring(b)
        end)
        local out = {}
        for i, k in ipairs(keys) do
            out[i] = tostring(k) .. '=' .. Plan.canonical(v[k])
        end
        return '{' .. table.concat(out, ',') .. '}'
    elseif t == 'number' then
        return ('%.10g'):format(v)
    elseif t == 'string' then
        return ('%q'):format(v)
    end
    return tostring(v)
end

-- Two items with the same key are interchangeable. A weapon serial identifies one physical object.
function Plan.itemKey(item)
    local meta = item.meta or {}
    if meta.serie then return item.name .. '#' .. tostring(meta.serie) end
    local kept = {}
    for k, v in pairs(meta) do
        if not Config.IgnoreMeta[k] then kept[k] = v end
    end
    return item.name .. Plan.canonical(kept)
end

local function totals(items)
    local sum = {}
    for _, item in ipairs(items) do
        local key = Plan.itemKey(item)
        sum[key] = (sum[key] or 0) + item.amount
    end
    return sum
end

-- Walks `source` and takes entries until each key's quota is used up, keeping original stack sizes.
local function take(source, quota)
    local out = {}
    for _, item in ipairs(source) do
        local key = Plan.itemKey(item)
        local left = quota[key] or 0
        if left > 0 then
            local amount = math.min(item.amount, left)
            quota[key] = left - amount
            out[#out + 1] = { item = item, amount = amount }
        end
    end
    return out
end

-- merge:   only give back what is missing. Never takes anything away.
-- replace: also remove whatever the character has gained since the snapshot.
function Plan.items(current, wanted, mode)
    local have, want = totals(current), totals(wanted)
    local missing, surplus = {}, {}
    for key, n in pairs(want) do missing[key] = n - (have[key] or 0) end
    for key, n in pairs(have) do surplus[key] = n - (want[key] or 0) end
    return {
        add = take(wanted, missing),
        remove = mode == 'replace' and take(current, surplus) or {},
    }
end

-- Rows are matched by id, then by serial: vorp_inventory gives a gun a new id when it is picked up off the ground.
function Plan.weapons(current, wanted, mode)
    local byId, plan = {}, { add = {}, remove = {} }
    for _, w in ipairs(wanted) do byId[w.id] = true end
    local held, loose = {}, {}
    for _, w in ipairs(current) do
        held[w.id] = true
        if not byId[w.id] then loose[#loose + 1] = w end
    end
    local function sameGun(w)
        if (w.serial_number or '') == '' then return nil end
        for i, other in ipairs(loose) do
            if other.name == w.name and other.serial_number == w.serial_number then return i end
        end
    end
    for _, w in ipairs(wanted) do
        if not held[w.id] then
            local i = sameGun(w)
            if i then table.remove(loose, i) else plan.add[#plan.add + 1] = w end
        end
    end
    if mode == 'replace' then plan.remove = loose end
    return plan
end

-- merge only ever raises a balance.
function Plan.money(current, wanted, mode)
    local changes = {}
    for kind, target in pairs(wanted) do
        local now = tonumber(current[kind]) or 0
        target = tonumber(target)
        if target and (mode == 'replace' and target ~= now or target > now) then
            changes[#changes + 1] = { kind = kind, from = now, to = target }
        end
    end
    table.sort(changes, function(a, b) return a.kind < b.kind end)
    return changes
end

-- Loose ammunition, stored as { type = count }. Returns nil when nothing changes.
function Plan.ammo(current, wanted, mode)
    local result, changes = {}, {}
    if mode ~= 'replace' then
        for kind, n in pairs(current) do result[kind] = n end
    end
    for kind, n in pairs(wanted) do
        result[kind] = mode == 'replace' and n or math.max(tonumber(current[kind]) or 0, tonumber(n) or 0)
    end
    local kinds = {}
    for kind in pairs(current) do kinds[kind] = true end
    for kind in pairs(result) do kinds[kind] = true end
    for kind in pairs(kinds) do
        local from, to = tonumber(current[kind]) or 0, tonumber(result[kind]) or 0
        if from ~= to then changes[#changes + 1] = { kind = kind, from = from, to = to } end
    end
    if #changes == 0 then return nil end
    table.sort(changes, function(a, b) return a.kind < b.kind end)
    return { result = result, changes = changes }
end

-- Everything countable in a snapshot, as { name = total }. Balances are prefixed with $.
function Plan.totals(state)
    local sums = {}
    local function add(name, n) sums[name] = (sums[name] or 0) + (tonumber(n) or 0) end
    for kind, n in pairs(state.money or {}) do add('$' .. kind, n) end
    for _, item in ipairs(state.items or {}) do add(item.name, item.amount) end
    for _, weapon in ipairs(state.weapons or {}) do add(weapon.name, 1) end
    return sums
end

-- What grew between two Plan.totals. `wanted` is a balance, item or weapon name; without it, only balances count.
function Plan.gains(before, after, wanted)
    local list = {}
    for name, now in pairs(after) do
        local plain = name:gsub('^%$', '')
        local match = wanted and plain:lower() == wanted:lower() or not wanted and name:sub(1, 1) == '$'
        local was = before[name] or 0
        if match and now > was then list[#list + 1] = { name = plain, from = was, to = now, gain = now - was } end
    end
    return list
end

-- `isWeapon` is for frameworks that keep guns among the items: it decides which part each item belongs to.
function Plan.build(current, snapshot, mode, parts, isWeapon)
    local plan = {
        mode = mode,
        parts = parts,
        items = { add = {}, remove = {} },
        weapons = { add = {}, remove = {} },
        money = {},
        skipped = {},
    }
    local function ofPart(items)
        if not isWeapon then return parts.items and items or {} end
        local out = {}
        for _, item in ipairs(items) do
            if parts[isWeapon(item) and 'weapons' or 'items'] then out[#out + 1] = item end
        end
        return out
    end
    plan.items = Plan.items(ofPart(current.items), ofPart(snapshot.items), mode)
    if parts.weapons then
        plan.weapons = Plan.weapons(current.weapons, snapshot.weapons, mode)
        if current.ammo and snapshot.ammo then plan.ammo = Plan.ammo(current.ammo, snapshot.ammo, mode) end
    end
    if parts.money then plan.money = Plan.money(current.money, snapshot.money, mode) end
    if parts.job and Plan.canonical(current.job) ~= Plan.canonical(snapshot.job) then plan.job = snapshot.job end
    return plan
end

function Plan.isEmpty(plan)
    return #plan.items.add == 0 and #plan.items.remove == 0
        and #plan.weapons.add == 0 and #plan.weapons.remove == 0
        and #plan.money == 0 and plan.job == nil and plan.ammo == nil
end

function Plan.describe(plan)
    local lines = {}
    local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
    for _, e in ipairs(plan.items.add) do add('+ %dx %s', e.amount, e.item.name) end
    for _, e in ipairs(plan.items.remove) do add('- %dx %s', e.amount, e.item.name) end
    for _, w in ipairs(plan.weapons.add) do add('+ weapon %s (id %s)', w.name, w.id) end
    for _, w in ipairs(plan.weapons.remove) do add('- weapon %s (id %s)', w.name, w.id) end
    for _, a in ipairs(plan.ammo and plan.ammo.changes or {}) do add('~ ammo %s %d -> %d', a.kind, a.from, a.to) end
    for _, m in ipairs(plan.money) do add('~ %s %.2f -> %.2f', m.kind, m.from, m.to) end
    if plan.job then add('~ job restored to snapshot value') end
    for _, s in ipairs(plan.skipped) do add('! skipped %s: %s', s.name, s.reason) end
    return lines
end

-- "/rb restore 12 replace items,money" -> mode, parts, error
function Plan.parseOptions(args, first)
    local mode, parts = 'merge', nil
    local valid = { items = true, weapons = true, money = true, job = true }
    for i = first, #args do
        local arg = args[i]:lower()
        if arg == 'merge' or arg == 'replace' then
            mode = arg
        else
            parts = parts or {}
            for name in arg:gmatch('[^,]+') do
                if not valid[name] then return nil, nil, ('unknown option "%s"'):format(name) end
                parts[name] = true
            end
        end
    end
    if not parts then
        parts = {}
        for _, name in ipairs(Config.DefaultParts) do parts[name] = true end
    end
    return mode, parts
end
