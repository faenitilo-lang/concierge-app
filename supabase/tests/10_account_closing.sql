-- Phase 8: closing an account.
begin;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000e1', 'closer@example.test', '{"full_name": "Jamie Reed"}'),
  ('00000000-0000-0000-0000-0000000000e2', 'paired@example.test', '{"full_name": "Casey Moss"}'),
  ('00000000-0000-0000-0000-0000000000e3', 'coadmin@example.test', '{"full_name": "Riley Park"}');

-- A ride booked by this customer, picked up in so many hours.
create function t.ride(p_customer uuid, p_key text, p_hours int) returns uuid language plpgsql as $$
declare
  trip jsonb := jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve',
    'pickup', '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "Union Station", "address": "65 Front St W, Toronto", "lat": 43.6453, "lng": -79.3806}'::jsonb,
    'pickup_at', now() + make_interval(hours => p_hours), 'passengers', 2, 'bags', 0);
  id uuid;
begin
  perform t.as_user(p_customer);
  id := (public.book_ride(trip, p_key, (public.quote_ride(trip) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.as_super();
  return id;
end $$;

-- A place and a stay or charter at it, as the database would hold them.
create function t.listing(p_host uuid) returns uuid language sql as $$
  insert into public.listings (host_id, kind, title, area, address, max_guests, bedrooms, price_minor, fee_minor,
    min_units, notice_hours, free_cancel_days, late_cancel_percent)
  values (p_host, 'villa', 'Lakeside villa', 'Muskoka', '1 Lake Rd, Muskoka', 6, 3, 80000, 0, 1, 24, 7, 50)
  returning id
$$;
create function t.stay(p_listing uuid, p_customer uuid, p_status text, p_days int) returns uuid language sql as $$
  insert into public.stay_bookings (listing_id, customer_id, host_id, idempotency_key, kind, title, area, check_in,
    check_out, starts_at, ends_at, days, units, guests, unit_price_minor, fee_minor, lines, subtotal_minor, tax_minor,
    total_minor, free_cancel_days, late_cancel_percent, status, respond_by)
  select p_listing, p_customer, l.host_id, gen_random_uuid()::text, 'villa', l.title, l.area,
    current_date + p_days, current_date + p_days + 2, now() + make_interval(days => p_days),
    now() + make_interval(days => p_days + 2), daterange(current_date + p_days, current_date + p_days + 2), 2, 2,
    80000, 0, '[]', 160000, 20800, 180800, 7, 50, p_status, now() + interval '1 day'
  from public.listings l where l.id = p_listing
  returning id
$$;

do $$
declare
  x uuid := '00000000-0000-0000-0000-0000000000e1';
  y uuid := '00000000-0000-0000-0000-0000000000e2';
  z uuid := '00000000-0000-0000-0000-0000000000e3';
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  b text[];
  r1 uuid; r2 uuid; r3 uuid; r4 uuid;
  own_car uuid; xs_car uuid; zs_car uuid;
  pr_owned uuid; pr_invited uuid;
  j1 uuid; j2 uuid; jq1 uuid; jq2 uuid;
  l_x uuid; l_y uuid; s0 uuid; s1 uuid; s2 uuid; s3 uuid; s4 uuid;
  so uuid; a1 uuid; a2 uuid;
  tr1 uuid; tr2 uuid; tq1 uuid; tq2 uuid;
  biz uuid; plan uuid; sub uuid; per uuid; sched uuid; off uuid;
  j jsonb;
begin
  -- Who may ask what.
  perform t.as_user(null);
  perform t.fails('select public.my_closure_blockers()', 'permission denied for function my_closure_blockers');
  perform set_config('request.jwt.claim.sub', '', true);
  execute 'set local role authenticated';
  perform t.fails('select public.my_closure_blockers()', 'Sign in first.');
  perform t.as_user(x);
  perform t.eq(public.my_closure_blockers(), '[]'::jsonb, 'nothing stops a new customer');
  perform t.fails(format('select public.close_account(%L)', x), 'permission denied for function close_account');
  perform t.fails(format('select public.closure_blockers(%L)', x), 'permission denied for function closure_blockers');
  perform t.as_super();
  perform t.eq(public.closure_blockers(adm), array['A desk account is closed by another admin.'], 'not the desk');
  perform t.fails(format('select public.close_account(%L)', gen_random_uuid()), 'That account was not found.');

  -- A ride the person booked, a ride they drive, a ride in their car.
  r1 := t.ride(x, 'close-ride-1', 5);
  perform t.eq(public.closure_blockers(x),
    array['You have a ride still to come. Cancel it, or close your account once it is over.'], 'their ride');
  perform t.fails(format('select public.close_account(%L)', x),
    'You have a ride still to come. Cancel it, or close your account once it is over.');
  perform t.as_user(x);
  perform t.eq(public.my_closure_blockers() ->> 0,
    'You have a ride still to come. Cancel it, or close your account once it is over.', 'the app is told');
  perform t.as_super();
  update public.rides set status = 'no_driver' where id = r1;
  perform t.eq(public.closure_blockers(x), '{}'::text[], 'a ride that is over does not stop it');

  insert into public.chauffeurs (id, display_name, approved, online, last_lat, last_lng) values
    (x, 'Jamie', true, true, 43.6, -79.4), (y, 'Casey', true, true, 43.6, -79.4);
  insert into public.vehicles (chauffeur_id, category, make, model, colour, plate, seats, bags, approved)
  values (x, 'black_suv', 'GMC', 'Yukon', 'Black', 'CLOSE1', 6, 6, true) returning id into own_car;
  insert into public.vehicles (owner_id, chauffeur_id, category, make, model, colour, plate, seats, bags, approved)
  values (x, y, 'executive', 'Mercedes', 'S-Class', 'Black', 'CLOSE2', 3, 3, true) returning id into xs_car;
  insert into public.vehicle_pairings (vehicle_id, chauffeur_id, status, answered_at)
  values (xs_car, y, 'accepted', now()) returning id into pr_owned;
  insert into public.vehicles (owner_id, category, make, model, colour, plate, seats, bags, approved)
  values (z, 'executive', 'BMW', '7 Series', 'Grey', 'CLOSE3', 3, 3, true) returning id into zs_car;
  insert into public.vehicle_pairings (vehicle_id, chauffeur_id) values (zs_car, x) returning id into pr_invited;
  insert into public.availability (chauffeur_id, weekday, start_minute, end_minute) values (x, 1, 600, 1200);

  r2 := t.ride(cust, 'close-ride-2', 6);
  update public.rides set status = 'accepted', accepted_at = now(), chauffeur_id = x, vehicle_id = own_car where id = r2;
  perform t.eq(public.closure_blockers(x),
    array['You are driving a ride still to come. Ask the desk to give it to another chauffeur first.'], 'driving');
  update public.rides set status = 'no_driver' where id = r2;
  r3 := t.ride(cust, 'close-ride-3', 7);
  update public.rides set status = 'accepted', accepted_at = now(), chauffeur_id = y, vehicle_id = xs_car where id = r3;
  perform t.eq(public.closure_blockers(x),
    array['Your car is booked for a ride still to come. Close your account once it is over.'], 'their car');
  perform t.eq(public.closure_blockers(y),
    array['You are driving a ride still to come. Ask the desk to give it to another chauffeur first.'],
    'the chauffeur drives it; it is not their car');
  update public.rides set chauffeur_id = x where id = r3;
  perform t.eq(public.closure_blockers(x),
    array['You are driving a ride still to come. Ask the desk to give it to another chauffeur first.'],
    'driving their own car is said once');
  update public.rides set status = 'no_driver' where id = r3;
  r4 := t.ride(cust, 'close-ride-4', 8);
  insert into public.offers (ride_id, chauffeur_id, vehicle_id, expires_at)
  values (r4, x, own_car, now() + interval '1 minute') returning id into off;

  -- A bespoke journey booked and still to come; another only asked for.
  insert into public.journey_requests (customer_id, idempotency_key, occasion, pickup, starts_at, passengers, bags, notes)
  values (x, 'close-journey-1', 'wedding', '{"address": "1 Front St"}', now() + interval '10 days', 4, 2,
          'A wedding party of four.') returning id into j1;
  insert into public.journey_quotes (request_id, category, lines, subtotal_minor, tax_minor, total_minor,
    cancel_fee_minor, free_cancel_hours, valid_until, status)
  values (j1, 'black_suv', '[]', 100000, 13000, 113000, 0, 48, now() + interval '2 days', 'accepted') returning id into jq1;
  update public.journey_requests set status = 'booked', accepted_quote_id = jq1 where id = j1;
  perform t.eq(public.closure_blockers(x),
    array['You have a bespoke journey still to come. Cancel it, or close your account once it is over.'], 'a journey');
  update public.journey_requests set starts_at = now() - interval '2 hours', ends_at = now() + interval '1 hour' where id = j1;
  perform t.eq(cardinality(public.closure_blockers(x)), 1, 'a journey still going');
  update public.journey_requests set ends_at = now() - interval '1 hour' where id = j1;
  perform t.eq(public.closure_blockers(x), '{}'::text[], 'a journey that is over');
  insert into public.journey_requests (customer_id, idempotency_key, occasion, pickup, starts_at, passengers, bags, notes,
    status)
  values (x, 'close-journey-2', 'tour', '{"address": "1 Front St"}', now() + interval '20 days', 2, 0,
          'A tour of Niagara.', 'quoted') returning id into j2;
  insert into public.journey_quotes (request_id, category, lines, subtotal_minor, tax_minor, total_minor,
    cancel_fee_minor, free_cancel_hours, valid_until)
  values (j2, 'black_suv', '[]', 50000, 6500, 56500, 0, 48, now() + interval '2 days') returning id into jq2;

  -- Stays and charters, as the guest and as the host.
  l_y := t.listing(y);
  l_x := t.listing(x);
  s1 := t.stay(l_y, x, 'accepted', 5);
  perform t.eq(public.closure_blockers(x),
    array['You have a stay or charter still to come. Cancel it, or close your account once it is over.'], 'a stay');
  update public.stay_bookings set starts_at = now() - interval '3 days', ends_at = now() - interval '1 day' where id = s1;
  s0 := s1;
  s2 := t.stay(l_x, cust, 'accepted', 5);
  perform t.eq(public.closure_blockers(x),
    array['A guest has a stay or charter booked at one of your places. Cancel it with a reason, or close your account once it is over.'],
    'hosting');
  update public.stay_bookings set starts_at = now() - interval '3 days', ends_at = now() - interval '1 day' where id = s2;
  s3 := t.stay(l_y, x, 'requested', 30);
  s4 := t.stay(l_x, cust, 'requested', 40);

  -- Add-ons, as the partner.
  insert into public.service_offers (provider_id, category, title, price_minor, duration_minutes, min_notice_hours, place)
  select x, category, 'Portrait session', 20000, 60, 2, 'pickup' from public.service_categories limit 1
  returning id into so;
  insert into public.ride_addons (ride_id, customer_id, offer_id, provider_id, idempotency_key, category, title, place,
    address, starts_at, ends_at, price_minor, tax_minor, total_minor, status, respond_by)
  select r4, cust, so, x, 'close-addon-1', category, title, 'pickup', '{}', now() + interval '8 hours',
    now() + interval '9 hours', 20000, 2600, 22600, 'accepted', now() + interval '1 hour'
  from public.service_offers where id = so returning id into a1;
  perform t.eq(public.closure_blockers(x),
    array['You have accepted an add-on that is still to come. Ask the desk to cancel it first.'], 'an add-on');
  update public.ride_addons set starts_at = now() - interval '2 hours', ends_at = now() - interval '1 hour' where id = a1;
  insert into public.ride_addons (ride_id, customer_id, offer_id, provider_id, idempotency_key, category, title, place,
    address, starts_at, ends_at, price_minor, tax_minor, total_minor, respond_by)
  select r3, cust, so, x, 'close-addon-2', category, title, 'pickup', '{}', now() + interval '8 hours',
    now() + interval '9 hours', 20000, 2600, 22600, now() + interval '1 hour'
  from public.service_offers where id = so returning id into a2;

  -- Hotels and flights through the desk.
  insert into public.travel_requests (customer_id, idempotency_key, kind, destination, depart_on, return_on, travellers,
    rooms)
  values (x, 'close-travel-1', 'hotel', 'Paris', current_date + 30, current_date + 33, 2, 1) returning id into tr1;
  insert into public.travel_quotes (request_id, supplier, lines, total_minor, terms, valid_until, status)
  values (tr1, 'Hotel Lumiere', '[]', 90000, 'Free cancelling until 48 hours before.', now() + interval '2 days',
          'accepted') returning id into tq1;
  update public.travel_requests set status = 'accepted', accepted_quote_id = tq1 where id = tr1;
  perform t.eq(public.closure_blockers(x),
    array['The desk is booking a hotel or flight you accepted. Ask the desk first.'], 'travel being booked');
  update public.travel_requests set status = 'booked', booking_reference = 'LUM-123', booked_at = now() where id = tr1;
  perform t.eq(public.closure_blockers(x), '{}'::text[], 'travel already booked with the supplier');
  insert into public.travel_requests (customer_id, idempotency_key, kind, destination, depart_on, return_on, travellers,
    rooms, status)
  values (x, 'close-travel-2', 'hotel', 'Rome', current_date + 60, current_date + 63, 2, 1, 'quoted') returning id into tr2;
  insert into public.travel_quotes (request_id, supplier, lines, total_minor, terms, valid_until)
  values (tr2, 'Hotel Roma', '[]', 80000, 'No refund.', now() + interval '2 days') returning id into tq2;

  -- A business account they alone run; another admin frees them.
  insert into public.business_accounts (name, billing_email, status, created_by)
  values ('Reed Events Inc.', 'billing@example.test', 'active', x) returning id into biz;
  insert into public.business_members (account_id, user_id, role) values (biz, x, 'booker');
  perform t.eq(public.closure_blockers(x), '{}'::text[], 'a booker does not run the account');
  update public.business_members set role = 'admin' where user_id = x;
  perform t.eq(public.closure_blockers(x),
    array['You are the only admin of a business account. Add another admin, or ask the desk to close it.'], 'business');
  update public.business_accounts set status = 'suspended' where id = biz;
  perform t.eq(public.closure_blockers(x), '{}'::text[], 'only an active account needs an admin');
  update public.business_accounts set status = 'active' where id = biz;
  insert into public.business_members (account_id, user_id, role) values (biz, z, 'booker');
  perform t.eq(cardinality(public.closure_blockers(x)), 1, 'a booker is not an admin');
  update public.business_members set role = 'admin' where user_id = z;
  perform t.eq(public.closure_blockers(x), '{}'::text[], 'another admin');
  perform t.eq(public.closure_blockers(z), '{}'::text[], 'nor the other');

  -- A plan with a month due, a weekly schedule, a conversation.
  insert into public.plans (name, price_minor, credit_minor) values ('Closing plan', 50000, 50000) returning id into plan;
  insert into public.subscriptions (user_id, plan_id, started_on) values (x, plan, current_date) returning id into sub;
  insert into public.plan_periods (subscription_id, period_start, period_end, price_minor, tax_minor, total_minor,
    credit_minor, credit_valid_days)
  values (sub, current_date, current_date + 29, 50000, 6500, 56500, 50000, 60) returning id into per;
  insert into public.ride_schedules (customer_id, idempotency_key, request, weekdays, local_time, starts_on,
    agreed_total_minor)
  values (x, 'close-schedule-1', '{}', array[1], '08:00', current_date, 5000) returning id into sched;
  update public.profiles set phone = '+14165550100' where id = x;
  perform t.as_user(x);
  perform public.send_chat('Hello', 'close-chat-1');
  perform t.as_super();

  -- Several blockers at once: all are listed, the first is said.
  s1 := t.stay(l_y, x, 'accepted', 50);
  update public.business_members set role = 'booker' where user_id = z;
  b := public.closure_blockers(x);
  perform t.eq(cardinality(b), 2, 'every blocker is listed');
  perform t.fails(format('select public.close_account(%L)', x), b[1]);
  update public.stay_bookings set status = 'cancelled', cancelled_at = now(), cancelled_by = 'customer' where id = s1;
  update public.business_members set role = 'admin' where user_id = z;

  -- Closing.
  execute 'set local role service_role';
  j := public.close_account(x);
  b := array[public.close_account(x)::text];
  execute 'reset role';
  perform t.eq(j, '{"closed": true, "already": false}'::jsonb, 'closed');
  perform t.eq(b[1]::jsonb, '{"closed": true, "already": true}'::jsonb, 'twice is harmless');

  perform t.eq((select row(full_name, phone, closed_at is not null)::text from public.profiles where id = x),
    row(null::text, null::text, true)::text, 'the name and phone are gone');
  perform t.eq((select count(*) from public.rides where customer_id = x), 1::bigint, 'their rides are kept');
  perform t.eq((select status from public.journey_requests where id = j2), 'closed', 'an open journey request is closed');
  perform t.eq((select closed_note from public.journey_requests where id = j2), 'The customer closed their account.', 'why');
  perform t.eq((select status from public.journey_quotes where id = jq2), 'withdrawn', 'its quote withdrawn');
  perform t.eq((select status from public.journey_requests where id = j1), 'booked', 'a past journey untouched');
  perform t.eq((select status from public.journey_quotes where id = jq1), 'accepted', 'and its quote');
  perform t.eq((select status from public.travel_requests where id = tr2), 'closed', 'an open travel request is closed');
  perform t.eq((select status from public.travel_quotes where id = tq2), 'withdrawn', 'its option withdrawn');
  perform t.eq((select status from public.travel_requests where id = tr1), 'booked', 'booked travel untouched');
  perform t.eq((select row(status, cancelled_by, cancel_reason, cancellation_charged_minor)::text
                from public.stay_bookings where id = s3),
    row('cancelled', 'customer', 'The guest closed their account.', 0)::text, 'their stay request is cancelled, free');
  perform t.eq((select row(status, decline_reason, responded_at is not null)::text from public.stay_bookings where id = s4),
    row('declined', 'The host closed their account.', true)::text, 'a guest''s request to them is declined');
  perform t.eq((select status from public.stay_bookings where id = s2), 'accepted', 'a past stay untouched');
  perform t.eq((select status from public.stay_bookings where id = s0), 'accepted', 'a past stay as the guest untouched');
  perform t.eq((select row(status, decline_reason)::text from public.ride_addons where id = a2),
    row('declined', 'The partner closed their account.')::text, 'an add-on request to them is declined');
  perform t.eq((select status from public.ride_addons where id = a1), 'accepted', 'a past add-on untouched');
  perform t.eq((select active from public.listings where id = l_x), false, 'their place is no longer offered');
  perform t.eq((select active from public.listings where id = l_y), true, 'another host''s place is');
  perform t.eq((select active from public.service_offers where id = so), false, 'their add-on offer is not offered');
  perform t.eq((select status from public.offers where id = off), 'withdrawn', 'a ride offered to them is withdrawn');
  perform t.eq((select row(online, approved, last_lat, last_lng)::text from public.chauffeurs where id = x),
    row(false, false, null::float8, null::float8)::text, 'off dispatch, position gone');
  perform t.eq((select online from public.chauffeurs where id = y), false, 'the chauffeur of their car loses it');
  perform t.eq((select approved from public.chauffeurs where id = y), true, 'but stays approved');
  perform t.eq((select row(status, ended_by)::text from public.vehicle_pairings where id = pr_owned),
    row('ended', x)::text, 'the pairing with their car ends');
  perform t.eq((select status from public.vehicle_pairings where id = pr_invited), 'cancelled', 'an invitation is cancelled');
  perform t.eq((select row(active, chauffeur_id)::text from public.vehicles where id = xs_car),
    row(false, null::uuid)::text, 'their car is off the road');
  perform t.eq((select row(active, chauffeur_id)::text from public.vehicles where id = own_car),
    row(false, x)::text, 'the car they drove alone too');
  perform t.eq((select row(active, chauffeur_id)::text from public.vehicles where id = zs_car),
    row(true, null::uuid)::text, 'another owner''s car stays');
  perform t.eq((select count(*) from public.availability where chauffeur_id = x), 0::bigint, 'no hours');
  perform t.eq((select status from public.ride_schedules where id = sched), 'ended', 'the schedule ends');
  perform t.eq((select row(status, cancelled_reason)::text from public.subscriptions where id = sub),
    row('cancelled', 'customer')::text, 'the plan ends');
  perform t.eq((select row(status, void_reason)::text from public.plan_periods where id = per),
    row('void', 'The customer closed their account.')::text, 'the month due is not owed');
  perform t.eq((select count(*) from public.business_members where user_id = x), 0::bigint, 'out of the business');
  perform t.eq((select count(*) from public.business_members where user_id = z), 1::bigint, 'the other admin stays');
  perform t.eq((select count(*) from public.chat_threads where customer_id = x), 0::bigint, 'the conversation is gone');
  perform t.eq((select count(*) from public.audit_log where action = 'close_account' and target = x::text), 1::bigint,
    'recorded once');
end $$;

rollback;
