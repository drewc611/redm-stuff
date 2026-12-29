Store = {}

local TABLES = {
    [[CREATE TABLE IF NOT EXISTS `rs_rollback_snapshots` (
        `id` BIGINT NOT NULL AUTO_INCREMENT,
        `framework` VARCHAR(8) NOT NULL,
        `char_id` VARCHAR(64) NOT NULL,
        `account` VARCHAR(100) NOT NULL,
        `char_name` VARCHAR(120) NOT NULL,
        `discord` VARCHAR(24) NULL,
        `reason` VARCHAR(40) NOT NULL,
        `pinned` TINYINT NOT NULL DEFAULT 0,
        `payload` LONGTEXT NOT NULL,
        `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY (`id`),
        KEY `char_idx` (`framework`, `char_id`, `id`),
        KEY `created_idx` (`created_at`),
        KEY `discord_idx` (`discord`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
    [[CREATE TABLE IF NOT EXISTS `rs_rollback_log` (
        `id` BIGINT NOT NULL AUTO_INCREMENT,
        `snapshot_id` BIGINT NOT NULL,
        `undo_snapshot_id` BIGINT NULL,
        `char_id` VARCHAR(64) NOT NULL,
        `actor` VARCHAR(160) NOT NULL,
        `changes` LONGTEXT NOT NULL,
        `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY (`id`),
        KEY `char_idx` (`char_id`, `id`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
}

function Store.init()
    for _, sql in ipairs(TABLES) do MySQL.query.await(sql) end
end

function Store.save(framework, charId, state, reason, pinned, discord)
    local payload = json.encode({
        money = state.money, job = state.job, items = state.items, weapons = state.weapons, ammo = state.ammo,
    })
    local id = MySQL.insert.await([[INSERT INTO rs_rollback_snapshots (framework, char_id, account, char_name, reason, pinned, payload, discord)
        VALUES (?, ?, ?, ?, ?, ?, ?, NULLIF(?, ''))]],
        { framework, charId, state.account, state.name, reason, pinned and 1 or 0, payload, discord or '' })
    if not pinned then
        MySQL.query.await([[DELETE FROM rs_rollback_snapshots WHERE id IN (SELECT id FROM (
            SELECT id FROM rs_rollback_snapshots WHERE framework = ? AND char_id = ? AND pinned = 0
            ORDER BY id DESC LIMIT 100000 OFFSET ?) AS old)]], { framework, charId, Config.KeepPerCharacter })
    end
    return id
end

function Store.get(framework, id)
    local row = MySQL.single.await('SELECT * FROM rs_rollback_snapshots WHERE framework = ? AND id = ?', { framework, id })
    if row then row.state = json.decode(row.payload) end
    return row
end

-- Characters last played from a Discord account, newest first.
function Store.byDiscord(framework, discord)
    return MySQL.query.await([[SELECT char_id AS id, MAX(char_name) AS name FROM rs_rollback_snapshots
        WHERE framework = ? AND discord = ? GROUP BY char_id ORDER BY MAX(id) DESC LIMIT 15]], { framework, discord }) or {}
end

function Store.list(framework, charId)
    return MySQL.query.await([[SELECT id, char_name, reason, pinned, payload, TIMESTAMPDIFF(MINUTE, created_at, CURRENT_TIMESTAMP) AS age
        FROM rs_rollback_snapshots WHERE framework = ? AND char_id = ? ORDER BY id DESC LIMIT 20]], { framework, charId }) or {}
end

-- For every character with a snapshot in the last `hours`: the newest one, and the one to compare it with.
-- That is the last snapshot before the window, or the first inside it when nothing older is left.
function Store.window(framework, hours)
    return MySQL.query.await([[SELECT s.char_id, MAX(s.id) AS newest, COALESCE(
            (SELECT MAX(o.id) FROM rs_rollback_snapshots o
                WHERE o.framework = s.framework AND o.char_id = s.char_id AND o.created_at < NOW() - INTERVAL ? HOUR),
            MIN(s.id)) AS oldest
        FROM rs_rollback_snapshots s WHERE s.framework = ? AND s.created_at >= NOW() - INTERVAL ? HOUR
        GROUP BY s.framework, s.char_id]], { hours, framework, hours }) or {}
end

function Store.states(ids)
    local states = {}
    local rows = MySQL.query.await(('SELECT id, char_name, payload FROM rs_rollback_snapshots WHERE id IN (%s)')
        :format(('?'):rep(#ids, ', ')), ids) or {}
    for _, row in ipairs(rows) do
        states[row.id] = json.decode(row.payload)
        states[row.id].name = row.char_name
    end
    return states
end

function Store.prune()
    MySQL.query.await([[DELETE FROM rs_rollback_snapshots WHERE (pinned = 0 AND created_at < NOW() - INTERVAL ? DAY)
        OR created_at < NOW() - INTERVAL ? DAY]], { Config.KeepDays, Config.KeepPinnedDays })
end

function Store.logQuery(snapshotId, undoId, charId, actor, changes)
    return {
        query = 'INSERT INTO rs_rollback_log (snapshot_id, undo_snapshot_id, char_id, actor, changes) VALUES (?, ?, ?, ?, ?)',
        values = { snapshotId, undoId, charId, actor, json.encode(changes) },
    }
end
