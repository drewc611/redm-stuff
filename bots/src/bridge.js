import { UserError } from './common.js';

/** Client for the rs_bridge resource. */
export function createBridge({ url, token, fetch: send = fetch }) {
  const base = url.replace(/\/+$/, '');

  async function call(method, path, body, timeout) {
    let response;
    let data;
    try {
      response = await send(base + path, {
        method,
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
        body: body && JSON.stringify(body),
        redirect: 'error',
        signal: AbortSignal.timeout(timeout),
      });
      data = await response.json();
    } catch (error) {
      console.error(`${method} ${path}:`, error.message, error.cause?.message ?? '');
      throw new UserError(method === 'GET'
        ? "The game server didn't answer. It may be offline or restarting."
        : "The game server didn't answer, so I can't tell whether that went through. Check before trying again.");
    }
    if (!response.ok) throw new UserError(`The game server refused: ${data?.error ?? `status ${response.status}`}.`);
    return data;
  }

  const actor = (user) => ({ actorId: user.id, actorName: user.username });
  return {
    status: () => call('GET', '/status', undefined, 5000),
    kick: (user, id, reason) => call('POST', '/kick', { ...actor(user), id, reason }, 10000),
    announce: (user, message) => call('POST', '/announce', { ...actor(user), message }, 10000),
    rollback: (user, session, args) => call('POST', '/rollback', { ...actor(user), session, args }, 30000),
  };
}
