# redm-stuff

RedM resources for things I couldn't find anyone shipping, and two Discord bots to run a server with. The search behind the first three resources is in [docs/RESEARCH.md](docs/RESEARCH.md).

**Status:** the logic is tested outside the game, and rollback is tested against a real MariaDB. None of it has run on a live RedM server or a real Discord server yet. Try it on a test server and a copy of your database first.

| Resource | Does | Needs |
| --- | --- | --- |
| `rs_rollback` | Snapshots characters and restores lost items, weapons (with loose ammo on VORP), money or job | oxmysql, and VORP or RSG |
| `rs_pulse` | Warns about hitches, entity floods and high network ids | OneSync |
| `rs_access` | Captions, on-screen sound cues, colour-safe palettes | Nothing (voice cues need Mumble-based voice, such as pma-voice) |
| `rs_bridge` | Lets the staff Discord bot reach the server | The staff bot |
| `rs_selftest` | Checks the others on your live server | oxmysql |
| [`bots/`](bots/README.md) | Staff bot (health, kick, announce, rollback) and community bot (whitelist applications, tickets) | Node 22 |

## Install

Copy `resources/[rs]` into your server's `resources` folder, then in `server.cfg`, after your framework:

```cfg
ensure rs_rollback
ensure rs_pulse
ensure rs_access
ensure rs_bridge # only for the staff bot

add_ace group.admin rs_rollback.view allow
add_ace group.admin rs_rollback.restore allow
add_ace group.admin rs_pulse.view allow
add_ace group.admin rs_pulse.clear allow

# Optional. Use "set", never "setr": setr sends the value to every player.
set rs_rollback_webhook "https://discord.com/api/webhooks/..."
set rs_pulse_webhook "https://discord.com/api/webhooks/..."
set rs_pulse_token "a long random string"
set rs_bridge_token "at least 32 random characters"
```

Tables are created on first start.

Then check it on your server. In the server console, with a character online if you can:

```
ensure rs_selftest
rs_selftest
stop rs_selftest
```

It prints PASS, FAIL or SKIP for each check, with what to fix. It doesn't change player data, and saves one extra snapshot.

## rs_rollback

It takes a snapshot when a character loads, every 15 minutes if anything changed, and after they disconnect.

```
/rb find ada moss            look up a character id
/rb find discord:1234567890  characters played from a Discord account
/rb list 42                  snapshots for character 42 (or #7 for online player 7)
/rb gains                    who gained the most money in the last 24 hours
/rb gains 6 goldbar          who gained the most of one item, weapon or balance
/rb restore 318              preview: give back missing items and weapons
/rb restore 318 replace items,weapons,money,job
/rb confirm                  apply the preview
/rb snap 42                  take a snapshot now
```

`merge` (the default) only gives back what's missing and never lowers a balance. `replace` also removes everything gained since the snapshot, which is what you want after a dupe.

After a dupe, start with `/rb gains`. Each line names the snapshot from before the gain, which is the one to restore with `replace`. A big gain isn't proof: it also shows honest trades and paydays. Online players can be up to 15 minutes behind.

To hear about it without looking, set `AlertGains` in `config.lua`, for example `{ money = 2000, goldbar = 20 }`. It's off by default because normal amounts differ on every server.

Snapshots include the player's Discord id when they have Discord linked, and are deleted on the same schedule as the rest (`KeepDays`, `KeepPinnedDays`).

On RSG, `weapons` means items whose name starts with `weapon_`, and `items` is everything else. A gun sitting in a recently changed stash can't be seen from the database, so check the preview's notes before restoring one.

Restores only run while the player is offline, because VORP and RSG would overwrite them on the next save. Each one is a single database transaction, and it saves a snapshot first so you can undo it.

It won't restore an item or weapon it can see somewhere else. There are limits to what it can see:

- VORP creates a new item id when players hand each other items, so a snapshot can't tell "gave it away" from "lost it". Read the preview.
- RSG items without a serial have the same problem.
- Stash contents, horses and wagons aren't covered.
- On VORP, removed weapons can stay in `vorp_inventory`'s memory until it restarts.

From another resource: `exports.rs_rollback:CreateSnapshot(charId, 'before_heist')`.

## rs_pulse

```
/pulse                 current numbers
/pulse owners          who the entities belong to
/pulse models          most common models
/pulse clear 12        delete everything player 12 created, including their horse
```

Limits live in `config.lua`. Run it for a few normal evenings before trusting the defaults, since they're starting points and not measurements. Blocking spawns is off until you set `Spawn.BlockAt`.

With `rs_pulse_token` set, Prometheus can scrape `http://your-server:30120/rs_pulse/metrics` using that bearer token. Other resources can listen for the server event `rs_pulse:alert`.

## rs_access

Players type `/access`. Gunfire and voice cues are off until a player turns them on. A cue shows one of eight directions, never a distance or a name.

```lua
-- client
exports.rs_access:Caption('The train is leaving.', 'Conductor')
exports.rs_access:SoundCue('Train whistle', x, y, z)
exports.rs_access:GetColor('danger')

-- server, to one player or -1 for everyone
exports.rs_access:Caption(source, 'The bank is closed.', 'Teller')
```

Captions only appear for scripts that call `Caption`. It doesn't transcribe voice chat or the game's own dialogue. Any player can turn cues on, so if you think they help in fights, lower `GunfireRange`.

## Discord bots

Setup is in [bots/README.md](bots/README.md). The bridge is off until `rs_bridge_token` is set, and only answers requests from the same machine unless you change `rs_bridge_allow`.

## Tests

```
luacheck resources tests
lua5.4 tests/rollback_test.lua     # DB_USER, DB_PASS, DB_NAME (default rs_test).
lua5.4 tests/pulse_test.lua
lua5.4 tests/access_test.lua
lua5.4 tests/bridge_test.lua
lua5.4 tests/selftest_test.lua
cd bots && npm ci && npm test      # needs lua5.4 too: it runs the bots against a local Discord and the real rs_bridge code
node tests/ui_test.js              # needs Playwright
```

The rollback test drops `characters`, `players` and the inventory tables, so it refuses any database without `test` in its name.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems through [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).
