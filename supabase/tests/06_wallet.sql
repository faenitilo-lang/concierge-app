-- Phase 4: the wallet (points, credit, plans, weekly schedules).
begin;

-- Ends a ride the way the chauffeur app or a cancellation would (dispatch is tested in 02).
create function t.end_ride(p_ride uuid, p_status text default 'completed', p_fee bigint default null)
returns void language plpgsql security definer as $$
declare
  ch uuid := '00000000-0000-0000-0000-0000000000d1';
  v uuid;
begin
  insert into public.chauffeurs (id, display_name, approved) values (ch, 'Sam', true) on conflict do nothing;
  select id into v from public.vehicles where chauffeur_id = ch;
  if v is null then
    insert into public.vehicles (chauffeur_id, category, make, model, colour, plate, seats, bags, approved)
    values (ch, 'black_suv', 'GMC', 'Yukon', 'Black', 'TEST1', 6, 6, true) returning id into v;
  end if;
  if p_status = 'completed' then
    update public.rides set status = 'completed', chauffeur_id = ch, vehicle_id = v, completed_at = now(),
      final_total_minor = total_minor where id = p_ride;
  else
    update public.rides set status = 'cancelled', cancelled_at = now(), cancelled_by = 'customer',
      cancellation_charged_minor = p_fee where id = p_ride;
  end if;
end $$;
grant execute on function t.end_ride(uuid, text, bigint) to authenticated;

create function t.lot(p_user uuid, p_amount bigint) returns bigint language sql security definer as $$
  select remaining_minor from public.wallet_credits where user_id = p_user and amount_minor = p_amount
  order by created_at limit 1
$$;
grant execute on function t.lot(uuid, bigint) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  plan2 uuid;
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  yorkville jsonb := '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}';
  pearson jsonb := '{"label": "Pearson T3", "address": "6301 Silver Dart Dr", "lat": 43.6813, "lng": -79.6127}';
  trip jsonb;
  total bigint;
  sub bigint;
  w jsonb;
  res jsonb;
  ride uuid;
  ride2 uuid;
  acct uuid;
  plan uuid;
  per uuid;
  pts bigint;
  today date;
  sched jsonb;
  sid uuid;
  want int;
  n int;
  new_total bigint;
