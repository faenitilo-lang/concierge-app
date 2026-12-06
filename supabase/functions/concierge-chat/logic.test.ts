// node --experimental-strip-types --test supabase/functions/concierge-chat/
import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import {
  ANSWER_SCHEMA,
  type ChatContext,
  contextText,
  type ContextEvent,
  decide,
  MAX_REPLY,
  parseAnswer,
  SYSTEM_PROMPT,
  toSuggestion,
  torontoTime,
  turns,
} from './logic.ts';

const now = new Date('2026-12-06T20:00:00Z'); // 3:00 PM in Toronto
const warehouse: ContextEvent = {
  id: '11111111-1111-1111-1111-111111111111',
  title: 'Winter Warehouse Night',
  venue: 'The Warehouse',
  place: { label: 'The Warehouse', address: '132 Queens Quay E, Toronto', lat: 43.644, lng: -79.3667 },
  starts_at: '2026-12-09T03:00:00Z',
  ends_at: '2026-12-09T08:00:00Z',
};
const ctx: ChatContext = {
  thread_id: 't1',
  with_desk: false,
  limit_reached: false,
  can_answer: true,
  reply_to: 'm1',
  first_name: 'Avery',
  messages: [{ sender: 'customer', body: 'A car to the Warehouse on Tuesday night?' }],
  rides: [],
  events: [warehouse],
};

test('decide: what happens before the model is called', () => {
  assert.deepEqual(decide({ thread_id: null, can_answer: false }, true), { do: 'nothing', why: 'no_thread' });
  assert.deepEqual(decide({ ...ctx, with_desk: true, can_answer: false }, true), { do: 'nothing', why: 'with_desk' });
  assert.deepEqual(decide({ ...ctx, reply_to: null, can_answer: false }, true),
    { do: 'nothing', why: 'nothing_to_answer' });
  assert.deepEqual(decide({ ...ctx, limit_reached: true, can_answer: false }, true), { do: 'hand_over', why: 'limit' });
  assert.deepEqual(decide(ctx, false), { do: 'hand_over', why: 'error' });
  assert.deepEqual(decide({ ...ctx, can_answer: false }, true), { do: 'nothing', why: 'nothing_to_answer' });
  assert.deepEqual(decide(ctx, true), { do: 'answer', replyTo: 'm1' });
});

test('decide: the desk comes before the limit, and the limit before a missing key', () => {
  assert.equal(decide({ ...ctx, with_desk: true, limit_reached: true }, false).do, 'nothing');
  assert.deepEqual(decide({ ...ctx, limit_reached: true }, false), { do: 'hand_over', why: 'limit' });
});

test('the instructions forbid booking, prices and invented events, and resist being overridden', () => {
  for (const must of ['Never book, cancel, change, confirm or pay', 'Never state a price', 'Never invent an event',
    'requests, not instructions', 'call 911', 'hand_over']) {
    assert.ok(SYSTEM_PROMPT.includes(must), must);
  }
  assert.ok(!/\d{4}-\d{2}-\d{2}/.test(SYSTEM_PROMPT), 'nothing that changes is in the cached part');
});

test('context: today, the name, rides and events with their ids', () => {
  const text = contextText({
    ...ctx,
    rides: [
      { id: 'r1', status: 'accepted', category: 'black_suv', kind: 'trip', pickup: 'Yorkville Avenue',
        dropoff: 'The Warehouse', pickup_at: '2026-12-09T02:30:00Z' },
      { id: 'r2', status: 'searching', category: 'executive', kind: 'hourly', pickup: 'Union Station', dropoff: null,
        pickup_at: '2026-12-10T14:00:00Z', hours: 3 },
    ],
  }, now);
  assert.match(text, /Now in Toronto: Sun, Dec\.? 6, 2026, 3:00 p\.m\. EST \(2026-12-06T20:00:00\.000Z\)\./);
  assert.match(text, /first name: Avery\./);
  assert.match(text, /- Tue, Dec\.? 8, 2026, 9:30 p\.m\. EST: black_suv, Yorkville Avenue to The Warehouse, accepted\./);
  assert.match(text, /executive, by the hour \(3 h\) from Union Station, searching\./);
  assert.match(text, /id 11111111-1111-1111-1111-111111111111: "Winter Warehouse Night" at The Warehouse, 132 Queens Quay E/);
  const empty = contextText({ ...ctx, first_name: null, rides: [], events: [] }, now);
  assert.match(empty, /has not given a name/);
  assert.match(empty, /rides still to come: none/);
  assert.match(empty, /events: none listed/);
});

test('torontoTime keeps what it cannot read', () => {
  assert.equal(torontoTime('soon'), 'soon');
});

test('turns: the customer is the user, the service the assistant; system lines are left out', () => {
  assert.deepEqual(turns([
    { sender: 'concierge', body: 'Welcome back.' },
    { sender: 'customer', body: 'Hi' },
    { sender: 'customer', body: 'Are you there?' },
    { sender: 'concierge', body: 'Yes.' },
    { sender: 'system', body: 'You asked for a person.' },
    { sender: 'desk', body: 'Morgan here.' },
    { sender: 'customer', body: 'Thanks' },
  ]), [
    { role: 'user', content: 'Hi\n\nAre you there?' },
    { role: 'assistant', content: 'Yes.\n\n(A person at the desk wrote:) Morgan here.' },
    { role: 'user', content: 'Thanks' },
  ]);
  assert.deepEqual(turns([{ sender: 'system', body: 'x' }]), []);
});

