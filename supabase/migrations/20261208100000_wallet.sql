-- Phase 4: the wallet. Rewards points, wallet credit, monthly plans and weekly ride schedules.
--
-- Points are earned when a ride or journey the person pays for themselves is completed (not on a business account, not
-- on the part paid with credit) and are turned into credit in blocks. Credit is held in lots, each with its own expiry;
-- a booking spends the lot that expires first, and a cancellation gives back what the fee did not use. A monthly plan
-- grants its credit only once that month is paid (the desk records the payment until card payments are connected); a
-- month still unpaid when the next one starts ends the plan. A weekly schedule books real reservations a few days ahead
-- and never above the price the customer agreed to when setting it up.

alter table public.app_settings
  add column points_per_dollar int not null default 1 check (points_per_dollar between 0 and 20),
  add column points_redeem_block int not null default 500 check (points_redeem_block between 100 and 100000),
  add column points_redeem_value_minor bigint not null default 2500 check (points_redeem_value_minor between 100 and 1000000),
  add column points_credit_valid_days int not null default 365 check (points_credit_valid_days between 30 and 1095),
  add column schedule_lookahead_days int not null default 7 check (schedule_lookahead_days between 1 and 30),
  add column schedule_max_active int not null default 10 check (schedule_max_active between 1 and 50);

-- ---------------------------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------------------------

create table public.points_ledger (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles (id) on delete cascade,
  delta int not null check (delta <> 0),
  reason text not null check (reason in ('ride', 'journey', 'redeem', 'desk')),
  ride_id uuid references public.rides (id) on delete set null,
  journey_id uuid references public.journey_requests (id) on delete set null,
  idempotency_key text check (char_length(idempotency_key) between 8 and 80),
  note text check (char_length(note) <= 300),
  created_at timestamptz not null default clock_timestamp()
);
create unique index points_one_per_ride on public.points_ledger (ride_id) where reason = 'ride';
create unique index points_one_per_journey on public.points_ledger (journey_id) where reason = 'journey';
create unique index points_redeem_key on public.points_ledger (user_id, idempotency_key) where idempotency_key is not null;
create index points_user_idx on public.points_ledger (user_id, id desc);

create table public.wallet_credits (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  source text not null check (source in ('plan', 'points', 'desk')),
  amount_minor bigint not null check (amount_minor > 0),
  remaining_minor bigint not null check (remaining_minor >= 0 and remaining_minor <= amount_minor),
  expires_at timestamptz,
  note text check (char_length(note) <= 300),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default clock_timestamp()
);
create index wallet_credits_user_idx on public.wallet_credits (user_id, expires_at);

alter table public.rides add column credit_used_minor bigint not null default 0 check (credit_used_minor >= 0);
alter table public.rides add constraint rides_credit_within_total check (credit_used_minor <= total_minor);

create table public.wallet_spends (
  id bigint generated always as identity primary key,
  credit_id uuid not null references public.wallet_credits (id) on delete cascade,
  ride_id uuid not null references public.rides (id) on delete cascade,
  amount_minor bigint not null check (amount_minor > 0),
  returned_minor bigint not null default 0 check (returned_minor >= 0 and returned_minor <= amount_minor),
  returned_at timestamptz,
  created_at timestamptz not null default clock_timestamp()
);
create index wallet_spends_ride_idx on public.wallet_spends (ride_id);
create index wallet_spends_credit_idx on public.wallet_spends (credit_id);

create table public.plans (
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (char_length(trim(name)) between 2 and 60),
  description text not null default '' check (char_length(description) <= 300),
  price_minor bigint not null check (price_minor between 100 and 10000000),
  credit_minor bigint not null check (credit_minor between 100 and 20000000),
  credit_valid_days int not null default 60 check (credit_valid_days between 30 and 365),
  points_multiplier int not null default 1 check (points_multiplier between 1 and 5),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  plan_id uuid not null references public.plans (id) on delete restrict,
  status text not null default 'active' check (status in ('active', 'cancelled')),
  started_on date not null,
  cancelled_at timestamptz,
  cancelled_reason text check (cancelled_reason in ('customer', 'unpaid', 'desk')),
  created_at timestamptz not null default now(),
  check ((status = 'cancelled') = (cancelled_at is not null))
);
create unique index subscriptions_one_active on public.subscriptions (user_id) where status = 'active';
create index subscriptions_user_idx on public.subscriptions (user_id, created_at desc);

-- One month of a plan. Its price and credit are copied from the plan when the month starts: a later change to the plan
-- never rewrites a month.
create table public.plan_periods (
  id uuid primary key default gen_random_uuid(),
  subscription_id uuid not null references public.subscriptions (id) on delete cascade,
  period_start date not null,
  period_end date not null check (period_end >= period_start),
  price_minor bigint not null check (price_minor >= 0),
  tax_minor bigint not null check (tax_minor >= 0),
  total_minor bigint not null check (total_minor = price_minor + tax_minor),
  credit_minor bigint not null check (credit_minor > 0),
  credit_valid_days int not null check (credit_valid_days between 30 and 365),
  status text not null default 'due' check (status in ('due', 'paid', 'void')),
  paid_at timestamptz,
  paid_reference text check (char_length(paid_reference) between 2 and 80),
  void_reason text check (char_length(void_reason) <= 300),
  credit_id uuid references public.wallet_credits (id) on delete set null,
  created_at timestamptz not null default now(),
  unique (subscription_id, period_start),
  check ((status = 'paid') = (paid_at is not null and credit_id is not null))
);
create index plan_periods_due_idx on public.plan_periods (status, period_start) where status = 'due';

create table public.ride_schedules (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles (id) on delete cascade,
  idempotency_key text not null check (char_length(idempotency_key) between 8 and 80),
  -- What quote_ride needs except the mode and the time: category, kind, pickup, dropoff, hours, passengers, bags.
  request jsonb not null,
  weekdays int[] not null check (cardinality(weekdays) between 1 and 7 and weekdays <@ array[1, 2, 3, 4, 5, 6, 7]),
  local_time time not null,
  starts_on date not null,
  ends_on date check (ends_on >= starts_on),
  business_account_id uuid references public.business_accounts (id) on delete set null,
  use_credit boolean not null default false,
  agreed_total_minor bigint not null check (agreed_total_minor > 0),
  status text not null default 'active' check (status in ('active', 'paused', 'ended')),
  created_at timestamptz not null default now(),
  unique (customer_id, idempotency_key),
  check (not (use_credit and business_account_id is not null))
);
create index ride_schedules_active_idx on public.ride_schedules (status) where status = 'active';
create index ride_schedules_customer_idx on public.ride_schedules (customer_id, created_at desc);

