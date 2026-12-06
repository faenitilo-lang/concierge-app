-- Phase 15: lost property.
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

create function t.finish(p_ride uuid, p_chauffeur uuid, p_days_ago int) returns void language sql security definer as $$
  update public.rides set status = 'completed', chauffeur_id = p_chauffeur,
    vehicle_id = (select id from public.vehicles where chauffeur_id = p_chauffeur limit 1),
    completed_at = now() - make_interval(days => p_days_ago), final_total_minor = total_minor
  where id = p_ride
$$;
grant execute on function t.finish(uuid, uuid, int) to authenticated;

create function t.health(p_key text) returns int language sql as $$
  select (x ->> 'count')::int from jsonb_array_elements(public.admin_health()) x where x ->> 'key' = p_key
$$;
grant execute on function t.health(text) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  sam uuid := '00000000-0000-0000-0000-0000000000d1';
  robin uuid := '00000000-0000-0000-0000-0000000000d2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  ride uuid; old_ride uuid; open_ride uuid;
  a uuid; b uuid; c uuid;
  res jsonb;
  p uuid;
begin
  perform t.as_user(adm);
  foreach p in array array[sam, robin] loop
    perform public.admin_make_chauffeur(p, case p when sam then 'Sam' else 'Robin' end);
    perform t.give_documents(p);
    perform public.admin_approve_chauffeur(p, true);
    perform public.admin_approve_vehicle(public.admin_save_vehicle(jsonb_build_object('chauffeur_id', p,
      'category', 'black_suv', 'make', 'GMC', 'model', 'Yukon', 'colour', 'Black',
      'plate', case p when sam then 'LOST01' else 'LOST02' end, 'seats', 6, 'bags', 6)), true);
  end loop;

  perform t.as_user(cust);
  ride := t.ride('lost-ride-1');
  old_ride := t.ride('lost-ride-old');
  open_ride := t.ride('lost-ride-open');
  perform t.as_super();
  update public.profiles set phone = '+14165550100' where id = cust;
  perform t.finish(ride, sam, 0);
  perform t.finish(old_ride, sam, 31);

  -- A ride's page says until when (the customer only, a finished ride, 30 days).
  perform t.as_user(cust);
  perform t.eq((public.ride_detail(ride) ->> 'lost_until')::timestamptz, now() + interval '30 days', 'until when');
  perform t.eq(public.ride_detail(old_ride) ->> 'lost_until', null, 'too late');
  perform t.eq(public.ride_detail(open_ride) ->> 'lost_until', null, 'not finished');
  perform t.as_user(sam);
  perform t.eq(public.ride_detail(ride) ? 'lost_until', false, 'not for the chauffeur');
  perform t.as_user(adm);
  perform t.eq(public.ride_detail(ride) ? 'lost_until', false, 'not for the desk');
  perform t.eq(public.ride_detail(ride) ? 'rating', true, 'the earlier additions stay');
  perform t.as_user(cust);

  -- Reporting: only the customer, only a finished ride, within 30 days, with a description.
  perform t.as_user(cust);
  perform t.fails(format('select public.report_lost_item(%L, %L)', open_ride, 'A black umbrella'),
    'Something left in the car is reported once the ride has ended.');
  perform t.fails(format('select public.report_lost_item(%L, %L)', old_ride, 'A black umbrella'),
    'Something left in the car can be reported for 30 days after the ride. Write to the desk.');
  perform t.fails(format('select public.report_lost_item(%L, %L)', ride, ' ab '), 'Say what you left, and where if you know.');
  perform t.fails(format('select public.report_lost_item(%L, null)', ride), 'Say what you left, and where if you know.');
  perform t.fails(format('select public.report_lost_item(%L, %L)', ride, repeat('x', 301)),
    'The description can be up to 300 characters.');
  perform t.as_user(other);
  perform t.fails(format('select public.report_lost_item(%L, %L)', ride, 'A black umbrella'), 'This ride was not found.');
  perform t.as_user(sam);
  perform t.fails(format('select public.report_lost_item(%L, %L)', ride, 'A black umbrella'), 'This ride was not found.');

  perform t.as_user(cust);
  res := public.report_lost_item(ride, '  A black umbrella, back seat  ');
  a := (res ->> 'id')::uuid;
  perform t.eq(res ->> 'already', 'false', 'reported');
  perform t.eq((public.report_lost_item(ride, 'a BLACK umbrella, back seat') ->> 'id')::uuid, a, 'the same one twice');
  b := (public.report_lost_item(ride, 'Reading glasses') ->> 'id')::uuid;
  c := (public.report_lost_item(ride, 'A scarf') ->> 'id')::uuid;
  perform t.fails(format('select public.report_lost_item(%L, %L)', ride, 'A glove'),
    'This ride already has three open reports. Add to one of them by writing to the desk.');

  res := public.my_lost_items();
  perform t.eq(jsonb_array_length(res), 3, 'three reports');
  perform t.eq((select x ->> 'description' from jsonb_array_elements(res) x where x ->> 'id' = a::text),
    'A black umbrella, back seat', 'tidied');
  perform t.eq((select x ->> 'chauffeur_name' from jsonb_array_elements(res) x where x ->> 'id' = a::text), 'Sam',
    'the customer sees who drove');
  perform t.eq((select x ? 'customer_phone' or x ? 'chauffeur_phone' or x ? 'customer_email'
                from jsonb_array_elements(res) x where x ->> 'id' = a::text), false, 'no phone or email');
  perform t.as_user(other);
  perform t.eq(public.my_lost_items(), '[]'::jsonb, 'only my own');

  -- The chauffeur who drove it sees it with the customer's first name only, and answers.
  perform t.as_user(robin);
  perform t.eq(public.lost_items_for_me(), '[]'::jsonb, 'another chauffeur sees nothing');
  perform t.fails(format('select public.answer_lost_item(%L, true, %L)', a, 'Here.'), 'This report was not found.');
  perform t.as_user(cust);
  perform t.fails('select public.lost_items_for_me()', 'This is for chauffeurs.');
  perform t.as_user(sam);
  res := public.lost_items_for_me();
  perform t.eq(jsonb_array_length(res), 3, 'sam sees three');
  perform t.eq((select x ->> 'customer_first_name' from jsonb_array_elements(res) x where x ->> 'id' = a::text), 'Avery',
    'first name');
  perform t.eq((select x ? 'customer_name' or x ? 'customer_phone' or x ? 'customer_email'
                from jsonb_array_elements(res) x where x ->> 'id' = a::text), false, 'nothing more');
  perform t.fails(format('select public.answer_lost_item(%L, null)', a), 'Say whether you found it.');
  perform t.fails(format('select public.answer_lost_item(%L, true, %L)', a, '   '),
    'Say where it is now, so the desk can arrange the return.');
  perform t.fails(format('select public.answer_lost_item(%L, false, %L)', a, repeat('x', 301)),
    'The note can be up to 300 characters.');
  perform t.eq(public.answer_lost_item(a, true, 'In the trunk.'), '{"status": "found", "already": false}'::jsonb, 'found');
  perform t.eq(public.answer_lost_item(a, true, '  In my glovebox.  '), '{"status": "found", "already": false}'::jsonb,
    'a new note on the same answer is saved');
  perform t.eq(public.answer_lost_item(a, true, 'In my glovebox.') ->> 'already', 'true', 'same twice');
  perform t.eq(public.answer_lost_item(b, false) ->> 'status', 'not_found', 'not found, no note needed');
  perform t.eq(public.answer_lost_item(b, true, 'Found it under the seat after all.') ->> 'status', 'found',
    'an answer can change until the desk closes it');
  perform t.eq(public.answer_lost_item(b, false, '   ') ->> 'already', 'false', 'back to not found');
  perform t.as_user(cust);
  res := public.my_lost_items();
  perform t.eq((select x ->> 'status' || '|' || (x ->> 'chauffeur_note') from jsonb_array_elements(res) x
                where x ->> 'id' = a::text), 'found|In my glovebox.', 'the customer sees the answer');
  perform t.eq((select x ->> 'chauffeur_note' from jsonb_array_elements(res) x where x ->> 'id' = b::text), null,
    'a blank note is none');

  -- The desk: who, how to reach them, and closing.
  perform t.as_super();
  update public.lost_items set reported_at = now() - interval '3 hours' where id = c;
  update public.lost_items set reported_at = now() - interval '2 hours' where id = a;
  update public.lost_items set reported_at = now() - interval '1 hour' where id = b;
  perform t.as_user(cust);
  perform t.fails('select public.admin_lost_items()', 'This is for admins.');
  perform t.fails(format('select public.admin_close_lost_item(%L, true, %L)', a, 'Returned.'), 'This is for admins.');
  perform t.as_user(adm);
  res := public.admin_lost_items();
  perform t.eq(jsonb_array_length(res), 3, 'three open');
  perform t.eq((select x ->> 'customer_name' || '|' || (x ->> 'customer_phone') || '|' || (x ->> 'customer_email')
                from jsonb_array_elements(res) x where x ->> 'id' = a::text),
    'Avery Lane|+14165550100|customer@example.test', 'the desk can reach the customer');
  perform t.eq((select array_agg((x ->> 'id')::uuid order by o) from jsonb_array_elements(res) with ordinality e(x, o)),
    array[c, a, b], 'oldest first');
  perform t.fails(format('select public.admin_close_lost_item(%L, true, %L)', c, 'Returned.'),
    'Only something the chauffeur found can be marked returned.');
  perform t.fails(format('select public.admin_close_lost_item(%L, null, %L)', a, 'Returned.'), 'Say whether it was returned.');
  perform t.fails(format('select public.admin_close_lost_item(%L, true, %L)', a, ' ok '), 'Say what happened, for the customer.');
  perform t.fails(format('select public.admin_close_lost_item(%L, true, %L)', a, repeat('x', 301)),
    'The note can be up to 300 characters.');
  perform t.fails(format('select public.admin_close_lost_item(%L, true, %L)', gen_random_uuid(), 'Returned.'),
    'This report was not found.');
  perform t.eq(public.admin_close_lost_item(a, true, '  Sam dropped it at your hotel.  '),
    '{"status": "returned", "already": false}'::jsonb, 'returned');
  perform t.eq(public.admin_close_lost_item(a, false, 'Again.') ->> 'already', 'true', 'closing twice is harmless');
  perform t.eq(public.admin_close_lost_item(c, false, 'Not found in the car.') ->> 'status', 'closed', 'closed unanswered');
  perform t.eq(jsonb_array_length(public.admin_lost_items()), 1, 'one still open');
  perform t.eq(jsonb_array_length(public.admin_lost_items(false)), 3, 'all three in the last 90 days');
  perform t.as_super();
  perform t.eq((select count(*)::int from public.audit_log where action = 'lost_item.close' and target = a::text), 1, 'audited once');

  -- After closing: the customer sees the desk's note; the chauffeur can no longer answer.
  perform t.as_user(cust);
  perform t.eq((select x ->> 'desk_note' from jsonb_array_elements(public.my_lost_items()) x where x ->> 'id' = a::text),
    'Sam dropped it at your hotel.', 'customer sees the note');
  perform t.as_user(sam);
  perform t.fails(format('select public.answer_lost_item(%L, true, %L)', a, 'Here.'), 'The desk has closed this report.');
  perform t.as_user(cust);
  perform t.eq(public.report_lost_item(ride, 'A glove') ->> 'already', 'false', 'room for another once one is closed');
  res := public.report_lost_item(ride, 'A black umbrella, back seat');
  perform t.eq((res ->> 'already', (res ->> 'id')::uuid <> a), ('false'::text, true), 'a closed report is not reopened');
  p := (res ->> 'id')::uuid;

  -- Health: unanswered after a day; found and not returned after three days.
  perform t.as_user(sam);
  perform public.answer_lost_item(p, true, 'Under the seat.');
  perform t.as_user(adm);
  perform t.eq((t.health('lost_unanswered'), t.health('lost_found')), (0, 0), 'all fresh');
  perform t.as_super();
  update public.lost_items set reported_at = now() - interval '2 days' where description = 'A glove';
  update public.lost_items set answered_at = now() - interval '4 days', status = 'found', chauffeur_note = 'Here.' where id = b;
  perform t.as_user(adm);
  perform t.eq((t.health('lost_unanswered'), t.health('lost_found')), (1, 1), 'both counted');
  perform t.eq((select string_agg(x ->> 'kind', ',') from jsonb_array_elements(public.admin_health()) x),
    'job,job,job,job,waiting,waiting,waiting,waiting,waiting,waiting,waiting,waiting,soon,soon,soon', 'kinds in order');

  -- Nobody reads the table directly.
  perform t.as_user(cust);
  perform t.fails('select * from public.lost_items', 'permission denied for table lost_items');

  -- A copy of my data.
  perform t.as_super();
  res := public.person_data(cust);
  perform t.eq(jsonb_array_length(res -> 'lost_items'), 5, 'five reported');
  perform t.eq(res #> '{partner,lost_items_answered}', '[]'::jsonb, 'a customer answered none');
  res := public.person_data(sam);
  perform t.eq(jsonb_array_length(res #> '{partner,lost_items_answered}'), 3, 'sam answered three');
  perform t.eq((res #> '{partner,lost_items_answered}') -> 0 ? 'description', false, 'not the customer''s words');
  perform t.eq(jsonb_array_length(res -> 'lost_items'), 0, 'sam reported none');

  -- Closed reports drop off the lists: the customer's after 90 days, the chauffeur's after 30.
  update public.lost_items set closed_at = now() - interval '31 days' where id = a;
  update public.lost_items set closed_at = now() - interval '91 days' where id = c;
  perform t.as_user(cust);
  perform t.eq((select count(*)::int from jsonb_array_elements(public.my_lost_items()) x where x ->> 'id' in (a::text, c::text)),
    1, 'the customer keeps 90 days');
  perform t.as_user(sam);
  perform t.eq((select count(*)::int from jsonb_array_elements(public.lost_items_for_me()) x
                where x ->> 'id' in (a::text, c::text)), 0, 'the chauffeur keeps 30 days');

  -- A closed account reports nothing.
  perform t.as_super();
  update public.profiles set closed_at = now() where id = cust;
  perform t.as_user(cust);
  perform t.fails(format('select public.report_lost_item(%L, %L)', ride, 'A hat'), 'This account is closed.');
end $$;

rollback;
