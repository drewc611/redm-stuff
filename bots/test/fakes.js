import { Collection } from 'discord.js';

export const member = (...roles) => ({ roles: { cache: new Map(roles.map((r) => [r, {}])) } });

/** A stand-in interaction that records what the bot answered. */
export function interaction(kind, props = {}) {
  const sent = { replies: [], edits: [], followUps: [], modals: [] };
  const base = {
    id: '900', guildId: 'g', user: { id: '5', username: 'ada' }, member: member(), client: { user: { id: 'bot' } }, sent,
    isRepliable: () => true,
    isButton: () => kind === 'button', isModalSubmit: () => kind === 'modal', isChatInputCommand: () => kind === 'command',
    async reply(m) { this.replied = true; sent.replies.push(m); },
    async deferReply() { this.deferred = true; },
    async deferUpdate() { this.deferred = true; },
    async editReply(m) { sent.edits.push(m); },
    async followUp(m) { sent.followUps.push(m); },
    async showModal(m) { sent.modals.push(m.toJSON()); },
  };
  return Object.assign(base, props);
}

export function command(name, options = {}, props = {}) {
  const get = (key) => options[key] ?? null;
  return interaction('command', {
    commandName: name, options: { getString: get, getInteger: get, getUser: get, getSubcommand: () => options.sub }, ...props,
  });
}

/** A text channel holding messages and threads in memory. */
export function channel() {
  const messages = new Collection();
  const threads = new Collection();
  const c = {
    list: messages, open: threads,
    async send(payload) {
      const m = {
        id: String(messages.size + 1), author: { id: 'bot' }, payload,
        embeds: (payload.embeds ?? []).map((e) => e.toJSON()), components: payload.components ?? [],
        async fetch() { return m; },
        async edit(change) { m.embeds = change.embeds.map((e) => e.toJSON()); m.components = change.components; },
      };
      messages.set(m.id, m);
      return m;
    },
    messages: { fetch: async () => messages },
    threads: {
      fetchActive: async () => ({ threads }),
      async create(options) {
        const t = { ...channel(), ...options, id: `t${threads.size + 1}` };
        threads.set(t.id, t);
        return t;
      },
    },
  };
  return c;
}