begin
  perform t.as_super();
  today := public.toronto_today();
  insert into public.business_accounts (name, billing_email, status, created_by)
  values ('Northwind Capital', 'ap@northwind.test', 'active', cust) returning id into acct;
  insert into public.business_members (account_id, user_id, role) values (acct, cust, 'admin');

  perform t.as_user(cust);
  trip := jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve', 'pickup', yorkville,
    'dropoff', pearson, 'pickup_at', now() + interval '2 days', 'passengers', 2, 'bags', 1);
  total := (public.quote_ride(trip) ->> 'total_minor')::bigint;
  sub := (public.quote_ride(trip) ->> 'subtotal_minor')::bigint;

  -- An empty wallet.
  w := public.my_wallet();
  perform t.eq((w ->> 'points')::bigint, 0::bigint, 'no points');
  perform t.eq((w ->> 'credit_minor')::bigint, 0::bigint, 'no credit');
  perform t.eq((w ->> 'redeem_block')::int, 500, 'blocks of 500');
  perform t.eq((w ->> 'redeem_value_minor')::bigint, 2500::bigint, 'worth CA$25');
  perform t.eq(w -> 'plan', 'null'::jsonb, 'no plan');
  perform t.fails(format('select public.book_ride(%L, %L, %s)', trip || '{"credit_minor": 500}', 'wkey-0001', total),
    'Your wallet has CA$0.00 now. Check it and book again.');

  -- The desk gives credit; only the desk.
  perform t.fails(format('select public.admin_grant_credit(%L, 5000, %L)', cust, 'Sorry'), 'This is for admins.');
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_grant_credit(%L, 5000, %L)', cust, ' x '),
    'Say what the credit is for (the customer sees this).');
  perform t.fails(format('select public.admin_grant_credit(%L, 50, %L)', cust, 'Sorry about the wait.'),
    'Credit must be between $1 and $100,000.');
  perform t.fails(format('select public.admin_grant_credit(%L, 5000, %L, 0)', cust, 'Sorry about the wait.'),
    'Credit lasts 1 to 1,095 days.');
  perform public.admin_grant_credit(cust, 5000, 'Sorry about the wait.', 365);
  perform public.admin_grant_credit(cust, 3000, 'Welcome credit.', 10);

  perform t.as_user(cust);
  w := public.my_wallet();
  perform t.eq((w ->> 'credit_minor')::bigint, 8000::bigint, 'two lots');
  perform t.eq(w -> 'credits' -> 0 ->> 'note', 'Welcome credit.', 'the lot that expires first is listed first');
  perform t.eq(public.my_wallet() -> 'activity' -> 0 ->> 'kind', 'credit', 'activity lists credit');

  -- Spending at booking: checked against the wallet, never on a business account, never more than the ride.
  perform t.fails(format('select public.book_ride(%L, %L, %s)', trip || '{"credit_minor": 9000}', 'wkey-0001', total),
    'Your wallet has CA$80.00 now. Check it and book again.');
  perform t.fails(format('select public.book_ride(%L, %L, %s)', trip || jsonb_build_object('credit_minor', 1000,
    'business_account', acct), 'wkey-0001', total), 'Wallet credit cannot be used on a business account.');
  perform t.fails(format('select public.book_ride(%L, %L, %s)', trip || jsonb_build_object('credit_minor', total + 1),
    'wkey-0001', total), 'Wallet credit cannot be more than the ride.');
  perform t.fails(format('select public.book_ride(%L, %L, %s)', trip || '{"credit_minor": -1}', 'wkey-0001', total),
    'This booking could not be sent. Try again.');
  res := public.book_ride(trip || '{"credit_minor": 4000}', 'wkey-0001', total);
  ride := (res ->> 'ride_id')::uuid;
  perform t.eq(t.lot(cust, 3000), 0::bigint, 'the lot expiring first is spent first');
  perform t.eq(t.lot(cust, 5000), 4000::bigint, 'then the next');
  perform t.eq((public.ride_detail(ride) ->> 'credit_used_minor')::bigint, 4000::bigint, 'the ride says what credit paid');
  perform t.eq((public.book_ride(trip || '{"credit_minor": 4000}', 'wkey-0001', total) ->> 'already')::boolean, true,
    'the same key is the same booking');
  perform t.eq((public.my_wallet() ->> 'credit_minor')::bigint, 4000::bigint, 'and spends nothing more');
  perform t.eq(public.my_wallet() -> 'activity' -> 0 ->> 'amount', '-4000', 'the spend is listed');

  -- A free cancellation gives all of it back, to the lots it came from.
  perform public.cancel_ride(ride, 0);
  perform t.eq(t.lot(cust, 3000), 3000::bigint, 'back to the first lot');
  perform t.eq(t.lot(cust, 5000), 5000::bigint, 'and the second');

  -- A cancellation fee is paid from the credit first; the rest comes back.
  res := public.book_ride(trip || '{"credit_minor": 3500}', 'wkey-0002', total);
  perform t.end_ride((res ->> 'ride_id')::uuid, 'cancelled', 2500);
  perform t.eq((public.my_wallet() ->> 'credit_minor')::bigint, 5500::bigint, '3,500 used, 2,500 kept for the fee');
  res := public.book_ride(trip || '{"credit_minor": 1000}', 'wkey-0003', total);
  perform t.end_ride((res ->> 'ride_id')::uuid, 'cancelled', 2500);
  perform t.eq((public.my_wallet() ->> 'credit_minor')::bigint, 4500::bigint, 'a fee above the credit keeps it all');

  -- Points: whole dollars of the fare before tax, less what credit paid; once per ride; never on a business account.
  res := public.book_ride(trip || '{"credit_minor": 2000}', 'wkey-0004', total);
  ride := (res ->> 'ride_id')::uuid;
  perform t.end_ride(ride);
  pts := (sub - 2000) / 100;
  perform t.eq((public.my_wallet() ->> 'points')::bigint, pts, 'points for the ride');
  perform t.as_super();
  update public.rides set status = 'completed' where id = ride;
  perform t.as_user(cust);
  perform t.eq((public.my_wallet() ->> 'points')::bigint, pts, 'once per ride');
  res := public.book_ride(trip || jsonb_build_object('business_account', acct), 'wkey-0005', total);
  perform t.end_ride((res ->> 'ride_id')::uuid);
  perform t.eq((public.my_wallet() ->> 'points')::bigint, pts, 'none on a business account');
  perform t.eq(public.my_wallet() -> 'activity' -> 0 ->> 'label', 'Ride completed', 'points are listed');

  -- Turning points into credit: whole blocks, never more than held, once per key.
  perform t.as_super();
  insert into public.points_ledger (user_id, delta, reason, note) values (cust, 1200 - pts, 'desk', 'Welcome points');
  perform t.as_user(cust);
  perform t.fails('select public.redeem_points(300, ''rkey-0001'')', 'Points are turned into credit in blocks of 500.');
  perform t.fails('select public.redeem_points(1500, ''rkey-0001'')', 'You have 1200 points.');
  res := public.redeem_points(1000, 'rkey-0001');
  perform t.eq((res ->> 'value_minor')::bigint, 5000::bigint, '1,000 points are CA$50');
  perform t.eq((public.redeem_points(1000, 'rkey-0001') ->> 'already')::boolean, true, 'the same key is one redemption');
  w := public.my_wallet();
  perform t.eq((w ->> 'points')::bigint, 200::bigint, '200 left');
  perform t.eq((w ->> 'credit_minor')::bigint, 7500::bigint, 'credit added (2,500 left after the rides, plus 5,000)');

  -- An expired lot is not spendable.
  perform t.as_super();
  update public.wallet_credits set expires_at = now() - interval '1 minute' where user_id = cust and amount_minor = 5000
    and source = 'desk';
  perform t.as_user(cust);
  perform t.eq((public.my_wallet() ->> 'credit_minor')::bigint, 5000::bigint, 'expired credit is gone');

  -- Someone else sees only their own wallet; only the desk sees another's.
  perform t.as_user(other);
  perform t.eq((public.my_wallet() ->> 'credit_minor')::bigint, 0::bigint, 'not mine');
  perform t.fails(format('select public.admin_wallet(%L)', cust), 'This is for admins.');
  perform t.fails(format('select public.ride_detail(%L)', ride), 'This ride was not found.');
  perform t.as_user(adm);
  perform t.eq((public.admin_wallet(cust) ->> 'credit_minor')::bigint, 5000::bigint, 'the desk sees it');

  -- Plans: the desk makes them.
  perform t.fails('select public.admin_save_plan(''{"name": "Signature", "price_minor": 50000, "credit_minor": 60000, "status": "x"}'')',
    'The field status cannot be sent here.');
  perform t.fails('select public.admin_save_plan(''{"name": "S", "price_minor": 50000, "credit_minor": 60000}'')',
    'Name the plan (2 to 60 characters).');
  perform t.fails('select public.admin_save_plan(''{"name": "Signature", "price_minor": 50, "credit_minor": 60000}'')',
    'The monthly price must be between $1 and $100,000.');
  perform t.fails('select public.admin_save_plan(''{"name": "Signature", "price_minor": 50000, "credit_minor": 0}'')',
    'The monthly credit must be between $1 and $200,000.');
  perform t.fails('select public.admin_save_plan(''{"name": "Signature", "price_minor": 50000, "credit_minor": 60000, "credit_valid_days": 10}'')',
    'Plan credit lasts 30 to 365 days.');
  perform t.fails('select public.admin_save_plan(''{"name": "Signature", "price_minor": 50000, "credit_minor": 60000, "points_multiplier": 9}'')',
    'Points multiplier: 1 to 5.');
  plan := public.admin_save_plan('{"name": "Signature", "description": "CA$600 of rides each month.", "price_minor": 50000, "credit_minor": 60000, "credit_valid_days": 60, "points_multiplier": 2}');
  perform t.fails('select public.admin_save_plan(''{"name": "signature", "price_minor": 1000, "credit_minor": 1000}'')',
    'Another plan has that name.');
  perform public.admin_save_plan('{"name": "Retired", "price_minor": 1000, "credit_minor": 1000, "active": false}');
  perform t.eq(jsonb_array_length(public.admin_plans()), 2, 'the desk sees every plan');

  perform t.as_user(cust);
  w := public.my_wallet();
  perform t.eq(jsonb_array_length(w -> 'plans'), 1, 'customers see the plans on offer');
  perform t.eq((w -> 'plans' -> 0 ->> 'total_minor')::bigint, 56500::bigint, 'with tax');
  perform t.fails(format('select public.subscribe_plan(%L, 50000)', plan),
    'The plan is now CA$565.00 a month. Check it and try again.');
  perform t.fails(format('select public.subscribe_plan(%L, 1130)', (select id from public.plans where name = 'Retired')),
    'This plan is not offered any more.');
  perform public.subscribe_plan(plan, 56500);
  perform t.eq((public.subscribe_plan(plan, 56500) ->> 'already')::boolean, true, 'twice is once');
  w := public.my_wallet();
  perform t.eq(w -> 'plan' -> 'periods' -> 0 ->> 'status', 'due', 'the first month is due');
  perform t.eq((w ->> 'credit_minor')::bigint, 5000::bigint, 'no credit before it is paid');
  perform t.eq((w ->> 'points_multiplier')::int, 1, 'no bonus before it is paid');

  -- The desk records the payment; the credit arrives and points count double.
  perform t.as_user(adm);
  res := public.admin_plan_periods(true);
  perform t.eq(res -> 0 ->> 'customer_email', 'customer@example.test', 'the desk sees who owes');
  perform t.eq(res -> 0 ->> 'plan_name', 'Signature', 'and for what');
  per := (res -> 0 ->> 'id')::uuid;
  perform t.fails(format('select public.admin_mark_period_paid(%L, %L)', per, 'x'),
    'Enter the payment reference (transfer, cheque or receipt number).');
  perform public.admin_mark_period_paid(per, 'ETR 4410');
  perform public.admin_mark_period_paid(per, 'ETR 4410');
  perform t.fails(format('select public.admin_void_period(%L, %L)', per, 'Wrong'), 'A paid month cannot be voided.');
  perform t.eq(jsonb_array_length(public.admin_plan_periods(true)), 0, 'nothing due');
  perform t.eq((public.admin_plans() -> 0 ->> 'subscribers')::int, 1, 'one subscriber');
  perform t.as_user(cust);
  w := public.my_wallet();
  perform t.eq((w ->> 'credit_minor')::bigint, 65000::bigint, 'the month''s credit, once');
  perform t.eq((w ->> 'points_multiplier')::int, 2, 'double points while paid');
  res := public.book_ride(trip, 'wkey-0006', total);
  perform t.end_ride((res ->> 'ride_id')::uuid);
  perform t.eq((public.my_wallet() ->> 'points')::bigint, 200 + sub / 100 * 2, 'double points');

  -- A new month comes due; a month still unpaid when the next begins ends the plan.
  perform t.as_super();
  update public.subscriptions set started_on = (today - interval '1 month')::date where user_id = cust;
  update public.plan_periods set period_start = (today - interval '1 month')::date, period_end = today - 1;
  perform t.eq(public.renew_plans(cust), 1, 'the next month starts');
  perform t.eq((select count(*)::int from public.plan_periods where status = 'due'), 1, 'and is due');
  perform t.as_user(cust);
  perform t.eq((public.my_wallet() ->> 'points_multiplier')::int, 1, 'no bonus while the month is unpaid');
  perform t.as_super();
  update public.subscriptions set started_on = (today - interval '2 months')::date where user_id = cust;
  update public.plan_periods set period_start = (period_start - interval '1 month')::date,
    period_end = (period_end - interval '1 month')::date;
  perform public.renew_plans(cust);
  perform t.eq((select status || '/' || cancelled_reason from public.subscriptions where user_id = cust), 'cancelled/unpaid',
    'an unpaid month ends the plan');
  perform t.eq((select void_reason from public.plan_periods where status = 'void'), 'Not paid before the next month began.',
    'and voids that month');

  -- A new plan can be chosen, and ended by the customer before paying: nothing is owed; earlier credit stays.
  perform t.as_user(cust);
  perform public.subscribe_plan(plan, 56500);
  perform t.as_user(adm);
  plan2 := public.admin_save_plan('{"name": "Essential", "price_minor": 1000, "credit_minor": 1000}');
  perform t.as_user(cust);
  perform t.fails(format('select public.subscribe_plan(%L, 1130)', plan2), 'You already have a plan. End it before choosing another.');
  perform t.eq((public.cancel_plan() ->> 'months_voided')::int, 1, 'the unpaid month is voided');
  perform t.eq((select count(*)::int from public.plan_periods pp join public.subscriptions su on su.id = pp.subscription_id
    where su.user_id = cust and pp.status = 'due'), 0, 'nothing is left owing');
  perform t.eq((public.cancel_plan() ->> 'already')::boolean, true, 'ending twice is once');
  perform t.eq((public.my_wallet() ->> 'credit_minor')::bigint >= 60000, true, 'credit already given stays');

  -- Weekly schedules: what is wrong is said.
  sched := jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'pickup', yorkville, 'dropoff', pearson,
    'passengers', 1, 'bags', 1, 'weekdays', '[1, 2, 3, 4, 5, 6, 7]'::jsonb, 'time', '09:00', 'starts_on', today,
    'use_credit', true);
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || '{"mode": "now"}', 'skey-0001', total),
    'The field mode cannot be sent here.');
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || '{"weekdays": []}', 'skey-0001', total),
    'Choose at least one day.');
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || '{"weekdays": [8]}', 'skey-0001', total),
    'Choose at least one day.');
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || '{"time": "25:00"}', 'skey-0001', total),
    'Choose the pickup time.');
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || jsonb_build_object('starts_on', today - 1),
    'skey-0001', total), 'Choose when the schedule starts (today or later).');
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || jsonb_build_object('ends_on', today - 1),
    'skey-0001', total), 'The schedule must end after it starts, within a year.');
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || '{"kind": "hourly", "hours": 3}',
    'skey-0001', total), 'Weekly schedules are for trips from one place to another.');
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || jsonb_build_object('business_account', acct),
    'skey-0001', total), 'Wallet credit cannot be used on a business account.');
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched, 'skey-0001', total - 1),
    format('The price has changed to %s. Check it and set it up again.', public.cad(total)));
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || '{"dropoff": null}', 'skey-0001', total),
    'Choose a destination.');

  -- Set up: every ride in the look-ahead is booked at once, with credit while it lasts; the same key is one schedule.
  perform t.as_super();
  select count(*)::int into want from generate_series(today, today + 7, interval '1 day') d
  where public.schedule_instant(d::date, '09:00') >= now() + interval '60 minutes';
  perform t.as_user(cust);
  res := public.save_schedule(sched, 'skey-0001', total);
  sid := (res ->> 'id')::uuid;
  perform t.eq((res ->> 'booked')::int, want, 'the coming week is booked');
  perform t.eq((public.save_schedule(sched, 'skey-0001', total) ->> 'already')::boolean, true, 'twice is once');
  perform t.eq((select count(*)::int from public.rides where idempotency_key like 'sched:%'), want, 'no rides twice');
  perform t.eq((select bool_and(mode = 'reserve' and to_char(pickup_at at time zone 'America/Toronto', 'HH24:MI') = '09:00')
    from public.rides where idempotency_key like 'sched:%'), true, 'reservations at 9:00 Toronto time');
  perform t.eq((select sum(credit_used_minor) from public.rides where idempotency_key like 'sched:%') > 0, true,
    'credit was used');
  perform t.eq(jsonb_array_length(public.my_schedules() -> 0 -> 'occurrences'), want, 'the schedule lists them');
  perform t.as_super();
  perform public.wallet_tick();
  perform t.eq((select count(*)::int from public.rides where idempotency_key like 'sched:%'), want, 'the tick adds none twice');

  -- The price goes up: further rides are skipped and say why, until the customer accepts the new price.
  update public.rates set base_minor = base_minor + 1000 where category = 'black_suv';
  update public.app_settings set schedule_lookahead_days = 14;
  perform public.wallet_tick();
  perform t.as_user(cust);
  new_total := (public.quote_ride(trip) ->> 'total_minor')::bigint;
  select count(*)::int into n from jsonb_array_elements(public.my_schedules() -> 0 -> 'occurrences') o
  where o ->> 'status' = 'skipped'
    and o ->> 'note' = format('The price went up to %s. Open the schedule to accept it.', public.cad(new_total));
  perform t.eq(n, 7, 'the second week is skipped, with the reason');
  perform t.fails(format('select public.reprice_schedule(%L, %s)', sid, total),
    format('The price has changed to %s. Check it and try again.', public.cad(new_total)));
  perform t.eq((public.reprice_schedule(sid, new_total) ->> 'booked')::int, 7, 'accepting books them');

  -- Pausing stops new bookings; rides already booked stay. An ended schedule cannot come back. Only the owner.
  perform t.as_user(other);
  perform t.fails(format('select public.set_schedule_status(%L, %L)', sid, 'paused'), 'This schedule was not found.');
  perform t.as_user(cust);
  res := public.set_schedule_status(sid, 'paused');
  perform t.eq((res ->> 'rides_ahead')::int, want + 7, 'what is already booked stays');
  perform t.as_super();
  update public.app_settings set schedule_lookahead_days = 21;
  perform public.wallet_tick();
  perform t.eq((select count(*)::int from public.rides where idempotency_key like 'sched:%'), want + 7, 'paused books nothing');
  perform t.as_user(cust);
  perform t.eq((public.set_schedule_status(sid, 'active') ->> 'booked')::int, 7, 'resuming books what is coming');
  perform public.set_schedule_status(sid, 'ended');
  perform t.fails(format('select public.set_schedule_status(%L, %L)', sid, 'active'), 'This schedule has ended. Set up a new one.');
  perform t.fails(format('select public.set_schedule_status(%L, %L)', sid, 'gone'), 'This schedule cannot be changed that way.');

  -- A business account the person no longer belongs to is not used.
  perform t.as_super();
  update public.app_settings set schedule_lookahead_days = 7, schedule_max_active = 2;
  perform t.as_user(cust);
  res := public.save_schedule(sched || jsonb_build_object('business_account', acct, 'use_credit', false,
    'starts_on', today + 30), 'skey-0002', new_total);
  perform t.as_super();
  delete from public.business_members where user_id = cust;
  update public.ride_schedules set starts_on = today where id = (res ->> 'id')::uuid;
  perform public.wallet_tick();
  perform t.as_user(cust);
  perform t.eq((select count(*)::int from jsonb_array_elements(public.my_schedules() -> 0 -> 'occurrences') o
    where o ->> 'note' = 'This business account cannot be used any more.'), want, 'skipped, with the reason');
  -- The first schedule has ended, so this makes two active; a third is refused.
  perform public.save_schedule(sched || jsonb_build_object('starts_on', today + 60), 'skey-0003', new_total);
  perform t.fails(format('select public.save_schedule(%L, %L, %s)', sched || jsonb_build_object('starts_on', today + 61),
    'skey-0004', new_total), 'You can have up to 2 weekly schedules.');
end $$;

rollback;
