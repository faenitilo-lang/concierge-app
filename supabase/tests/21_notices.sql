-- Phase 18: notices.
begin;

create function t.ride(p_key text, p_hours int) returns uuid language plpgsql as $$
declare
  d jsonb := jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve',
    'pickup', '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "Union Station", "address": "65 Front St W, Toronto", "lat": 43.6453, "lng": -79.3806}'::jsonb,
    'pickup_at', now() + make_interval(hours => p_hours), 'passengers', 2, 'bags', 0);
begin
  return (public.book_ride(d, p_key, (public.quote_ride(d) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
end $$;
grant execute on function t.ride(text, int) to authenticated;

-- A person's notices, newest first: title, then "title | body".
create function t.titles(p uuid) returns text[] language sql security definer as $$
  select coalesce(array_agg(title order by id desc), '{}') from public.notices where person_id = p
$$;
create function t.last(p uuid) returns text language sql security definer as $$
  select title || ' | ' || body from public.notices where person_id = p order by id desc limit 1
$$;
create function t.line(p_ride uuid) returns text language sql security definer as $$
  select public.notice_ride_line(r) from public.rides r where id = p_ride
$$;
create function t.offer(p_ride uuid) returns uuid language sql security definer as $$
  select id from public.offers where ride_id = p_ride and status = 'pending'
$$;
grant execute on function t.titles(uuid), t.last(uuid), t.line(uuid), t.offer(uuid) to authenticated;

-- The desk offers the ride to a chauffeur, who accepts it.
create function t.give(p_ride uuid, p_chauffeur uuid) returns void language plpgsql as $$
begin
  perform t.as_user('00000000-0000-0000-0000-0000000000aa');
  perform public.admin_offer_ride(p_ride, p_chauffeur);
  perform t.as_user(p_chauffeur);
  perform public.respond_offer(t.offer(p_ride), true);
end $$;
grant execute on function t.give(uuid, uuid) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  sam uuid := '00000000-0000-0000-0000-0000000000d1';
  robin uuid := '00000000-0000-0000-0000-0000000000d2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  r1 uuid; r2 uuid; r3 uuid; r4 uuid; r5 uuid;
  lost1 uuid; lost2 uuid;
  res jsonb;
  newest bigint;
  p uuid;
  s text;
begin
  perform t.as_user(adm);
  foreach p in array array[sam, robin] loop
    perform public.admin_make_chauffeur(p, case p when sam then 'Sam' else 'Robin' end);
    perform t.give_documents(p);
    perform public.admin_approve_chauffeur(p, true);
    perform public.admin_approve_vehicle(public.admin_save_vehicle(jsonb_build_object('chauffeur_id', p,
      'category', 'black_suv', 'make', 'GMC', 'model', 'Yukon', 'colour', 'Black',
      'plate', case p when sam then 'NOTE21' else 'NOTE22' end, 'seats', 6, 'bags', 6)), true);
  end loop;

  -- A ride in one line, in Toronto time.
  perform t.as_super();
  perform t.eq(public.notice_ride_line(jsonb_populate_record(null::public.rides, jsonb_build_object('kind', 'trip',
    'pickup', '{"label": "Yorkville Avenue"}'::jsonb, 'dropoff', '{"label": "Union Station"}'::jsonb,
    'pickup_at', '2026-12-08T02:30:00Z'))), 'Yorkville Avenue → Union Station · Mon Dec 7, 9:30 PM', 'a trip');
  perform t.eq(public.notice_ride_line(jsonb_populate_record(null::public.rides, jsonb_build_object('kind', 'hourly',
    'pickup', '{"label": "Yorkville Avenue"}'::jsonb, 'pickup_at', '2026-07-01T16:05:00Z'))),
    'Yorkville Avenue, by the hour · Wed Jul 1, 12:05 PM', 'by the hour, in summer time');

  -- Booking tells nobody; a desk offer tells nobody.
  perform t.as_user(cust);
  r1 := t.ride('notice-ride-1', 2);
  r2 := t.ride('notice-ride-2', 5);
  r3 := t.ride('notice-ride-3', 8);
  r4 := t.ride('notice-ride-4', 11);
  r5 := t.ride('notice-ride-5', 14);
  perform t.as_user(adm);
  perform public.admin_offer_ride(r1, sam);
  perform t.eq(t.titles(cust), '{}'::text[], 'nothing yet');
  perform t.eq(t.titles(sam), '{}'::text[], 'an offer is seen on the Drive tab, not as a notice');

  -- The customer hears each step of the ride; the chauffeur nothing about their own steps.
  perform t.as_user(sam);
  perform public.respond_offer(t.offer(r1), true);
  perform t.eq(t.last(cust), 'Sam is confirmed | ' || t.line(r1), 'confirmed');
  perform public.advance_ride(r1, 'en_route');
  perform t.eq(t.last(cust), 'Your chauffeur is on the way | ' || t.line(r1), 'on the way');
  perform public.advance_ride(r1, 'en_route');
  perform public.advance_ride(r1, 'arrived');
  perform t.eq(t.last(cust), 'Your chauffeur has arrived | ' || t.line(r1), 'arrived');
  perform public.advance_ride(r1, 'in_progress');
  perform t.eq(cardinality(t.titles(cust)), 3, 'starting the journey is not told; a repeated tap neither');
  perform public.advance_ride(r1, 'completed');
  perform t.eq(t.last(cust), 'Thank you for riding with CONCIERGE | ' || t.line(r1) || '. You can rate the ride on its page.',
    'finished');
  perform t.eq(t.titles(sam), '{}'::text[], 'the chauffeur is not told what they did');
  perform t.as_super();
  perform t.eq((select count(*)::int from public.notices where ride_id = r1 and kind = 'ride' and lost_id is null), 4,
    'each tied to the ride');

  -- The note: the chauffeur who has the ride is told of a change; nobody when no chauffeur has it yet.
  perform t.as_user(cust);
  perform public.set_ride_note(r2, 'Before anyone has it');
  perform t.eq(t.titles(sam), '{}'::text[], 'no chauffeur yet');
  perform t.give(r2, sam);
  perform t.as_user(cust);
  perform public.set_ride_note(r2, 'Flight AC 101. Sign: LANE.');
  perform t.eq(t.last(sam), 'The guest changed their note | Flight AC 101. Sign: LANE.', 'note changed');
  perform public.set_ride_note(r2, 'Flight AC 101. Sign: LANE.');
  perform t.eq(cardinality(t.titles(sam)), 1, 'the same note again is not told');
  perform public.set_ride_note(r2, null);
  perform t.eq(t.last(sam), 'The guest removed their note | ' || t.line(r2), 'note removed');
  perform t.eq(t.titles(robin), '{}'::text[], 'only the chauffeur who has it');

  -- Cancelled by the customer: the chauffeur is told, the customer not (they did it).
  perform t.eq(cardinality(t.titles(cust)), 5, 'before');
  perform public.cancel_ride(r2, (public.cancel_terms(r2) ->> 'fee_minor')::bigint);
  perform t.eq(t.last(sam), 'A ride of yours was cancelled | ' || t.line(r2), 'the chauffeur hears');
  perform t.eq(cardinality(t.titles(cust)), 5, 'the customer cancelled it themselves');

  -- Cancelled by the desk: both are told, the customer with what it cost.
  perform t.give(r3, robin);
  perform t.as_user(adm);
  perform public.cancel_ride(r3, (public.cancel_terms(r3) ->> 'fee_minor')::bigint, 'Road closed');
  perform t.eq(t.last(cust), 'Your ride was cancelled | Cancelled. No fee. ' || t.line(r3), 'the customer hears');
  perform t.eq(t.last(robin), 'A ride of yours was cancelled | ' || t.line(r3), 'and the chauffeur');

  -- The chauffeur gives the ride back: the customer is told another is being found; the chauffeur not.
  perform t.give(r4, sam);
  perform t.as_user(sam);
  s := t.last(sam);
  perform public.withdraw_from_ride(r4, 'Car trouble');
  perform t.as_super();
  perform t.eq((select count(*)::int from public.notices where person_id = cust and ride_id = r4
                and title = 'Your chauffeur can no longer make it'
                and body = 'We are finding you another chauffeur. ' || t.line(r4)), 1, 'given back');
  perform t.eq(t.last(sam), s, 'the chauffeur gave it back themselves');

  -- Nobody was free.
  perform t.as_super();
  update public.rides set status = 'no_driver' where id = r5;
  perform public.log_ride(r5, 'system', 'searching', 'no_driver', 'No chauffeur was free for this ride.');
  perform t.eq(t.last(cust), 'No chauffeur was free | Nothing was charged. ' || t.line(r5), 'no chauffeur');
  -- A step that is not a change of status (a declined offer, still looking) tells nobody.
  perform public.log_ride(r5, 'system', 'no_driver', 'no_driver', 'Still looking for a chauffeur.');
  perform public.log_ride(r5, 'admin', 'no_driver', 'searching', 'Sent out again by the desk.');
  perform t.eq(t.last(cust), 'No chauffeur was free | Nothing was charged. ' || t.line(r5), 'nothing new');
  -- Any other step that leaves the status as it is tells the chauffeur nothing (only a note change does).
  perform t.as_user(cust);
  r2 := t.ride('notice-ride-6', 17);
  perform t.give(r2, robin);
  perform t.as_super();
  s := t.last(robin);
  perform public.log_ride(r2, 'admin', 'accepted', 'accepted', 'Something else happened.');
  perform t.eq(t.last(robin), s, 'not a note');

  -- Lost property: the chauffeur hears of the report; the customer of the answer and of the desk closing it.
  perform t.as_user(cust);
  lost1 := (public.report_lost_item(r1, 'A black umbrella') ->> 'id')::uuid;
  perform t.eq(t.last(sam), 'A guest left something in your car | A black umbrella · ' || t.line(r1), 'reported');
  perform t.as_super();
  perform t.eq((select (kind, ride_id, lost_id)::text from public.notices where person_id = sam order by id desc limit 1),
    format('(lost,%s,%s)', r1, lost1), 'tied to the report');
  perform t.as_user(sam);
  perform public.answer_lost_item(lost1, true, 'In the boot, at home');
  perform t.eq(t.last(cust), 'Your chauffeur found it | In the boot, at home', 'found');
  perform public.answer_lost_item(lost1, true, 'In the boot, at home');
  perform t.eq(cardinality(t.titles(cust)), 12, 'the same answer again is not told');
  perform public.answer_lost_item(lost1, true, 'At the office now');
  perform t.eq(t.last(cust), 'Your chauffeur found it | At the office now', 'a changed answer is told');
  perform t.as_super();
  update public.lost_items set status = status, chauffeur_note = chauffeur_note, closed_at = closed_at where id = lost1;
  perform t.eq(cardinality(t.titles(cust)), 13, 'a row rewritten unchanged tells nobody');
  perform t.as_user(adm);
  perform public.admin_close_lost_item(lost1, true, 'Collected at the office.');
  perform t.eq(t.last(cust), 'Returned: A black umbrella | Collected at the office.', 'returned');
  perform t.as_super();
  update public.lost_items set status = status, closed_at = closed_at where id = lost1;
  perform t.eq(cardinality(t.titles(cust)), 14, 'closed once is told once');
  perform t.as_user(cust);
  lost2 := (public.report_lost_item(r1, 'A grey scarf') ->> 'id')::uuid;
  perform t.as_user(sam);
  perform public.answer_lost_item(lost2, false);
  perform t.eq(t.last(cust), 'Your chauffeur did not find it | A grey scarf', 'not found');
  perform t.as_user(adm);
  perform public.admin_close_lost_item(lost2, false, 'Nothing more to do.');
  perform t.eq(t.last(cust), 'Report closed: A grey scarf | Nothing more to do.', 'closed');

  -- Reading them: newest first, what is unread, each one's fields.
  perform t.as_user(cust);
  res := public.my_notices();
  perform t.eq((res ->> 'unread')::int, 16, 'unread');
  perform t.eq(jsonb_array_length(res -> 'notices'), 16, 'all of them');
  perform t.eq(res #>> '{notices,0,title}', 'Report closed: A grey scarf', 'newest first');
  perform t.eq(res #>> '{notices,15,title}', 'Sam is confirmed', 'oldest last');
  perform t.eq((select array_agg(k order by k) from jsonb_object_keys(res #> '{notices,0}') k),
    array['at', 'body', 'id', 'kind', 'lost_id', 'read', 'ride_id', 'title'], 'fields');
  perform t.eq((res #>> '{notices,0,lost_id}', res #>> '{notices,0,ride_id}', res #>> '{notices,0,kind}',
    res #>> '{notices,0,read}'), (lost2::text, r1::text, 'lost'::text, 'false'::text), 'one notice');
  perform t.eq(res #>> '{notices,15,lost_id}', null, 'a ride notice has no report');

  -- Read up to the newest shown: one arriving since stays unread; reading again marks nothing.
  newest := (res #>> '{notices,1,id}')::bigint;
  perform t.eq(public.read_notices(newest), '{"marked": 15}'::jsonb, 'marked');
  perform t.eq(public.read_notices(newest), '{"marked": 0}'::jsonb, 'again');
  res := public.my_notices();
  perform t.eq((res ->> 'unread')::int, 1, 'the newer one stays unread');
  perform t.eq((res #>> '{notices,0,read}', res #>> '{notices,1,read}'), ('false'::text, 'true'::text), 'read flags');
  perform t.as_user(sam);
  perform t.eq(public.read_notices(999999999), '{"marked": 5}'::jsonb, 'only their own');
  perform t.as_user(cust);
  perform t.eq((public.my_notices() ->> 'unread')::int, 1, 'the customer''s are untouched');
  perform t.as_user(other);
  perform t.eq(public.my_notices(), '{"unread": 0, "notices": []}'::jsonb, 'someone else sees none of them');

  -- At most 50 are listed; the unread count covers all.
  perform t.as_super();
  for i in 1..45 loop
    perform public.notify(cust, 'ride', 'Filler ' || i, '', null, null);
  end loop;
  perform t.as_user(cust);
  res := public.my_notices();
  perform t.eq((jsonb_array_length(res -> 'notices'), (res ->> 'unread')::int, res #>> '{notices,0,title}'),
    (50, 46, 'Filler 45'::text), '50 listed');

  -- Kept 90 days: older ones are not shown or counted, and go when the person is next told something.
  perform t.as_super();
  update public.notices set at = now() - interval '91 days' where person_id = cust and title like 'Filler%';
  update public.notices set at = now() - interval '91 days' where person_id = sam and title = 'The guest changed their note';
  perform t.as_user(cust);
  res := public.my_notices();
  perform t.eq((jsonb_array_length(res -> 'notices'), (res ->> 'unread')::int), (16, 1), 'old ones hidden');
  perform t.as_super();
  perform t.eq((select count(*)::int from public.notices where person_id = cust and at < now() - interval '90 days'),
    45, 'still kept until then');
  update public.notices set at = now() - interval '89 days' where id = newest;
  perform public.notify(cust, 'ride', 'Something new', '', null, null);
  perform t.eq((select count(*)::int from public.notices where person_id = cust and at < now() - interval '90 days'),
    0, 'gone');
  perform t.eq((select count(*)::int from public.notices where id = newest), 1, '89 days is kept');
  perform t.eq((select count(*)::int from public.notices where person_id = sam and at < now() - interval '90 days'),
    1, 'someone else''s old ones are theirs to lose');

  -- Long words are cut; nobody and closed accounts are not told.
  perform public.notify(cust, 'ride', repeat('t', 130), repeat('b', 410), null, null);
  perform t.eq((select (char_length(title), char_length(body)) from public.notices where person_id = cust
                order by id desc limit 1), (120, 400), 'cut');
  perform public.notify(cust, 'ride', 'No body', null, null, null);
  perform t.eq(t.last(cust), 'No body | ', 'no body is empty');
  perform public.notify(null, 'ride', 'Nobody', '', null, null);
  perform t.eq((select count(*)::int from public.notices where title = 'Nobody'), 0, 'nobody');

  -- Only through the functions.
  perform t.as_user(cust);
  perform t.fails(format('select public.notify(%L, %L, %L, %L, null, null)', cust, 'ride', 'Fake', ''),
    'permission denied for function notify');
  perform t.fails('select count(*) from public.notices', 'permission denied for table notices');
  perform t.as_user(null);
  perform t.fails('select public.my_notices()', 'permission denied for function my_notices');
  perform t.fails('select public.read_notices(1)', 'permission denied for function read_notices');

  -- Closing the account removes them, and a closed account is not told anything more.
  perform t.as_super();
  update public.profiles set closed_at = now() where id = cust;
  perform t.eq(cardinality(t.titles(cust)), 0, 'removed');
  perform public.notify(cust, 'ride', 'After closing', '', null, null);
  perform t.eq(cardinality(t.titles(cust)), 0, 'not told');
  perform t.eq(cardinality(t.titles(sam)) > 0, true, 'the chauffeur keeps theirs');
end $$;

rollback;
