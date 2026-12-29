import {
  ActionRowBuilder, ButtonBuilder, ButtonStyle, ChannelType, EmbedBuilder, InteractionContextType, LabelBuilder, ModalBuilder,
  PermissionFlagsBits, SlashCommandBuilder, TextInputBuilder, TextInputStyle, ThreadAutoArchiveDuration,
} from 'discord.js';
import { Ephemeral, NO_PINGS, UserError, hasRole } from './common.js';

export const commands = [
  new SlashCommandBuilder().setName('panel').setDescription('Post the Apply and Open ticket buttons in this channel')
    .setContexts(InteractionContextType.Guild).setDefaultMemberPermissions(PermissionFlagsBits.ManageGuild).toJSON(),
];

const button = (id, label, style) => new ButtonBuilder().setCustomId(id).setLabel(label).setStyle(style);
const row = (...buttons) => new ActionRowBuilder().addComponents(buttons);

// Reasons are capped at 400: five 1,000 character answers plus the reason must fit an embed's 6,000 character limit.
function modal(id, title, inputs) {
  return new ModalBuilder().setCustomId(id).setTitle(title).addLabelComponents(inputs.map(({ label, long, max }, i) => new LabelBuilder()
    .setLabel(label)
    .setTextInputComponent(new TextInputBuilder().setCustomId(`q${i}`).setMaxLength(max ?? (long ? 1000 : 100)).setRequired(true)
      .setStyle(long ? TextInputStyle.Paragraph : TextInputStyle.Short))));
}

export const applicationModal = (questions) => modal('apply', 'Whitelist application', questions);

/**
 * Nothing is stored on disk. A pending application is a message in the review channel that still has buttons,
 * and an open ticket is an active thread whose name ends in the member's id.
 */
