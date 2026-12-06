-- Phase 14: rating a finished ride; the chauffeur's standing; the desk's follow-up.
begin;

create function t.ride(p_key text) returns uuid language plpgsql as $$
declare
  d jsonb := jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve',
    'pickup', '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "Union Station", "address": "65 Front St W, Toronto", "lat": 43.6453, "lng": -79.3806}'::jsonb,
    'pickup_at', now() + interval '2 hours', 'passengers', 2, 'bags', 0);
begin
  return (public.book_ride(d, p_key, (public.quote_ride(d) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
end $$;
grant execute on function t.ride(text) to authenticated;

-- Finishes a ride with this chauffeur, so many days ago (as if driven).
create function t.finish(p_ride uuid, p_chauffeur uuid, p_days_ago int) returns void language sql security definer as $$
  update public.rides set status = 'completed', chauffeur_id = p_chauffeur,
    vehicle_id = (select id from public.vehicles where chauffeur_id = p_chauffeur limit 1),
    completed_at = now() - make_interval(days => p_days_ago), final_total_minor = total_minor
  where id = p_ride
$$;
grant execute on function t.finish(uuid, uuid, int) to authenticated;

create function t.rating(p_ride uuid) returns public.ride_ratings language sql security definer as $$
  select * from public.ride_ratings where ride_id = p_ride
$$;
grant execute on function t.rating(uuid) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  sam uuid := '00000000-0000-0000-0000-0000000000d1';
  robin uuid := '00000000-0000-0000-0000-0000000000d2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  rides uuid[] := '{}';
  ride uuid; late uuid; open_ride uuid; robins uuid;
  res jsonb;
  i int;
begin
  perform t.as_user(adm);
  foreach ride in array array[sam, robin] loop
    perform public.admin_make_chauffeur(ride, case ride when sam then 'Sam' else 'Robin' end);
    perform t.give_documents(ride);
    perform public.admin_approve_chauffeur(ride, true);
    perform public.admin_approve_vehicle(public.admin_save_vehicle(jsonb_build_object('chauffeur_id', ride,
      'category', 'black_suv', 'make', 'GMC', 'model', 'Yukon', 'colour', 'Black',
      'plate', case ride when sam then 'RATE01' else 'RATE02' end, 'seats', 6, 'bags', 6)), true);
  end loop;

  perform t.as_user(cust);
  for i in 1..6 loop rides := rides || t.ride('rate-ride-' || i); end loop;
  late := t.ride('rate-late');
  open_ride := t.ride('rate-open');
  robins := t.ride('rate-robin');
  perform t.as_super();
  for i in 1..6 loop perform t.finish(rides[i], sam, 1); end loop;
  perform t.finish(late, sam, 8);
  perform t.finish(robins, robin, 0);
  ride := rides[1];

  -- Who may rate, and what.
  perform t.as_user(cust);
  perform t.fails(format('select public.rate_ride(%L, 5)', open_ride), 'Only a finished ride can be rated.');
  perform t.fails(format('select public.rate_ride(%L, 5)', late), 'A ride can be rated for 7 days after it ends.');
  perform t.fails(format('select public.rate_ride(%L, 0)', ride), 'Choose 1 to 5 stars.');
  perform t.fails(format('select public.rate_ride(%L, 6)', ride), 'Choose 1 to 5 stars.');
  perform t.fails(format('select public.rate_ride(%L, null)', ride), 'Choose 1 to 5 stars.');
  perform t.fails(format('select public.rate_ride(%L, 4, %L)', ride, repeat('x', 501)),
    'The comment can be up to 500 characters.');
  perform t.as_user(other);
  perform t.fails(format('select public.rate_ride(%L, 5)', ride), 'This ride was not found.');
  perform t.as_user(sam);
  perform t.fails(format('select public.rate_ride(%L, 5)', ride), 'This ride was not found.');
  perform t.fails(format('select public.rate_ride(%L, 5)', gen_random_uuid()), 'This ride was not found.');

  -- Before rating, the ride says until when.
  perform t.as_user(cust);
  res := public.ride_detail(ride);
  perform t.eq(res -> 'rating', 'null'::jsonb, 'no rating yet');
  perform t.eq(res ->> 'rate_until' is not null, true, 'may rate until');
  perform t.eq(public.ride_detail(late) ->> 'rate_until', null, 'too late: no date');
  perform t.eq(public.ride_detail(open_ride) ->> 'rate_until', null, 'not finished: no date');

  -- Rating: the comment is tidied; a blank one is none; twice the same is harmless; a change is refused.
  res := public.rate_ride(ride, 2, '  The car smelled of smoke.  ');
  perform t.eq(res, '{"stars": 2, "already": false}'::jsonb, 'rated');
  perform t.eq(public.rate_ride(ride, 2, 'The car smelled of smoke.') ->> 'already', 'true', 'same twice');
  perform t.fails(format('select public.rate_ride(%L, 5)', ride), 'You already rated this ride.');
  perform t.fails(format('select public.rate_ride(%L, 2)', ride), 'You already rated this ride.');
  perform t.fails(format('select public.rate_ride(%L, 3, %L)', ride, 'The car smelled of smoke.'),
    'You already rated this ride.');
  perform t.eq(public.rate_ride(rides[2], 5, '   ') ->> 'stars', '5', 'blank comment');
  perform t.eq(public.rate_ride(robins, 3) ->> 'already', 'false', 'robin rated');
  res := public.ride_detail(ride);
  perform t.eq(res #>> '{rating,stars}', '2', 'own rating shown');
  perform t.eq(res #>> '{rating,comment}', 'The car smelled of smoke.', 'comment tidied');
  perform t.eq(res -> 'rating' ? 'followed_up_at', true, 'key there');
  perform t.eq(res #>> '{rating,followed_up_at}', null, 'customer never sees the follow-up');
  perform t.eq(res ->> 'rate_until', null, 'rated: no date');
  perform t.as_super();
  perform t.eq((t.rating(rides[2])).comment, null, 'blank comment stored as none');
  perform t.eq((t.rating(ride)).chauffeur_id, sam, 'kept against the chauffeur who drove');

  -- The chauffeur sees nothing per ride, and only a count until there are five ratings.
  perform t.as_user(sam);
  perform t.eq(public.ride_detail(ride) ? 'rating', false, 'chauffeur sees no rating on the ride');
  res := public.my_rating_summary();
  perform t.eq(res, '{"count": 2, "floor": 5, "stars": null, "average": null, "last_90_days": null}'::jsonb, 'two');
  perform t.as_user(cust);
  perform public.rate_ride(rides[3], 4);
  perform public.rate_ride(rides[4], 5);
  perform public.rate_ride(rides[5], 5);
  perform t.as_user(sam);
  res := public.my_rating_summary();
  perform t.eq(res ->> 'count', '5', 'five');
  perform t.eq(res ->> 'average', '4.2', 'average of 2,5,4,5,5');
  perform t.eq(res -> 'stars', '[0, 1, 0, 1, 3]'::jsonb, 'spread');
  perform t.eq(res ->> 'last_90_days', '5', 'recent');
  perform t.as_user(cust);
  perform t.fails('select public.my_rating_summary()', 'This is for chauffeurs.');

  -- The desk: low ratings not yet followed up, then everything; and each chauffeur's standing.
  perform t.fails('select public.admin_ratings()', 'This is for admins.');
  perform t.fails(format('select public.admin_follow_up_rating(%L, %L)', ride, 'Called.'), 'This is for admins.');
  perform t.as_user(adm);
  res := public.admin_ratings();
  perform t.eq(jsonb_array_length(res -> 'ratings'), 2, 'two low ones waiting');
  perform t.eq((select string_agg(x ->> 'chauffeur_name' || ':' || (x ->> 'stars'), ',' order by x ->> 'chauffeur_name')
                from jsonb_array_elements(res -> 'ratings') x), 'Robin:3,Sam:2', 'which');
  perform t.eq((select x ->> 'customer_name' from jsonb_array_elements(res -> 'ratings') x where x ->> 'stars' = '2'),
    'Avery Lane', 'desk sees who');
  perform t.eq((select x ->> 'comment' from jsonb_array_elements(res -> 'ratings') x where x ->> 'stars' = '2'),
    'The car smelled of smoke.', 'desk sees the comment');
  perform t.eq(jsonb_array_length(public.admin_ratings(false) -> 'ratings'), 6, 'all six');
  perform t.eq(res -> 'chauffeurs', '[{"low": 1, "name": "Robin", "count": 1, "average": 3.0},
    {"low": 1, "name": "Sam", "count": 5, "average": 4.2}]'::jsonb, 'standings, lowest first');
  perform t.eq(public.ride_detail(ride) #>> '{rating,stars}', '2', 'desk sees it on the ride');

  perform t.fails(format('select public.admin_follow_up_rating(%L, %L)', ride, '  ok '), 'Say what was done.');
  perform t.fails(format('select public.admin_follow_up_rating(%L, %L)', ride, repeat('x', 501)),
    'The note can be up to 500 characters.');
  perform t.fails(format('select public.admin_follow_up_rating(%L, %L)', gen_random_uuid(), 'Called.'),
    'This rating was not found.');
  perform t.eq(public.admin_follow_up_rating(ride, '  Called Avery; the car was cleaned.  ') ->> 'already', 'false',
    'followed up');
  perform t.eq(public.admin_follow_up_rating(ride, 'Again.') ->> 'already', 'true', 'once');
  perform t.eq(public.ride_detail(ride) #>> '{rating,follow_up_note}', 'Called Avery; the car was cleaned.', 'note');
  perform t.eq(jsonb_array_length(public.admin_ratings() -> 'ratings'), 1, 'one left waiting');
  perform t.eq((select (x ->> 'count')::int from jsonb_array_elements(public.admin_health()) x
                where x ->> 'key' = 'ratings_waiting'), 1, 'health counts the one waiting');
  perform t.as_user(cust);
  res := public.ride_detail(ride);
  perform t.eq(res #>> '{rating,stars}', '2', 'customer still sees their rating');
  perform t.eq(res #>> '{rating,followed_up_at}', null, 'customer never sees the follow-up time');
  perform t.eq(res #>> '{rating,follow_up_note}', null, 'customer never sees the desk note');
  perform t.as_user(adm);
  perform t.as_super();
  perform t.eq((select count(*)::int from public.audit_log where action = 'rating.follow_up' and target = ride::text), 1,
    'audited once');
  perform t.eq((t.rating(ride)).followed_up_by, adm, 'by whom');

  -- Nobody reads the table directly.
  perform t.as_user(cust);
  perform t.fails('select * from public.ride_ratings', 'permission denied for table ride_ratings');

  -- A copy of my data: what the customer gave; the chauffeur's own standing.
  perform t.as_super();
  res := public.person_data(cust);
  perform t.eq(jsonb_array_length(res -> 'ratings_given'), 6, 'six given');
  perform t.eq(res #>> '{partner,ratings,count}', '0', 'a customer has no standing');
  res := public.person_data(sam);
  perform t.eq(res #> '{partner,ratings}', '{"count": 5, "average": 4.2}'::jsonb, 'sam standing');
  perform t.eq(jsonb_array_length(res -> 'ratings_given'), 0, 'sam gave none');
  res := public.person_data(robin);
  perform t.eq(res #> '{partner,ratings}', '{"count": 1, "average": null}'::jsonb, 'too few for an average');

  -- Closing the customer's account clears their comments but keeps the stars.
  update public.profiles set closed_at = now() where id = cust;
  perform t.eq((t.rating(ride)).comment, null, 'comment gone');
  perform t.eq((t.rating(ride)).stars, 2::smallint, 'stars kept');
  perform t.as_user(cust);
  perform t.fails(format('select public.rate_ride(%L, 5)', rides[6]), 'This account is closed.');
  perform t.as_user(sam);
  perform t.eq(public.my_rating_summary() ->> 'average', '4.2', 'standing unchanged');
end $$;

rollback;
