-- VORP tables use the column types and collations of VORP_txAdmin's MariaDB.sql, limited to the columns rs_rollback touches.
-- `players` is rsg-core's install.sql.
DROP TABLE IF EXISTS characters, items, items_crafted, character_inventories, loadout, players, inventories, inventory_drops, rs_rollback_snapshots, rs_rollback_log;
CREATE TABLE characters (
  identifier VARCHAR(50) NOT NULL DEFAULT '', charidentifier INT NOT NULL AUTO_INCREMENT,
  money DOUBLE(11,2) DEFAULT 0, gold DOUBLE(11,2) DEFAULT 0, rol DOUBLE(11,2) NOT NULL DEFAULT 0, xp INT DEFAULT 0,
  job VARCHAR(50) DEFAULT 'unemployed', joblabel VARCHAR(255) DEFAULT 'Unemployed', multijobs LONGTEXT DEFAULT '{}', jobgrade INT DEFAULT 0,
  firstname VARCHAR(50) DEFAULT ' ', lastname VARCHAR(50) DEFAULT ' ', ammo LONGTEXT DEFAULT '{}',
  UNIQUE KEY (identifier, charidentifier), KEY (charidentifier)
) DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;
CREATE TABLE items (item VARCHAR(50) PRIMARY KEY, label VARCHAR(50) NOT NULL, id INT NOT NULL UNIQUE AUTO_INCREMENT, durability INT NULL)
  DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
CREATE TABLE items_crafted (
  id INT NOT NULL AUTO_INCREMENT PRIMARY KEY, character_id INT NOT NULL, item_id INT NOT NULL,
  item_name VARCHAR(50) DEFAULT 'item', updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  metadata LONGTEXT COLLATE utf8mb4_bin NOT NULL CHECK (JSON_VALID(metadata)), durability INT NULL
) DEFAULT CHARSET=utf8mb4;
CREATE TABLE character_inventories (
  character_id INT NULL, inventory_type VARCHAR(100) NOT NULL DEFAULT 'default', item_crafted_id INT NOT NULL,
  item_name VARCHAR(50) DEFAULT 'item', amount INT NULL, created_at TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP,
  degradation INT NULL, percentage INT NULL
) DEFAULT CHARSET=utf8mb4;
CREATE TABLE loadout (
  id INT NOT NULL AUTO_INCREMENT PRIMARY KEY, identifier VARCHAR(50) COLLATE utf8mb4_bin NOT NULL, charidentifier INT NULL, name VARCHAR(50),
  ammo VARCHAR(255) NOT NULL DEFAULT '{}', components VARCHAR(255) NOT NULL DEFAULT '{}', dirt DECIMAL(20,6) DEFAULT 0, soot DECIMAL(20,6) DEFAULT 0,
  degradation DECIMAL(20,6) DEFAULT 0, damage DECIMAL(20,6) DEFAULT 0, used TINYINT DEFAULT 0, used2 TINYINT DEFAULT 0,
  dropped INT NOT NULL DEFAULT 0, comps LONGTEXT NOT NULL DEFAULT '{}', label VARCHAR(50), curr_inv VARCHAR(100) NOT NULL DEFAULT 'default',
  serial_number VARCHAR(50), custom_label VARCHAR(50), custom_desc VARCHAR(50)
) DEFAULT CHARSET=utf8mb4;
CREATE TABLE players (
  id INT NOT NULL AUTO_INCREMENT, citizenid VARCHAR(50) NOT NULL PRIMARY KEY, cid INT, license VARCHAR(255) NOT NULL, name VARCHAR(255) NOT NULL,
  money TEXT NOT NULL, charinfo TEXT, job TEXT NOT NULL, gang TEXT, position TEXT NOT NULL, metadata TEXT NOT NULL,
  inventory LONGTEXT, weight INT DEFAULT 35000, slots INT DEFAULT 25, KEY (id)
);
CREATE TABLE inventories (id INT NOT NULL AUTO_INCREMENT, identifier VARCHAR(100) NOT NULL PRIMARY KEY, items LONGTEXT, KEY (id));
CREATE TABLE inventory_drops (id VARCHAR(64) NOT NULL PRIMARY KEY, coords VARCHAR(120) NOT NULL, items LONGTEXT, touched INT NOT NULL);