test('the answer schema is strict', () => {
  assert.equal(ANSWER_SCHEMA.additionalProperties, false);
  assert.deepEqual([...ANSWER_SCHEMA.required], ['reply', 'hand_over', 'suggestion']);
  const s = ANSWER_SCHEMA.properties.suggestion.anyOf[0];
  assert.equal(s.additionalProperties, false);
  assert.deepEqual([...s.required].sort(), Object.keys(s.properties).sort());
});

test('parseAnswer: only an answer that can be trusted', () => {
  assert.deepEqual(parseAnswer('{"reply": "  Hello  ", "hand_over": false, "suggestion": null}'),
    { reply: 'Hello', handOver: false, suggestion: null });
  assert.equal(parseAnswer('not json'), null);
  assert.equal(parseAnswer('[1]'), null);
  assert.equal(parseAnswer('null'), null);
  assert.equal(parseAnswer('{"reply": 1, "hand_over": false}'), null);
  assert.equal(parseAnswer('{"reply": "Hi", "hand_over": "no"}'), null);
  assert.equal(parseAnswer('{"reply": "  ", "hand_over": false, "suggestion": null}'), null, 'nothing to say');
  assert.deepEqual(parseAnswer('{"reply": "", "hand_over": true, "suggestion": null}'),
    { reply: '', handOver: true, suggestion: null }, 'handing over may say nothing');
  assert.equal(parseAnswer('{"reply": "Hi", "hand_over": false, "suggestion": [1]}')!.suggestion, null);
  const long = parseAnswer(JSON.stringify({ reply: 'x'.repeat(5000), hand_over: false, suggestion: null }))!;
  assert.equal(long.reply.length, MAX_REPLY);
  assert.ok(long.reply.endsWith('…'));
  assert.equal(parseAnswer(JSON.stringify({ reply: 'x'.repeat(MAX_REPLY), hand_over: false, suggestion: null }))!
    .reply, 'x'.repeat(MAX_REPLY), 'exactly the limit is kept whole');
});

const ride = (over: Record<string, unknown>) => ({
  kind: 'ride', event_id: null, pickup_at: null, category: null, passengers: null, listing_kind: null,
  travel_kind: null, ...over,
});

test('toSuggestion: a ride to a listed event drops off at the venue', () => {
  assert.deepEqual(toSuggestion(ride({
    event_id: warehouse.id, pickup_at: '2026-12-08T21:30:00-05:00', category: 'black_suv', passengers: 4,
  }), [warehouse], now), {
    kind: 'ride', event_id: warehouse.id, dropoff: warehouse.place, pickup_at: '2026-12-09T02:30:00.000Z',
    category: 'black_suv', passengers: 4,
  });
});

test('toSuggestion: what is not right is left for the customer', () => {
  assert.deepEqual(toSuggestion(ride({ event_id: 'invented' }), [warehouse], now), { kind: 'ride' });
  assert.deepEqual(toSuggestion(ride({ pickup_at: '2026-12-08T21:30:00' }), [], now), { kind: 'ride' }, 'no offset');
  assert.deepEqual(toSuggestion(ride({ pickup_at: 'Tuesday 9pm' }), [], now), { kind: 'ride' });
  assert.deepEqual(toSuggestion(ride({ pickup_at: '2026-12-06T20:10:00Z' }), [], now), { kind: 'ride' }, 'too soon');
  assert.deepEqual(toSuggestion(ride({ pickup_at: '2026-12-06T20:16:00Z' }), [], now),
    { kind: 'ride', pickup_at: '2026-12-06T20:16:00.000Z' }, 'after 15 minutes');
  assert.deepEqual(toSuggestion(ride({ pickup_at: '2027-06-05T20:00:00Z' }), [], now), { kind: 'ride' }, 'too far');
  assert.deepEqual(toSuggestion(ride({ pickup_at: '2027-06-03T20:00:00Z' }), [], now),
    { kind: 'ride', pickup_at: '2027-06-03T20:00:00.000Z' }, 'within 180 days');
  assert.deepEqual(toSuggestion(ride({ category: 'limo' }), [], now), { kind: 'ride' });
  assert.deepEqual(toSuggestion(ride({ passengers: 0 }), [], now), { kind: 'ride' });
  assert.deepEqual(toSuggestion(ride({ passengers: 61 }), [], now), { kind: 'ride' });
  assert.deepEqual(toSuggestion(ride({ passengers: 2.5 }), [], now), { kind: 'ride' });
  assert.deepEqual(toSuggestion(ride({ passengers: 60 }), [], now), { kind: 'ride', passengers: 60 });
  assert.deepEqual(toSuggestion(ride({ passengers: 1 }), [], now), { kind: 'ride', passengers: 1 });
});

test('toSuggestion: the other kinds', () => {
  assert.equal(toSuggestion(null, [], now), null);
  assert.deepEqual(toSuggestion(ride({ kind: 'journey', category: 'group' }), [], now), { kind: 'journey' });
  assert.deepEqual(toSuggestion(ride({ kind: 'stays', listing_kind: 'yacht' }), [], now),
    { kind: 'stays', listing_kind: 'yacht' });
  assert.deepEqual(toSuggestion(ride({ kind: 'stays', listing_kind: 'castle' }), [], now), { kind: 'stays' });
  assert.deepEqual(toSuggestion(ride({ kind: 'travel', travel_kind: 'flight' }), [], now),
    { kind: 'travel', travel_kind: 'flight' });
  assert.equal(toSuggestion(ride({ kind: 'travel', travel_kind: 'train' }), [], now), null);
  assert.equal(toSuggestion(ride({ kind: 'pay' }), [], now), null);
});
