import { readFile } from 'node:fs/promises';
import { readEnv, runBot } from './common.js';
import { applicationModal, commands, createHandler } from './community-bot.js';

const settings = readEnv(['DISCORD_TOKEN', 'GUILD_ID', 'STAFF_ROLE_ID', 'WHITELIST_ROLE_ID', 'REVIEW_CHANNEL_ID', 'TICKET_CHANNEL_ID']);
const questions = JSON.parse(await readFile(new URL('../questions.json', import.meta.url), 'utf8'));
applicationModal(questions).toJSON(); // stops here if questions.json breaks a Discord limit: 1 to 5 questions, labels up to 45 characters

await runBot({
  token: settings.DISCORD_TOKEN,
  guildId: settings.GUILD_ID,
  commands,
  createHandler: (client) => createHandler({ settings, questions, getChannel: (id) => client.channels.fetch(id) }),
});
