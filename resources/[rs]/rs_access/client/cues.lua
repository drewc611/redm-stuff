-- Pure functions: no natives, so tests/ can run them under plain Lua.
Cues = {}

local NAMES = { 'ahead', 'ahead right', 'right', 'behind right', 'behind', 'behind left', 'left', 'ahead left' }

-- Eight-way direction from the listener to a sound, relative to where the camera points.
-- Game headings run counter-clockwise from north (+y), so a camera yaw of 90 looks west.
-- Returns a sector 0..7 (clockwise from ahead) and its name.
function Cues.direction(dx, dy, cameraYaw)
    local heading = math.deg(math.atan(-dx, dy))
    local clockwise = (cameraYaw - heading) % 360
    local sector = math.floor((clockwise + 22.5) / 45) % 8
    return sector, NAMES[sector + 1]
end

local function clamp(value, low, high, default)
    value = tonumber(value)
    if not value or value ~= value then return default end
    return math.max(low, math.min(high, value))
end

-- Builds a complete, valid settings table from anything (stored JSON from an older version, NUI input, nil).
function Cues.settings(raw, defaults, palettes)
    raw = type(raw) == 'table' and raw or {}
    local out = {}
    for _, name in ipairs({ 'captions', 'gunfire', 'voice', 'reducedMotion' }) do
        if type(raw[name]) == 'boolean' then out[name] = raw[name] else out[name] = defaults[name] end
    end
    out.scale = clamp(raw.scale, 0.8, 2.0, defaults.scale)
    out.background = clamp(raw.background, 0, 1, defaults.background)
    out.palette = palettes[raw.palette or ''] and raw.palette or defaults.palette
    return out
end

-- Long enough to read: 1.5 s plus 60 ms per character, between 2.5 and 12 seconds.
function Cues.captionMs(text)
    return math.max(2500, math.min(12000, 1500 + #text * 60))
end
