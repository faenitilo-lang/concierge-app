-- Phase 9: the chauffeur's position is kept only while needed; the desk offers a ride to a chauffeur it chooses.
begin;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000d3', 'driver3@example.test', '{"full_name": "Kai Moreau"}'),
  ('00000000-0000-0000-0000-0000000000d4', 'driver4@example.test', '{"full_name": "Lee Novak"}');

create function t.ride_draft(p_mode text, p_hours int) returns jsonb language sql as $$
  select jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', p_mode,
    'pickup', '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "Union Station", "address": "65 Front St W, Toronto", "lat": 43.6453, "lng": -79.3806}'::jsonb,
    'passengers', 2, 'bags', 0)
    || case when p_mode = 'reserve' then jsonb_build_object('pickup_at', now() + make_interval(hours => p_hours))
       else '{}' end
$$;
grant execute on function t.ride_draft(text, int) to authenticated;

create function t.book(p_mode text, p_hours int, p_key text) returns uuid language sql as $$
  select (public.book_ride(t.ride_draft(p_mode, p_hours), p_key,
    (public.quote_ride(t.ride_draft(p_mode, p_hours)) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid
$$;
grant execute on function t.book(text, int, text) to authenticated;

create function t.pos(p uuid) returns text language sql security definer as $$
  select coalesce(last_lat::text, 'none') || ',' || coalesce(last_lng::text, 'none') from public.chauffeurs where id = p
$$;
grant execute on function t.pos(uuid) to authenticated;

create function t.names(p jsonb) returns text language sql as $$
  select coalesce(string_agg(x ->> 'display_name', ',' order by n), '') from jsonb_array_elements(p) with ordinality a(x, n)
$$;
grant execute on function t.names(jsonb) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  sam uuid := '00000000-0000-0000-0000-0000000000d1';
  robin uuid := '00000000-0000-0000-0000-0000000000d2';
  kai uuid := '00000000-0000-0000-0000-0000000000d3';
  lee uuid := '00000000-0000-0000-0000-0000000000d4';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  c jsonb;
  res jsonb;
  ride uuid;
  later uuid;
  early uuid;
  own uuid;
  off uuid;
begin
  perform t.as_user(adm);
  foreach off in array array[sam, robin, kai, lee] loop
    perform public.admin_make_chauffeur(off, case off when sam then 'Sam' when robin then 'Robin' when kai then 'Kai'
                                              else 'Lee' end);
    perform t.give_documents(off);
    perform public.admin_approve_chauffeur(off, true);
    perform public.admin_approve_vehicle(public.admin_save_vehicle(jsonb_build_object('chauffeur_id', off,
      'category', case when off = kai then 'executive' else 'black_suv' end, 'make', 'GMC', 'model', 'Yukon',
      'colour', 'Black', 'plate', 'DESK' || right(off::text, 2), 'seats', 6, 'bags', 6)), true);
  end loop;

  -- A reservation nobody can take yet keeps searching, and goes out when someone comes online.
  perform t.as_user(cust);
  early := t.book('reserve', 3, 'desk-offer-0');
  perform t.eq((select status::text from public.rides where id = early), 'searching', 'nobody yet');

  -- Going offline forgets the position; a position sent while offline is not kept.
  perform t.as_user(robin);
  perform public.set_online(true, 43.68, -79.60);
  perform t.as_super();
  perform t.eq((select chauffeur_id from public.offers where ride_id = early and status = 'pending'), robin,
    'going online sends out what is waiting');
  update public.offers set status = 'withdrawn' where ride_id = early;
  update public.rides set status = 'no_driver' where id = early;
  -- Sam works every hour (for reservations).
  insert into public.availability (chauffeur_id, weekday, start_minute, end_minute)
  select sam, d, 0, 1440 from generate_series(0, 6) d;
  perform t.as_user(robin);
  perform t.eq(t.pos(robin), '43.68,-79.6', 'kept while online');
  perform public.update_location(43.69, -79.61);
  perform t.eq(t.pos(robin), '43.69,-79.61', 'moved while online');
  perform public.set_online(false, 43.70, -79.62);
  perform t.eq(t.pos(robin), 'none,none', 'forgotten when going offline');
  perform public.update_location(43.69, -79.61);
  perform t.eq(t.pos(robin), 'none,none', 'not kept while offline');
  perform t.fails('select public.update_location(91, 0)', 'That location is not valid.');
  perform public.set_online(true);
  perform t.eq(t.pos(robin), 'none,none', 'online with no position given');
  perform public.set_online(true, 43.68, -79.60);
  perform t.as_user(sam);
  perform public.set_online(true, 43.6712, -79.3940);
  perform t.as_user(kai);
  perform public.set_online(true, 43.6712, -79.3940);
  perform t.as_user(lee);
  perform t.eq(t.pos(lee), 'none,none', 'never online');

  -- A ride for now goes to Sam (nearest).
  perform t.as_user(cust);
  ride := t.book('now', 0, 'desk-offer-1');
  perform t.fails(format('select public.admin_ride_candidates(%L)', ride), 'This is for admins.');
  perform t.fails(format('select public.admin_offer_ride(%L, %L)', ride, robin), 'This is for admins.');
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_ride_candidates(%L)', gen_random_uuid()), 'This ride was not found.');
  perform t.fails(format('select public.admin_offer_ride(%L, %L)', gen_random_uuid(), robin), 'This ride was not found.');
  c := public.admin_ride_candidates(ride);
  -- Kai's car is another class, Lee is offline for a ride now.
  perform t.eq(t.names(c), 'Sam,Robin', 'who may take it, nearest first');
  perform t.eq((c -> 0 ->> 'pending')::boolean, true, 'Sam has the offer');
  perform t.eq((c -> 1 ->> 'pending')::boolean, false, 'Robin does not');
  perform t.eq((c -> 0 ->> 'km')::numeric, 0.1, 'distance to the pickup');
  perform t.eq((c -> 1 ->> 'km')::numeric < 30, true, 'Robin farther');
  perform t.eq(c -> 0 -> 'vehicle' ->> 'plate', 'DESKD1', 'with the car');
  perform t.eq((c -> 0 ->> 'online')::boolean, true, 'online');
  perform t.eq((c -> 0 ->> 'available')::boolean, false, 'availability is for reservations');

  -- The desk gives it to Robin: Sam's offer is withdrawn.
  perform t.fails(format('select public.admin_offer_ride(%L, %L)', ride, kai), 'That chauffeur cannot take this ride now.');
  perform t.fails(format('select public.admin_offer_ride(%L, %L)', ride, lee), 'That chauffeur cannot take this ride now.');
  perform t.fails(format('select public.admin_offer_ride(%L, %L)', ride, cust), 'That chauffeur cannot take this ride now.');
  res := public.admin_offer_ride(ride, robin);
  perform t.eq((res ->> 'already')::boolean, false, 'offered');
  perform t.eq((select string_agg(ch.display_name || ':' || o.status, ',' order by ch.display_name)
                from public.offers o join public.chauffeurs ch on ch.id = o.chauffeur_id where o.ride_id = ride),
               'Robin:pending,Sam:withdrawn', 'one pending offer, to Robin');
  perform t.eq((select status::text from public.rides where id = ride), 'offered', 'still offered');
  perform t.eq((select note from public.ride_events where ride_id = ride order by id desc limit 1),
               'Offered by the desk to Robin.', 'logged');
  perform t.eq((select count(*) from public.audit_log where action = 'ride.offer' and target = ride::text), 1::bigint,
               'audited');
  -- Asking twice is one offer.
  res := public.admin_offer_ride(ride, robin);
  perform t.eq((res ->> 'already')::boolean, true, 'already');
  perform t.eq((select count(*) from public.offers where ride_id = ride), 2::bigint, 'no new offer');

  -- Robin declines: Sam was already asked, so a ride for now has nobody left.
  perform t.as_user(robin);
  select id into off from public.offers where ride_id = ride and status = 'pending';
  perform public.respond_offer(off, false);
  perform t.as_user(adm);
  perform t.eq((select status::text from public.rides where id = ride), 'no_driver', 'nobody left');
  c := public.admin_ride_candidates(ride);
  perform t.eq(t.names(c), 'Sam,Robin', 'the desk may still ask them');
  perform t.eq((c -> 1 ->> 'declined')::boolean, true, 'Robin declined');
  perform t.eq((c -> 0 ->> 'declined')::boolean, false, 'Sam did not');
  perform t.eq((c -> 1 ->> 'pending')::boolean, false, 'a declined offer is not waiting');
  perform public.admin_offer_ride(ride, sam);
  perform t.eq((select status::text from public.rides where id = ride), 'offered', 'offered again');

  -- Sam accepts: the desk can no longer offer it.
  perform t.as_user(sam);
  select id into off from public.offers where ride_id = ride and status = 'pending';
  perform public.respond_offer(off, true);
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_ride_candidates(%L)', ride), 'This ride already has a chauffeur or is over.');
  perform t.fails(format('select public.admin_offer_ride(%L, %L)', ride, robin),
    'This ride already has a chauffeur or is over.');

  -- On a ride, going offline keeps where Sam is (the customer follows him); off it, the position goes.
  perform t.as_super();
  update public.rides set status = 'en_route' where id = ride;
  perform t.as_user(sam);
  perform public.set_online(false, 43.66, -79.39);
  perform t.eq(t.pos(sam), '43.66,-79.39', 'kept while driving');
  perform public.update_location(43.65, -79.38);
  perform t.eq(t.pos(sam), '43.65,-79.38', 'moves while driving');
  perform public.set_online(false);
  perform t.eq(t.pos(sam), '43.65,-79.38', 'no position given: kept while driving');
  perform t.as_super();
  update public.rides set status = 'in_progress' where id = ride;
  perform t.as_user(sam);
  perform public.set_online(false, 43.64, -79.37);
  perform t.eq(t.pos(sam), '43.64,-79.37', 'kept on board');
  perform t.as_super();
  update public.rides set status = 'arrived' where id = ride;
  perform t.eq(t.pos(sam), '43.64,-79.37', 'still driving: kept');
  update public.rides set status = 'completed', final_total_minor = total_minor where id = ride;
  perform t.eq(t.pos(sam), 'none,none', 'ride over while offline: forgotten');
  update public.rides set status = 'en_route' where id = ride;
  perform t.as_user(sam);
  perform public.set_online(false, 43.66, -79.39);
  perform t.as_super();
  update public.rides set chauffeur_id = robin where id = ride;
  perform t.eq(t.pos(sam), 'none,none', 'given to someone else while offline: forgotten');
  update public.rides set chauffeur_id = sam where id = ride;
  perform t.as_user(sam);
  perform public.set_online(true, 43.66, -79.39);
  perform t.as_super();
  update public.rides set status = 'no_driver' where id = ride;
  perform t.eq(t.pos(sam), '43.66,-79.39', 'online: kept after the ride');
  perform t.as_user(sam);
  perform public.set_online(false, 43.66, -79.39);
  perform t.eq(t.pos(sam), 'none,none', 'ride over: forgotten');
  perform public.set_online(true, 43.6712, -79.3940);

  -- A reservation: the desk may also ask someone offline (it has spoken to them).
  perform t.as_user(cust);
  later := t.book('reserve', 5, 'desk-offer-2');
  perform t.as_user(adm);
  c := public.admin_ride_candidates(later);
  perform t.eq(t.names(c), 'Sam,Robin,Lee', 'Lee offline, no position: last');
  perform t.eq((c -> 2 ->> 'km'), null, 'no distance without a position');
  perform t.eq((c -> 2 ->> 'online')::boolean, false, 'offline');
  perform t.eq((c -> 2 ->> 'available')::boolean, false, 'not said they work then');
  perform t.eq((c -> 0 ->> 'available')::boolean, true, 'Sam works then');
  res := public.admin_offer_ride(later, lee);
  perform t.eq((select chauffeur_id from public.offers where ride_id = later and status = 'pending'), lee, 'Lee asked');
  perform t.as_user(lee);
  perform t.eq((select count(*) from public.offers where status = 'pending'), 1::bigint, 'Lee sees the offer');

  -- Nobody is offered their own ride.
  perform t.as_user(lee);
  own := t.book('reserve', 6, 'desk-offer-3');
  perform t.as_user(adm);
  perform t.eq(t.names(public.admin_ride_candidates(own)), 'Sam,Robin', 'not Lee, the customer');
  perform t.fails(format('select public.admin_offer_ride(%L, %L)', own, lee), 'That chauffeur cannot take this ride now.');

  -- A chauffeur busy at that time, or whose documents lapsed, cannot be chosen.
  perform t.as_super();
  update public.rides set pickup_at = now() + interval '5 hours', status = 'accepted' where id = ride;
  update public.partner_documents set status = 'rejected' where owner_id = robin and doc_type = 'vfh_licence';
  perform t.as_user(adm);
  perform t.eq(t.names(public.admin_ride_candidates(later)), 'Lee', 'Sam busy then, Robin not cleared');
  perform t.fails(format('select public.admin_offer_ride(%L, %L)', later, sam), 'That chauffeur cannot take this ride now.');
  -- Nor one the desk suspended.
  perform public.admin_approve_chauffeur(lee, false);
  perform t.eq(t.names(public.admin_ride_candidates(later)), '', 'Lee suspended');
end $$;

rollback;