export function createHandler({ settings, questions, getChannel }) {
  const { STAFF_ROLE_ID, WHITELIST_ROLE_ID, REVIEW_CHANNEL_ID, TICKET_CHANNEL_ID } = settings;
  const busy = new Set();

  // Stops a double click, or two staff members, from doing the same thing twice.
  async function once(key, work) {
    if (busy.has(key)) throw new UserError('Already working on that.');
    busy.add(key);
    try { return await work(); } finally { busy.delete(key); }
  }
  const needStaff = (interaction) => {
    if (!hasRole(interaction.member, [STAFF_ROLE_ID])) throw new UserError('Only staff can do that.');
  };
  const isPending = (message) => message.components.length > 0;

  async function submit(interaction) {
    await interaction.deferReply({ flags: Ephemeral });
    const { user } = interaction;
    await once(`apply:${user.id}`, async () => {
      const channel = await getChannel(REVIEW_CHANNEL_ID);
      const recent = await channel.messages.fetch({ limit: 100 });
      const waiting = recent.some((m) => m.author.id === interaction.client.user.id && isPending(m)
        && m.embeds[0]?.footer?.text === `Applicant ${user.id}`);
      if (waiting) throw new UserError('You already have an application waiting for review.');
      await channel.send({
        embeds: [new EmbedBuilder().setTitle('Whitelist application').setDescription(`<@${user.id}> (${user.username})`)
          .addFields(questions.map((q, i) => ({ name: q.label, value: interaction.fields.getTextInputValue(`q${i}`).trim() || '(blank)' })))
          .setFooter({ text: `Applicant ${user.id}` }).setTimestamp()],
        components: [row(button(`approve:${user.id}`, 'Approve', ButtonStyle.Success), button(`deny:${user.id}`, 'Deny', ButtonStyle.Danger))],
        allowedMentions: NO_PINGS,
      });
      await interaction.editReply("Sent. You'll get a direct message when staff decide, if your DMs are open.");
    });
  }

  async function decide(interaction, applicantId, approved) {
    needStaff(interaction);
    if (interaction.user.id === applicantId) throw new UserError("You can't review your own application.");
    await interaction.deferUpdate();
    await once(`review:${interaction.message.id}`, async () => {
      const message = await interaction.message.fetch();
      if (!isPending(message)) throw new UserError('Someone already handled this application.');
      const reason = approved ? '' : interaction.fields.getTextInputValue('q0').trim();
      const member = await interaction.guild.members.fetch(applicantId).catch((error) => {
        if (error.code === 10007) return null; // Unknown Member: they left
        throw error;
      });
      if (approved) {
        if (!member) throw new UserError('That person has left the Discord server. Deny the application to clear it.');
        await member.roles.add(WHITELIST_ROLE_ID, `Approved by ${interaction.user.username}`);
      }
      const embed = EmbedBuilder.from(message.embeds[0]).setColor(approved ? 0x3b7dd8 : 0xd8863b)
        .setTitle(approved ? 'Application approved' : 'Application denied')
        .addFields({ name: approved ? 'Approved by' : 'Denied by', value: `<@${interaction.user.id}>${reason ? `: ${reason}` : ''}`.slice(0, 1024) });
      await message.edit({ embeds: [embed], components: [] });
      const text = approved ? 'Your whitelist application was approved. See you in game.' : `Your whitelist application was denied: ${reason}`;
      const delivered = await member?.send({ content: text, allowedMentions: NO_PINGS }).then(() => true, () => false);
      if (!delivered) await interaction.followUp({ content: "Done, but I couldn't send them a direct message.", flags: Ephemeral });
    });
  }

  async function openTicket(interaction) {
    await interaction.deferReply({ flags: Ephemeral });
    const { user } = interaction;
    await once(`ticket:${user.id}`, async () => {
      const channel = await getChannel(TICKET_CHANNEL_ID);
      const { threads } = await channel.threads.fetchActive();
      const existing = threads.find((t) => t.name.startsWith('ticket-') && t.name.endsWith(`-${user.id}`));
      if (existing) throw new UserError(`You already have an open ticket: <#${existing.id}>`);
      const thread = await channel.threads.create({
        name: `ticket-${user.username}-${user.id}`, type: ChannelType.PrivateThread, invitable: false,
        autoArchiveDuration: ThreadAutoArchiveDuration.OneWeek,
      });
      await thread.send({
        content: `<@${user.id}> tell us what happened. <@&${STAFF_ROLE_ID}> will reply here.\nFor lost items, include your character name and roughly when it happened.`,
        components: [row(button(`close:${user.id}`, 'Close ticket', ButtonStyle.Secondary))],
        allowedMentions: { users: [user.id], roles: [STAFF_ROLE_ID] },
      });
      await interaction.editReply(`Your ticket is open: <#${thread.id}>`);
    });
  }

  async function closeTicket(interaction, ownerId) {
    if (interaction.user.id !== ownerId) needStaff(interaction);
    await interaction.reply({ content: `Closed by <@${interaction.user.id}>.`, allowedMentions: NO_PINGS });
    // One edit, because an archived thread can't be locked afterwards.
    await interaction.channel.edit({ locked: true, archived: true });
  }

  async function panel(interaction) {
    await interaction.deferReply({ flags: Ephemeral });
    await interaction.channel.send({
      content: '**Join the server**\nApply for the whitelist, or open a private ticket to talk to staff.',
      components: [row(button('apply', 'Apply', ButtonStyle.Primary), button('ticket', 'Open ticket', ButtonStyle.Secondary))],
    });
    await interaction.editReply('Posted.');
  }

  return async function handle(interaction) {
    if (interaction.isChatInputCommand()) {
      if (interaction.commandName === 'panel') await panel(interaction);
      return;
    }
    const [action, id] = (interaction.customId ?? '').split(':');
    if (interaction.isModalSubmit()) {
      if (action === 'apply') await submit(interaction);
      else if (action === 'denied') await decide(interaction, id, false);
      return;
    }
    if (!interaction.isButton()) return;
    if (action === 'apply') {
      if (hasRole(interaction.member, [WHITELIST_ROLE_ID])) throw new UserError("You're already whitelisted.");
      await interaction.showModal(applicationModal(questions));
    } else if (action === 'ticket') await openTicket(interaction);
    else if (action === 'close') await closeTicket(interaction, id);
    else if (action === 'approve') await decide(interaction, id, true);
    else if (action === 'deny') {
      needStaff(interaction);
      await interaction.showModal(modal(`denied:${id}`, 'Deny application', [{ label: 'Reason, sent to the applicant', long: true, max: 400 }]));
    }
  };
}
