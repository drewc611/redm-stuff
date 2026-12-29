import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

export const token = 't'.repeat(32);
const root = fileURLToPath(new URL('../..', import.meta.url));

// fetch, but answered by the real rs_bridge Lua code.
export async function luaFetch(url, { method, headers, body }) {
  const request = { method, path: new URL(url).pathname.replace('/rs_bridge', ''), headers, body, token };
  const run = spawnSync('lua5.4', ['tests/bridge_stdio.lua'], { cwd: root, input: JSON.stringify(request), encoding: 'utf8' });
  assert.equal(run.status, 0, run.stderr);
  const got = JSON.parse(run.stdout);
  return new Response(got.body, { status: got.status });
}
