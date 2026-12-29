# Security

Report problems privately through [GitHub's security form](https://github.com/drewc611/redm-stuff/security/advisories/new), not a public issue. Include the version and the steps to reproduce it. Only the latest release gets fixes.

These secrets matter most:

- `rs_bridge_token` lets its holder kick players and restore characters.
- A Discord bot token gives full control of that bot.
- A webhook URL lets anyone post to that channel.

If one leaks, replace it first and investigate second. Keep them in `server.cfg` with `set` (never `setr`, which sends the value to every player) or in the bots' `.env` files, which Git ignores.
