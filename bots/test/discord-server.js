// A small local Discord: a gateway over WebSocket and the REST routes the bots use, with state in memory.
// It runs the real discord.js client, so it catches wrong method names, payloads and event handling that object fakes can't.
import { once } from 'node:events';
import http from 'node:http';
import { WebSocketServer } from 'ws';

const GUILD = '100000000000000001';
const BOT = '100000000000000002';
const now = () => new Date().toISOString();

export async function startDiscord({ channels, roles, members }) {
  let next = 200000000000000000n;
  const id = () => String(next += 1n);
  const state = { guildId: GUILD, commands: [], calls: [], messages: new Map(), threads: new Map(), dms: [], callbacks: [], members: new Map() };
  const user = (userId, username, bot = false) => ({ id: userId, username, discriminator: '0', global_name: null, avatar: null, bot });
  const bot = user(BOT, 'bot', true);
  for (const [userId, m] of Object.entries(members)) state.members.set(userId, { user: user(userId, m.name), roles: [...(m.roles ?? [])], dmsClosed: m.dmsClosed });
  const memberJson = (m) => ({ user: m.user, roles: m.roles, joined_at: now(), deaf: false, mute: false, flags: 0, permissions: '0' });
  const channelJson = (channelId, name) => ({ id: channelId, type: 0, guild_id: GUILD, name, position: 0, permission_overwrites: [], parent_id: null, nsfw: false });
  const guild = {
    id: GUILD, name: 'Test', owner_id: '1', icon: null, features: [], emojis: [], stickers: [], roles: [
      { id: GUILD, name: '@everyone', color: 0, hoist: false, position: 0, permissions: '0', managed: false, mentionable: false },
      ...Object.entries(roles).map(([roleId, name], i) => ({ id: roleId, name, color: 0, hoist: false, position: i + 1, permissions: '0', managed: false, mentionable: false })),
    ],
    channels: Object.entries(channels).map(([cid, name]) => channelJson(cid, name)), threads: [], members: [memberJson({ user: bot, roles: [] })],
    member_count: 2, presences: [], voice_states: [], stage_instances: [], guild_scheduled_events: [], joined_at: now(), large: false, unavailable: false,
    verification_level: 0, default_message_notifications: 0, explicit_content_filter: 0, mfa_level: 0, premium_tier: 0, nsfw_level: 0, system_channel_flags: 0,
    preferred_locale: 'en-US', afk_timeout: 300,
  };

  const messageJson = (channelId, body) => ({
    id: id(), channel_id: channelId, author: bot, content: body.content ?? '', timestamp: now(), edited_timestamp: null, tts: false, mention_everyone: false,
    mentions: [], mention_roles: [], attachments: [], embeds: body.embeds ?? [], components: body.components ?? [], pinned: false, type: 0, sent: body,
  });
  function check(body) {
    if ((body.content ?? '').length > 2000) throw Object.assign(new Error('content too long'), { status: 400 });
    if (!body.content && !body.embeds?.length && !body.components?.length && !body.files) throw Object.assign(new Error('Cannot send an empty message'), { status: 400 });
  }
  const list = (channelId) => { if (!state.messages.has(channelId)) state.messages.set(channelId, []); return state.messages.get(channelId); };
  const missing = (code, message) => { throw Object.assign(new Error(message), { status: 404, code }); };

  const routes = [
    ['GET', /^\/gateway\/bot$/, () => ({ url: `ws://127.0.0.1:${port}`, shards: 1, session_start_limit: { total: 1000, remaining: 999, reset_after: 1, max_concurrency: 1 } })],
    ['GET', /^\/guilds\/(\d+)$/, () => guild],
    ['PUT', /^\/applications\/\d+\/guilds\/\d+\/commands$/, (_, body) => {
      state.commands = body.map((c) => ({ ...c, id: id(), application_id: BOT, version: '1', guild_id: GUILD, type: c.type ?? 1 }));
      return state.commands;
    }],
    ['GET', /^\/guilds\/\d+\/members\/(\d+)$/, ([userId]) => (state.members.has(userId) ? memberJson(state.members.get(userId)) : missing(10007, 'Unknown Member'))],
    ['PUT', /^\/guilds\/\d+\/members\/(\d+)\/roles\/(\d+)$/, ([userId, roleId]) => { state.members.get(userId).roles.push(roleId); }],
    ['GET', /^\/guilds\/\d+\/threads\/active$/, () => ({ threads: [...state.threads.values()].filter((t) => !t.thread_metadata.archived), members: [] })],
    ['POST', /^\/channels\/(\d+)\/threads$/, ([parent], body) => {
      const thread = { id: id(), guild_id: GUILD, parent_id: parent, owner_id: BOT, type: body.type, name: body.name, message_count: 0, member_count: 1, rate_limit_per_user: 0,
        thread_metadata: { archived: false, locked: false, invitable: body.invitable, auto_archive_duration: body.auto_archive_duration, archive_timestamp: now() } };
      state.threads.set(thread.id, thread);
      return thread;
    }],
    ['PATCH', /^\/channels\/(\d+)$/, ([cid], body) => {
      const thread = state.threads.get(cid);
      Object.assign(thread.thread_metadata, { archived: body.archived, locked: body.locked });
      return thread;
    }],
    ['GET', /^\/channels\/(\d+)$/, ([cid]) => (channels[cid] ? channelJson(cid, channels[cid]) : state.threads.get(cid) ?? missing(10003, 'Unknown Channel'))],
    ['GET', /^\/channels\/(\d+)\/messages$/, ([cid]) => [...list(cid)].reverse().slice(0, 100)],
    ['GET', /^\/channels\/(\d+)\/messages\/(\d+)$/, ([cid, mid]) => list(cid).find((m) => m.id === mid) ?? missing(10008, 'Unknown Message')],
    ['POST', /^\/channels\/(\d+)\/messages$/, ([cid], body) => {
      check(body);
      if (cid.startsWith('dm')) state.dms.push(body.content);
      if (state.threads.get(cid)?.thread_metadata.archived) throw Object.assign(new Error('Thread is archived'), { status: 400, code: 50083 });
      const message = messageJson(cid, body);
      list(cid).push(message);
      return message;
    }],
    ['PATCH', /^\/channels\/(\d+)\/messages\/(\d+)$/, ([cid, mid], body) => Object.assign(list(cid).find((m) => m.id === mid), body)],
    ['POST', /^\/users\/@me\/channels$/, (_, body) => {
      if (state.members.get(body.recipient_id).dmsClosed) throw Object.assign(new Error('Cannot send messages to this user'), { status: 403, code: 50007 });
      return { id: id(), type: 1, recipients: [state.members.get(body.recipient_id).user], last_message_id: null };
    }],
    ['POST', /^\/interactions\/(\d+)\/([^/]+)\/callback$/, ([iid], body) => { record(iid, 'callback', body); }],
    ['PATCH', /^\/webhooks\/\d+\/([^/]+)\/messages\/@original$/, ([token], body) => { record(token, 'edit', body); return messageJson(channelsFirst, body); }],
    ['POST', /^\/webhooks\/\d+\/([^/]+)$/, ([token], body) => { check(body); record(token, 'followUp', body); return messageJson(channelsFirst, body); }],
  ];
  const channelsFirst = Object.keys(channels)[0];
  function record(key, kind, body) {
    const entry = state.callbacks.find((c) => c.id === key);
    if (kind === 'callback' && entry.answers.length) throw Object.assign(new Error('Interaction has already been acknowledged.'), { status: 400, code: 40060 });
    if (kind !== 'callback' && !entry.answers.length) missing(10015, 'Unknown Webhook');
    entry.answers.push({ kind, ...body });
  }

  const server = http.createServer(async (req, res) => {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const raw = Buffer.concat(chunks);
    let body;
    if (req.headers['content-type']?.startsWith('multipart/')) {
      const form = await new Response(raw, { headers: { 'content-type': req.headers['content-type'] } }).formData();
      body = JSON.parse(form.get('payload_json'));
      body.files = await Promise.all([...form.entries()].filter(([k]) => k !== 'payload_json').map(async ([, f]) => ({ name: f.name, text: await f.text() })));
    } else body = raw.length ? JSON.parse(raw) : undefined;
    const path = decodeURIComponent(new URL(req.url, 'http://x').pathname).replace(/^\/v\d+/, '');
    state.calls.push(`${req.method} ${path}`);
    const send = (status, data) => { res.writeHead(status, data === undefined ? {} : { 'content-type': 'application/json' }); res.end(data && JSON.stringify(data)); };
    for (const [method, pattern, run] of routes) {
      const match = method === req.method && path.match(pattern);
      if (!match) continue;
      try {
        const result = run(match.slice(1), body);
        return send(result === undefined ? 204 : 200, result);
      } catch (error) {
        return send(error.status ?? 500, { code: error.code ?? 0, message: error.message });
      }
    }
    state.unknown = `${req.method} ${path}`;
    return send(404, { code: 0, message: `No route for ${req.method} ${path}` });
  });
  const sockets = new WebSocketServer({ server });
  let gateway;
  let seq = 0;
  const dispatch = (t, d) => gateway.send(JSON.stringify({ op: 0, t, d, s: seq += 1 }));
  sockets.on('connection', (socket) => {
    gateway = socket;
    socket.send(JSON.stringify({ op: 10, d: { heartbeat_interval: 45000 } }));
    socket.on('message', (raw) => {
      const { op, d } = JSON.parse(raw);
      if (op === 1) socket.send(JSON.stringify({ op: 11 }));
      if (op !== 2) return;
      state.intents = d.intents;
      dispatch('READY', { v: 10, user: bot, guilds: [{ id: GUILD, unavailable: true }], session_id: 's', resume_gateway_url: `ws://127.0.0.1:${port}`, application: { id: BOT, flags: 0 }, shard: [0, 1] });
      dispatch('GUILD_CREATE', guild);
    });
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const { port } = server.address();

  /** Sends an interaction as `userId` and waits until the bot has answered `count` times. */
  async function interact(userId, type, data, { channelId = channelsFirst, message, answers = 2 } = {}) {
    const interactionId = id();
    const entry = { id: interactionId, answers: [] };
    state.callbacks.push(entry);
    const m = state.members.get(userId);
    dispatch('INTERACTION_CREATE', {
      id: interactionId, application_id: BOT, type, data, guild_id: GUILD, channel_id: channelId, token: interactionId, version: 1, locale: 'en-US',
      channel: state.threads.get(channelId) ?? channelJson(channelId, channels[channelId]), member: memberJson(m), message, app_permissions: '0',
      entitlements: [], authorizing_integration_owners: { 0: GUILD }, context: 0,
    });
    await until(() => entry.answers.length >= answers, () => `only got ${JSON.stringify(entry.answers)}; last calls ${state.calls.slice(-4)}`);
    return entry.answers;
  }
  const option = (o) => ({ type: typeof o[1] === 'number' ? 4 : 3, name: o[0], value: o[1] });
  return {
    state, options: { rest: { api: `http://127.0.0.1:${port}`, retries: 0 } },
    command: (userId, name, { sub, ...opts } = {}, extra) => {
      const values = Object.entries(opts).map(option);
      return interact(userId, 2, { id: id(), name, type: 1, options: sub ? [{ type: 1, name: sub, options: values }] : values }, extra);
    },
    press: (userId, customId, extra) => interact(userId, 3, { custom_id: customId, component_type: 2 }, { message: messageJson(channelsFirst, { content: 'panel' }), ...extra }),
    submit: (userId, customId, values, extra) => interact(userId, 5, {
      custom_id: customId, components: values.map((value, i) => ({ type: 18, id: i + 1, component: { type: 4, id: i + 20, custom_id: `q${i}`, value } })),
    }, extra),
    async stop() { for (const s of sockets.clients) s.terminate(); server.closeAllConnections(); server.close(); await once(server, 'close'); },
  };
}

export async function until(ready, explain = () => 'timed out') {
  const stop = Date.now() + 5000;
  while (!ready()) {
    if (Date.now() > stop) throw new Error(explain());
    await new Promise((resolve) => { setTimeout(resolve, 5); });
  }
}
