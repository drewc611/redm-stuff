// Both bots, through the real discord.js client, against a local Discord.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { createBridge } from '../src/bridge.js';
import { runBot } from '../src/common.js';
import * as community from '../src/community-bot.js';
import * as staff from '../src/staff-bot.js';
import { startDiscord, until } from './discord-server.js';
import { luaFetch, token as bridgeToken } from './lua.js';

const REVIEW = '300000000000000001';
const TICKETS = '300000000000000002';
const LOG = '300000000000000003';
const STAFF = '400000000000000001';
const WHITE = '400000000000000002';
const ADA = '500000000000000001';
const MOD = '500000000000000002';
const SHY = '500000000000000003';
const questions = JSON.parse(readFileSync(new URL('../questions.json', import.meta.url), 'utf8'));
const answers = questions.map((_, i) => `answer ${i}`);
const EPHEMERAL = 64;

let discord;
let client;
const world = () => startDiscord({
  channels: { [REVIEW]: 'review', [TICKETS]: 'tickets', [LOG]: 'log' }, roles: { [STAFF]: 'Staff', [WHITE]: 'Whitelisted' },
  members: { [ADA]: { name: 'ada' }, [MOD]: { name: 'mod', roles: [STAFF] }, [SHY]: { name: 'shy', dmsClosed: true } },
});
async function start(bot, createHandler) {
  discord = await world();
  client = await runBot({ token: 'x.y.z', guildId: discord.state.guildId, commands: bot.commands, createHandler, options: discord.options });
  await until(() => discord.state.commands.length > 0, () => `commands never registered: ${discord.state.unknown}`);
}
const stop = async () => { await client.destroy(); await discord.stop(); };

test('community bot', async (t) => {
  await start(community, (c) => community.createHandler({
    settings: { STAFF_ROLE_ID: STAFF, WHITELIST_ROLE_ID: WHITE, REVIEW_CHANNEL_ID: REVIEW, TICKET_CHANNEL_ID: TICKETS },
    questions, getChannel: (id) => c.channels.fetch(id),
  }));
  t.after(stop);
  const { state } = discord;
  const review = () => state.messages.get(REVIEW) ?? [];

  await t.test('asks for no privileged intents', () => assert.equal(state.intents, 1));

  await t.test('panel', async () => {
    await discord.command(MOD, 'panel', {}, { channelId: TICKETS });
    assert.deepEqual(state.messages.get(TICKETS)[0].components[0].components.map((c) => c.custom_id), ['apply', 'ticket']);
  });

  await t.test('apply, approve, whitelist role and DM', async () => {
    const [form] = await discord.press(ADA, 'apply', { answers: 1 });
    assert.equal(form.type, 9);
    assert.equal(form.data.components.length, questions.length);
    const sent = await discord.submit(ADA, 'apply', answers);
    assert.equal(sent[0].data.flags, EPHEMERAL);
    assert.match(sent[1].content, /^Sent/);
    assert.deepEqual(review()[0].embeds[0].fields.map((f) => f.value), answers);
    const again = await discord.submit(ADA, 'apply', answers);
    assert.match(again[1].content, /already have an application/);

    await discord.press(MOD, `approve:${ADA}`, { channelId: REVIEW, message: review()[0], answers: 1 });
    await until(() => state.messages.size > 2 && review()[0].components.length === 0);
    assert.deepEqual(state.members.get(ADA).roles, [WHITE]);
    await until(() => [...state.messages.values()].flat().some((m) => m.content.includes('was approved')));
  });

  await t.test('deny with a reason, closed DMs are reported', async () => {
    await discord.submit(SHY, 'apply', answers);
    const message = review()[1];
    const [form] = await discord.press(MOD, `deny:${SHY}`, { channelId: REVIEW, message, answers: 1 });
    assert.equal(form.data.custom_id, `denied:${SHY}`);
    const done = await discord.submit(MOD, `denied:${SHY}`, ['too short'], { channelId: REVIEW, message });
    assert.equal(done[0].type, 6);
    assert.match(done[1].content, /couldn't send them a direct message/);
    assert.match(review()[1].embeds[0].fields.at(-1).value, /too short/);
    assert.deepEqual(state.members.get(SHY).roles, []);
  });

  await t.test('ticket opens privately, blocks a second, closes, and then allows a new one', async () => {
    const opened = await discord.press(ADA, 'ticket', { channelId: TICKETS });
    assert.match(opened[1].content, /Your ticket is open/);
    const [thread] = state.threads.values();
    assert.deepEqual([thread.type, thread.parent_id, thread.thread_metadata.invitable], [12, TICKETS, false]);
    const [first] = state.messages.get(thread.id);
    assert.deepEqual([first.sent.allowed_mentions.users, first.sent.allowed_mentions.roles], [[ADA], [STAFF]]);
    const second = await discord.press(ADA, 'ticket', { channelId: TICKETS });
    assert.match(second[1].content, /already have an open ticket/);
    await discord.press(ADA, `close:${ADA}`, { channelId: thread.id, message: first, answers: 1 });
    await until(() => thread.thread_metadata.archived && thread.thread_metadata.locked);
    const third = await discord.press(ADA, 'ticket', { channelId: TICKETS });
    assert.match(third[1].content, /Your ticket is open/);
  });

  assert.equal(state.unknown, undefined, 'the bots used a route the local Discord does not know');
});

test('staff bot', async (t) => {
  await start(staff, (c) => staff.createHandler({
    bridge: createBridge({ url: 'http://127.0.0.1:30120/rs_bridge', token: bridgeToken, fetch: luaFetch }),
    viewRoles: [], manageRoles: [STAFF], log: async (message) => (await c.channels.fetch(LOG)).send(message),
  }));
  t.after(stop);
  const { state } = discord;
  const log = () => state.messages.get(LOG) ?? [];

  await t.test('registers its commands, hidden from regular members', () => {
    assert.equal(state.commands.length, 5);
    assert.ok(state.commands.every((c) => c.default_member_permissions && c.default_member_permissions !== '0'));
  });

  await t.test('refuses members and answers staff privately', async () => {
    const [no] = await discord.command(ADA, 'kick', { id: 7, reason: 'x' }, { answers: 1 });
    assert.match(no.data.content, /permission/);
    const health = await discord.command(MOD, 'health');
    assert.equal(health[0].data.flags, EPHEMERAL);
    assert.match(health[1].content, /99 highest/);
  });

  await t.test('kick is logged', async () => {
    await discord.command(MOD, 'kick', { id: 7, reason: 'afk' });
    await until(() => log().length === 1);
    assert.match(log()[0].content, new RegExp(`<@${MOD}> kicked a player`));
  });

  await t.test('restore: preview, confirm, logged, button removed', async () => {
    const preview = await discord.command(MOD, 'rollback', { sub: 'restore', snapshot: 3, mode: 'replace', parts: 'money' });
    assert.match(preview[1].content, /ran restore 3 replace money/);
    const { custom_id: customId } = preview[1].components[0].components[0];
    const message = { ...log()[0], components: preview[1].components, flags: EPHEMERAL };
    const done = await discord.press(MOD, customId, { message, answers: 3 });
    assert.deepEqual(done.map((a) => a.kind), ['callback', 'followUp', 'edit']);
    assert.match(done[1].content, /ran confirm/);
    assert.deepEqual(done[2].components, []);
    await until(() => log().length === 2);
  });
  assert.equal(state.unknown, undefined, 'the bots used a route the local Discord does not know');
});
