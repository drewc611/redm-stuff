Config = {
    Command = 'pulse',
    SampleSeconds = 15,

    -- The hitch probe sleeps this long and measures how late it wakes up.
    ProbeMs = 50,
    HitchMs = 150,

    -- An alert fires when a value reaches the limit, and re-arms after it falls below 90% of it.
    -- Set any limit to false to turn that alert off.
    Limits = {
        -- citizenfx/fivem issue #3968 reports horses going invisible or desynced on RedM above network id 8000.
        max_net_id = 7500,
        entities = 5000,
        hitches = 10,          -- probes later than HitchMs within one sample
        worst_hitch_ms = 1000,
        average_ping = 250,
    },

    -- Entities first created by one player that still exist. Includes ambient peds and animals the
    -- player's game spawned, so watch /pulse owners on a normal evening before lowering it.
    EntitiesPerPlayer = 400,

    -- Entities one player creates within the window.
    Spawn = {
        WindowSeconds = 10,
        AlertAt = 150,
        BlockAt = false,       -- a number cancels further spawns in the window. Off until you know your normal.
    },
}
