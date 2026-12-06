// node --experimental-strip-types --test supabase/functions/delete-account/*.test.ts
import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { closeAccount, type Deps, FAILED } from './handler.ts';

function setup(opts: { close?: { message: string; code?: string }; deleteError?: string } = {}) {
  const calls: string[] = [];
  const logs: string[] = [];
  const deps: Deps = {
    userId: async (auth) => (auth === 'Bearer good' ? 'u1' : null),
    rpc: async (name, params) => {
      calls.push(`${name} ${JSON.stringify(params)}`);
      return opts.close ? { data: null, error: opts.close } : { data: { closed: true }, error: null };
    },
    deleteUser: async (id) => {
      calls.push(`deleteUser ${id}`);
      return opts.deleteError ?? null;
    },
    log: (event, detail) => logs.push(`${event} ${JSON.stringify(detail)}`),
  };
  return { deps, calls, logs };
}

test('closes the signed-in person\'s account, then removes the sign-in', async () => {
  const { deps, calls } = setup();
  assert.deepEqual(await closeAccount('POST', 'Bearer good', deps), { status: 200, body: { status: 'closed' } });
  assert.deepEqual(calls, ['close_account {"p_user":"u1"}', 'deleteUser u1']);
});

test('only POST, only signed in', async () => {
  const { deps, calls } = setup();
  assert.equal((await closeAccount('GET', 'Bearer good', deps)).status, 405);
  assert.deepEqual(await closeAccount('POST', 'Bearer bad', deps), { status: 401, body: { error: 'Sign in first.' } });
  assert.deepEqual(await closeAccount('POST', null, deps), { status: 401, body: { error: 'Sign in first.' } });
  assert.deepEqual(calls, []);
});

test('the database\'s refusal is said as it is, and the sign-in stays', async () => {
  const why = 'You have a ride still to come. Cancel it, or close your account once it is over.';
  const { deps, calls, logs } = setup({ close: { message: why, code: 'P0001' } });
  assert.deepEqual(await closeAccount('POST', 'Bearer good', deps), { status: 409, body: { error: why } });
  assert.deepEqual(calls, ['close_account {"p_user":"u1"}']);
  assert.deepEqual(logs, []);
});

test('any other failure is not shown to the person, and is logged', async () => {
  const { deps, calls, logs } = setup({ close: { message: 'connection reset', code: '08006' } });
  assert.deepEqual(await closeAccount('POST', 'Bearer good', deps), { status: 502, body: { error: FAILED } });
  assert.deepEqual(calls, ['close_account {"p_user":"u1"}']);
  assert.deepEqual(logs, ['close_failed {"error":"connection reset"}']);
  const noCode = setup({ close: { message: 'boom' } });
  assert.equal((await closeAccount('POST', 'Bearer good', noCode.deps)).status, 502);
});

test('a sign-in that could not be removed is a failure to try again', async () => {
  const { deps, logs } = setup({ deleteError: 'User not found' });
  assert.deepEqual(await closeAccount('POST', 'Bearer good', deps), { status: 502, body: { error: FAILED } });
  assert.deepEqual(logs, ['delete_user_failed {"error":"User not found"}']);
  assert.equal(FAILED, 'Your account could not be closed just now. Try again.');
});
