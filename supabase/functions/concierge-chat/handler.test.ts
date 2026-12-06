// node --experimental-strip-types --test supabase/functions/concierge-chat/
import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { answer, type Deps, type Model } from './handler.ts';
import type { ChatContext } from './logic.ts';

const event = {
  id: 'e1', title: 'Winter Warehouse Night', venue: 'The Warehouse',
  place: { label: 'The Warehouse', address: '132 Queens Quay E, Toronto', lat: 43.644, lng: -79.3667 },
  starts_at: '2026-12-09T03:00:00Z', ends_at: '2026-12-09T08:00:00Z',
};
const base: ChatContext = {
  thread_id: 't1', with_desk: false, limit_reached: false, can_answer: true, reply_to: 'm1', first_name: 'Avery',
  messages: [{ sender: 'customer', body: 'A car to the Warehouse?' }], rides: [], events: [event],
};

function setup(opts: {
  ctx?: ChatContext | null;
  model?: Model | null;
  replyError?: string;
  handoverError?: string;
  user?: string | null;
}) {
  const calls: string[] = [];
  const seen: { system?: string; context?: string; conversation?: unknown } = {};
  const logs: string[] = [];
  const deps: Deps = {
    userId: async (auth) => (auth === 'Bearer good' ? (opts.user === undefined ? 'u1' : opts.user) : null),
    rpc: async (name, params) => {
      calls.push(`${name} ${JSON.stringify(params)}`);
      if (name === 'chat_context') {
        return opts.ctx === null ? { data: null, error: { message: 'boom' } } : { data: opts.ctx ?? base, error: null };
      }
      if (name === 'chat_ai_reply' && opts.replyError) return { data: null, error: { message: opts.replyError } };
      if (name === 'chat_ai_handover' && opts.handoverError) {
        return { data: null, error: { message: opts.handoverError } };
      }
      return { data: { ok: true }, error: null };
    },
    model: opts.model === undefined
      ? async (system, context, conversation) => {
        Object.assign(seen, { system, context, conversation });
        return { ok: true, text: JSON.stringify({ reply: 'I have prepared a ride.', hand_over: false,
          suggestion: { kind: 'ride', event_id: 'e1', pickup_at: null, category: 'black_suv', passengers: null,
            listing_kind: null, travel_kind: null } }) };
      }
      : opts.model,
    now: () => new Date('2026-12-06T20:00:00Z'),
    log: (e) => logs.push(e),
  };
  return { deps, calls, seen, logs };
}

test('only signed-in customers, by POST', async () => {
  const { deps, calls } = setup({});
  assert.equal((await answer('GET', 'Bearer good', deps, 'S')).status, 405);
  assert.equal((await answer('POST', null, deps, 'S')).status, 401);
  assert.equal((await answer('POST', 'Bearer bad', deps, 'S')).status, 401);
  assert.deepEqual(calls, []);
});

test('answers the newest message once, with a suggestion the app can open', async () => {
  const { deps, calls, seen } = setup({});
  const out = await answer('POST', 'Bearer good', deps, 'SYSTEM');
  assert.deepEqual(out, { status: 200, body: { status: 'answered' } });
  assert.equal(calls[0], 'chat_context {"p_customer":"u1"}');
  assert.equal(calls[1], 'chat_ai_reply ' + JSON.stringify({ p_reply_to: 'm1', p_body: 'I have prepared a ride.',
    p_suggestion: { kind: 'ride', event_id: 'e1', dropoff: event.place, category: 'black_suv' } }));
  assert.equal(calls.length, 2);
  assert.equal(seen.system, 'SYSTEM');
  assert.match(seen.context!, /first name: Avery/);
  assert.deepEqual(seen.conversation, [{ role: 'user', content: 'A car to the Warehouse?' }]);
});

test('the customer is the user: who it answers is always the signed-in person', async () => {
  const { deps, calls } = setup({ user: 'u2' });
  await answer('POST', 'Bearer good', deps, 'S');
  assert.equal(calls[0], 'chat_context {"p_customer":"u2"}');
});

