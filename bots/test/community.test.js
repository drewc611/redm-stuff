import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { guard, readEnv } from '../src/common.js';
import { applicationModal, commands, createHandler } from '../src/community-bot.js';
import { channel, command, interaction, member } from './fakes.js';

const questions = JSON.parse(readFileSync(new URL('../questions.json', import.meta.url), 'utf8'));

function setup() {
  const review = channel();
  const tickets = channel();
  const channels = { review, tickets };
  const handler = createHandler({
    settings: { STAFF_ROLE_ID: 'staff', WHITELIST_ROLE_ID: 'white', REVIEW_CHANNEL_ID: 'review', TICKET_CHANNEL_ID: 'tickets' },
    questions, getChannel: async (id) => channels[id],
  });
  return { review, tickets, run: async (i) => { await guard(i, 'g', handler); return i.sent; } };
}
const fields = (text) => ({ getTextInputValue: () => text });
const apply = () => interaction('modal', { customId: 'apply', fields: fields('answer') });

// The applicant (5) as Discord returns them, and staff member 9 acting on message m.
function review(kind, customId, m, extra = {}) {
  const applicant = { given: [], dms: [], roles: { add: async (id) => applicant.given.push(id) }, send: async (d) => applicant.dms.push(d.content) };
  const i = interaction(kind, {
    customId, message: m, user: { id: '9', username: 'mod' }, member: member('staff'),
    guild: { members: { fetch: async () => applicant } }, ...extra,
  });
  return { i, applicant };
}

test('questions.json and the commands are within Discord limits', () => {
  assert.equal(applicationModal(questions).toJSON().components.length, questions.length);
  assert.equal(commands.length, 1);
  assert.throws(() => applicationModal([{ label: 'x'.repeat(46), long: false }]).toJSON());
});

test('apply opens the form, unless already whitelisted', async () => {
  const { run } = setup();
  assert.equal((await run(interaction('button', { customId: 'apply' }))).modals[0].custom_id, 'apply');
  const has = await run(interaction('button', { customId: 'apply', member: member('white') }));
  assert.match(has.replies[0].content, /already whitelisted/);
});

test('one pending application per person', async () => {
  const { run, review: r } = setup();
  await run(apply());
  assert.match((await run(apply())).followUps[0].content, /already have an application/);
  assert.equal(r.list.size, 1);
});

test('approve gives the role once, even if two staff press it together', async () => {
  const { run, review: r } = setup();
  await run(apply());
  const m = r.list.first();
  const a = review('button', 'approve:5', m);
  const b = review('button', 'approve:5', m);
  await Promise.all([run(a.i), run(b.i)]);
  assert.deepEqual([...a.applicant.given, ...b.applicant.given], ['white']);
  const late = review('button', 'approve:5', m);
  assert.match((await run(late.i)).followUps[0].content, /already handled/);
  assert.match(m.embeds[0].title, /approved/);
  await run(apply());
  assert.equal(r.list.size, 2, 'a decided application no longer blocks a new one');
});

test('only staff can review, and not their own application', async () => {
  const { run, review: r } = setup();
  await run(apply());
  const m = r.list.first();
  const outsider = review('button', 'approve:5', m, { member: member() });
  assert.match((await run(outsider.i)).replies[0].content, /Only staff/);
  const own = review('button', 'approve:5', m, { user: { id: '5', username: 'ada' } });
  assert.match((await run(own.i)).replies[0].content, /your own/);
  assert.equal(outsider.applicant.given.length + own.applicant.given.length, 0);
});

test('deny asks for a reason and sends it', async () => {
  const { run, review: r } = setup();
  await run(apply());
  const m = r.list.first();
  assert.equal((await run(review('button', 'deny:5', m).i)).modals[0].custom_id, 'denied:5');
  const { i, applicant } = review('modal', 'denied:5', m, { fields: fields('too short') });
  await run(i);
  assert.match(applicant.dms[0], /denied: too short/);
  assert.deepEqual([applicant.given.length, m.components.length], [0, 0]);
});

test('approving someone who left keeps the application open', async () => {
  const { run, review: r } = setup();
  await run(apply());
  const m = r.list.first();
  const gone = async () => { throw Object.assign(new Error('Unknown Member'), { code: 10007 }); };
  const { i } = review('button', 'approve:5', m, { guild: { members: { fetch: gone } } });
  assert.match((await run(i)).followUps[0].content, /left the Discord/);
  assert.equal(m.components.length, 1);
});

test('tickets: one each, private, closed by the owner or staff only', async () => {
  const { run, tickets } = setup();
  const open = () => interaction('button', { customId: 'ticket' });
  await Promise.all([run(open()), run(open())]);
  assert.match((await run(open())).followUps[0].content, /already have an open ticket/);
  assert.equal(tickets.open.size, 1);
  const thread = tickets.open.first();
  assert.deepEqual([thread.type, thread.invitable], [12, false]);
  assert.deepEqual(thread.list.first().payload.allowedMentions, { users: ['5'], roles: ['staff'] });
  const edits = [];
  const close = (props) => run(interaction('button', { customId: 'close:5', channel: { edit: async (e) => edits.push(e) }, ...props }));
  assert.match((await close({ user: { id: '6', username: 'bo' } })).replies[0].content, /Only staff/);
  assert.equal(edits.length, 0);
  await close();
  await close({ user: { id: '9', username: 'mod' }, member: member('staff') });
  assert.deepEqual(edits, [{ locked: true, archived: true }, { locked: true, archived: true }]);
});

test('panel posts both buttons', async () => {
  const { run } = setup();
  const target = channel();
  await run(command('panel', {}, { channel: target }));
  assert.deepEqual(target.list.first().components[0].toJSON().components.map((c) => c.custom_id), ['apply', 'ticket']);
});

test('missing settings are named', () => {
  assert.throws(() => readEnv(['A', 'B'], { A: 'x', B: ' ' }), /Missing settings: B/);
});
