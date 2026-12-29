import { createBridge } from './bridge.js';
import { idList, readEnv, runBot } from './common.js';
import { commands, createHandler } from './staff-bot.js';

const env = readEnv(['DISCORD_TOKEN', 'GUILD_ID', 'MANAGE_ROLE_IDS', 'LOG_CHANNEL_ID', 'BRIDGE_URL', 'BRIDGE_TOKEN']);

await runBot({
  token: env.DISCORD_TOKEN,
  guildId: env.GUILD_ID,
  commands,
  createHandler: (client) => createHandler({
    bridge: createBridge({ url: env.BRIDGE_URL, token: env.BRIDGE_TOKEN }),
    viewRoles: idList(process.env.VIEW_ROLE_IDS ?? ''),
    manageRoles: idList(env.MANAGE_ROLE_IDS),
    log: async (message) => (await client.channels.fetch(env.LOG_CHANNEL_ID)).send(message),
  }),
});
