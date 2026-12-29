import {
  ActionRowBuilder, AttachmentBuilder, ButtonBuilder, ButtonStyle, InteractionContextType, PermissionFlagsBits, SlashCommandBuilder,
} from 'discord.js';
import { Ephemeral, NO_PINGS, UserError, hasRole } from './common.js';

const PARTS = ['items', 'weapons', 'money', 'job'];

// Hidden from regular members by default. The role checks below are what actually protects each command.
const command = (name, description) => new SlashCommandBuilder().setName(name).setDescription(description)
  .setContexts(InteractionContextType.Guild).setDefaultMemberPermissions(PermissionFlagsBits.ModerateMembers);

export const commands = [
  command('health', 'Player count, uptime, entities and hitches'),
  command('players', 'Who is on the server'),
  command('kick', 'Kick a player from the game server')
    .addIntegerOption((o) => o.setName('id').setDescription('Server id, from /players').setMinValue(1).setRequired(true))
    .addStringOption((o) => o.setName('reason').setDescription('Shown to the player').setMaxLength(150).setRequired(true)),
  command('announce', 'Send a chat message to everyone in game')
    .addStringOption((o) => o.setName('message').setDescription('The message').setMaxLength(150).setRequired(true)),
  command('rollback', 'Look up and restore character snapshots')
    .addSubcommand((s) => s.setName('find').setDescription('Find a character id by Discord member or name')
      .addUserOption((o) => o.setName('member').setDescription('Finds characters they have played since rs_rollback was installed'))
      .addStringOption((o) => o.setName('name').setDescription('Part of the character name').setMinLength(2).setMaxLength(50)))
    .addSubcommand((s) => s.setName('list').setDescription('List snapshots for a character')
      .addStringOption((o) => o.setName('character').setDescription('Character id, or #7 for online player 7').setMaxLength(64).setRequired(true)))
    .addSubcommand((s) => s.setName('gains').setDescription('Who gained the most, for finding dupes')
      .addIntegerOption((o) => o.setName('hours').setDescription('How far back, default 24').setMinValue(1).setMaxValue(720))
      .addStringOption((o) => o.setName('name').setDescription('A balance, item or weapon name. Default: all balances').setMaxLength(60)))
    .addSubcommand((s) => s.setName('snap').setDescription('Take a snapshot now')
      .addStringOption((o) => o.setName('character').setDescription('Character id, or #7 for online player 7').setMaxLength(64).setRequired(true)))
    .addSubcommand((s) => s.setName('restore').setDescription('Preview a restore, then confirm it')
      .addIntegerOption((o) => o.setName('snapshot').setDescription('Snapshot id, from /rollback list').setMinValue(1).setRequired(true))
      .addStringOption((o) => o.setName('mode').setDescription('merge returns what is missing, replace also removes gains')
        .addChoices({ name: 'merge', value: 'merge' }, { name: 'replace', value: 'replace' }))
      .addStringOption((o) => o.setName('parts').setDescription('Default: items and weapons').addChoices(
        { name: 'items and weapons', value: 'items,weapons' },
        ...PARTS.map((part) => ({ name: `${part} only`, value: part })),
        { name: 'everything', value: PARTS.join(',') },
      ))),
].map((c) => c.toJSON());

/** Shows text in a code block, or as a file when Discord's 2,000 character limit would cut it. */
export function block(lines) {
  const text = lines.join('\n') || 'Nothing to show.';
  const safe = text.replaceAll('`', 'ˋ');
  if (safe.length <= 1900) return { content: `\`\`\`\n${safe}\n\`\`\``, files: [] };
  return { content: 'Too long for a message, so the full text is attached.', files: [new AttachmentBuilder(Buffer.from(text), { name: 'result.txt' })] };
}

function duration(seconds) {
  const minutes = Math.floor(seconds / 60);
  return `${Math.floor(minutes / 1440)}d ${Math.floor(minutes / 60) % 24}h ${minutes % 60}m`;
}

