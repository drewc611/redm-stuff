Config = {
    Command = 'access',

    -- Cues only ever report what a hearing player could hear, and only to one of eight directions.
    -- Lower the ranges if you think they give too much away on your server.
    GunfireRange = 200.0,
    VoiceRange = 15.0,
    IncludeNpcGunfire = true,

    -- Show the speaker's server id on the voice cue. Off by default because it breaks "who is that masked man".
    ShowSpeakerId = false,

    CueSeconds = 2.0,

    -- What a player gets before touching the menu. Cues are opt-in so nothing changes for everyone else.
    Defaults = {
        captions = true,
        gunfire = false,
        voice = false,
        scale = 1.0,             -- 0.8 to 2.0
        palette = 'standard',    -- standard, redgreen, blueyellow, contrast
        background = 0.7,        -- 0 to 1
        reducedMotion = false,
    },

    -- Colours other resources can ask for with exports.rs_access:GetColor(name).
    -- redgreen and blueyellow use the Okabe-Ito colour-blind safe set.
    Palettes = {
        standard   = { danger = '#D9483B', success = '#5FA052', warning = '#E0A030', info = '#5B9BC8', text = '#F4EBDC' },
        redgreen   = { danger = '#D55E00', success = '#56B4E9', warning = '#F0E442', info = '#CC79A7', text = '#FFFFFF' },
        blueyellow = { danger = '#D55E00', success = '#009E73', warning = '#CC79A7', info = '#FFFFFF', text = '#FFFFFF' },
        contrast   = { danger = '#FF6B6B', success = '#00FF66', warning = '#FFFF00', info = '#00FFFF', text = '#FFFFFF' },
    },
}
