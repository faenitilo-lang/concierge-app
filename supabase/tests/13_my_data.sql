-- Phase 10: a copy of what CONCIERGE keeps about a person.
begin;

create function t.trip(p_key text, p_label text) returns uuid language sql as $$
  select (public.book_ride(d, p_key, (public.quote_ride(d) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid
  from (select jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve',
    'pickup', jsonb_build_object('label', p_label, 'address', '100 Yorkville Ave, Toronto', 'lat', 43.6708, 'lng', -79.3935),
    'dropoff', '{"label": "Union Station", "address": "65 Front St W, Toronto", "lat": 43.6453, "lng": -79.3806}'::jsonb,
    'pickup_at', now() + interval '3 hours', 'passengers', 2, 'bags', 0) d) x
$$;
grant execute on function t.trip(text, text) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  sam uuid := '00000000-0000-0000-0000-0000000000d1';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  robin uuid := '00000000-0000-0000-0000-0000000000d2';
  car2 uuid;
  d jsonb;
  ride uuid;
  theirs uuid;
  car uuid;
  s text;
begin
  perform t.as_user(null);
  perform t.fails('select public.my_data()', 'permission denied for function my_data');
  perform t.as_user(cust);
  perform t.fails(format('select public.person_data(%L)', cust), 'permission denied for function person_data');
  perform t.as_super();
  perform set_config('request.jwt.claim.sub', '', true);
  execute 'set local role authenticated';
  perform t.fails('select public.my_data()', 'Sign in first.');
  perform t.as_super();
  perform t.fails(format('select public.person_data(%L)', gen_random_uuid()), 'That account was not found.');

  -- A customer with a ride, a conversation and wallet entries; another customer with their own ride.
  perform t.as_user(adm);
  perform public.admin_make_chauffeur(sam, 'Sam');
  perform t.give_documents(sam);
  perform public.admin_approve_chauffeur(sam, true);
  car := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', sam, 'category', 'black_suv', 'make', 'GMC',
    'model', 'Yukon', 'colour', 'Black', 'plate', 'DATA001', 'seats', 6, 'bags', 6));
  perform public.admin_approve_vehicle(car, true);
  perform t.as_user(sam);
  perform public.set_online(true, 43.67, -79.39);
  perform t.as_user(cust);
  update public.profiles set full_name = 'Avery Lane', phone = '+1 416 555 0100' where id = cust;
  ride := t.trip('data-ride-1', 'Home');
  perform public.send_chat('Can I bring a dog?', 'data-chat-0001');
  perform t.as_user(other);
  theirs := t.trip('data-ride-2', 'Their secret place');
  perform public.send_chat('Something private', 'data-chat-0002');
  perform t.as_super();
  insert into public.points_ledger (user_id, delta, reason, note) values (cust, 120, 'desk', 'Welcome points');
  insert into public.points_ledger (user_id, delta, reason, note) values (other, 999, 'desk', 'Theirs');
  perform public.add_credit(cust, 'desk', 2500, 30, 'Goodwill');
  perform public.add_credit(other, 'desk', 900, 30, 'Theirs');
  -- Another chauffeur with documents and an offer of their own.
  perform t.as_user(adm);
  perform public.admin_make_chauffeur(robin, 'Robin');
  perform t.give_documents(robin);
  car2 := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', robin, 'category', 'black_suv', 'make', 'GMC',
    'model', 'Yukon', 'colour', 'Black', 'plate', 'DATA002', 'seats', 6, 'bags', 6));
  perform t.as_super();
  insert into public.offers (ride_id, chauffeur_id, vehicle_id, expires_at, status)
  values (theirs, robin, car2, now(), 'declined');
  -- Sam drives the customer's ride.
  update public.rides set status = 'accepted', chauffeur_id = sam, vehicle_id = car, accepted_at = now() where id = ride;
  update public.offers set status = 'accepted' where ride_id = ride;

  perform t.as_user(cust);
  d := public.my_data();
  s := d::text;
  perform t.eq(d -> 'account' ->> 'email', 'customer@example.test', 'email');
  perform t.eq(d -> 'account' ->> 'name', 'Avery Lane', 'name');
  perform t.eq(d -> 'account' ->> 'phone', '+1 416 555 0100', 'phone');
  perform t.eq(jsonb_array_length(d -> 'rides'), 1, 'one ride');
  perform t.eq((d -> 'rides' -> 0 ->> 'id')::uuid, ride, 'their ride');
  perform t.eq(d -> 'rides' -> 0 -> 'pickup' ->> 'address', '100 Yorkville Ave, Toronto', 'with its places');
  perform t.eq(d -> 'rides' -> 0 ? 'idempotency_key', false, 'no internal key');
  perform t.eq(d -> 'rides' -> 0 ? 'chauffeur_id', false, 'no chauffeur id');
  perform t.eq(d -> 'conversation' -> 0 ->> 'text', 'Can I bring a dog?', 'the conversation');
  perform t.eq(d -> 'conversation' -> 0 ->> 'from', 'customer', 'who wrote it');
  perform t.eq(jsonb_array_length(d -> 'conversation'), 1, 'only theirs');
  perform t.eq((d -> 'points' -> 0 ->> 'delta')::int, 120, 'points');
  perform t.eq(jsonb_array_length(d -> 'points'), 1, 'only their points');
  perform t.eq((d -> 'credit' -> 0 ->> 'amount_minor')::int, 2500, 'credit');
  perform t.eq(d -> 'credit' -> 0 -> 'spent', '[]'::jsonb, 'nothing spent');
  perform t.eq(jsonb_array_length(d -> 'credit'), 1, 'only their credit');
  perform t.eq(s like '%Their secret place%' or s like '%Something private%' or s like '%Theirs%', false,
    'nothing of another customer');
  perform t.eq(d -> 'partner' -> 'chauffeur', 'null'::jsonb, 'not a chauffeur');
  perform t.eq(d -> 'partner' -> 'rides_driven', '[]'::jsonb, 'drove nothing');
  perform t.eq(d ? 'generated_at', true, 'dated');
  perform t.eq((select count(*) from jsonb_object_keys(d)), 18::bigint, 'every section');
  perform t.eq(d -> 'saved_places', '[]'::jsonb, 'saved nothing');
  perform t.eq(d -> 'lost_items', '[]'::jsonb, 'reported nothing');
  perform t.eq(d -> 'ratings_given', '[]'::jsonb, 'rated nothing');

  -- The chauffeur: their records, the rides they drove without the customer's addresses.
  perform t.as_user(sam);
  d := public.my_data();
  s := d::text;
  perform t.eq(d -> 'account' ->> 'email', 'driver1@example.test', 'their own account');
  perform t.eq(d -> 'partner' -> 'chauffeur' ->> 'display_name', 'Sam', 'chauffeur record');
  perform t.eq(d -> 'partner' -> 'cars' -> 0 ->> 'plate', 'DATA001', 'their car');
  perform t.eq(jsonb_array_length(d -> 'partner' -> 'documents'), 3, 'what is recorded about their documents');
  perform t.eq(jsonb_array_length(d -> 'partner' -> 'rides_driven'), 1, 'one ride driven');
  perform t.eq(d -> 'partner' -> 'rides_driven' -> 0 ->> 'pickup', 'Home', 'the place names they saw');
  perform t.eq(s like '%100 Yorkville Ave%', false, 'not the customer''s address');
  perform t.eq(s like '%Avery%' or s like '%customer@example.test%' or s like '%555 0100%', false, 'nothing about the customer');
  perform t.eq((select count(*) from jsonb_array_elements(d -> 'partner' -> 'offers') o where o ->> 'status' = 'accepted'),
    1::bigint, 'their offers');
  perform t.eq(d -> 'rides', '[]'::jsonb, 'no rides as a customer');
  perform t.eq(s like '%DATA002%', false, 'not another chauffeur''s car');
  perform t.as_super();
  perform t.eq(jsonb_array_length(d -> 'partner' -> 'offers')::bigint,
    (select count(*) from public.offers where chauffeur_id = sam), 'only their offers');
  perform t.eq((select count(*) from public.offers where chauffeur_id = robin), 1::bigint, 'someone else has one');

  -- The desk answers a request by email from the SQL editor.
  perform t.as_super();
  perform t.eq(public.person_data(cust) -> 'account' ->> 'email', 'customer@example.test', 'the desk can read it');
end $$;

rollback;
