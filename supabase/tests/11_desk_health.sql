-- Phase 8: what the desk watches.
begin;

create function t.health(p_key text) returns bigint language sql as $$
  select (x ->> 'count')::bigint from jsonb_array_elements(public.admin_health()) x where x ->> 'key' = p_key
$$;
grant execute on function t.health(text) to authenticated;

create function t.trip(p_hours int) returns jsonb language sql as $$
  select jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve',
    'pickup', '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "Union Station", "address": "65 Front St W, Toronto", "lat": 43.6453, "lng": -79.3806}'::jsonb,
    'pickup_at', now() + make_interval(hours => p_hours), 'passengers', 2, 'bags', 0)
$$;
grant execute on function t.trip(int) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  drv uuid := '00000000-0000-0000-0000-0000000000d1';
  host uuid := '00000000-0000-0000-0000-0000000000d2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  today date := public.toronto_today();
  h jsonb;
  r1 uuid; r2 uuid; v uuid; so uuid; l uuid; biz uuid; plan uuid; s1 uuid; s2 uuid; s3 uuid;
begin
  perform t.as_user(cust);
  perform t.fails('select public.admin_health()', 'This is for admins.');
  r1 := (public.book_ride(t.trip(3), 'health-ride-1', (public.quote_ride(t.trip(3)) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  r2 := (public.book_ride(t.trip(4), 'health-ride-2', (public.quote_ride(t.trip(4)) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;

  perform t.as_user(adm);
  h := public.admin_health();
  perform t.eq(jsonb_array_length(h), 15, 'fifteen checks');
  perform t.eq((select count(*) from jsonb_array_elements(h) x where (x ->> 'count')::int <> 0), 0::bigint, 'all clear');
  perform t.eq((select string_agg(x ->> 'kind', ',') from jsonb_array_elements(h) x),
    'job,job,job,job,waiting,waiting,waiting,waiting,waiting,waiting,waiting,waiting,soon,soon,soon', 'the kinds, jobs first');
  perform t.eq(h -> 0 ->> 'label', 'Ride offers past their time and still open (dispatch_tick, every minute)', 'labelled');

  perform t.as_super();
  -- Rides still without a chauffeur five minutes after pickup.
  update public.rides set pickup_at = now() - interval '6 minutes', status = 'offered' where id = r1;
  update public.rides set pickup_at = now() - interval '4 minutes' where id = r2;
  -- An offer three minutes past its time.
  insert into public.chauffeurs (id, display_name, approved) values (drv, 'Sam', true);
  insert into public.vehicles (chauffeur_id, category, make, model, colour, plate, seats, bags, approved)
  values (drv, 'black_suv', 'GMC', 'Yukon', 'Black', 'HEALTH1', 6, 6, true) returning id into v;
  insert into public.offers (ride_id, chauffeur_id, vehicle_id, expires_at) values (r1, drv, v, now() - interval '4 minutes');
  insert into public.offers (ride_id, chauffeur_id, vehicle_id, expires_at) values (r2, drv, v, now() - interval '2 minutes');
  insert into public.offers (ride_id, chauffeur_id, vehicle_id, expires_at, status)
  values (r2, drv, v, now() - interval '10 minutes', 'expired');
  -- Add-on and stay requests a quarter of an hour past their answer time.
  insert into public.service_offers (provider_id, category, title, price_minor, duration_minutes, min_notice_hours, place)
  select drv, category, 'Portrait session', 20000, 60, 2, 'pickup' from public.service_categories limit 1 returning id into so;
  insert into public.ride_addons (ride_id, customer_id, offer_id, provider_id, idempotency_key, category, title, place,
    address, starts_at, ends_at, price_minor, tax_minor, total_minor, respond_by)
  select (array[r1, r2])[n], cust, so, drv, 'health-addon-' || n, category, title, 'pickup', '{}',
    now() + interval '3 hours', now() + interval '4 hours', 20000, 2600, 22600, now() - make_interval(mins => m)
  from public.service_offers, (values (1, 16), (2, 14)) w(n, m) where id = so;
  insert into public.ride_addons (ride_id, customer_id, offer_id, provider_id, idempotency_key, category, title, place,
    address, starts_at, ends_at, price_minor, tax_minor, total_minor, respond_by, status)
  select r1, cust, so, drv, 'health-addon-3', category, title, 'pickup', '{}', now() + interval '3 hours',
    now() + interval '4 hours', 20000, 2600, 22600, now() - interval '1 hour', 'declined'
  from public.service_offers where id = so;
  insert into public.listings (host_id, kind, title, area, address, max_guests, bedrooms, price_minor, fee_minor,
    min_units, notice_hours, free_cancel_days, late_cancel_percent)
  values (host, 'villa', 'Lakeside villa', 'Muskoka', '1 Lake Rd, Muskoka', 6, 3, 80000, 0, 1, 24, 7, 50) returning id into l;
  insert into public.stay_bookings (listing_id, customer_id, host_id, idempotency_key, kind, title, area, check_in,
    check_out, starts_at, ends_at, days, units, guests, unit_price_minor, fee_minor, lines, subtotal_minor, tax_minor,
    total_minor, free_cancel_days, late_cancel_percent, status, respond_by)
  select l, cust, host, 'health-stay-' || n, 'villa', 'Lakeside villa', 'Muskoka', current_date + 10 * n,
    current_date + 10 * n + 2, now() + make_interval(days => 10 * n), now() + make_interval(days => 10 * n + 2),
    daterange(current_date + 10 * n, current_date + 10 * n + 2), 2, 2, 80000, 0, '[]', 160000, 20800, 180800, 7, 50,
    case when n = 3 then 'declined' else 'requested' end, now() - make_interval(mins => m)
  from (values (1, 16), (2, 14), (3, 60)) w(n, m);
  -- A plan with no month for today, one with, and one that starts today.
  insert into public.plans (name, price_minor, credit_minor) values ('Health plan', 50000, 50000) returning id into plan;
  insert into public.subscriptions (user_id, plan_id, started_on) values (cust, plan, today - 1) returning id into s1;
  insert into public.subscriptions (user_id, plan_id, started_on) values (drv, plan, today - 1) returning id into s2;
  insert into public.plan_periods (subscription_id, period_start, period_end, price_minor, tax_minor, total_minor,
    credit_minor, credit_valid_days)
  values (s2, today, today + 29, 50000, 6500, 56500, 50000, 60);
  insert into public.subscriptions (user_id, plan_id, started_on) values (host, plan, today) returning id into s3;
  insert into public.subscriptions (user_id, plan_id, started_on, status, cancelled_at, cancelled_reason)
  values (cust, plan, today - 5, 'cancelled', now(), 'customer');
  insert into public.subscriptions (user_id, plan_id, started_on) values (adm, plan, today - 40) returning id into s3;
  insert into public.plan_periods (subscription_id, period_start, period_end, price_minor, tax_minor, total_minor,
    credit_minor, credit_valid_days)
  values (s3, today - 40, today - 11, 50000, 6500, 56500, 50000, 60);
  -- A conversation waiting 16 minutes, another 14.
  insert into public.chat_threads (customer_id, with_desk, waiting_since) values
    (cust, true, now() - interval '16 minutes'), (drv, true, now() - interval '14 minutes'),
    (host, false, now() - interval '30 minutes');
  -- Requests with nothing sent after a day (and one a little younger).
  insert into public.journey_requests (customer_id, idempotency_key, occasion, pickup, starts_at, passengers, bags, notes,
    created_at)
  values (cust, 'health-journey-1', 'tour', '{"address": "1 Front St"}', now() + interval '20 days', 2, 0,
          'A tour of Niagara.', now() - interval '25 hours'),
         (cust, 'health-journey-2', 'tour', '{"address": "1 Front St"}', now() + interval '20 days', 2, 0,
          'A tour of Niagara.', now() - interval '23 hours');
  insert into public.travel_requests (customer_id, idempotency_key, kind, destination, depart_on, return_on, travellers,
    rooms, created_at)
  values (cust, 'health-travel-1', 'hotel', 'Paris', current_date + 30, current_date + 33, 2, 1, now() - interval '25 hours'),
         (cust, 'health-travel-2', 'hotel', 'Paris', current_date + 30, current_date + 33, 2, 1, now() - interval '23 hours');
  -- Documents: one waiting, one expiring in 30 days, one in 31, one already expired.
  insert into public.partner_documents (owner_id, doc_type, file_path, expires_on, status) values
    (drv, 'drivers_licence', drv::text || '/' || gen_random_uuid() || '.pdf', today + 365, 'pending'),
    (drv, 'vfh_licence', drv::text || '/' || gen_random_uuid() || '.pdf', today + 30, 'approved'),
    (drv, 'background_check', drv::text || '/' || gen_random_uuid() || '.pdf', today + 31, 'approved'),
    (drv, 'drivers_licence', drv::text || '/' || gen_random_uuid() || '.pdf', today - 1, 'approved'),
    (drv, 'vfh_licence', drv::text || '/' || gen_random_uuid() || '.pdf', today, 'rejected');
  -- Invoices: one overdue, one due today, one overdue but paid.
  insert into public.business_accounts (name, billing_email, status, created_by)
  values ('Health Inc.', 'billing@example.test', 'active', cust) returning id into biz;
  insert into public.invoices (account_id, number, period_start, period_end, lines, subtotal_minor, tax_minor,
    total_minor, due_on, status, paid_at)
  values (biz, 'CNC-TEST-1', today - 60, today - 31, '[]', 100, 13, 113, today - 1, 'issued', null),
         (biz, 'CNC-TEST-2', today - 60, today - 31, '[]', 100, 13, 113, today, 'issued', null),
         (biz, 'CNC-TEST-3', today - 60, today - 31, '[]', 100, 13, 113, today - 5, 'paid', now());

  perform t.as_user(adm);
  perform t.eq(t.health('offers_stuck'), 1::bigint, 'an offer left open');
  perform t.eq(t.health('addons_stuck'), 1::bigint, 'an add-on request left open');
  perform t.eq(t.health('stays_stuck'), 1::bigint, 'a stay request left open');
  perform t.eq(t.health('plans_stuck'), 2::bigint, 'plans with no month for today (one never had one)');
  perform t.eq(t.health('rides_unserved'), 1::bigint, 'a ride with nobody');
  perform t.eq(t.health('chats_waiting'), 1::bigint, 'a person waiting');
  perform t.eq(t.health('journeys_waiting'), 1::bigint, 'a journey request');
  perform t.eq(t.health('travel_waiting'), 1::bigint, 'a travel request');
  perform t.eq(t.health('documents_waiting'), 1::bigint, 'a document to review');
  perform t.eq(t.health('documents_expiring'), 1::bigint, 'a document expiring');
  perform t.eq(t.health('invoices_overdue'), 1::bigint, 'an invoice overdue');

  -- What is answered or done no longer counts.
  perform t.as_super();
  update public.rides set status = 'no_driver' where id = r1;
  update public.rides set status = 'searching', pickup_at = now() - interval '6 minutes' where id = r2;
  update public.chat_threads set waiting_since = null where customer_id = cust;
  perform t.as_user(adm);
  perform t.eq(t.health('rides_unserved'), 1::bigint, 'an offered or searching ride both count');
  perform t.eq(t.health('chats_waiting'), 0::bigint, 'answered');
end $$;

rollback;