create table public.schedule_occurrences (
  id bigint generated always as identity primary key,
  schedule_id uuid not null references public.ride_schedules (id) on delete cascade,
  pickup_at timestamptz not null,
  ride_id uuid references public.rides (id) on delete set null,
  status text not null check (status in ('booked', 'skipped')),
  note text check (char_length(note) <= 300),
  created_at timestamptz not null default now(),
  unique (schedule_id, pickup_at),
  -- A booked occurrence keeps its row if the ride is ever deleted; a skipped one never has a ride.
  check (status = 'booked' or ride_id is null)
);

alter table public.points_ledger enable row level security;
alter table public.wallet_credits enable row level security;
alter table public.wallet_spends enable row level security;
alter table public.plans enable row level security;
alter table public.subscriptions enable row level security;
alter table public.plan_periods enable row level security;
alter table public.ride_schedules enable row level security;
alter table public.schedule_occurrences enable row level security;

create policy points_own on public.points_ledger for select using (user_id = auth.uid() or public.is_admin());
create policy credits_own on public.wallet_credits for select using (user_id = auth.uid() or public.is_admin());
create policy spends_own on public.wallet_spends for select using (
  public.is_admin() or exists (select 1 from public.wallet_credits c where c.id = credit_id and c.user_id = auth.uid()));
create policy plans_read on public.plans for select using (active or public.is_admin());
create policy subscriptions_own on public.subscriptions for select using (user_id = auth.uid() or public.is_admin());
create policy plan_periods_own on public.plan_periods for select using (
  public.is_admin() or exists (select 1 from public.subscriptions s where s.id = subscription_id and s.user_id = auth.uid()));
create policy schedules_own on public.ride_schedules for select using (customer_id = auth.uid() or public.is_admin());
create policy occurrences_own on public.schedule_occurrences for select using (
  public.is_admin() or exists (select 1 from public.ride_schedules s where s.id = schedule_id and s.customer_id = auth.uid()));

-- ---------------------------------------------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------------------------------------------

-- Midnight in Toronto at the start of a day (when a lot that is valid "until" the day before stops).
create function public.toronto_midnight(p date) returns timestamptz
language sql immutable set search_path = public, pg_temp as $$
  select p::timestamp at time zone 'America/Toronto'
$$;

-- One person's wallet operations happen one at a time (redeem, spend, give back, grant). Wallet rows are stamped
-- with clock_timestamp(), so the history keeps its true order even within one transaction.
create function public.lock_wallet(p_user uuid) returns void
language sql security definer set search_path = public, pg_temp as $$
  select 1 from public.profiles where id = p_user for update
$$;

create function public.points_balance(p_user uuid) returns bigint
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(delta), 0) from public.points_ledger where user_id = p_user
$$;

create function public.credit_available(p_user uuid) returns bigint
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(remaining_minor), 0) from public.wallet_credits
  where user_id = p_user and remaining_minor > 0 and (expires_at is null or expires_at > now())
$$;

-- The points multiplier of the person's plan: only while the plan is active and its latest month is paid.
create function public.points_multiplier(p_user uuid) returns int
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((
    select p.points_multiplier from public.subscriptions s
    join public.plans p on p.id = s.plan_id
    where s.user_id = p_user and s.status = 'active'
      and (select pp.status from public.plan_periods pp where pp.subscription_id = s.id
           order by pp.period_start desc limit 1) = 'paid'), 1)
$$;

