import { Client, Events, GatewayIntentBits, MessageFlags } from 'discord.js';

export const Ephemeral = MessageFlags.Ephemeral;
export const NO_PINGS = { parse: [] };

/** An error whose message is safe to show to the person who ran the command. */
export class UserError extends Error {}

export function readEnv(names, env = process.env) {
  const missing = names.filter((name) => !env[name]?.trim());
  if (missing.length) throw new Error(`Missing settings: ${missing.join(', ')}`);
  return Object.fromEntries(names.map((name) => [name, env[name].trim()]));
}

export const idList = (text) => text.split(',').map((id) => id.trim()).filter(Boolean);

/** Works for cached members (role manager) and raw API members (array of ids). */
export function hasRole(member, roleIds) {
  const roles = member?.roles;
  return roleIds.some((id) => (Array.isArray(roles) ? roles.includes(id) : Boolean(roles?.cache?.has(id))));
}

async function tell(interaction, content) {
  const message = { content, flags: Ephemeral, allowedMentions: NO_PINGS };
  if (interaction.deferred || interaction.replied) await interaction.followUp(message);
  else await interaction.reply(message);
}

/** Runs a handler and always answers, so nobody is left with "This interaction failed". */
export async function guard(interaction, guildId, handler) {
  if (interaction.guildId !== guildId || !interaction.isRepliable()) return;
  try {
    await handler(interaction);
  } catch (error) {
    if (!(error instanceof UserError)) console.error(error);
    const text = error instanceof UserError ? error.message : 'Something went wrong. The error is in the bot console.';
    await tell(interaction, text).catch((failure) => console.error('Could not reply:', failure.message));
  }
}

export async function runBot({ token, guildId, commands, createHandler, options = {} }) {
  const client = new Client({ intents: [GatewayIntentBits.Guilds], allowedMentions: NO_PINGS, ...options });
  const handler = createHandler(client);
  client.on(Events.Error, (error) => console.error(error));
  client.on(Events.InteractionCreate, (interaction) => guard(interaction, guildId, handler));
  client.once(Events.ClientReady, async () => {
    try {
      const guild = await client.guilds.fetch(guildId);
      await guild.commands.set(commands);
      console.log(`${client.user.tag} is ready in ${guild.name}`);
    } catch (error) {
      console.error('Could not register commands. Is the bot in the server GUILD_ID names?', error);
      process.exitCode = 1;
      await client.destroy();
    }
  });
  for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, () => client.destroy());
  await client.login(token);
  return client;
}
