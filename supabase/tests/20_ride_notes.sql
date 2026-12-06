-- Phase 17: a note for the chauffeur.
begin;

create function t.draft(p_note jsonb) returns jsonb language sql stable as $$
  select jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve',
    'pickup', '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "Union Station", "address": "65 Front St W, Toronto", "lat": 43.6453, "lng": -79.3806}'::jsonb,
    'pickup_at', now() + interval '2 hours', 'passengers', 2, 'bags', 0)
    || case when p_note is null then '{}'::jsonb else jsonb_build_object('note', p_note) end
$$;
grant execute on function t.draft(jsonb) to authenticated;

create function t.book(p_key text, p_note jsonb) returns jsonb language sql as $$
  select public.book_ride(t.draft(p_note), p_key, (public.quote_ride(t.draft(p_note)) ->> 'total_minor')::bigint)
$$;
grant execute on function t.book(text, jsonb) to authenticated;

create function t.note(p_ride uuid) returns text language sql security definer as $$
  select chauffeur_note from public.rides where id = p_ride
$$;
grant execute on function t.note(uuid) to authenticated;

create function t.set_status(p_ride uuid, p_status text, p_chauffeur uuid) returns void language sql security definer as $$
  update public.rides set status = p_status::public.ride_status, chauffeur_id = p_chauffeur,
    vehicle_id = (select id from public.vehicles where chauffeur_id = p_chauffeur limit 1)
  where id = p_ride
$$;
grant execute on function t.set_status(uuid, text, uuid) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  sam uuid := '00000000-0000-0000-0000-0000000000d1';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  res jsonb;
  ride uuid; plain uuid;
  s text;