export function createHandler({ bridge, viewRoles, manageRoles, log }) {
  const need = (interaction, manage) => {
    if (!hasRole(interaction.member, manage ? manageRoles : [...viewRoles, ...manageRoles])) {
      throw new UserError("You don't have permission to do that.");
    }
  };
  // The action has already happened, so a failed log entry must not look like a failed action.
  const record = async (user, text, lines = []) => {
    const body = lines.length ? block(lines) : { content: '', files: [] };
    try {
      await log({ content: `<@${user.id}> ${text}\n${body.content}`.trim(), files: body.files, allowedMentions: NO_PINGS });
    } catch (error) {
      console.error('Could not write to the log channel:', error.message);
    }
  };
  const confirmRow = (session, userId) => new ActionRowBuilder().addComponents(
    new ButtonBuilder().setCustomId(`rb:${session}:${userId}`).setLabel('Confirm restore').setStyle(ButtonStyle.Danger),
  );

  const actions = {
    async health(interaction) {
      const s = await bridge.status();
      const lines = [
        `Players   ${s.players.length}/${s.maxPlayers || '?'}`,
        `Uptime    ${duration(s.uptimeSeconds)} (since rs_bridge started)`,
      ];
      if (s.pulse) {
        lines.push(
          `Entities  ${s.pulse.entities} (peds ${s.pulse.peds}, vehicles ${s.pulse.vehicles}, objects ${s.pulse.objects})`,
          `Net id    ${s.pulse.maxNetId} highest`,
          `Hitches   ${s.pulse.hitches} in the last sample, worst ${Math.round(s.pulse.worstHitchMs)} ms`,
          `Ping      ${Math.round(s.pulse.averagePing)} ms average`,
        );
      } else lines.push('rs_pulse has no sample, so there are no entity or hitch numbers.');
      await interaction.editReply(block(lines));
    },
    async players(interaction) {
      const { players } = await bridge.status();
      await interaction.editReply(block(players.length
        ? players.map((p) => `${String(p.id).padStart(4)}  ${String(p.ping).padStart(4)} ms  ${p.name}`)
        : ['Nobody is online.']));
    },
    async kick(interaction) {
      const id = interaction.options.getInteger('id', true);
      const reason = interaction.options.getString('reason', true);
      const { name } = await bridge.kick(interaction.user, id, reason);
      await interaction.editReply(block([`Kicked ${name} (id ${id}).`]));
      await record(interaction.user, 'kicked a player', [`${name} (id ${id})`, `Reason: ${reason}`]);
    },
    async announce(interaction) {
      const message = interaction.options.getString('message', true);
      const { players } = await bridge.announce(interaction.user, message);
      await interaction.editReply(`Sent to ${players} players.`);
      await record(interaction.user, 'sent an announcement', [message]);
    },
    async rollback(interaction, sub) {
      const { options, user } = interaction;
      const args = {
        find: () => {
          const member = options.getUser('member');
          const text = member ? `discord:${member.id}` : options.getString('name');
          if (!text) throw new UserError('Pick a member or type part of a name.');
          return [text];
        },
        list: () => [options.getString('character', true)],
        gains: () => [String(options.getInteger('hours') ?? 24), options.getString('name')].filter(Boolean),
        snap: () => [options.getString('character', true)],
        restore: () => [String(options.getInteger('snapshot', true)), options.getString('mode') ?? 'merge', options.getString('parts') ?? 'items,weapons'],
      }[sub]();
      const { lines, waiting } = await bridge.rollback(user, interaction.id, [sub, ...args]);
      await interaction.editReply({ ...block(lines), components: sub === 'restore' && waiting ? [confirmRow(interaction.id, user.id)] : [] });
      if (sub === 'snap') await record(user, 'took a snapshot', [`Character ${args[0]}`, ...lines]);
    },
  };

  async function confirm(interaction) {
    const [, session, userId] = interaction.customId.split(':');
    if (interaction.user.id !== userId) throw new UserError('Only the person who previewed this restore can confirm it.');
    need(interaction, true);
    await interaction.deferUpdate();
    // The session ties this button to its own preview, so an older button can't confirm a newer one.
    let result;
    try {
      result = await bridge.rollback(interaction.user, session, ['confirm']);
    } catch (error) {
      await record(interaction.user, 'tried to confirm a restore', [error.message]);
      throw error;
    }
    const { lines, waiting } = result;
    if (!waiting) await record(interaction.user, 'confirmed a restore', lines);
    // Still waiting means it was refused for now, for example because the player is online. Keep the button for a retry.
    await interaction.followUp({ ...block(lines), flags: Ephemeral });
    if (waiting) return;
    await interaction.editReply({ components: [] });
  }

  return async function handle(interaction) {
    if (interaction.isButton()) {
      if (interaction.customId.startsWith('rb:')) await confirm(interaction);
      return;
    }
    if (!interaction.isChatInputCommand() || !Object.hasOwn(actions, interaction.commandName)) return;
    const name = interaction.commandName;
    const sub = name === 'rollback' ? interaction.options.getSubcommand() : undefined;
    need(interaction, ['kick', 'announce'].includes(name) || ['snap', 'restore'].includes(sub));
    await interaction.deferReply({ flags: Ephemeral });
    await actions[name](interaction, sub);
  };
}
