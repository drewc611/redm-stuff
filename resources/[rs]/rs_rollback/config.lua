Config = {
    Command = 'rb',

    -- 'auto' picks whichever of vorp_core / rsg-core is started. Or force 'vorp' / 'rsg'.
    Framework = 'auto',

    -- Periodic snapshot of every loaded character. Unchanged characters are skipped, so idle players cost no rows.
    IntervalMinutes = 15,

    -- Wait this long after a disconnect before reading the database, so the framework's own save lands first.
    DropDelayMs = 5000,

    -- Refuse a restore until the account has been offline this long.
    -- VORP keeps a character in memory for 6 seconds after a disconnect; 15 leaves room for slow saves.
    OfflineSeconds = 15,

    -- Automatic snapshots kept per character, and their maximum age.
    KeepPerCharacter = 60,
    KeepDays = 14,
    -- Manual and pre-restore snapshots do not count towards KeepPerCharacter and last this long.
    KeepPinnedDays = 90,

    -- /rb confirm must follow the preview within this many seconds.
    ConfirmSeconds = 90,

    -- What /rb restore touches when no parts are named. Valid: items, weapons, money, job
    DefaultParts = { 'items', 'weapons' },

    -- Alert when a character gains at least this much between two snapshots (up to IntervalMinutes apart).
    -- Keys are balance, item or weapon names. Off by default, because normal amounts differ on every server:
    -- watch /rb gains for a few evenings first. Example: { money = 2000, gold = 50, goldbar = 20 }
    -- Alerts go to the console, the rs_rollback_webhook channel and the server event rs_rollback:gain.
    AlertGains = false,

    -- Item metadata that drifts on its own. Ignored when deciding whether two items are the same.
    IgnoreMeta = { quality = true, created = true, lastUpdate = true },

    -- RSG mirrors money as inventory items and rebuilds them from the money column at login.
    -- These are never added or removed by the items part; use the money part.
    RsgMoneyItems = { dollar = true, cent = true, blood_dollar = true, blood_cent = true, gold = true },
}
