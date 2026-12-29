# Discord bots

There are two, with separate tokens. The staff bot can change player data, so the bot that everyone clicks on shouldn't share its credentials.

| Bot | Does |
| --- | --- |
| Staff | `/health`, `/players`, `/kick`, `/announce`, `/rollback find, list, gains, snap, restore` |
| Community | Whitelist applications with staff review, and private support tickets |

txAdmin's own bot already does the live status embed and whitelist commands, so these don't.

## Set up

You need Node 22 or newer.

1. In the [Discord developer portal](https://discord.com/developers/applications), create two applications and copy each bot token. Leave the privileged intents off.
2. Invite each one with the `bot` and `applications.commands` scopes and these permissions:
   - Staff bot: View Channels, Send Messages, Attach Files
   - Community bot: View Channels, Send Messages, Embed Links, Read Message History, Manage Roles, Create Private Threads, Send Messages in Threads, Manage Threads, Mention Everyone (it needs this to ping the staff role, unless that role is mentionable)
3. In Discord's role list, drag the community bot's role above the whitelist role. Otherwise it can't give it out.
4. Copy `staff.env.example` to `staff.env` and `community.env.example` to `community.env`, and fill them in. To copy ids, turn on Developer Mode in Discord's advanced settings.
5. Install and start them, each in its own window:

```
cd bots
npm ci
npm run staff
npm run community
```

Use a process manager such as pm2 or systemd to keep them running after you close the window.

## Connect the staff bot to the game server

Make a token of at least 32 characters:

```
node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
```

Put it in `BRIDGE_TOKEN` in `staff.env`, and in `server.cfg`:

```cfg
ensure rs_bridge
set rs_bridge_token "the same token"
```

Run the staff bot on the same machine as the game server. The bridge only accepts requests from that machine, because the game port isn't encrypted and anyone in between could read the token. If the bot has to run elsewhere, connect the two with a VPN such as WireGuard and list the bot's VPN address in `rs_bridge_allow`. Don't list a public address.

If a reverse proxy in front of your server forwards to the game port, every visitor seems local, and only the token protects the bridge. Block `/rs_bridge/` in the proxy.

## Whitelist applications

Run `/panel` in a public channel to post the Apply and Open ticket buttons. Applications arrive in the review channel, where staff approve or deny them. Approving gives the whitelist role. To let that role into the game, set txAdmin's whitelist mode to Discord Role and pick the same role.

Edit `questions.json` to change the form. Discord allows five questions, with labels up to 45 characters.

The bot stores nothing itself. Answers stay in the review channel until someone deletes them, so keep that channel private and don't ask for real names or addresses. It looks for a pending application in the newest 100 messages there, so keep other chat out of that channel.

## Tickets

Each ticket is a private thread in the ticket channel, one open per person. Closing it locks and archives the thread, so the conversation stays readable. Staff need the Manage Threads permission in that channel to see every ticket.

## Restores

For a lost item ticket: `/rollback find` with the member gives their character id, `/rollback list` shows its snapshots, and `/rollback restore` brings things back.

`/rollback gains` lists who gained the most and which snapshot to go back to.

`/rollback restore` shows a preview that only you can see, with a confirm button that only you can press. The player has to be offline. If they aren't, the button stays so you can try again within 90 seconds. Every kick, announcement, snapshot and restore is posted to the log channel with the name of whoever did it.
