-- Phase 7: the concierge chat, and BottlesUp events linked to rides.
begin;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  yorkville jsonb := '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}';
  venue jsonb := '{"label": "The Warehouse", "address": "132 Queens Quay E, Toronto", "lat": 43.6440, "lng": -79.3667}';
  moved jsonb := '{"label": "The Loft", "address": "220 King St W, Toronto", "lat": 43.6469, "lng": -79.3876}';
  start_at timestamptz := date_trunc('hour', now()) + interval '2 days 22 hours';
  ev jsonb;
  ev_id uuid;
  ev2 uuid;
  trip jsonb;
  ride uuid;
  ride2 uuid;
  far uuid;
  j jsonb;
  m1 uuid;
  m2 uuid;
  thread uuid;
  i int;
begin
  -- The desk adds events; the checks speak plainly.
  perform t.as_user(cust);
  perform t.fails($q$select public.admin_events()$q$, 'This is for admins.');
  perform t.fails($q$select public.admin_save_event('{}')$q$, 'This is for admins.');
  perform t.as_user(adm);
  ev := jsonb_build_object('title', 'Winter Warehouse Night', 'venue', 'The Warehouse', 'place', venue,
    'starts_at', start_at, 'ends_at', start_at + interval '5 hours', 'url', 'https://example.com/events/winter');
  perform t.fails(format('select public.admin_save_event(%L)', ev || '{"price": 1}'), 'Unknown field: price.');
  perform t.fails(format('select public.admin_save_event(%L)', ev || '{"title": "No"}'),
    'Give the event a title (3 to 120 characters).');
  perform t.fails(format('select public.admin_save_event(%L)', ev || '{"venue": "X"}'), 'Name the venue (2 to 120 characters).');
  perform t.fails(format('select public.admin_save_event(%L)', ev || '{"place": {"address": "x"}}'), 'Choose where the event is.');
  perform t.fails(format('select public.admin_save_event(%L)', ev || '{"starts_at": "soon"}'), 'Set when it starts and ends.');
  perform t.fails(format('select public.admin_save_event(%L)', ev - 'ends_at'), 'Set when it starts and ends.');
  perform t.fails(format('select public.admin_save_event(%L)', ev || jsonb_build_object('ends_at', start_at)),
    'It ends after it starts, within 3 days.');
  perform t.fails(format('select public.admin_save_event(%L)', ev || jsonb_build_object('ends_at', start_at + interval '73 hours')),
    'It ends after it starts, within 3 days.');
  perform t.fails(format('select public.admin_save_event(%L)', ev || '{"url": "http://example.com"}'),
    'The link starts with https:// (or leave it empty).');
  perform t.fails(format('select public.admin_save_event(%L)', ev || jsonb_build_object('starts_at', now() - interval '3 hours',
    'ends_at', now() - interval '1 hour')), 'This event has already ended.');
  perform t.fails(format('select public.admin_save_event(%L)', ev || jsonb_build_object('id', gen_random_uuid())),
    'That event was not found.');
  ev_id := (public.admin_save_event(ev) ->> 'id')::uuid;
  ev2 := (public.admin_save_event(ev || jsonb_build_object('title', 'Spring Preview', 'url', '',
    'starts_at', start_at + interval '120 days', 'ends_at', start_at + interval '120 days 4 hours')) ->> 'id')::uuid;
  perform t.eq((select url from public.events where id = ev2), null, 'an empty link is no link');
  perform t.eq((select place ->> 'label' from public.events where id = ev_id), 'The Warehouse', 'the place is kept cleaned');

  -- Customers see what is coming within 90 days, never what is taken down.
  perform t.as_user(cust);
  j := public.upcoming_events();
  perform t.eq(jsonb_array_length(j), 1, 'one within 90 days');
  perform t.eq(j -> 0 ->> 'title', 'Winter Warehouse Night', 'the event');
  perform t.eq(j -> 0 ->> 'source', 'bottlesup', 'a BottlesUp event');
  perform t.eq(j -> 0 ? 'linked_rides', false, 'customers do not see the desk''s counts');

  -- A ride to the event, linked to it. Only the customer's own ride, around the event's time.
  trip := jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve', 'pickup', yorkville,
    'dropoff', venue, 'pickup_at', start_at - interval '30 minutes', 'passengers', 2, 'bags', 0);
  ride := (public.book_ride(trip, 'event-ride-1', (public.quote_ride(trip) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  trip := trip || jsonb_build_object('pickup_at', start_at + interval '2 days');
  far := (public.book_ride(trip, 'event-ride-2', (public.quote_ride(trip) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  trip := trip || jsonb_build_object('pickup_at', start_at + interval '5 hours 30 minutes', 'pickup', venue, 'dropoff', yorkville);
  ride2 := (public.book_ride(trip, 'event-ride-3', (public.quote_ride(trip) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.eq(public.ride_event(ride), null, 'no event yet');
  perform t.fails(format('select public.link_ride_event(%L, %L)', far, ev_id), 'This ride is not around the time of the event.');
  perform t.fails(format('select public.link_ride_event(%L, %L)', ride, gen_random_uuid()),
    'This event is not available any more.');
  perform public.link_ride_event(ride, ev_id);
  perform public.link_ride_event(ride, ev_id);
  perform public.link_ride_event(ride2, ev_id);
  j := public.ride_event(ride);
  perform t.eq(j -> 'event' ->> 'title', 'Winter Warehouse Night', 'linked');
  perform t.eq((j ->> 'needs_review')::boolean, false, 'nothing to review');
  perform t.eq(j ->> 'was_starts_at', null, 'nothing changed');
  perform t.eq((select count(*) from public.event_rides)::int, 2, 'linking twice is one link');
  perform t.as_user(other);
  perform t.fails(format('select public.link_ride_event(%L, %L)', ride, ev_id), 'This ride was not found.');
  perform t.fails(format('select public.ride_event(%L)', ride), 'This ride was not found.');
  perform t.fails(format('select public.unlink_ride_event(%L)', ride), 'This ride was not found.');
  perform t.fails(format('select public.keep_ride_for_event(%L)', ride), 'This ride is not linked to an event.');
  perform t.eq((select count(*) from public.event_rides)::int, 0, 'others see no links');

  -- The desk sees how many rides are linked. Changing the title flags nothing; moving it flags the rides still to
  -- come (never a ride that has ended), and the rides themselves are not changed.
  perform t.as_user(adm);
  perform t.eq((public.admin_events() -> 1 ->> 'linked_rides')::int, 2, 'two rides go to it');
  perform t.eq((public.admin_save_event(ev || jsonb_build_object('id', ev_id, 'title', 'Winter Warehouse Night II'))
    ->> 'flagged')::int, 0, 'a new title flags nothing');
  perform t.as_user(cust);
  perform public.cancel_ride(ride2, 0);
  perform t.as_user(adm);
  perform t.eq((public.admin_events() -> 1 ->> 'linked_rides')::int, 1, 'a cancelled ride is not counted');
  j := public.admin_save_event(ev || jsonb_build_object('id', ev_id, 'starts_at', start_at + interval '1 hour',
    'ends_at', start_at + interval '6 hours'));
  perform t.eq((j ->> 'flagged')::int, 1, 'the ride still to come is flagged');
  perform t.eq((select needs_review from public.event_rides where ride_id = ride2), false, 'not the cancelled one');
  perform t.eq((select pickup_at from public.rides where id = ride), start_at - interval '30 minutes', 'the ride is unchanged');
  perform t.eq((select title from public.events where id = ev_id), 'Winter Warehouse Night', 'saved as sent');
  perform t.as_user(cust);
  j := public.ride_event(ride);
  perform t.eq((j ->> 'needs_review')::boolean, true, 'to review');
  perform t.eq((j ->> 'was_starts_at')::timestamptz, start_at, 'what it was');
  perform t.eq((j -> 'event' ->> 'starts_at')::timestamptz, start_at + interval '1 hour', 'what it is');
  perform t.eq(j ->> 'was_address', null, 'the address did not change');
  perform public.keep_ride_for_event(ride);
  j := public.ride_event(ride);
  perform t.eq((j ->> 'needs_review')::boolean, false, 'reviewed');
  perform t.eq(j ->> 'was_starts_at', null, 'the new time is now what was seen');

  -- Moving it again to the same time flags nothing; a new address does, and so does taking it down.
  perform t.as_user(adm);
  perform t.eq((public.admin_save_event(ev || jsonb_build_object('id', ev_id, 'starts_at', start_at + interval '1 hour',
    'ends_at', start_at + interval '6 hours')) ->> 'flagged')::int, 0, 'nothing changed for the rides');
  perform t.eq((public.admin_save_event(ev || jsonb_build_object('id', ev_id, 'place', moved, 'starts_at',
    start_at + interval '1 hour', 'ends_at', start_at + interval '6 hours')) ->> 'flagged')::int, 1, 'moved');
  perform t.as_user(cust);
  perform t.eq(public.ride_event(ride) ->> 'was_address', '132 Queens Quay E, Toronto', 'where it was');
  perform public.link_ride_event(ride, ev_id);
  perform t.eq((public.ride_event(ride) ->> 'needs_review')::boolean, false, 'linking again is a review');
  perform t.eq(public.ride_event(ride) ->> 'was_address', null, 'of the new address');
  -- Moved back to what the customer saw: nothing to review any more.
  perform t.as_user(adm);
  perform t.eq((public.admin_save_event(ev || jsonb_build_object('id', ev_id, 'starts_at', start_at + interval '1 hour',
    'ends_at', start_at + interval '6 hours')) ->> 'flagged')::int, 1, 'moved back');
  perform t.eq((public.admin_save_event(ev || jsonb_build_object('id', ev_id, 'place', moved, 'starts_at',
    start_at + interval '1 hour', 'ends_at', start_at + interval '6 hours')) ->> 'flagged')::int, 0, 'and back again');
  perform t.as_user(cust);
  perform t.eq((public.ride_event(ride) ->> 'needs_review')::boolean, false, 'the flag is cleared');
  perform t.as_user(adm);
  perform t.eq((public.admin_save_event(ev || jsonb_build_object('id', ev_id, 'place', moved, 'active', false,
    'starts_at', start_at + interval '1 hour', 'ends_at', start_at + interval '6 hours')) ->> 'flagged')::int, 1,
    'taken down');
  perform t.as_user(cust);
  j := public.ride_event(ride);
  perform t.eq((j ->> 'taken_down')::boolean, true, 'said');
  perform t.eq((j ->> 'needs_review')::boolean, true, 'to review');
  perform t.eq(jsonb_array_length(public.upcoming_events()), 0, 'no longer offered');
  perform t.eq((select count(*) from public.events)::int, 1, 'customers cannot read an event taken down');
  perform t.fails(format('select public.link_ride_event(%L, %L)', far, ev_id), 'This event is not available any more.');
  perform public.unlink_ride_event(ride);
  perform t.eq(public.ride_event(ride), null, 'unlinked');
  perform t.as_user(adm);
  perform t.eq((public.admin_save_event(ev || jsonb_build_object('id', ev_id, 'active', true))
    ->> 'flagged')::int, 0, 'an unlinked event flags nothing');

  -- A ride that has ended cannot be linked.
  perform t.as_user(cust);
  perform public.cancel_ride(far, 0);
  perform t.fails(format('select public.link_ride_event(%L, %L)', far, ev_id), 'This ride has ended.');

  -- The conversation: made on first look, empty, answered by the concierge.
  j := public.my_chat();
  perform t.eq((j ->> 'with_desk')::boolean, false, 'the concierge answers');
  perform t.eq(jsonb_array_length(j -> 'messages'), 0, 'nothing yet');
  perform t.fails($q$select public.send_chat('Hello', 'short')$q$, 'Something went wrong. Try again.');
  perform t.fails($q$select public.send_chat('   ', 'chat-key-0001')$q$, 'Write a message (up to 2,000 characters).');
  perform t.fails(format('select public.send_chat(%L, %L)', repeat('x', 2001), 'chat-key-0001'),
    'Write a message (up to 2,000 characters).');
  j := public.send_chat('  A car to the Warehouse on Saturday, please.  ', 'chat-key-0001');
  m1 := (j -> 'message' ->> 'id')::uuid;
  perform t.eq(j -> 'message' ->> 'body', 'A car to the Warehouse on Saturday, please.', 'kept trimmed');
  perform t.eq((j ->> 'already')::boolean, false, 'sent');
  perform t.eq(j -> 'message' ->> 'author', null, 'only the desk is named');
  j := public.send_chat('A different text', 'chat-key-0001');
  perform t.eq((j ->> 'already')::boolean, true, 'a retry is the same message');
  perform t.eq((j -> 'message' ->> 'id')::uuid, m1, 'the first one');
  perform t.eq((select count(*) from public.chat_messages)::int, 1, 'one message');
  thread := (select id from public.chat_threads where customer_id = cust);

  -- Nobody else reads it, and the apps cannot reach the concierge's functions.
  perform t.fails(format('select public.chat_context(%L)', cust), 'permission denied for function chat_context');
  perform t.fails(format('select public.chat_ai_reply(%L, %L)', m1, 'Hi'), 'permission denied for function chat_ai_reply');
  perform t.fails(format('select public.chat_ai_handover(%L, %L)', cust, 'person'),
    'permission denied for function chat_ai_handover');
  perform t.as_user(other);
  perform t.eq(jsonb_array_length(public.my_chat() -> 'messages'), 0, 'another customer has their own');
  perform t.eq((select count(*) from public.chat_messages)::int, 0, 'and sees no one else''s');
  perform t.fails(format('select public.admin_chat(%L)', thread), 'This is for admins.');

  -- The concierge (the edge function) reads what it may know and answers once, with a suggestion it can open.
  perform t.as_super();
  j := public.chat_context(cust);
  perform t.eq((j ->> 'can_answer')::boolean, true, 'it may answer');
  perform t.eq((j ->> 'reply_to')::uuid, m1, 'this message');
  perform t.eq(j ->> 'first_name', 'Avery', 'the first name only');
  perform t.eq(jsonb_array_length(j -> 'rides'), 1, 'the ride still to come (not the cancelled ones)');
  perform t.eq(j -> 'rides' -> 0 ->> 'dropoff', 'The Warehouse', 'where it goes');
  perform t.eq(j -> 'rides' -> 0 ? 'total_minor', false, 'no prices');
  perform t.eq(jsonb_array_length(j -> 'events'), 1, 'the events');
  perform t.eq((public.chat_context(other) ->> 'can_answer')::boolean, false, 'nothing to answer for someone silent');
  perform t.eq(jsonb_array_length(public.chat_context(other) -> 'rides'), 0, 'only the customer''s own rides');
  perform t.fails(format('select public.chat_ai_reply(%L, %L)', gen_random_uuid(), 'Hi'), 'That message was not found.');
  perform t.fails(format('select public.chat_ai_reply(%L, %L)', m1, ' '), 'The answer is empty or too long.');
  j := public.chat_ai_reply(m1, 'Here is a ride to the Warehouse; check it and book.', jsonb_build_object(
    'kind', 'ride', 'pickup', yorkville, 'dropoff', moved, 'pickup_at', start_at + interval '30 minutes',
    'category', 'black_suv', 'passengers', 2, 'event_id', ev_id, 'book_now', true));
  perform t.eq(j -> 'suggestion' ->> 'kind', 'ride', 'a ride to open');
  perform t.eq(j -> 'suggestion' ? 'book_now', false, 'unknown fields are dropped');
  perform t.eq((j -> 'suggestion' ->> 'event_id')::uuid, ev_id, 'for the event');
  perform t.eq((public.chat_ai_reply(m1, 'Another answer') ->> 'already')::boolean, true, 'one answer per message');
  perform t.fails(format('select public.chat_ai_reply(%L, %L)', (j ->> 'id')::uuid, 'Hi'), 'That message was not found.');
  perform t.eq((select count(*) from public.chat_messages where sender = 'concierge')::int, 1, 'one answer');
  perform t.eq((public.chat_context(cust) ->> 'can_answer')::boolean, false, 'nothing left to answer');

  -- Suggestions the app could not open are dropped; the answer stays.
  perform t.as_user(cust);
  m2 := (public.send_chat('And a flight?', 'chat-key-0002') -> 'message' ->> 'id')::uuid;
  perform t.as_super();
  perform t.eq(public.chat_ai_reply(m2, 'The desk can find one.', '{"kind": "pay", "amount": 100}') -> 'suggestion',
    'null'::jsonb, 'not something to open');
  perform t.eq(public.clean_suggestion('{"kind": "travel", "travel_kind": "flight"}'),
    '{"kind": "travel", "travel_kind": "flight"}'::jsonb, 'a flight request');
  perform t.eq(public.clean_suggestion('{"kind": "travel", "travel_kind": "train"}'), null, 'no trains');
  perform t.eq(public.clean_suggestion('{"kind": "stays", "listing_kind": "yacht", "x": 1}'),
    '{"kind": "stays", "listing_kind": "yacht"}'::jsonb, 'yachts');
  perform t.eq(public.clean_suggestion('{"kind": "stays", "listing_kind": "castle"}'), null, 'no castles');
  perform t.eq(public.clean_suggestion('{"kind": "stays"}'), '{"kind": "stays"}'::jsonb, 'any place');
  perform t.eq(public.clean_suggestion('{"kind": "journey", "price": 1}'), '{"kind": "journey"}'::jsonb, 'a journey');
  perform t.eq(public.clean_suggestion('{"kind": "ride"}'), '{"kind": "ride"}'::jsonb, 'an empty ride form');
  perform t.eq(public.clean_suggestion('{"kind": "ride", "pickup": {"address": "x"}}'), null, 'a place without a map point');
  perform t.eq(public.clean_suggestion(jsonb_build_object('kind', 'ride', 'dropoff', '"Union"'::jsonb)), null, 'a bare name');
  perform t.eq(public.clean_suggestion(jsonb_build_object('kind', 'ride', 'pickup_at', now() - interval '1 minute')), null,
    'not in the past');
  perform t.eq(public.clean_suggestion(jsonb_build_object('kind', 'ride', 'pickup_at', now() + interval '181 days')), null,
    'not too far ahead');
  perform t.eq(public.clean_suggestion('{"kind": "ride", "pickup_at": "Saturday"}'), null, 'a time, not words');
  perform t.eq(public.clean_suggestion('{"kind": "ride", "category": "limo"}'), null, 'a real car class');
  perform t.eq(public.clean_suggestion('{"kind": "ride", "passengers": 0}'), null, 'passengers 1 to 60');
  perform t.eq(public.clean_suggestion('{"kind": "ride", "passengers": 61}'), null, 'passengers 1 to 60');
  perform t.eq(public.clean_suggestion('{"kind": "ride", "passengers": 60}'), '{"kind": "ride", "passengers": 60}'::jsonb, '60');
  perform t.eq(public.clean_suggestion('{"kind": "ride", "event_id": "nope"}'), null, 'a real event');
  perform t.eq(public.clean_suggestion(jsonb_build_object('kind', 'ride', 'event_id', ev2)) ->> 'event_id', ev2::text,
    'a later event');
  update public.events set active = false where id = ev2;
  perform t.eq(public.clean_suggestion(jsonb_build_object('kind', 'ride', 'event_id', ev2)), null, 'not one taken down');
  perform t.eq(public.clean_suggestion('[1]'), null, 'not an object');

  -- Today's limit: the concierge stops and hands over.
  update public.app_settings set chat_ai_per_day = 2;
  perform t.as_user(cust);
  m2 := (public.send_chat('One more thing', 'chat-key-0003') -> 'message' ->> 'id')::uuid;
  perform t.as_super();
  j := public.chat_context(cust);
  perform t.eq((j ->> 'limit_reached')::boolean, true, 'two answers today');
  perform t.eq((j ->> 'can_answer')::boolean, false, 'so it may not answer');
  perform t.fails(format('select public.chat_ai_reply(%L, %L)', m2, 'Hi'), 'The concierge has answered enough today.');
  perform t.fails(format('select public.chat_ai_handover(%L, %L)', cust, 'bored'), 'Unknown reason.');
  perform t.eq(public.chat_ai_handover(cust, 'limit'), true, 'handed over');
  perform t.eq(public.chat_ai_handover(cust, 'error'), false, 'once');
  perform t.eq(public.chat_ai_handover(other, 'error'), true, 'a silent customer''s thread exists too');
  update public.app_settings set chat_ai_per_day = 60;
  perform t.eq((public.chat_context(cust) ->> 'can_answer')::boolean, false, 'the desk has it');
  perform t.fails(format('select public.chat_ai_reply(%L, %L)', m2, 'Hi'), 'The desk is answering this conversation.');
  perform t.eq((select body from public.chat_messages where sender = 'system' and thread_id = thread),
    'The concierge has answered a lot today, so a person at the desk answers here.', 'the customer is told');

  -- The desk sees who is waiting, longest first, replies (once per key), and hands it back.
  perform t.as_user(adm);
  j := public.admin_chats();
  perform t.eq(jsonb_array_length(j), 2, 'two waiting');
  perform t.eq(j -> 0 ->> 'customer_email', 'customer@example.test', 'who');
  perform t.eq(j -> 0 ->> 'customer_name', 'Avery Lane', 'their name');
  perform t.eq(j -> 0 -> 'last' ->> 'sender', 'system', 'the last line');
  j := public.admin_chat(thread);
  perform t.eq(jsonb_array_length(j -> 'messages'), 6, 'every message');
  perform t.eq(j -> 'messages' -> 0 ->> 'sender', 'customer', 'oldest first');
  perform t.eq(j -> 'messages' -> 1 -> 'suggestion' ->> 'kind', 'ride', 'with the concierge''s suggestion');
  perform t.fails(format('select public.admin_chat(%L)', gen_random_uuid()), 'That conversation was not found.');
  perform t.fails(format('select public.admin_chat_reply(%L, %L, %L)', thread, 'Hi', 'k'), 'Something went wrong. Try again.');
  perform t.fails(format('select public.admin_chat_reply(%L, %L, %L)', thread, ' ', 'desk-key-01'),
    'Write a reply (up to 4,000 characters).');
  perform t.eq((public.admin_chat_reply(thread, 'Hello Avery, Morgan at the desk here.', 'desk-key-01') ->> 'already')::boolean,
    false, 'replied');
  perform t.eq((public.admin_chat_reply(thread, 'Again', 'desk-key-01') ->> 'already')::boolean, true, 'a retry is one reply');
  perform t.eq(jsonb_array_length(public.admin_chats()), 1, 'no longer waiting');
  perform t.eq(jsonb_array_length(public.admin_chats(false)), 2, 'all conversations');
  perform t.as_user(cust);
  j := public.my_chat();
  perform t.eq((j ->> 'with_desk')::boolean, true, 'with the desk');
  perform t.eq(j -> 'messages' -> -1 ->> 'sender', 'desk', 'the desk''s reply');
  perform t.eq(j -> 'messages' -> -1 ->> 'author', '', 'the desk member has no name on file here');
  perform public.send_chat('Thank you', 'chat-key-0004');
  perform t.eq((select waiting_since is not null from public.chat_threads where id = thread), true, 'waiting for the desk');
  perform t.as_super();
  perform t.eq((public.chat_context(cust) ->> 'can_answer')::boolean, false, 'the concierge stays out');
  perform t.as_user(adm);
  perform public.admin_release_chat(thread);
  perform public.admin_release_chat(thread);
  perform t.eq((select count(*) from public.chat_messages where thread_id = thread
    and body = 'The concierge answers here again. Ask for a person any time.')::int, 1, 'said once');
  perform t.as_user(cust);
  perform t.eq((public.my_chat() ->> 'with_desk')::boolean, false, 'the concierge again');
  perform t.as_super();
  perform t.eq((public.chat_context(cust) ->> 'can_answer')::boolean, false, 'the last line is the desk''s, not a question');
  -- The desk writing first takes the conversation from the concierge; then hands it back again.
  perform t.as_user(adm);
  perform public.admin_chat_reply(thread, 'A note from the desk.', 'desk-key-02');
  perform t.as_user(cust);
  perform t.eq((public.my_chat() ->> 'with_desk')::boolean, true, 'the desk has it');
  perform t.as_user(adm);
  perform public.admin_release_chat(thread);

  -- Asking for a person: said once, and the desk sees the wait.
  perform t.as_user(cust);
  perform public.ask_for_person();
  perform public.ask_for_person();
  perform t.eq((select count(*) from public.chat_messages where thread_id = thread
    and body = 'You asked for a person. Someone at the desk answers here.')::int, 1, 'said once');
  perform t.eq((public.my_chat() ->> 'with_desk')::boolean, true, 'with the desk');

  -- Older messages come 50 at a time. (Four sent so far; the hour allows 59 here.)
  perform t.as_super();
  update public.app_settings set chat_customer_per_hour = 59;
  perform t.as_user(cust);
  for i in 1..55 loop
    perform public.send_chat('Line ' || i, 'page-key-' || lpad(i::text, 3, '0'));
  end loop;
  perform t.fails($q$select public.send_chat('One too many', 'page-key-999')$q$,
    'You have sent a lot of messages. Wait a few minutes, or call the desk.');
  j := public.my_chat();
  perform t.eq(jsonb_array_length(j -> 'messages'), 50, 'the newest 50');
  perform t.eq(j -> 'messages' -> -1 ->> 'body', 'Line 55', 'newest last');
  perform t.eq((j ->> 'more')::boolean, true, 'there is more');
  j := public.my_chat((j -> 'messages' -> 0 ->> 'seq')::bigint);
  perform t.eq(jsonb_array_length(j -> 'messages'), 17, 'the rest');
  perform t.eq(j -> 'messages' -> 0 ->> 'sender', 'customer', 'from the first');
  perform t.eq((j ->> 'more')::boolean, false, 'nothing more');

  -- Signed out: nothing.
  perform t.as_user(null);
  perform t.fails($q$select public.my_chat()$q$, 'permission denied for function my_chat');
  perform t.fails($q$select public.upcoming_events()$q$, 'permission denied for function upcoming_events');
end $$;

rollback;