begin
  perform t.as_user(adm);
  perform public.admin_make_chauffeur(sam, 'Sam');
  perform t.give_documents(sam);
  perform public.admin_approve_chauffeur(sam, true);
  perform public.admin_approve_vehicle(public.admin_save_vehicle(jsonb_build_object('chauffeur_id', sam,
    'category', 'black_suv', 'make', 'GMC', 'model', 'Yukon', 'colour', 'Black', 'plate', 'NOTE01', 'seats', 6,
    'bags', 6)), true);

  -- Booking with a note: checked first, kept trimmed; a blank one is none.
  perform t.as_user(cust);
  perform t.fails(format('select t.book(%L, %L)', 'note-ride-long', to_jsonb(repeat('x', 301))),
    'The note can be up to 300 characters.');
  -- Checked before anything else about the booking (a stale price would be refused after it).
  perform t.fails(format('select public.book_ride(%L, %L, 1)', t.draft(to_jsonb(repeat('x', 301))), 'note-ride-stale'),
    'The note can be up to 300 characters.');
  perform t.fails(format('select public.book_ride_before_notes(%L, %L, 1)', t.draft(null), 'note-ride-direct'),
    'permission denied for function book_ride_before_notes');
  perform t.as_super();
  perform t.eq((select count(*)::int from public.rides where idempotency_key = 'note-ride-long'), 0, 'nothing booked');
  perform t.as_user(cust);
  perform t.fails(format('select t.book(%L, %L)', 'note-ride-number', '42'::jsonb), 'This booking could not be sent. Try again.');
  res := t.book('note-ride-1', to_jsonb('  Flight AC 101. Sign: LANE.  '::text));
  ride := (res ->> 'ride_id')::uuid;
  perform t.eq(t.note(ride), 'Flight AC 101. Sign: LANE.', 'kept trimmed');
  perform t.eq(t.note((t.book('note-ride-2', to_jsonb('   '::text)) ->> 'ride_id')::uuid), null, 'blank is none');
  plain := (t.book('note-ride-3', 'null'::jsonb) ->> 'ride_id')::uuid;
  perform t.eq(t.note(plain), null, 'null is none');
  perform t.eq(t.note((t.book('note-ride-4', null) ->> 'ride_id')::uuid), null, 'no note at all');
  perform t.eq(t.note((t.book('note-ride-5', to_jsonb(repeat('x', 300))) ->> 'ride_id')::uuid), repeat('x', 300), '300 is fine');
  -- The same key again returns the ride booked and leaves its note.
  res := t.book('note-ride-1', to_jsonb('Something else'::text));
  perform t.eq((res ->> 'already', (res ->> 'ride_id')::uuid), ('true'::text, ride), 'already');
  perform t.eq(t.note(ride), 'Flight AC 101. Sign: LANE.', 'unchanged by a repeat');

  -- Who reads it.
  perform t.eq(public.ride_detail(ride) ->> 'chauffeur_note', 'Flight AC 101. Sign: LANE.', 'the customer');
  perform t.eq(public.ride_detail(plain) ? 'chauffeur_note', true, 'always there');
  perform t.as_user(adm);
  perform t.eq(public.ride_detail(ride) ->> 'chauffeur_note', 'Flight AC 101. Sign: LANE.', 'the desk');
  perform t.as_super();
  perform t.set_status(ride, 'accepted', sam);
  perform t.as_user(sam);
  perform t.eq(public.ride_detail(ride) ->> 'chauffeur_note', 'Flight AC 101. Sign: LANE.', 'the chauffeur');
  perform t.eq((select chauffeur_note from public.rides where id = ride), 'Flight AC 101. Sign: LANE.',
    'the chauffeur reads the ride row too');
  perform t.eq(public.ride_detail(ride) ? 'rating', false, 'the earlier wrappers still decide');
  perform t.as_user(other);
  perform t.fails(format('select public.ride_detail(%L)', ride), 'This ride was not found.');

  -- Changing it: only the customer, until the ride starts; blank removes it; the same twice is harmless.
  perform t.fails(format('select public.set_ride_note(%L, %L)', ride, 'Mine now'), 'This ride was not found.');
  perform t.as_user(sam);
  perform t.fails(format('select public.set_ride_note(%L, %L)', ride, 'Mine now'), 'This ride was not found.');
  perform t.as_user(cust);
  perform t.fails(format('select public.set_ride_note(%L, %L)', ride, repeat('x', 301)), 'The note can be up to 300 characters.');
  perform t.eq(public.set_ride_note(ride, '  Flight AC 103 now.  '), '{"note": "Flight AC 103 now.", "already": false}'::jsonb, 'changed');
  perform t.eq(public.set_ride_note(ride, 'Flight AC 103 now.') ->> 'already', 'true', 'same twice');
  perform t.eq(t.note(ride), 'Flight AC 103 now.', 'saved');
  perform t.eq((select string_agg(note, '|' order by id) from public.ride_events where ride_id = ride
                and note like 'Note for%'), 'Note for the chauffeur changed.', 'logged once');
  perform t.eq(public.set_ride_note(ride, '  ') ->> 'note', null, 'removed');
  perform t.eq(t.note(ride), null, 'none now');
  perform t.eq((select note from public.ride_events where ride_id = ride order by id desc limit 1),
    'Note for the chauffeur removed.', 'logged');
  perform t.eq((select (to_status, from_status)::text from public.ride_events where ride_id = ride order by id desc limit 1),
    '(accepted,accepted)', 'the status did not move');
  perform t.eq(public.set_ride_note(ride, null) ->> 'already', 'true', 'removing twice');
  perform public.set_ride_note(ride, 'Back again.');
  foreach s in array array['en_route', 'arrived'] loop
    perform t.as_super();
    perform t.set_status(ride, s, sam);
    perform t.as_user(cust);
    perform t.eq(public.set_ride_note(ride, 'At door ' || s) ->> 'already', 'false', 'still possible ' || s);
  end loop;
  foreach s in array array['in_progress', 'completed', 'cancelled', 'no_driver'] loop
    perform t.as_super();
    perform t.set_status(ride, s, case when s in ('cancelled', 'no_driver') then null else sam end);
    perform t.as_user(cust);
    perform t.fails(format('select public.set_ride_note(%L, %L)', ride, 'Too late'), 'The note can be changed until the ride starts.');
  end loop;

  -- Closing the account clears the notes; a copy of my data has them before that.
  perform t.as_super();
  perform t.eq((select count(*)::int from jsonb_array_elements(public.person_data(cust) -> 'rides') x
                where x ->> 'chauffeur_note' = 'At door arrived'), 1, 'in a copy of my data');
  update public.profiles set closed_at = now() where id = cust;
  perform t.eq((select count(*)::int from public.rides where customer_id = cust and chauffeur_note is not null), 0, 'cleared');
end $$;

rollback;
