-- A ride from booking to completion, offers, cancellation fees, and who may see and do what.
begin;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  d1 uuid := '00000000-0000-0000-0000-0000000000d1';
  d2 uuid := '00000000-0000-0000-0000-0000000000d2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  yorkville jsonb := '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}';
  pearson jsonb := '{"label": "Toronto Pearson, Terminal 3", "address": "6301 Silver Dart Dr, Mississauga", "lat": 43.6813, "lng": -79.6127}';
  draft jsonb;
  q jsonb;
  res jsonb;
  ride uuid;
  ride2 uuid;
  off uuid;
  v1 uuid;
  v2 uuid;
begin
  -- The desk sets up two chauffeurs with a Black SUV each.
  perform t.as_user(cust);
  perform t.fails(format('select public.admin_make_chauffeur(%L, %L)', d1, 'Sam'), 'This is for admins.');
  perform t.fails($q$select public.set_online(true)$q$, 'This is for chauffeurs.');
  perform t.as_user(adm);
  perform public.admin_make_chauffeur(d1, 'Sam');
  perform t.give_documents(d1);
  perform public.admin_make_chauffeur(d2, 'Robin');
  perform t.give_documents(d2);
  v1 := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', d1, 'category', 'black_suv', 'make', 'Cadillac',
    'model', 'Escalade', 'colour', 'Black', 'plate', 'abcd123', 'seats', 6, 'bags', 6));
  v2 := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', d2, 'category', 'black_suv', 'make', 'GMC',
    'model', 'Yukon Denali', 'colour', 'Black', 'plate', 'WXYZ987', 'seats', 6, 'bags', 6));
  perform t.fails(format('select public.admin_save_vehicle(%L)', jsonb_build_object('chauffeur_id', d1, 'category',
    'black_suv', 'make', 'X', 'model', 'Y', 'colour', 'Z', 'plate', 'P', 'seats', 6, 'bags', 6)),
    'This chauffeur already has an active car.');

  -- Not approved yet: cannot go online.
  perform t.as_user(d1);
  perform t.fails('select public.set_online(true)', 'Your account is waiting for approval.');
  perform t.as_user(adm);
  perform public.admin_approve_chauffeur(d1, true);
  perform public.admin_approve_chauffeur(d2, true);
  perform t.as_user(d1);
  perform t.fails('select public.set_online(true)', 'Your car is waiting for approval.');
  perform t.as_user(adm);
  perform public.admin_approve_vehicle(v1, true);
  perform public.admin_approve_vehicle(v2, true);
  perform t.eq((select count(*) from public.audit_log)::int, 8, 'every admin change is in the audit log');

  -- Sam is near Yorkville, Robin near the airport.
  perform t.as_user(d1);
  perform public.set_online(true, 43.6712, -79.3940);
  perform t.as_user(d2);
  perform public.set_online(true, 43.6800, -79.6000);

  -- The customer books what they were quoted.
  perform t.as_user(cust);
  draft := jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', pearson);
  q := public.quote_ride(draft);
  perform t.fails(format('select public.book_ride(%L, %L, %s)', draft, 'key-0001', (q ->> 'total_minor')::bigint - 1),
    format('The price has changed to %s. Check it and book again.', public.cad((q ->> 'total_minor')::bigint)));
  res := public.book_ride(draft, 'key-0001', (q ->> 'total_minor')::bigint);
  ride := (res ->> 'ride_id')::uuid;
  perform t.eq(res ->> 'status', 'offered', 'booked and offered');
  -- Sending it again (a lost answer) books nothing new.
  res := public.book_ride(draft, 'key-0001', (q ->> 'total_minor')::bigint);
  perform t.eq((res ->> 'ride_id')::uuid, ride, 'same key, same ride');
  perform t.eq((res ->> 'already')::boolean, true, 'said already');
  perform t.eq((select count(*) from public.rides)::int, 1, 'the customer sees one ride');
  perform t.fails('select public.book_ride(''{"category":"black_suv"}'', ''key-0002'', 0)', 'Choose a pickup.');

  -- The nearest chauffeur (Sam) is offered it first; Robin is not.
  perform t.as_user(d2);
  perform t.eq((select count(*) from public.offers where status = 'pending')::int, 0, 'Robin has no offer');
  perform t.eq((select count(*) from public.rides)::int, 0, 'Robin cannot see the ride');
  perform t.fails(format('select public.ride_detail(%L)', ride), 'This ride was not found.');
  perform t.as_user(d1);
  select id into off from public.offers where ride_id = ride and status = 'pending';
  perform t.eq(off is not null, true, 'Sam has the offer');
  res := public.ride_detail(ride);
  perform t.eq(res ->> 'customer_first_name', 'Avery', 'chauffeur sees the first name only');
  perform t.eq(res ? 'customer_email', false, 'no email');

  -- Sam declines: it goes to Robin. Robin accepts.
  res := public.respond_offer(off, false);
  perform t.eq(res ->> 'status', 'declined', 'declined');
  perform t.fails(format('select public.respond_offer(%L, true)', off), 'This offer is no longer open.');
  perform t.as_user(d2);
  select id into off from public.offers where ride_id = ride and status = 'pending';
  res := public.respond_offer(off, true);
  perform t.eq(res ->> 'status', 'accepted', 'Robin accepted');
  res := public.respond_offer(off, true);
  perform t.eq((res ->> 'already')::boolean, true, 'accepting twice is a no-op');

  -- The customer sees Robin and the car (no location until Robin is on the way).
  perform t.as_user(cust);
  res := public.ride_detail(ride);
  perform t.eq(res ->> 'status', 'accepted', 'customer sees accepted');
  perform t.eq(res -> 'chauffeur' ->> 'name', 'Robin', 'chauffeur name');
  perform t.eq(res -> 'chauffeur' -> 'lat', 'null'::jsonb, 'no location before en route');
  perform t.eq(res -> 'vehicle' ->> 'plate', 'WXYZ987', 'plate');
  perform t.fails(format('select public.advance_ride(%L, %L)', ride, 'en_route'), 'This is for chauffeurs.');

  -- Someone else's customer sees nothing.
  perform t.as_user(other);
  perform t.eq((select count(*) from public.rides)::int, 0, 'other customer sees no rides');
  perform t.fails(format('select public.cancel_terms(%L)', ride), 'This ride was not found.');
  perform t.fails(format('select public.ride_detail(%L)', ride), 'This ride was not found.');

  -- Robin moves it on one step at a time; skipping a step is refused; repeating one changes nothing.
  perform t.as_user(d1);
  perform t.fails(format('select public.advance_ride(%L, %L)', ride, 'en_route'), 'This ride was not found.');
  perform t.as_user(d2);
  perform t.fails(format('select public.advance_ride(%L, %L)', ride, 'arrived'), 'This ride is not ready for that step.');
  perform t.eq(public.advance_ride(ride, 'en_route') ->> 'status', 'en_route', 'en route');
  perform t.eq((public.advance_ride(ride, 'en_route') ->> 'already')::boolean, true, 'repeat tap');
  perform t.as_user(cust);
  perform t.eq((public.ride_detail(ride) -> 'chauffeur' ->> 'lat')::float8, 43.68, 'location shown while on the way');
  -- Pickup is 10 minutes away: inside the 60-minute window, so cancelling costs the fee.
  res := public.cancel_terms(ride);
  perform t.eq((res ->> 'fee_minor')::bigint, 2500, 'late cancel fee');
  perform t.as_user(d2);
  perform public.advance_ride(ride, 'arrived');
  perform public.advance_ride(ride, 'in_progress');
  perform t.as_user(cust);
  perform t.fails(format('select public.cancel_ride(%L, 2500)', ride),
    'Your journey has started; your chauffeur will end it.');
  perform t.as_user(d2);
  res := public.advance_ride(ride, 'completed');
  perform t.eq(res ->> 'status', 'completed', 'completed');
  perform t.fails(format('select public.advance_ride(%L, %L)', ride, 'in_progress'), 'This ride is completed.');
  perform t.as_user(cust);
  res := public.ride_detail(ride);
  perform t.eq((res ->> 'final_total_minor')::bigint, (res ->> 'total_minor')::bigint, 'charged what was quoted');
  perform t.eq(jsonb_array_length(res -> 'events') >= 7, true, 'history kept');

  -- A reservation tomorrow: free to cancel while the window is open, even once accepted.
  draft := jsonb_build_object('category', 'black_suv', 'mode', 'reserve', 'pickup', yorkville, 'dropoff', pearson,
    'pickup_at', now() + interval '1 day');
  q := public.quote_ride(draft);
  ride2 := (public.book_ride(draft, 'key-0003', (q ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.as_user(d1);
  select id into off from public.offers where ride_id = ride2 and status = 'pending';
  perform public.respond_offer(off, true);
  perform t.as_user(cust);
  perform t.eq((public.cancel_terms(ride2) ->> 'fee_minor')::bigint, 0, 'free a day ahead');
  -- The fee shown must be the fee charged.
  perform t.fails(format('select public.cancel_ride(%L, 2500)', ride2),
    'The cancellation fee is now CA$0.00. Check it and try again.');

  -- Sam gives it back (with a reason): it goes to Robin, never back to Sam.
  perform t.as_user(d1);
  perform t.fails(format('select public.withdraw_from_ride(%L, %L)', ride2, ''), 'Say why you cannot do this ride.');
  res := public.withdraw_from_ride(ride2, 'Car in the garage');
  perform t.eq(res ->> 'status', 'offered', 'offered again');
  perform t.as_user(d2);
  perform t.eq((select count(*) from public.offers where ride_id = ride2 and status = 'pending')::int, 1, 'Robin offered');

  -- The customer cancels for free; the pending offer is withdrawn; a second cancel changes nothing.
  perform t.as_user(cust);
  res := public.cancel_ride(ride2, 0, 'Plans changed');
  perform t.eq((res ->> 'fee_minor')::bigint, 0, 'free cancel');
  perform t.eq((public.cancel_ride(ride2, 0) ->> 'already')::boolean, true, 'cancel twice');
  perform t.as_user(d2);
  perform t.eq((select count(*) from public.offers where ride_id = ride2 and status = 'pending')::int, 0, 'offer withdrawn');

  -- A person cannot make themselves an admin or change their role.
  perform t.as_user(cust);
  perform t.fails($q$update public.profiles set role = 'admin'$q$, 'permission denied for table profiles');
  update public.profiles set full_name = 'Avery L.' where id = cust;
  perform t.eq((select full_name from public.profiles where id = cust), 'Avery L.', 'own name changed');
  update public.profiles set full_name = 'Hacked' where id = d1;
  perform t.as_super();
  perform t.eq((select full_name from public.profiles where id = d1), 'Sam Ortiz', 'cannot change someone else');
end $$;
rollback;

-- An offer nobody answers expires and goes to the next chauffeur; with nobody left, a ride for now ends as
-- no_driver; a late cancellation charges the fee booked.
begin;
do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  d1 uuid := '00000000-0000-0000-0000-0000000000d1';
  d2 uuid := '00000000-0000-0000-0000-0000000000d2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  a jsonb := '{"label": "A", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}';
  b jsonb := '{"label": "B", "address": "6301 Silver Dart Dr, Mississauga", "lat": 43.6813, "lng": -79.6127}';
  draft jsonb := jsonb_build_object('category', 'black_suv', 'pickup', a, 'dropoff', b);
  ride uuid;
  ride3 uuid;
  off uuid;
  v uuid;
  res jsonb;
begin
  perform t.as_user(adm);
  perform public.admin_make_chauffeur(d1, 'Sam');
  perform t.give_documents(d1);
  perform public.admin_make_chauffeur(d2, 'Robin');
  perform t.give_documents(d2);
  perform public.admin_approve_chauffeur(d1, true);
  perform public.admin_approve_chauffeur(d2, true);
  v := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', d1, 'category', 'black_suv', 'make', 'Cadillac',
    'model', 'Escalade', 'colour', 'Black', 'plate', 'A1', 'seats', 6, 'bags', 6));
  perform public.admin_approve_vehicle(v, true);
  v := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', d2, 'category', 'black_suv', 'make', 'GMC',
    'model', 'Yukon', 'colour', 'Black', 'plate', 'B2', 'seats', 6, 'bags', 6));
  perform public.admin_approve_vehicle(v, true);
  perform t.as_user(d1); perform public.set_online(true, 43.67, -79.39);
  perform t.as_user(d2); perform public.set_online(true, 43.68, -79.60);

  perform t.as_user(cust);
  ride := (public.book_ride(draft, 'key-1001', (public.quote_ride(draft) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;

  -- Sam's offer runs out.
  perform t.as_super();
  update public.offers set expires_at = now() - interval '1 second' where ride_id = ride and status = 'pending'
  returning id into off;
  perform t.as_user(d1);
  res := public.respond_offer(off, true);
  perform t.eq(res ->> 'message', 'This offer has expired.', 'expired offer said');
  perform t.as_super();
  perform t.eq((select chauffeur_id from public.offers where ride_id = ride and status = 'pending'), d2, 'went to Robin');
  -- Robin's runs out too; the minute job finds nobody else: no chauffeur available.
  update public.offers set expires_at = now() - interval '1 second' where ride_id = ride and status = 'pending';
  perform public.dispatch_tick();
  perform t.eq((select status::text from public.rides where id = ride), 'no_driver', 'nobody left');
  -- The desk sends it out again: everyone has been asked, so it stays no_driver.
  perform t.as_user(adm);
  perform t.eq(public.admin_dispatch(ride) ->> 'status', 'no_driver', 'nobody new to ask');

  -- A second ride for now: Sam accepts; ten minutes before pickup the customer cancels and pays 25.00.
  perform t.as_user(cust);
  ride3 := (public.book_ride(draft, 'key-1002', (public.quote_ride(draft) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.as_user(d1);
  select id into off from public.offers where ride_id = ride3 and status = 'pending';
  perform public.respond_offer(off, true);
  -- Sam now has a ride at that time: a second one at the same time would not be offered to Sam.
  perform t.as_user(cust);
  perform t.eq(public.cancel_terms(ride3) ->> 'message',
    'Cancelling now costs CA$25.00: your chauffeur is assigned and it is less than 60 minutes before pickup.', 'fee said');
  res := public.cancel_ride(ride3, 2500);
  perform t.eq((res ->> 'fee_minor')::bigint, 2500, 'late fee charged');

  -- A rate change does not rewrite a booking.
  perform t.as_user(adm);
  perform t.fails($q$select public.admin_set_rate('black_suv', '{"status": "x"}')$q$, 'The field status cannot be changed here.');
  perform t.fails($q$select public.admin_set_rate('black_suv', '{"base_minor": -1}')$q$, 'One of the values is out of range.');
  perform t.fails($q$select public.admin_set_rate('black_suv', '{"base_minor": 1.5}')$q$, 'base_minor must be a whole number.');
  perform public.admin_set_rate('black_suv', '{"cancel_fee_minor": 9900}');
  perform t.eq((select cancellation_charged_minor from public.rides where id = ride3), 2500::bigint, 'booking kept its terms');
  perform t.eq((public.quote_ride(draft) ->> 'cancel_fee_minor')::bigint, 9900::bigint, 'new quotes use the new fee');
end $$;
rollback;

-- Two chauffeurs, one ride: Sam is busy with an accepted ride, so a ride at the same time skips Sam.
begin;
do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  d1 uuid := '00000000-0000-0000-0000-0000000000d1';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  a jsonb := '{"label": "A", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}';
  b jsonb := '{"label": "B", "address": "6301 Silver Dart Dr, Mississauga", "lat": 43.6813, "lng": -79.6127}';
  draft jsonb := jsonb_build_object('category', 'black_suv', 'pickup', a, 'dropoff', b);
  r1 uuid;
  r2 uuid;
  v uuid;
begin
  perform t.as_user(adm);
  perform public.admin_make_chauffeur(d1, 'Sam');
  perform t.give_documents(d1);
  perform public.admin_approve_chauffeur(d1, true);
  v := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', d1, 'category', 'black_suv', 'make', 'Cadillac',
    'model', 'Escalade', 'colour', 'Black', 'plate', 'A1', 'seats', 6, 'bags', 6));
  perform public.admin_approve_vehicle(v, true);
  perform t.as_user(d1); perform public.set_online(true, 43.67, -79.39);
  perform t.as_user(cust);
  r1 := (public.book_ride(draft, 'key-2001', (public.quote_ride(draft) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.as_user(d1);
  perform public.respond_offer((select id from public.offers where ride_id = r1 and status = 'pending'), true);
  perform t.as_user(other);
  r2 := (public.book_ride(draft, 'key-2002', (public.quote_ride(draft) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.eq((select status::text from public.rides where id = r2), 'no_driver', 'busy chauffeur not offered');
  -- A group of 8 cannot go in a Black SUV at all.
  perform t.fails(format('select public.book_ride(%L, %L, 0)', draft || '{"passengers": 8}', 'key-2003'),
    'Black SUV seats up to 6. Choose Group for more passengers.');
end $$;
rollback;
