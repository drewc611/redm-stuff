import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createBridge } from '../src/bridge.js';
import { guard } from '../src/common.js';
import { block, commands, createHandler } from '../src/staff-bot.js';
import { command, interaction, member } from './fakes.js';
import { luaFetch, token } from './lua.js';

function setup(fetch = luaFetch) {
  const log = [];
  const handler = createHandler({
    bridge: createBridge({ url: 'http://127.0.0.1:30120/rs_bridge/', token, fetch }),
    viewRoles: ['view'], manageRoles: ['manage'], log: async (m) => log.push(m),
  });
  return { log, run: async (i) => { await guard(i, 'g', handler); return i.sent; } };
}

test('commands are within Discord limits', () => {
  assert.deepEqual(commands.map((c) => c.name), ['health', 'players', 'kick', 'announce', 'rollback']);
});

test('health and players read the real bridge', async () => {
  const { run } = setup();
  const health = await run(command('health', {}, { member: member('view') }));
  assert.match(health.edits[0].content, /Players {3}1\/\?[\s\S]*99 highest/);
  const players = await run(command('players', {}, { member: member('manage') }));
  assert.match(players.edits[0].content, /7 {4}40 ms {2}Ada ˋMossˋ/);
});

test('roles decide who can do what', async () => {
  const { run, log } = setup();
  const nobody = await run(command('health'));
  assert.match(nobody.replies[0].content, /permission/);
  for (const i of [command('kick', { id: 7, reason: 'afk' }), command('announce', { message: 'hi' }),
    command('rollback', { sub: 'restore', snapshot: 3 }), command('rollback', { sub: 'snap', character: '1' })]) {
    i.member = member('view');
    assert.match((await run(i)).replies[0].content, /permission/);
  }
  assert.equal(log.length, 0);
});

test('viewers can look for gains', async () => {
  const { run } = setup();
  const all = await run(command('rollback', { sub: 'gains' }, { member: member('view') }));
  assert.match(all.edits[0].content, /ran gains 24 as ada/);
  const one = await run(command('rollback', { sub: 'gains', hours: 6, name: 'bread' }, { member: member('view') }));
  assert.match(one.edits[0].content, /ran gains 6 bread as ada/);
});

test('find takes a member or a name', async () => {
  const { run } = setup();
  const find = async (options) => run(command('rollback', { sub: 'find', ...options }, { member: member('view') }));
  assert.match((await find({ member: { id: '77' } })).edits[0].content, /ran find discord:77 as/);
  assert.match((await find({ name: 'ada moss' })).edits[0].content, /ran find ada moss as/);
  assert.match((await find({})).followUps[0].content, /Pick a member/);
});

test('ignores other Discord servers', async () => {
  const { run } = setup();
  const sent = await run(command('health', {}, { member: member('manage'), guildId: 'other' }));
  assert.deepEqual([sent.replies.length, sent.edits.length], [0, 0]);
});

test('kick reaches the server and is logged without pings', async () => {
  const { run, log } = setup();
  const sent = await run(command('kick', { id: 7, reason: 'afk @everyone' }, { member: member('manage') }));
  assert.match(sent.edits[0].content, /Kicked Ada/);
  assert.match(log[0].content, /afk/);
  assert.deepEqual(log[0].allowedMentions, { parse: [] });
  const gone = await run(command('kick', { id: 8, reason: 'afk' }, { member: member('manage') }));
  assert.match(gone.followUps[0].content, /no player with that id/);
  assert.equal(log.length, 1);
});

test('restore previews, then only the same person can confirm it', async () => {
  const { run, log } = setup();
  const preview = await run(command('rollback', { sub: 'restore', snapshot: 3 }, { member: member('manage') }));
  assert.match(preview.edits[0].content, /ran restore 3 merge items,weapons as ada \(discord:5\)/);
  const { custom_id: customId } = preview.edits[0].components[0].toJSON().components[0];
  assert.equal(customId, 'rb:900:5');
  const press = (props) => run(interaction('button', { customId, id: '901', member: member('manage'), ...props }));
  assert.match((await press({ user: { id: '6', username: 'bo' } })).replies[0].content, /Only the person/);
  assert.match((await press({ member: member('view') })).replies[0].content, /permission/);
  assert.equal(log.length, 0);
  const done = await press();
  assert.match(done.followUps[0].content, /ran confirm/);
  assert.deepEqual(done.edits[0].components, []);
  assert.equal(log.length, 1);
});

test('a restore refused for now keeps its button and is not logged', async () => {
  const { run, log } = setup(async () => Response.json({ lines: ['Not restored: the player is online.'], waiting: true }));
  const sent = await run(interaction('button', { customId: 'rb:900:5', member: member('manage') }));
  assert.match(sent.followUps[0].content, /online/);
  assert.deepEqual([sent.edits.length, log.length], [0, 0]);
});

test('a confirm without an answer is still logged', async (t) => {
  t.mock.method(console, 'error', () => {});
  const { run, log } = setup(async () => { throw new Error('timeout'); });
  await run(interaction('button', { customId: 'rb:900:5', member: member('manage') }));
  assert.match(log[0].content, /tried to confirm[\s\S]*can't tell/);
});

test('no answer: reads say offline, writes say unknown', async (t) => {
  t.mock.method(console, 'error', () => {});
  const { run } = setup(async () => { throw new Error('ECONNREFUSED'); });
  assert.match((await run(command('health', {}, { member: member('view') }))).followUps[0].content, /offline or restarting/);
  assert.match((await run(command('announce', { message: 'x' }, { member: member('manage') }))).followUps[0].content, /can't tell/);
});

test('long output becomes a file instead of being cut', () => {
  const long = block(Array.from({ length: 200 }, (_, i) => `line number ${i}`));
  assert.equal(long.files.length, 1);
  assert.match(long.files[0].attachment.toString(), /line number 199/);
});