create function public.add_credit(p_user uuid, p_source text, p_amount bigint, p_valid_days int, p_note text)
returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_id uuid;
begin
  insert into public.wallet_credits (user_id, source, amount_minor, remaining_minor, expires_at, note, created_by)
  values (p_user, p_source, p_amount, p_amount,
    case when p_valid_days is not null then public.toronto_midnight(public.toronto_today() + p_valid_days + 1) end,
    left(p_note, 300), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- Spends p_amount of the person's credit on a ride, the lot that expires first first. The wallet must be locked.
create function public.spend_credit(p_user uuid, p_ride uuid, p_amount bigint) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c record;
  v_left bigint := p_amount;
  v_take bigint;
begin
  for c in select id, remaining_minor from public.wallet_credits
           where user_id = p_user and remaining_minor > 0 and (expires_at is null or expires_at > now())
           order by expires_at nulls last, created_at, id loop
    exit when v_left = 0;
    v_take := least(v_left, c.remaining_minor);
    update public.wallet_credits set remaining_minor = remaining_minor - v_take where id = c.id;
    insert into public.wallet_spends (credit_id, ride_id, amount_minor) values (c.id, p_ride, v_take);
    v_left := v_left - v_take;
  end loop;
  if v_left > 0 then
    raise exception 'Your wallet has % now. Check it and book again.', public.cad(public.credit_available(p_user))
      using errcode = 'P0001';
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Booking with credit: one place makes a ride, for book_ride and for weekly schedules
-- ---------------------------------------------------------------------------------------------------------------

-- Makes the ride priced by q (a quote_ride answer without errors) for p_customer, spending p_credit of their wallet.
-- Returns the new ride, or null when the key was already used (the caller looks the ride up).
create function public.place_ride(p_customer uuid, q jsonb, p_key text, p_account uuid, p_credit bigint, p_note text)
returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_id uuid;
  v_total bigint := (q ->> 'total_minor')::bigint;
begin
  if p_credit < 0 then raise exception 'This booking could not be sent. Try again.' using errcode = 'P0001'; end if;
  if p_credit > 0 and p_account is not null then
    raise exception 'Wallet credit cannot be used on a business account.' using errcode = 'P0001';
  end if;
  if p_credit > v_total then
    raise exception 'Wallet credit cannot be more than the ride.' using errcode = 'P0001';
  end if;
  if p_credit > 0 then
    perform public.lock_wallet(p_customer);
    if p_credit > public.credit_available(p_customer) then
      raise exception 'Your wallet has % now. Check it and book again.', public.cad(public.credit_available(p_customer))
        using errcode = 'P0001';
    end if;
  end if;
  insert into public.rides (customer_id, idempotency_key, category, kind, mode, pickup, dropoff, pickup_at, hours,
    passengers, bags, km, minutes, lines, subtotal_minor, tax_minor, total_minor, cancel_fee_minor, free_cancel_minutes,
    business_account_id, credit_used_minor)
  values (p_customer, p_key, q ->> 'category', q ->> 'kind', q ->> 'mode', q -> 'pickup',
    nullif(q -> 'dropoff', 'null'::jsonb), (q ->> 'pickup_at')::timestamptz, (q ->> 'hours')::int,
    (q ->> 'passengers')::int, (q ->> 'bags')::int, (q ->> 'km')::numeric, (q ->> 'minutes')::int, q -> 'lines',
    (q ->> 'subtotal_minor')::bigint, (q ->> 'tax_minor')::bigint, v_total,
    (q ->> 'cancel_fee_minor')::bigint, (q ->> 'free_cancel_minutes')::int, p_account, p_credit)
  on conflict (customer_id, idempotency_key) do nothing
  returning id into v_id;
  if v_id is null then return null; end if;
  if p_credit > 0 then perform public.spend_credit(p_customer, v_id, p_credit); end if;
  perform public.log_ride(v_id, 'customer', null, 'searching',
    p_note || case when p_credit > 0 then format(' Wallet credit %s.', public.cad(p_credit)) else '' end);
  perform public.offer_next(v_id);
  return v_id;
end $$;

-- p as before, plus credit_minor: the wallet credit the customer saw applied (0 or absent: none). If the wallet no
-- longer holds it, nothing is booked and what it holds is said.
create or replace function public.book_ride(p jsonb, p_idempotency_key text, p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  q jsonb;
  v_id uuid;
  v_existing public.rides;
  v_account uuid;
  v_credit bigint := 0;
begin
  if me is null or not exists (select 1 from public.profiles where id = me) then
    raise exception 'Sign in to book.' using errcode = 'P0001';
  end if;
  if p_idempotency_key is null or char_length(p_idempotency_key) not between 8 and 80 then
    raise exception 'This booking could not be sent. Try again.' using errcode = 'P0001';
  end if;
  select * into v_existing from public.rides where customer_id = me and idempotency_key = p_idempotency_key;
  if v_existing.id is not null then
    return jsonb_build_object('ride_id', v_existing.id, 'status', v_existing.status, 'already', true);
  end if;
  if p ? 'business_account' and jsonb_typeof(p -> 'business_account') <> 'null' then
    v_account := public.uuid_or_null(p ->> 'business_account');
    if v_account is null or public.business_role(v_account, me) is null then
      raise exception 'This business account cannot be used. Choose another way to pay.' using errcode = 'P0001';
    end if;
  end if;
  if p ? 'credit_minor' and jsonb_typeof(p -> 'credit_minor') <> 'null' then
    v_credit := public.int_or_null(p -> 'credit_minor');
    if v_credit is null then raise exception 'This booking could not be sent. Try again.' using errcode = 'P0001'; end if;
  end if;

  q := public.quote_ride(p);
  if jsonb_array_length(q -> 'errors') > 0 then
    raise exception '%', q -> 'errors' ->> 0 using errcode = 'P0001';
  end if;
  if (q ->> 'total_minor')::bigint <> p_expected_total_minor then
    raise exception 'The price has changed to %. Check it and book again.', public.cad((q ->> 'total_minor')::bigint)
      using errcode = 'P0001';
  end if;

  v_id := public.place_ride(me, q, p_idempotency_key, v_account, v_credit,
    case when v_account is null then 'Booked.' else 'Booked on a business account.' end);
  if v_id is null then -- the same key arrived twice at once
    select * into v_existing from public.rides where customer_id = me and idempotency_key = p_idempotency_key;
    return jsonb_build_object('ride_id', v_existing.id, 'status', v_existing.status, 'already', true);
  end if;
  return jsonb_build_object('ride_id', v_id, 'status', (select status from public.rides where id = v_id),
    'already', false);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- When a ride or journey ends: points for a completed one, credit back for a cancelled one
-- ---------------------------------------------------------------------------------------------------------------

create function public.wallet_after_ride() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  s public.app_settings;
  v_points bigint;
  v_back bigint;
  v_give bigint;
  sp record;
begin
  if new.status = 'completed' and old.status <> 'completed' and new.business_account_id is null then
    select * into s from public.app_settings;
    -- Whole dollars of the fare before tax, less what wallet credit paid.
    v_points := greatest(new.subtotal_minor - new.credit_used_minor, 0) / 100 * s.points_per_dollar
                * public.points_multiplier(new.customer_id);
    if v_points > 0 then
      insert into public.points_ledger (user_id, delta, reason, ride_id)
      values (new.customer_id, v_points, 'ride', new.id) on conflict do nothing;
    end if;
  end if;
  if new.status in ('cancelled', 'no_driver') and old.status not in ('cancelled', 'no_driver')
     and new.credit_used_minor > 0 then
    -- The credit pays the cancellation fee first; the rest goes back to the lots it came from (each keeps its expiry).
    v_back := new.credit_used_minor - least(new.credit_used_minor, coalesce(new.cancellation_charged_minor, 0));
    perform public.lock_wallet(new.customer_id);
    for sp in select w.id, w.credit_id, w.amount_minor - w.returned_minor as open_minor
              from public.wallet_spends w join public.wallet_credits c on c.id = w.credit_id
              where w.ride_id = new.id and w.amount_minor > w.returned_minor
              order by c.expires_at desc nulls first, w.id desc loop
      exit when v_back = 0;
      v_give := least(v_back, sp.open_minor);
      update public.wallet_spends set returned_minor = returned_minor + v_give, returned_at = clock_timestamp() where id = sp.id;
      update public.wallet_credits set remaining_minor = remaining_minor + v_give where id = sp.credit_id;
      v_back := v_back - v_give;
    end loop;
  end if;
  return new;
end $$;

create trigger rides_wallet after update of status on public.rides
for each row execute function public.wallet_after_ride();

create function public.wallet_after_journey() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  s public.app_settings;
  v_sub bigint;
  v_points bigint;
begin
  if new.status = 'completed' and old.status <> 'completed' and new.business_account_id is null then
    select * into s from public.app_settings;
    select subtotal_minor into v_sub from public.journey_quotes where id = new.accepted_quote_id;
    v_points := coalesce(v_sub, 0) / 100 * s.points_per_dollar * public.points_multiplier(new.customer_id);
    if v_points > 0 then
      insert into public.points_ledger (user_id, delta, reason, journey_id)
      values (new.customer_id, v_points, 'journey', new.id) on conflict do nothing;
    end if;
  end if;
  return new;
end $$;

create trigger journeys_wallet after update of status on public.journey_requests
for each row execute function public.wallet_after_journey();

-- ---------------------------------------------------------------------------------------------------------------
-- Plans: months come due, are paid (credit granted) or end the plan
-- ---------------------------------------------------------------------------------------------------------------

create function public.new_period(sub public.subscriptions, p_start date) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  pl public.plans;
  s public.app_settings;
begin
  select * into pl from public.plans where id = sub.plan_id;
  select * into s from public.app_settings;
  insert into public.plan_periods (subscription_id, period_start, period_end, price_minor, tax_minor, total_minor,
    credit_minor, credit_valid_days)
  values (sub.id, p_start, (p_start + interval '1 month')::date - 1, pl.price_minor,
    (pl.price_minor * s.tax_bps + 5000) / 10000, pl.price_minor + (pl.price_minor * s.tax_bps + 5000) / 10000,
    pl.credit_minor, pl.credit_valid_days)
  on conflict (subscription_id, period_start) do nothing;
end $$;

-- Starts every month that has begun for active plans (of one person, or everyone when p_user is null). A plan whose
-- latest month is still unpaid when the next one begins ends instead: that month is voided (no credit was given).
create function public.renew_plans(p_user uuid) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  sub public.subscriptions;
  last public.plan_periods;
  v_next date;
  n int := 0;
  v_today date := public.toronto_today();
begin
  for sub in select * from public.subscriptions where status = 'active' and (p_user is null or user_id = p_user)
             for update skip locked loop
    loop
      select * into last from public.plan_periods where subscription_id = sub.id order by period_start desc limit 1;
      v_next := (sub.started_on + make_interval(months =>
        (select count(*)::int from public.plan_periods where subscription_id = sub.id)))::date;
      exit when v_next > v_today;
      if last.status = 'due' then
        update public.plan_periods set status = 'void', void_reason = 'Not paid before the next month began.'
        where id = last.id;
        update public.subscriptions set status = 'cancelled', cancelled_at = now(), cancelled_reason = 'unpaid'
        where id = sub.id;
        exit;
      end if;
      perform public.new_period(sub, v_next);
      n := n + 1;
    end loop;
  end loop;
  return n;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Weekly schedules: booking what is coming up
-- ---------------------------------------------------------------------------------------------------------------

create function public.schedule_instant(p_day date, p_time time) returns timestamptz
language sql immutable set search_path = public, pg_temp as $$
  select (p_day + p_time) at time zone 'America/Toronto'
$$;

-- Books the schedule's rides from now to the look-ahead (each once; one that cannot be booked is kept as skipped with
-- the reason). Returns how many rides were booked.
create function public.schedule_book(p_schedule uuid) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  sc public.ride_schedules;
  s public.app_settings;
  v_today date := public.toronto_today();
  d date;
  v_at timestamptz;
  q jsonb;
  v_total bigint;
  v_credit bigint;
  v_ride uuid;
  v_why text;
  n int := 0;
begin
  select * into sc from public.ride_schedules where id = p_schedule for update;
  if sc.id is null or sc.status <> 'active' then return 0; end if;
  if sc.ends_on is not null and sc.ends_on < v_today then
    update public.ride_schedules set status = 'ended' where id = sc.id;
    return 0;
  end if;
  select * into s from public.app_settings;
  for d in select g::date from generate_series(greatest(sc.starts_on, v_today),
             least(coalesce(sc.ends_on, v_today + s.schedule_lookahead_days), v_today + s.schedule_lookahead_days),
             interval '1 day') g loop
    continue when not (extract(isodow from d)::int = any (sc.weekdays));
    v_at := public.schedule_instant(d, sc.local_time);
    continue when v_at < now() + make_interval(mins => s.reserve_notice_minutes);
    continue when exists (select 1 from public.schedule_occurrences where schedule_id = sc.id and pickup_at = v_at);
    v_why := null;
    v_ride := null;
    begin
      q := public.quote_ride(sc.request || jsonb_build_object('mode', 'reserve', 'pickup_at', v_at));
      v_total := (q ->> 'total_minor')::bigint;
      if jsonb_array_length(q -> 'errors') > 0 then
        v_why := q -> 'errors' ->> 0;
      elsif v_total > sc.agreed_total_minor then
        v_why := format('The price went up to %s. Open the schedule to accept it.', public.cad(v_total));
      elsif sc.business_account_id is not null and public.business_role(sc.business_account_id, sc.customer_id) is null then
        v_why := 'This business account cannot be used any more.';
      else
        v_credit := case when sc.use_credit then least(public.credit_available(sc.customer_id), v_total) else 0 end;
        v_ride := public.place_ride(sc.customer_id, q, format('sched:%s:%s', sc.id, extract(epoch from v_at)::bigint),
          sc.business_account_id, v_credit, 'Booked from a weekly schedule.');
        if v_ride is null then v_why := 'Already booked.'; end if;
      end if;
    exception when sqlstate 'P0001' then
      v_why := sqlerrm;
      v_ride := null;
    end;
    insert into public.schedule_occurrences (schedule_id, pickup_at, ride_id, status, note)
    values (sc.id, v_at, v_ride, case when v_ride is null then 'skipped' else 'booked' end, left(v_why, 300));
    if v_ride is not null then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- Run every hour (pg_cron on Supabase): starts plan months and books what weekly schedules have coming up.
create function public.wallet_tick() returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_months int;
  v_rides int := 0;
  v_id uuid;
begin
  v_months := public.renew_plans(null);
  for v_id in select id from public.ride_schedules where status = 'active' order by created_at loop
    v_rides := v_rides + public.schedule_book(v_id);
  end loop;
  return jsonb_build_object('months_started', v_months, 'rides_booked', v_rides);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What the customer reads
-- ---------------------------------------------------------------------------------------------------------------

create function public.plan_json(pl public.plans) returns jsonb
language sql stable set search_path = public, pg_temp as $$
  select jsonb_build_object('id', pl.id, 'name', pl.name, 'description', pl.description, 'price_minor', pl.price_minor,
    'tax_minor', (pl.price_minor * s.tax_bps + 5000) / 10000,
    'total_minor', pl.price_minor + (pl.price_minor * s.tax_bps + 5000) / 10000,
    'credit_minor', pl.credit_minor, 'credit_valid_days', pl.credit_valid_days,
    'points_multiplier', pl.points_multiplier, 'active', pl.active)
  from public.app_settings s
$$;

create function public.period_json(pp public.plan_periods) returns jsonb
language sql stable set search_path = public, pg_temp as $$
  select jsonb_build_object('id', pp.id, 'period_start', pp.period_start, 'period_end', pp.period_end,
    'price_minor', pp.price_minor, 'tax_minor', pp.tax_minor, 'total_minor', pp.total_minor,
    'credit_minor', pp.credit_minor, 'status', pp.status, 'paid_reference', pp.paid_reference,
    'void_reason', pp.void_reason)
$$;

create function public.wallet_json(p_user uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'points', public.points_balance(p_user),
    'points_per_dollar', s.points_per_dollar,
    'points_multiplier', public.points_multiplier(p_user),
    'redeem_block', s.points_redeem_block,
    'redeem_value_minor', s.points_redeem_value_minor,
    'credit_minor', public.credit_available(p_user),
    'credits', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'source', c.source, 'amount_minor', c.amount_minor,
                  'remaining_minor', c.remaining_minor, 'expires_at', c.expires_at, 'note', c.note, 'created_at', c.created_at)
                  order by c.expires_at nulls last, c.created_at), '[]')
                from public.wallet_credits c
                where c.user_id = p_user and c.remaining_minor > 0 and (c.expires_at is null or c.expires_at > now())),
    'activity', (select coalesce(jsonb_agg(jsonb_build_object('at', at, 'kind', kind, 'amount', amount, 'label', label)
                   order by at desc), '[]') from (
        select l.created_at as at, 'points' as kind, l.delta::bigint as amount,
          case l.reason when 'ride' then 'Ride completed' when 'journey' then 'Journey completed'
            when 'redeem' then 'Turned into credit' else coalesce(l.note, 'From the CONCIERGE desk') end as label
        from public.points_ledger l where l.user_id = p_user
        union all
        select c.created_at, 'credit', c.amount_minor,
          case c.source when 'plan' then 'Plan credit' when 'points' then 'From points'
            else coalesce(c.note, 'From the CONCIERGE desk') end
        from public.wallet_credits c where c.user_id = p_user
        union all
        -- One line per ride, however many lots paid for it.
        select min(w.created_at), 'credit', -sum(w.amount_minor),
          'Ride on ' || to_char(r.pickup_at at time zone 'America/Toronto', 'Mon FMDD')
        from public.wallet_spends w join public.wallet_credits c on c.id = w.credit_id
        join public.rides r on r.id = w.ride_id where c.user_id = p_user
        group by r.id, r.pickup_at
        union all
        select max(w.returned_at), 'credit', sum(w.returned_minor),
          'Back from the cancelled ride on ' || to_char(r.pickup_at at time zone 'America/Toronto', 'Mon FMDD')
        from public.wallet_spends w join public.wallet_credits c on c.id = w.credit_id
        join public.rides r on r.id = w.ride_id where c.user_id = p_user and w.returned_minor > 0
        group by r.id, r.pickup_at
        order by 1 desc limit 50) x),
    'plan', (select jsonb_build_object('id', sub.id, 'status', sub.status, 'started_on', sub.started_on,
               'cancelled_reason', sub.cancelled_reason, 'plan', public.plan_json(pl),
               'periods', (select coalesce(jsonb_agg(public.period_json(pp) order by pp.period_start desc), '[]')
                           from (select * from public.plan_periods where subscription_id = sub.id
                                 order by period_start desc limit 12) pp))
             from public.subscriptions sub join public.plans pl on pl.id = sub.plan_id
             where sub.user_id = p_user order by (sub.status = 'active') desc, sub.created_at desc limit 1),
    'plans', (select coalesce(jsonb_agg(public.plan_json(pl) order by pl.price_minor), '[]')
              from public.plans pl where pl.active))
  from public.app_settings s