test('nothing to do: no conversation, the desk has it, or nothing new', async () => {
  for (const [ctx, why] of [
    [{ thread_id: null, can_answer: false }, 'no_thread'],
    [{ ...base, with_desk: true, can_answer: false }, 'with_desk'],
    [{ ...base, reply_to: null, can_answer: false }, 'nothing_to_answer'],
  ] as const) {
    const { deps, calls } = setup({ ctx });
    assert.deepEqual(await answer('POST', 'Bearer good', deps, 'S'), { status: 200, body: { status: 'nothing', why } });
    assert.equal(calls.length, 1, why);
  }
});

test('a conversation with no customer line is not sent to the model', async () => {
  let asked = false;
  const { deps, calls } = setup({
    ctx: { ...base, messages: [{ sender: 'system', body: 'x' }] },
    model: async () => { asked = true; return { ok: false, why: 'failed' }; },
  });
  assert.deepEqual((await answer('POST', 'Bearer good', deps, 'S')).body, { status: 'nothing', why: 'nothing_to_answer' });
  assert.equal(asked, false);
  assert.equal(calls.length, 1);
});

test('today\'s limit and a missing key hand over to the desk without calling the model', async () => {
  let asked = false;
  const counting: Model = async () => { asked = true; return { ok: false, why: 'failed' }; };
  const limit = setup({ ctx: { ...base, limit_reached: true, can_answer: false }, model: counting });
  assert.deepEqual((await answer('POST', 'Bearer good', limit.deps, 'S')).body, { status: 'handed_over', why: 'limit' });
  assert.equal(limit.calls[1], 'chat_ai_handover {"p_customer":"u1","p_why":"limit"}');
  const nokey = setup({ model: null });
  assert.deepEqual((await answer('POST', 'Bearer good', nokey.deps, 'S')).body, { status: 'handed_over', why: 'error' });
  assert.equal(asked, false);
});

test('a failed, refused or unreadable answer goes to a person', async () => {
  for (const model of [
    (async () => ({ ok: false, why: 'failed' })) as Model,
    (async () => ({ ok: false, why: 'refused' })) as Model,
    (async () => ({ ok: true, text: 'Sure! Here you go.' })) as Model,
  ]) {
    const { deps, calls, logs } = setup({ model });
    assert.deepEqual((await answer('POST', 'Bearer good', deps, 'S')).body, { status: 'handed_over', why: 'error' });
    assert.deepEqual(calls.slice(1), ['chat_ai_handover {"p_customer":"u1","p_why":"error"}']);
    assert.equal(logs.length, 1);
  }
});

test('when the model hands over, it says so first and offers nothing to open', async () => {
  const { deps, calls } = setup({
    model: async () => ({ ok: true, text: JSON.stringify({ reply: '', hand_over: true,
      suggestion: { kind: 'journey', event_id: null, pickup_at: null, category: null, passengers: null,
        listing_kind: null, travel_kind: null } }) }),
  });
  assert.deepEqual((await answer('POST', 'Bearer good', deps, 'S')).body,
    { status: 'answered_and_handed_over', why: 'person' });
  assert.equal(calls[1], 'chat_ai_reply ' + JSON.stringify({ p_reply_to: 'm1',
    p_body: 'I will pass you to a person at the desk; they answer here.', p_suggestion: null }));
  assert.equal(calls[2], 'chat_ai_handover {"p_customer":"u1","p_why":"person"}');
});

test('the desk took it while the model was answering: the refusal ends it quietly', async () => {
  const { deps, calls, logs } = setup({ replyError: 'The desk is answering this conversation.' });
  assert.deepEqual(await answer('POST', 'Bearer good', deps, 'S'), { status: 200, body: { status: 'nothing', why: 'refused' } });
  assert.equal(calls.length, 2);
  assert.deepEqual(logs, ['reply_refused']);
});

test('the database cannot be reached', async () => {
  const ctx = setup({ ctx: null });
  assert.equal((await answer('POST', 'Bearer good', ctx.deps, 'S')).status, 502);
  const hand = setup({ model: null, handoverError: 'boom' });
  assert.deepEqual(await answer('POST', 'Bearer good', hand.deps, 'S'),
    { status: 502, body: { error: 'The concierge could not reach the desk.' } });
});
