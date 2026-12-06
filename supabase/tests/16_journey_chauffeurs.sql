-- Phase 13: the chauffeurs of a bespoke journey.
begin;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000d3', 'driver3@example.test', '{"full_name": "Kai Moss"}'),
  ('00000000-0000-0000-0000-0000000000d4', 'driver4@example.test', '{"full_name": "Lee Park"}');

-- A booked journey for the customer: two Black SUVs, starting in so many days, six hours long.
create function t.journey(p_key text, p_days int, p_vehicles int) returns uuid language plpgsql as $$
declare
  j uuid;
  q uuid;
begin
  perform t.as_user('00000000-0000-0000-0000-00000000000c');
  j := (public.request_journey(jsonb_build_object('occasion', 'wedding',
    'pickup', '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "Pearson Airport", "address": "6301 Silver Dart Dr", "lat": 43.6777, "lng": -79.6248}'::jsonb,
    'starts_at', now() + make_interval(days => p_days), 'ends_at', now() + make_interval(days => p_days, hours => 6),
    'passengers', 8, 'bags', 2, 'vehicles', p_vehicles, 'notes', 'Two black SUVs for the bridal party, ribbons please.'),
    p_key) ->> 'id')::uuid;
  perform t.as_user('00000000-0000-0000-0000-0000000000aa');
  q := public.admin_quote_journey(j, jsonb_build_object('category', 'black_suv',
    'lines', jsonb_build_array(jsonb_build_object('label', 'Two Black SUVs, 6 hours', 'amount_minor', 100000)),
    'valid_days', 7, 'cancel_fee_minor', 0, 'free_cancel_hours', 72));
  perform t.as_user('00000000-0000-0000-0000-00000000000c');
  perform public.accept_journey_quote(q, 113000);
  return j;
end $$;
grant execute on function t.journey(text, int, int) to authenticated;

create function t.cand(p jsonb) returns text language sql as $$
  select coalesce(string_agg(x ->> 'display_name' || case when (x ->> 'pending')::boolean then '*' else '' end
                             || case when (x ->> 'declined')::boolean then '-' else '' end, ',' order by o), '')
  from jsonb_array_elements(p) with ordinality e(x, o)
$$;
grant execute on function t.cand(jsonb) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  sam uuid := '00000000-0000-0000-0000-0000000000d1';
  robin uuid := '00000000-0000-0000-0000-0000000000d2';
  kai uuid := '00000000-0000-0000-0000-0000000000d3';
  lee uuid := '00000000-0000-0000-0000-0000000000d4';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  off uuid;
  j uuid; j2 uuid; j3 uuid;
  d_sam uuid; d_robin uuid; d_lee uuid; d2 uuid;
  res jsonb;
  ride uuid;
  trip jsonb;