$$;

create function public.my_wallet() returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in to see your wallet.' using errcode = 'P0001'; end if;
  perform public.renew_plans(me);
  return public.wallet_json(me);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What the customer does
-- ---------------------------------------------------------------------------------------------------------------

-- Turns points into credit, in whole blocks. The same key twice is one redemption.
create function public.redeem_points(p_points int, p_idempotency_key text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  s public.app_settings;
  v_value bigint;
  v_credit uuid;
begin
  if me is null then raise exception 'Sign in to use your points.' using errcode = 'P0001'; end if;
  if p_idempotency_key is null or char_length(p_idempotency_key) not between 8 and 80 then
    raise exception 'This could not be sent. Try again.' using errcode = 'P0001';
  end if;
  select * into s from public.app_settings;
  perform public.lock_wallet(me);
  if exists (select 1 from public.points_ledger where user_id = me and idempotency_key = p_idempotency_key) then
    return jsonb_build_object('already', true, 'credit_minor', public.credit_available(me));
  end if;
  if p_points is null or p_points <= 0 or p_points % s.points_redeem_block <> 0 then
    raise exception 'Points are turned into credit in blocks of %.', s.points_redeem_block using errcode = 'P0001';
  end if;
  if p_points > public.points_balance(me) then
    raise exception 'You have % points.', public.points_balance(me) using errcode = 'P0001';
  end if;
  v_value := (p_points / s.points_redeem_block) * s.points_redeem_value_minor;
  insert into public.points_ledger (user_id, delta, reason, idempotency_key) values (me, -p_points, 'redeem', p_idempotency_key);
  v_credit := public.add_credit(me, 'points', v_value, s.points_credit_valid_days, null);
  return jsonb_build_object('already', false, 'value_minor', v_value, 'credit_minor', public.credit_available(me));
end $$;

-- Starts a plan; the first month is due now and its credit arrives once it is paid. p_expected_total_minor is the
-- monthly total (with tax) the customer saw.
create function public.subscribe_plan(p_plan uuid, p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  pl public.plans;
  sub public.subscriptions;
  v_total bigint;
begin
  if me is null then raise exception 'Sign in to choose a plan.' using errcode = 'P0001'; end if;
  perform public.lock_wallet(me);
  perform public.renew_plans(me);
  select * into sub from public.subscriptions where user_id = me and status = 'active';
  if sub.id is not null then
    if sub.plan_id = p_plan and sub.started_on = public.toronto_today() then
      return jsonb_build_object('subscription_id', sub.id, 'already', true);
    end if;
    raise exception 'You already have a plan. End it before choosing another.' using errcode = 'P0001';
  end if;
  select * into pl from public.plans where id = p_plan and active;
  if pl.id is null then raise exception 'This plan is not offered any more.' using errcode = 'P0001'; end if;
  v_total := (public.plan_json(pl) ->> 'total_minor')::bigint;
  if v_total <> p_expected_total_minor then
    raise exception 'The plan is now % a month. Check it and try again.', public.cad(v_total) using errcode = 'P0001';
  end if;
  insert into public.subscriptions (user_id, plan_id, started_on) values (me, pl.id, public.toronto_today())
  returning * into sub;
  perform public.new_period(sub, sub.started_on);
  return jsonb_build_object('subscription_id', sub.id, 'already', false);
end $$;

-- Ends the plan now: no more months. A month not yet paid is voided (nothing is owed); credit already given stays.
create function public.cancel_plan() returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  sub public.subscriptions;
  n int;
begin
  if me is null then raise exception 'Sign in to change your plan.' using errcode = 'P0001'; end if;
  select * into sub from public.subscriptions where user_id = me and status = 'active' for update;
  if sub.id is null then return jsonb_build_object('already', true); end if;
  update public.plan_periods set status = 'void', void_reason = 'The plan ended before this month was paid.'
  where subscription_id = sub.id and status = 'due';
  get diagnostics n = row_count;
  update public.subscriptions set status = 'cancelled', cancelled_at = now(), cancelled_reason = 'customer'
  where id = sub.id;
  return jsonb_build_object('already', false, 'months_voided', n);
end $$;

-- p: {category, kind, pickup, dropoff?, hours?, passengers, bags, weekdays: [1..7, Monday = 1], time: "HH:MM",
-- starts_on, ends_on?, business_account?, use_credit?}. p_expected_total_minor is the price per ride the customer saw.
create function public.save_schedule(p jsonb, p_idempotency_key text, p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  s public.app_settings;
  k text;
  v_days int[];
  v_time time;
  v_start date;
  v_end date;
  v_account uuid;
  v_credit boolean := coalesce((p ->> 'use_credit')::boolean, false);
  q jsonb;
  v_request jsonb;
  v_id uuid;
  v_existing uuid;
  v_today date := public.toronto_today();
begin
  if me is null then raise exception 'Sign in to set up a schedule.' using errcode = 'P0001'; end if;
  if p_idempotency_key is null or char_length(p_idempotency_key) not between 8 and 80 then
    raise exception 'This could not be sent. Try again.' using errcode = 'P0001';
  end if;
  select id into v_existing from public.ride_schedules where customer_id = me and idempotency_key = p_idempotency_key;
  if v_existing is not null then return jsonb_build_object('id', v_existing, 'already', true, 'booked', 0); end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('category', 'kind', 'pickup', 'dropoff', 'hours', 'passengers', 'bags', 'weekdays', 'time',
                 'starts_on', 'ends_on', 'business_account', 'use_credit') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  select * into s from public.app_settings;

  if jsonb_typeof(p -> 'weekdays') is distinct from 'array'
     or exists (select 1 from jsonb_array_elements(p -> 'weekdays') e
                where jsonb_typeof(e) <> 'number' or e::text !~ '^[1-7]$') then
    raise exception 'Choose at least one day.' using errcode = 'P0001';
  end if;
  select array_agg(distinct e::text::int order by e::text::int) into v_days from jsonb_array_elements(p -> 'weekdays') e;
  if v_days is null then raise exception 'Choose at least one day.' using errcode = 'P0001'; end if;
  if coalesce(p ->> 'time', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
    raise exception 'Choose the pickup time.' using errcode = 'P0001';
  end if;
  v_time := (p ->> 'time')::time;
  begin
    v_start := (p ->> 'starts_on')::date;
    v_end := (p ->> 'ends_on')::date;
  exception when others then
    raise exception 'Choose when the schedule starts.' using errcode = 'P0001';
  end;
  if v_start is null or v_start < v_today or v_start > v_today + s.reserve_max_days then
    raise exception 'Choose when the schedule starts (today or later).' using errcode = 'P0001';
  end if;
  if v_end is not null and (v_end < v_start or v_end > v_start + 366) then
    raise exception 'The schedule must end after it starts, within a year.' using errcode = 'P0001';
  end if;
  if coalesce(p ->> 'kind', 'trip') <> 'trip' then
    raise exception 'Weekly schedules are for trips from one place to another.' using errcode = 'P0001';
  end if;
  if p ? 'business_account' and jsonb_typeof(p -> 'business_account') <> 'null' then
    v_account := public.uuid_or_null(p ->> 'business_account');
    if v_account is null or public.business_role(v_account, me) is null then
      raise exception 'This business account cannot be used. Choose another way to pay.' using errcode = 'P0001';
    end if;
    if v_credit then
      raise exception 'Wallet credit cannot be used on a business account.' using errcode = 'P0001';
    end if;
  end if;

  -- The price does not depend on the day or time; any bookable time gives the price per ride.
  q := public.quote_ride((p - 'weekdays' - 'time' - 'starts_on' - 'ends_on' - 'business_account' - 'use_credit')
    || jsonb_build_object('mode', 'reserve', 'kind', 'trip', 'pickup_at', now() + interval '2 days'));
  if jsonb_array_length(q -> 'errors') > 0 then
    raise exception '%', q -> 'errors' ->> 0 using errcode = 'P0001';
  end if;
  if (q ->> 'total_minor')::bigint <> p_expected_total_minor then
    raise exception 'The price has changed to %. Check it and set it up again.', public.cad((q ->> 'total_minor')::bigint)
      using errcode = 'P0001';
  end if;
  if (select count(*) from public.ride_schedules where customer_id = me and status <> 'ended') >= s.schedule_max_active then
    raise exception 'You can have up to % weekly schedules.', s.schedule_max_active using errcode = 'P0001';
  end if;
  v_request := jsonb_build_object('category', q ->> 'category', 'kind', 'trip', 'pickup', q -> 'pickup',
    'dropoff', q -> 'dropoff', 'passengers', q -> 'passengers', 'bags', q -> 'bags');
  insert into public.ride_schedules (customer_id, idempotency_key, request, weekdays, local_time, starts_on, ends_on,
    business_account_id, use_credit, agreed_total_minor)
  values (me, p_idempotency_key, v_request, v_days, v_time, v_start, v_end, v_account, v_credit,
    (q ->> 'total_minor')::bigint)
  on conflict (customer_id, idempotency_key) do nothing
  returning id into v_id;
  if v_id is null then
    select id into v_existing from public.ride_schedules where customer_id = me and idempotency_key = p_idempotency_key;
    return jsonb_build_object('id', v_existing, 'already', true, 'booked', 0);
  end if;
  return jsonb_build_object('id', v_id, 'already', false, 'booked', public.schedule_book(v_id));
end $$;

create function public.schedule_json(sc public.ride_schedules) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', sc.id, 'status', sc.status, 'request', sc.request, 'weekdays', to_jsonb(sc.weekdays),
    'time', to_char(sc.local_time, 'HH24:MI'), 'starts_on', sc.starts_on, 'ends_on', sc.ends_on,
    'use_credit', sc.use_credit, 'agreed_total_minor', sc.agreed_total_minor,
    'business_account', (select jsonb_build_object('id', a.id, 'name', a.name) from public.business_accounts a
                         where a.id = sc.business_account_id),
    'occurrences', (select coalesce(jsonb_agg(jsonb_build_object('pickup_at', o.pickup_at, 'status', o.status,
                      'note', o.note, 'ride_id', o.ride_id, 'ride_status', r.status) order by o.pickup_at), '[]')
                    from public.schedule_occurrences o left join public.rides r on r.id = o.ride_id
                    where o.schedule_id = sc.id and o.pickup_at > now() - interval '1 day'))
$$;

create function public.my_schedules() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(public.schedule_json(sc) order by sc.status = 'ended', sc.created_at desc), '[]')
  from public.ride_schedules sc where sc.customer_id = auth.uid()
$$;

-- Pause, resume or end a schedule. Rides already booked stay booked (each can be cancelled on its own); the answer
-- says how many are still ahead.
create function public.set_schedule_status(p_schedule uuid, p_status text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  sc public.ride_schedules;
  v_booked int := 0;
begin
  select * into sc from public.ride_schedules where id = p_schedule and customer_id = auth.uid() for update;
  if sc.id is null then raise exception 'This schedule was not found.' using errcode = 'P0001'; end if;
  if p_status not in ('active', 'paused', 'ended') then
    raise exception 'This schedule cannot be changed that way.' using errcode = 'P0001';
  end if;
  if sc.status = 'ended' and p_status <> 'ended' then
    raise exception 'This schedule has ended. Set up a new one.' using errcode = 'P0001';
  end if;
  if sc.status <> p_status then
    update public.ride_schedules set status = p_status where id = sc.id;
    if p_status = 'active' then v_booked := public.schedule_book(sc.id); end if;
  end if;
  return jsonb_build_object('status', p_status, 'booked', v_booked,
    'rides_ahead', (select count(*) from public.schedule_occurrences o join public.rides r on r.id = o.ride_id
                    where o.schedule_id = sc.id and r.pickup_at > now()
                      and r.status not in ('cancelled', 'no_driver', 'completed')));
end $$;

-- Accepts today's price for a schedule whose rides were skipped because the price went up; the skipped ones still
-- ahead are tried again.
create function public.reprice_schedule(p_schedule uuid, p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  sc public.ride_schedules;
  q jsonb;
begin
  select * into sc from public.ride_schedules where id = p_schedule and customer_id = auth.uid() for update;
  if sc.id is null then raise exception 'This schedule was not found.' using errcode = 'P0001'; end if;
  if sc.status = 'ended' then raise exception 'This schedule has ended. Set up a new one.' using errcode = 'P0001'; end if;
  q := public.quote_ride(sc.request || jsonb_build_object('mode', 'reserve', 'pickup_at', now() + interval '2 days'));
  if jsonb_array_length(q -> 'errors') > 0 then
    raise exception '%', q -> 'errors' ->> 0 using errcode = 'P0001';
  end if;
  if (q ->> 'total_minor')::bigint <> p_expected_total_minor then
    raise exception 'The price has changed to %. Check it and try again.', public.cad((q ->> 'total_minor')::bigint)
      using errcode = 'P0001';
  end if;
  update public.ride_schedules set agreed_total_minor = (q ->> 'total_minor')::bigint where id = sc.id;
  delete from public.schedule_occurrences where schedule_id = sc.id and status = 'skipped' and pickup_at > now();
  return jsonb_build_object('agreed_total_minor', (q ->> 'total_minor')::bigint, 'booked', public.schedule_book(sc.id));
end $$;

-- ride_detail also says how much wallet credit a ride used.
create or replace function public.ride_detail(p_ride uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
  me uuid := auth.uid();
  v_side text;
  c public.chauffeurs;
  v public.vehicles;
  v_customer text;
begin
  select * into r from public.rides where id = p_ride;
  if r.id is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  v_side := case when public.is_admin() then 'admin' when r.customer_id = me then 'customer'
                 when r.chauffeur_id = me then 'chauffeur'
                 when exists (select 1 from public.offers where ride_id = r.id and chauffeur_id = me and status = 'pending')
                   then 'offered' end;
  if v_side is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  select * into c from public.chauffeurs where id = r.chauffeur_id;
  select * into v from public.vehicles where id = r.vehicle_id;
  select split_part(coalesce(full_name, ''), ' ', 1) into v_customer from public.profiles where id = r.customer_id;
  return jsonb_build_object(
    'id', r.id, 'side', v_side, 'status', r.status, 'category', r.category, 'kind', r.kind, 'mode', r.mode,
    'pickup', r.pickup, 'dropoff', r.dropoff, 'pickup_at', r.pickup_at, 'hours', r.hours,
    'passengers', r.passengers, 'bags', r.bags, 'km', r.km, 'minutes', r.minutes,
    'lines', r.lines, 'subtotal_minor', r.subtotal_minor, 'tax_minor', r.tax_minor, 'total_minor', r.total_minor,
    'final_total_minor', r.final_total_minor, 'cancellation_charged_minor', r.cancellation_charged_minor,
    'cancel_fee_minor', r.cancel_fee_minor, 'free_cancel_minutes', r.free_cancel_minutes,
    'credit_used_minor', case when v_side in ('customer', 'admin') then r.credit_used_minor end,
    'chauffeur', case when c.id is not null and v_side in ('customer', 'admin') then jsonb_build_object(
      'name', c.display_name,
      'lat', case when r.status in ('en_route', 'arrived', 'in_progress') then c.last_lat end,
      'lng', case when r.status in ('en_route', 'arrived', 'in_progress') then c.last_lng end,
      'seen_at', case when r.status in ('en_route', 'arrived', 'in_progress') then c.last_seen_at end) end,
    'vehicle', case when v.id is not null and v_side in ('customer', 'admin', 'chauffeur') then jsonb_build_object(
      'make', v.make, 'model', v.model, 'colour', v.colour, 'plate', v.plate) end,
    'customer_first_name', case when v_side in ('chauffeur', 'offered', 'admin') then nullif(v_customer, '') end,
    'events', (select coalesce(jsonb_agg(jsonb_build_object('at', e.at, 'status', e.to_status, 'note', e.note)
                 order by e.id), '[]') from public.ride_events e where e.ride_id = r.id));
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- The desk
-- ---------------------------------------------------------------------------------------------------------------

create function public.admin_plans() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(public.plan_json(pl) || jsonb_build_object('subscribers',
            (select count(*) from public.subscriptions s where s.plan_id = pl.id and s.status = 'active'))
            order by pl.active desc, pl.price_minor), '[]') from public.plans pl);
end $$;

-- p: {id?, name, description?, price_minor, credit_minor, credit_valid_days?, points_multiplier?, active?}. A change
-- applies to months that start afterwards; months already started keep their price and credit.
create function public.admin_save_plan(p jsonb) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  k text;
  v_id uuid := public.uuid_or_null(p ->> 'id');
  v_name text := trim(coalesce(p ->> 'name', ''));
  v_price bigint := public.int_or_null(p -> 'price_minor');
  v_credit bigint := public.int_or_null(p -> 'credit_minor');
  v_days int := coalesce(public.int_or_null(p -> 'credit_valid_days'), 60);
  v_mult int := coalesce(public.int_or_null(p -> 'points_multiplier'), 1);
begin
  perform public.require_admin();
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('id', 'name', 'description', 'price_minor', 'credit_minor', 'credit_valid_days', 'points_multiplier',
                 'active') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  if char_length(v_name) not between 2 and 60 then
    raise exception 'Name the plan (2 to 60 characters).' using errcode = 'P0001';
  end if;
  if char_length(coalesce(p ->> 'description', '')) > 300 then
    raise exception 'Keep the description under 300 characters.' using errcode = 'P0001';
  end if;
  if v_price is null or v_price not between 100 and 10000000 then
    raise exception 'The monthly price must be between $1 and $100,000.' using errcode = 'P0001';
  end if;
  if v_credit is null or v_credit not between 100 and 20000000 then
    raise exception 'The monthly credit must be between $1 and $200,000.' using errcode = 'P0001';
  end if;
  if v_days not between 30 and 365 then
    raise exception 'Plan credit lasts 30 to 365 days.' using errcode = 'P0001';
  end if;
  if v_mult not between 1 and 5 then raise exception 'Points multiplier: 1 to 5.' using errcode = 'P0001'; end if;
  if exists (select 1 from public.plans where lower(name) = lower(v_name) and id is distinct from v_id) then
    raise exception 'Another plan has that name.' using errcode = 'P0001';
  end if;
  if v_id is null then
    insert into public.plans (name, description, price_minor, credit_minor, credit_valid_days, points_multiplier, active)
    values (v_name, coalesce(trim(p ->> 'description'), ''), v_price, v_credit, v_days, v_mult,
      coalesce((p ->> 'active')::boolean, true))
    returning id into v_id;
  else
    update public.plans set name = v_name, description = coalesce(trim(p ->> 'description'), ''), price_minor = v_price,
      credit_minor = v_credit, credit_valid_days = v_days, points_multiplier = v_mult,
      active = coalesce((p ->> 'active')::boolean, active)
    where id = v_id;
    if not found then raise exception 'That plan was not found.' using errcode = 'P0001'; end if;
  end if;
  perform public.audit('save_plan', v_id::text, p);
  return v_id;
end $$;

-- Months of plans, the unpaid ones first, with who they are for.
create function public.admin_plan_periods(p_due_only boolean default true) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  perform public.renew_plans(null);
  return (select coalesce(jsonb_agg(public.period_json(pp) || jsonb_build_object(
            'plan_name', pl.name, 'customer_name', pr.full_name,
            'customer_email', (select email from auth.users u where u.id = s.user_id),
            'subscription_status', s.status)
            order by pp.status <> 'due', pp.period_start desc), '[]')
          from public.plan_periods pp
          join public.subscriptions s on s.id = pp.subscription_id
          join public.plans pl on pl.id = s.plan_id
          join public.profiles pr on pr.id = s.user_id
          where not p_due_only or pp.status = 'due');
end $$;

-- Records that a month was paid and gives its credit (valid for the plan's days from today).
create function public.admin_mark_period_paid(p_period uuid, p_reference text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  pp public.plan_periods;
  v_user uuid;
  v_credit uuid;
begin
  perform public.require_admin();
  select * into pp from public.plan_periods where id = p_period for update;
  if pp.id is null then raise exception 'That month was not found.' using errcode = 'P0001'; end if;
  if pp.status = 'paid' then return; end if;
  if pp.status = 'void' then raise exception 'This month is void.' using errcode = 'P0001'; end if;
  if char_length(trim(coalesce(p_reference, ''))) not between 2 and 80 then
    raise exception 'Enter the payment reference (transfer, cheque or receipt number).' using errcode = 'P0001';
  end if;
  select user_id into v_user from public.subscriptions where id = pp.subscription_id;
  perform public.lock_wallet(v_user);
  v_credit := public.add_credit(v_user, 'plan', pp.credit_minor, pp.credit_valid_days, null);
  update public.plan_periods set status = 'paid', paid_at = now(), paid_reference = trim(p_reference), credit_id = v_credit
  where id = pp.id;
  perform public.audit('plan_month_paid', pp.id::text, jsonb_build_object('reference', p_reference));
end $$;

create function public.admin_void_period(p_period uuid, p_reason text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  pp public.plan_periods;
begin
  perform public.require_admin();
  select * into pp from public.plan_periods where id = p_period for update;
  if pp.id is null then raise exception 'That month was not found.' using errcode = 'P0001'; end if;
  if pp.status = 'void' then return; end if;
  if pp.status = 'paid' then raise exception 'A paid month cannot be voided.' using errcode = 'P0001'; end if;
  if char_length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Say why it is void.' using errcode = 'P0001'; end if;
  update public.plan_periods set status = 'void', void_reason = left(trim(p_reason), 300) where id = pp.id;
  perform public.audit('plan_month_void', pp.id::text, jsonb_build_object('reason', p_reason));
end $$;

-- Goodwill credit from the desk (an apology, a correction). It shows in the customer's wallet with the note.
create function public.admin_grant_credit(p_user uuid, p_amount_minor bigint, p_note text, p_valid_days int default 365)
returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_id uuid;
begin
  perform public.require_admin();
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'That person was not found.' using errcode = 'P0001';
  end if;
  if p_amount_minor is null or p_amount_minor not between 100 and 10000000 then
    raise exception 'Credit must be between $1 and $100,000.' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p_note, ''))) not between 3 and 300 then
    raise exception 'Say what the credit is for (the customer sees this).' using errcode = 'P0001';
  end if;
  if p_valid_days is not null and p_valid_days not between 1 and 1095 then
    raise exception 'Credit lasts 1 to 1,095 days.' using errcode = 'P0001';
  end if;
  perform public.lock_wallet(p_user);
  v_id := public.add_credit(p_user, 'desk', p_amount_minor, p_valid_days, trim(p_note));
  perform public.audit('grant_credit', p_user::text, jsonb_build_object('amount_minor', p_amount_minor, 'note', p_note));
  return v_id;
end $$;

create function public.admin_wallet(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'That person was not found.' using errcode = 'P0001';
  end if;
  perform public.renew_plans(p_user);
  return public.wallet_json(p_user);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What the apps may call. New functions start closed; then the API ones are opened.
-- ---------------------------------------------------------------------------------------------------------------

revoke execute on function public.toronto_midnight(date), public.lock_wallet(uuid), public.points_balance(uuid),
  public.credit_available(uuid), public.points_multiplier(uuid), public.add_credit(uuid, text, bigint, int, text),
  public.spend_credit(uuid, uuid, bigint), public.place_ride(uuid, jsonb, text, uuid, bigint, text),
  public.wallet_after_ride(), public.wallet_after_journey(), public.new_period(public.subscriptions, date),
  public.renew_plans(uuid), public.schedule_instant(date, time), public.schedule_book(uuid), public.wallet_tick(),
  public.plan_json(public.plans), public.period_json(public.plan_periods), public.wallet_json(uuid),
  public.schedule_json(public.ride_schedules),
  public.my_wallet(), public.redeem_points(int, text), public.subscribe_plan(uuid, bigint), public.cancel_plan(),
  public.save_schedule(jsonb, text, bigint), public.my_schedules(), public.set_schedule_status(uuid, text),
  public.reprice_schedule(uuid, bigint),
  public.admin_plans(), public.admin_save_plan(jsonb), public.admin_plan_periods(boolean),
  public.admin_mark_period_paid(uuid, text), public.admin_void_period(uuid, text),
  public.admin_grant_credit(uuid, bigint, text, int), public.admin_wallet(uuid)
  from public, anon, authenticated;

grant execute on function
  public.my_wallet(), public.redeem_points(int, text), public.subscribe_plan(uuid, bigint), public.cancel_plan(),
  public.save_schedule(jsonb, text, bigint), public.my_schedules(), public.set_schedule_status(uuid, text),
  public.reprice_schedule(uuid, bigint),
  public.admin_plans(), public.admin_save_plan(jsonb), public.admin_plan_periods(boolean),
  public.admin_mark_period_paid(uuid, text), public.admin_void_period(uuid, text),
  public.admin_grant_credit(uuid, bigint, text, int), public.admin_wallet(uuid)
  to authenticated;
