-- Inventory tables follow vorp_inventory's dbUpdater.lua plus the columns its queries use.
-- `characters` is reconstructed from SaveCharacterInDb in vorp_core; `players` is rsg-core's install.sql.
DROP TABLE IF EXISTS characters, items, items_crafted, character_inventories, loadout, players, inventories, inventory_drops, rs_rollback_snapshots, rs_rollback_log;
CREATE TABLE characters (
  charidentifier INT AUTO_INCREMENT PRIMARY KEY, identifier VARCHAR(50) NOT NULL, firstname VARCHAR(50), lastname VARCHAR(50),
  money DOUBLE DEFAULT 0, gold DOUBLE DEFAULT 0, rol DOUBLE DEFAULT 0, xp INT DEFAULT 0,
  job VARCHAR(50), jobgrade INT, joblabel VARCHAR(50), multijobs LONGTEXT
);
CREATE TABLE items (item VARCHAR(50) PRIMARY KEY, label VARCHAR(50) NOT NULL, id INT UNIQUE AUTO_INCREMENT);
CREATE TABLE items_crafted (
  id INT AUTO_INCREMENT PRIMARY KEY, character_id INT NOT NULL, item_id INT NOT NULL,
  updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP NOT NULL, metadata JSON NOT NULL, item_name VARCHAR(50)
);
CREATE TABLE character_inventories (
  character_id INT NULL, inventory_type VARCHAR(100) DEFAULT 'default' NOT NULL, item_crafted_id INT NOT NULL, amount INT NULL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP NULL, item_name VARCHAR(50), degradation INT NULL, percentage INT NULL
);
CREATE TABLE loadout (
  id INT AUTO_INCREMENT PRIMARY KEY, identifier VARCHAR(50) NOT NULL, charidentifier INT NULL, name VARCHAR(50),
  ammo VARCHAR(255) NOT NULL DEFAULT '{}', components VARCHAR(255) NOT NULL DEFAULT '[]', used TINYINT DEFAULT 0, used2 TINYINT NOT NULL DEFAULT 0,
  dropped INT NOT NULL DEFAULT 0, comps VARCHAR(5550) NOT NULL DEFAULT '{}', curr_inv VARCHAR(100) NOT NULL DEFAULT 'default',
  label VARCHAR(50), serial_number VARCHAR(50), custom_label VARCHAR(50), custom_desc VARCHAR(50)
);
CREATE TABLE players (
  id INT NOT NULL AUTO_INCREMENT, citizenid VARCHAR(50) NOT NULL PRIMARY KEY, cid INT, license VARCHAR(255) NOT NULL, name VARCHAR(255) NOT NULL,
  money TEXT NOT NULL, charinfo TEXT, job TEXT NOT NULL, gang TEXT, position TEXT NOT NULL, metadata TEXT NOT NULL,
  inventory LONGTEXT, weight INT DEFAULT 35000, slots INT DEFAULT 25, KEY (id)
);
CREATE TABLE inventories (id INT NOT NULL AUTO_INCREMENT, identifier VARCHAR(100) NOT NULL PRIMARY KEY, items LONGTEXT, KEY (id));
CREATE TABLE inventory_drops (id VARCHAR(64) NOT NULL PRIMARY KEY, coords VARCHAR(120) NOT NULL, items LONGTEXT, touched INT NOT NULL);