begin
  perform t.as_user(adm);
  foreach off in array array[sam, robin, kai, lee] loop
    perform public.admin_make_chauffeur(off, case off when sam then 'Sam' when robin then 'Robin' when kai then 'Kai'
                                              else 'Lee' end);
    perform t.give_documents(off);
    perform public.admin_approve_chauffeur(off, true);
    perform public.admin_approve_vehicle(public.admin_save_vehicle(jsonb_build_object('chauffeur_id', off,
      'category', case when off = kai then 'executive' else 'black_suv' end, 'make', 'GMC', 'model', 'Yukon',
      'colour', 'Black', 'plate', 'JRNY' || upper(right(off::text, 2)), 'seats', 6, 'bags', 6)), true);
  end loop;

  j := t.journey('jrny-chauffeurs-1', 10, 2);

  -- Who may drive it: approved, a car of the quoted class, documents valid; the desk only.
  perform t.as_user(cust);
  perform t.fails(format('select public.admin_journey_candidates(%L)', j), 'This is for admins.');
  perform t.fails(format('select public.admin_offer_journey(%L, %L)', j, sam), 'This is for admins.');
  perform t.as_user(adm);
  perform t.eq(t.cand(public.admin_journey_candidates(j)), 'Lee,Robin,Sam', 'black SUVs only, by name (Kai drives an executive)');
  perform t.eq(public.admin_journey_candidates(j) -> 0 -> 'vehicle' ->> 'plate', 'JRNY' || upper(right(lee::text, 2)), 'with the car');
  perform t.fails(format('select public.admin_journey_candidates(%L)', gen_random_uuid()), 'This journey was not found.');
  perform t.fails(format('select public.admin_offer_journey(%L, %L)', j, kai), 'That chauffeur cannot take this journey.');
  perform t.fails(format('select public.admin_offer_journey(%L, %L)', j, cust), 'That chauffeur cannot take this journey.');

  -- Two cars: two chauffeurs at most, asking twice is once.
  res := public.admin_offer_journey(j, sam);
  d_sam := (res ->> 'id')::uuid;
  perform t.eq((res ->> 'already')::boolean, false, 'offered');
  perform t.eq(public.admin_offer_journey(j, sam), jsonb_build_object('id', d_sam, 'already', true), 'twice is once');
  d_robin := (public.admin_offer_journey(j, robin) ->> 'id')::uuid;
  perform t.fails(format('select public.admin_offer_journey(%L, %L)', j, lee),
    'Every car of this journey already has a chauffeur. Withdraw one first.');
  perform t.eq(t.cand(public.admin_journey_candidates(j)), 'Lee,Robin*,Sam*', 'who has it');
  perform t.eq((select count(*) from public.audit_log where action = 'journey.offer' and target = j::text), 2::bigint,
    'audited once each');

  -- The chauffeur sees it, without the customer's surname, email or phone.
  perform t.as_user(sam);
  res := public.my_journey_offers();
  perform t.eq(jsonb_array_length(res), 1, 'one offer');
  perform t.eq(res -> 0 ->> 'status', 'offered', 'to answer');
  perform t.eq(res -> 0 ->> 'customer_first_name', 'Avery', 'the customer''s first name only');
  perform t.eq(res -> 0 ->> 'category', 'black_suv', 'the quoted class');
  perform t.eq(res -> 0 -> 'car' ->> 'plate', 'JRNY' || upper(right(sam::text, 2)), 'their car');
  perform t.eq(res -> 0 -> 'crew', '[]'::jsonb, 'nobody has accepted yet');
  perform t.eq(res -> 0 ? 'customer_email', false, 'no email');
  perform t.as_user(other);
  perform t.eq(public.my_journey_offers(), '[]'::jsonb, 'not someone else''s');
  perform t.fails(format('select public.answer_journey(%L, true)', d_sam), 'This journey offer was not found.');
  perform t.fails('select count(*) from public.journey_drivers', 'permission denied for table journey_drivers');

  -- Accepting and declining; the same answer twice is harmless; the other answer then is not.
  perform t.as_user(sam);
  perform t.eq(public.answer_journey(d_sam, true), '{"status": "accepted", "already": false}'::jsonb, 'accepted');
  perform t.eq(public.answer_journey(d_sam, true), '{"status": "accepted", "already": true}'::jsonb, 'twice is once');
  perform t.eq(public.my_journey_offers() -> 0 -> 'crew', '[]'::jsonb, 'Sam is not his own crew');
  perform t.fails(format('select public.answer_journey(%L, false)', d_sam), 'This offer is no longer open.');
  perform t.as_user(robin);
  perform t.eq(public.my_journey_offers() -> 0 -> 'crew', '["Sam"]'::jsonb, 'who else is driving');
  perform t.fails(format('select public.answer_journey(%L, false, %L)', d_robin, repeat('x', 301)),
    'The reason can be up to 300 characters.');
  perform t.eq(public.answer_journey(d_robin, false, '  Away that weekend.  '),
    '{"status": "declined", "already": false}'::jsonb, 'declined');
  perform t.eq(public.answer_journey(d_robin, false), '{"status": "declined", "already": true}'::jsonb, 'twice is once');
  perform t.fails(format('select public.answer_journey(%L, true)', d_robin), 'This offer is no longer open.');
  perform t.eq(public.my_journey_offers(), '[]'::jsonb, 'a declined offer is not listed');
  perform t.fails(format('select public.answer_journey(%L, true)', d_robin), 'This offer is no longer open.');

  -- The desk sees every answer; the customer only who accepted.
  perform t.as_user(adm);
  res := (select x from jsonb_array_elements(public.admin_journeys()) x where x ->> 'id' = j::text) -> 'chauffeurs';
  perform t.eq((select string_agg((x ->> 'name') || ':' || (x ->> 'status'), ',') from jsonb_array_elements(res) x),
    'Robin:declined,Sam:accepted', 'the desk sees both (made at the same time: by name)');
  perform t.eq(res -> 0 ->> 'decline_reason', 'Away that weekend.', 'and why, trimmed');
  perform t.eq(t.cand(public.admin_journey_candidates(j)), 'Lee,Robin-,Sam*', 'Robin declined; Sam has it');
  perform t.as_user(cust);
  res := (select x from jsonb_array_elements(public.my_journeys()) x where x ->> 'id' = j::text) -> 'chauffeurs';
  perform t.eq(res, jsonb_build_array(jsonb_build_object('name', 'Sam', 'status', 'accepted', 'car',
    jsonb_build_object('make', 'GMC', 'model', 'Yukon', 'colour', 'Black', 'plate', 'JRNY' || upper(right(sam::text, 2)),
                       'seats', 6))), 'the customer sees Sam and the car');

  -- Health counts a booked journey of the coming week with a car still to give (Phase 14 adds the check).
  perform t.as_user(adm);
  perform t.eq((select (x ->> 'count')::int from jsonb_array_elements(public.admin_health()) x
                where x ->> 'key' = 'journeys_crew'), 0, 'ten days away: not yet');
  perform t.as_super();
  update public.journey_requests set starts_at = now() + interval '3 days', ends_at = now() + interval '3 days 6 hours'
  where id = j;
  perform t.as_user(adm);
  perform t.eq((select (x ->> 'count')::int from jsonb_array_elements(public.admin_health()) x
                where x ->> 'key' = 'journeys_crew'), 1, 'one of two cars has a chauffeur');
  perform t.as_super();
  update public.journey_requests set vehicles = 1 where id = j;
  perform t.as_user(adm);
  perform t.eq((select (x ->> 'count')::int from jsonb_array_elements(public.admin_health()) x
                where x ->> 'key' = 'journeys_crew'), 0, 'every car has one');
  perform t.as_super();
  update public.journey_requests set vehicles = 2, starts_at = now() + interval '10 days',
    ends_at = now() + interval '10 days 6 hours' where id = j;

  -- A declined chauffeur may be asked again.
  perform t.as_user(adm);
  d2 := (public.admin_offer_journey(j, robin) ->> 'id')::uuid;
  perform t.eq(d2 <> d_robin, true, 'a new offer');

  -- Sam is busy then: no ride or other journey at that time is offered to him, and he cannot accept one.
  j2 := t.journey('jrny-chauffeurs-2', 10, 1);
  perform t.as_user(adm);
  perform t.eq(t.cand(public.admin_journey_candidates(j2)), 'Lee,Robin', 'Sam drives the first journey then');
  perform t.fails(format('select public.admin_offer_journey(%L, %L)', j2, sam), 'That chauffeur cannot take this journey.');
  perform t.as_super();
  trip := jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve',
    'pickup', '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "Union Station", "address": "65 Front St W, Toronto", "lat": 43.6453, "lng": -79.3806}'::jsonb,
    'pickup_at', now() + interval '10 days 2 hours', 'passengers', 2, 'bags', 0);
  perform t.as_user(other);
  ride := (public.book_ride(trip, 'jrny-ride-1', (public.quote_ride(trip) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.as_super();
  perform t.eq(public.chauffeur_busy(sam, (select r from public.rides r where id = ride)), true, 'busy for a ride then');
  perform t.eq(public.chauffeur_busy(lee, (select r from public.rides r where id = ride)), false, 'Lee is not');
  -- Within the buffer after the journey ends (six hours, then 15 minutes) Sam is still busy; after it he is free.
  update public.rides set pickup_at = (select ends_at from public.journey_requests where id = j) + interval '10 minutes'
  where id = ride;
  perform t.eq(public.chauffeur_busy(sam, (select r from public.rides r where id = ride)), true, 'inside the buffer');
  update public.rides set pickup_at = (select ends_at from public.journey_requests where id = j) + interval '20 minutes'
  where id = ride;
  perform t.eq(public.chauffeur_busy(sam, (select r from public.rides r where id = ride)), false, 'after the buffer');
  -- A ride Sam accepted at the time of a journey keeps him off it.
  update public.rides set chauffeur_id = lee, status = 'accepted',
    vehicle_id = (select id from public.vehicles where chauffeur_id = lee),
    pickup_at = (select starts_at from public.journey_requests where id = j2) + interval '1 hour' where id = ride;
  perform t.as_user(adm);
  perform t.eq(t.cand(public.admin_journey_candidates(j2)), 'Robin', 'Lee has a ride then');
  -- An offer made before someone became busy cannot be accepted after.
  d_lee := (public.admin_offer_journey(j2, robin) ->> 'id')::uuid;
  perform t.as_super();
  update public.journey_drivers set chauffeur_id = lee where id = d_lee;
  perform t.as_user(lee);
  perform t.fails(format('select public.answer_journey(%L, true)', d_lee),
    'You cannot take this journey now: you are busy at that time, or a document or your car is no longer valid. Tell the desk.');
  perform t.as_super();
  update public.rides set status = 'cancelled' where id = ride;
  perform t.as_user(lee);
  perform t.eq(public.answer_journey(d_lee, true) ->> 'status', 'accepted', 'free again: accepted');

  -- The desk takes it back, with a reason the chauffeur sees.
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_withdraw_journey_driver(%L, %L)', d_lee, '   '), 'Say why, for the chauffeur.');
  perform t.fails(format('select public.admin_withdraw_journey_driver(%L, %L)', d_lee, repeat('x', 301)),
    'The reason can be up to 300 characters.');
  perform t.fails(format('select public.admin_withdraw_journey_driver(%L, %L)', gen_random_uuid(), 'x'),
    'This journey offer was not found.');
  perform t.eq(public.admin_withdraw_journey_driver(d_lee, E'The  customer\nchanged the car.'), '{"already": false}'::jsonb,
    'withdrawn');
  perform t.eq(public.admin_withdraw_journey_driver(d_lee, 'again'), '{"already": true}'::jsonb, 'twice is harmless');
  perform t.eq(public.admin_withdraw_journey_driver(d_robin, 'x'), '{"already": true}'::jsonb, 'a declined one too');
  perform t.as_user(lee);
  res := public.my_journey_offers();
  perform t.eq(res -> 0 ->> 'status', 'withdrawn', 'still listed');
  perform t.eq(res -> 0 ->> 'withdrawn_reason', 'The customer changed the car.', 'with why, tidied');
  perform t.as_user(cust);
  perform t.fails(format('select public.admin_withdraw_journey_driver(%L, %L)', d_sam, 'x'), 'This is for admins.');

  -- Closing an account: a journey still to drive stops it; an offer waiting is withdrawn.
  perform t.as_super();
  perform t.eq(public.closure_blockers(sam) @> array['You are driving a bespoke journey still to come. Ask the desk to give it to another chauffeur first.'],
    true, 'Sam must hand it over first');
  perform t.eq(cardinality(public.closure_blockers(robin)), 0, 'an offer waiting does not stop Robin');
  perform t.as_super();
  execute 'set local role service_role';
  perform public.close_account(robin);
  execute 'reset role';
  perform t.eq((select row(status, withdrawn_reason)::text from public.journey_drivers where id = d2),
    row('withdrawn', 'The chauffeur closed their account.')::text, 'Robin''s offer withdrawn');

  -- Offers can no longer be made, or answered, once the journey has started; a copy of my data lists them.
  j3 := t.journey('jrny-chauffeurs-3', 20, 1);
  perform t.as_user(adm);
  d_lee := (public.admin_offer_journey(j3, lee) ->> 'id')::uuid;
  perform t.as_super();
  update public.journey_requests set starts_at = now() - interval '1 hour', ends_at = now() + interval '5 hours'
  where id = j3;
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_offer_journey(%L, %L)', j3, sam), 'This journey has already started.');
  perform t.as_user(lee);
  perform t.eq(public.my_journey_offers() @> '[{"status": "offered"}]', false, 'a started journey''s offer is not listed');
  perform t.fails(format('select public.answer_journey(%L, true)', d_lee), 'This offer is no longer open.');
  perform t.as_super();
  perform t.eq(jsonb_array_length(public.person_data(sam) -> 'partner' -> 'journeys'), 1, 'Sam''s journey in his data');
  perform t.eq(public.person_data(sam) -> 'partner' -> 'journeys' -> 0 ->> 'pickup', 'Yorkville Avenue', 'the place name');
  perform t.eq(public.person_data(sam) -> 'partner' -> 'journeys' -> 0 ? 'customer_first_name', false, 'nobody else''s name');
  perform t.eq(public.person_data(cust) -> 'partner' -> 'journeys', '[]'::jsonb, 'none for the customer');

  -- Completing a journey closes what is still offered and keeps who drove; cancelling withdraws everyone.
  perform t.as_super();
  update public.journey_requests set status = 'completed', completed_at = now() where id = j3;
  perform t.eq((select status from public.journey_drivers where id = d_lee), 'withdrawn', 'unanswered offer closed');
  perform t.eq((select withdrawn_reason from public.journey_drivers where id = d_lee), 'The journey is over.', 'why');
  perform t.as_user(cust);
  perform public.cancel_journey(j, 0, 'Plans changed.');
  perform t.as_super();
  perform t.eq((select string_agg(c.display_name || ':' || d.status || ':' || coalesce(d.withdrawn_reason, ''), ','
                                  order by c.display_name, d.status)
                from public.journey_drivers d join public.chauffeurs c on c.id = d.chauffeur_id where d.journey_id = j),
    'Robin:declined:,Robin:withdrawn:The chauffeur closed their account.,Sam:withdrawn:The journey was cancelled.',
    'everyone released');
  perform t.as_user(sam);
  perform t.eq(public.my_journey_offers() -> 0 ->> 'withdrawn_reason', 'The journey was cancelled.', 'Sam is told');
  perform t.as_super();
  perform t.eq(cardinality(public.closure_blockers(sam)), 0, 'nothing stops Sam now');
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_offer_journey(%L, %L)', j, lee), 'Only a booked journey is given to chauffeurs.');
  perform t.fails(format('select public.admin_journey_candidates(%L)', j), 'Only a booked journey is given to chauffeurs.');

  -- Who may not drive: not approved, documents no longer valid, or the customer themselves.
  j3 := t.journey('jrny-chauffeurs-4', 30, 1);
  perform t.as_user(adm);
  perform t.eq(t.cand(public.admin_journey_candidates(j3)), 'Lee,Sam', 'both free');
  perform t.as_super();
  update public.chauffeurs set approved = false where id = lee;
  perform t.as_user(adm);
  perform t.eq(t.cand(public.admin_journey_candidates(j3)), 'Sam', 'not approved');
  perform t.as_super();
  update public.chauffeurs set approved = true where id = lee;
  update public.partner_documents set expires_on = current_date - 1 where owner_id = lee and doc_type = 'vfh_licence';
  perform t.as_user(adm);
  perform t.eq(t.cand(public.admin_journey_candidates(j3)), 'Sam', 'a licence expired');
  perform t.as_super();
  update public.partner_documents set expires_on = current_date + 365 where owner_id = lee;
  update public.journey_requests set customer_id = lee where id = j3;
  perform t.as_user(adm);
  perform t.eq(t.cand(public.admin_journey_candidates(j3)), 'Sam', 'not their own journey');
  perform t.as_super();
  update public.journey_requests set customer_id = cust where id = j3;

  -- A journey with no end lasts four hours (and the buffer) for rides.
  update public.journey_requests set ends_at = null where id = j3;
  perform t.as_user(adm);
  d_sam := (public.admin_offer_journey(j3, sam) ->> 'id')::uuid;
  perform t.as_user(sam);
  perform public.answer_journey(d_sam, true);
  perform t.as_super();
  update public.rides set status = 'searching', chauffeur_id = null, vehicle_id = null,
    pickup_at = (select starts_at from public.journey_requests where id = j3) + interval '4 hours 10 minutes' where id = ride;
  perform t.eq(public.chauffeur_busy(sam, (select r from public.rides r where id = ride)), true, 'four hours, then the buffer');
  update public.rides set pickup_at = pickup_at + interval '10 minutes' where id = ride;
  perform t.eq(public.chauffeur_busy(sam, (select r from public.rides r where id = ride)), false, 'free after that');
  update public.rides set pickup_at = pickup_at - interval '20 minutes' where id = ride;
  perform t.eq(public.chauffeur_busy(sam, (select r from public.rides r where id = ride)), true, 'busy again');

  -- A journey that is over: the desk forgot to mark it, nothing stops closing; once completed, nobody is busy and
  -- who drove stays recorded.
  update public.journey_requests set starts_at = now() - interval '5 hours', ends_at = null where id = j3;
  perform t.eq(cardinality(public.closure_blockers(sam)), 0, 'a journey that has ended does not stop closing');
  update public.journey_requests set starts_at = now() + interval '30 days' where id = j3;
  perform t.eq(cardinality(public.closure_blockers(sam)), 1, 'one still to come does');
  update public.journey_requests set status = 'completed', completed_at = now() where id = j3;
  perform t.eq((select status from public.journey_drivers where id = d_sam), 'accepted', 'who drove is kept');
  perform t.eq(public.chauffeur_busy(sam, (select r from public.rides r where id = ride)), false,
    'a completed journey keeps nobody busy');
end $$;

rollback;
