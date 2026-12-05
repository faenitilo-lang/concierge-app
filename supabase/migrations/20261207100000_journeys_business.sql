-- Phase 3: bespoke journeys (request, quotes from the desk, accept, cancel) and business accounts (members, booking
-- on the account, invoices). Every rule is here; the apps only show what these functions answer.

-- ---------------------------------------------------------------------------------------------------------------
-- Business accounts
-- ---------------------------------------------------------------------------------------------------------------

create table public.business_accounts (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 120),
  billing_email text not null check (billing_email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  tax_number text check (char_length(tax_number) <= 30),
  status text not null default 'pending' check (status in ('pending', 'active', 'suspended', 'rejected')),
  payment_terms_days int not null default 30 check (payment_terms_days between 0 and 90),
  review_note text check (char_length(review_note) <= 500),
  created_by uuid not null references public.profiles (id) on delete restrict,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz
);
-- One application waiting at a time per person.
create unique index business_one_pending on public.business_accounts (created_by) where status = 'pending';

create table public.business_members (
  account_id uuid not null references public.business_accounts (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  role text not null check (role in ('admin', 'booker')),
  added_at timestamptz not null default now(),
  primary key (account_id, user_id)
);
create index business_members_user_idx on public.business_members (user_id);

create table public.invoice_counters (year int primary key, last_number int not null);

create table public.invoices (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.business_accounts (id) on delete restrict,
  number text not null unique,
  period_start date not null,
  period_end date not null check (period_end >= period_start),
  lines jsonb not null,
  subtotal_minor bigint not null check (subtotal_minor >= 0),
  tax_minor bigint not null check (tax_minor >= 0),
  total_minor bigint not null check (total_minor = subtotal_minor + tax_minor),
  status text not null default 'issued' check (status in ('issued', 'paid', 'void')),
  issued_at timestamptz not null default now(),
  due_on date not null,
  paid_at timestamptz,
  paid_reference text check (char_length(paid_reference) <= 80),
  void_reason text check (char_length(void_reason) <= 300),
  check ((status = 'paid') = (paid_at is not null)),
  check ((status = 'void') = (void_reason is not null))
);
create index invoices_account_idx on public.invoices (account_id, issued_at desc);

alter table public.rides
  add column business_account_id uuid references public.business_accounts (id) on delete restrict,
  add column invoice_id uuid references public.invoices (id) on delete set null;
create index rides_business_idx on public.rides (business_account_id, pickup_at desc) where business_account_id is not null;

-- ---------------------------------------------------------------------------------------------------------------
-- Bespoke journeys
-- ---------------------------------------------------------------------------------------------------------------

create table public.journey_requests (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles (id) on delete restrict,
  business_account_id uuid references public.business_accounts (id) on delete restrict,
  idempotency_key text not null check (char_length(idempotency_key) between 8 and 80),
  occasion text not null check (occasion in ('airport', 'wedding', 'corporate', 'group', 'tour', 'other')),
  category text references public.rates (category),
  pickup jsonb not null,
  dropoff jsonb,
  starts_at timestamptz not null,
  ends_at timestamptz check (ends_at > starts_at),
  passengers int not null check (passengers between 1 and 60),
  bags int not null check (bags between 0 and 60),
  vehicles int not null default 1 check (vehicles between 1 and 20),
  notes text not null check (char_length(notes) between 10 and 1000),
  status text not null default 'requested'
    check (status in ('requested', 'quoted', 'booked', 'completed', 'cancelled', 'closed')),
  accepted_quote_id uuid,
  closed_note text check (char_length(closed_note) <= 500),
  cancelled_at timestamptz,
  cancelled_by text check (cancelled_by in ('customer', 'admin')),
  cancel_reason text check (char_length(cancel_reason) <= 300),
  cancellation_charged_minor bigint check (cancellation_charged_minor >= 0),
  completed_at timestamptz,
  invoice_id uuid references public.invoices (id) on delete set null,
  created_at timestamptz not null default now(),
  unique (customer_id, idempotency_key),
  check ((status in ('booked', 'completed')) <= (accepted_quote_id is not null))
);
create index journey_requests_customer_idx on public.journey_requests (customer_id, starts_at desc);
create index journey_requests_open_idx on public.journey_requests (status, created_at) where status in ('requested', 'quoted', 'booked');

create table public.journey_quotes (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.journey_requests (id) on delete cascade,
  category text not null references public.rates (category),
  lines jsonb not null,
  subtotal_minor bigint not null check (subtotal_minor > 0),
  tax_minor bigint not null check (tax_minor >= 0),
  total_minor bigint not null check (total_minor = subtotal_minor + tax_minor),
  -- The cancellation terms the journey is booked under.
  cancel_fee_minor bigint not null check (cancel_fee_minor >= 0 and cancel_fee_minor <= subtotal_minor + tax_minor),
  free_cancel_hours int not null check (free_cancel_hours between 0 and 720),
  valid_until timestamptz not null,
  note text check (char_length(note) <= 500),
  status text not null default 'open' check (status in ('open', 'accepted', 'withdrawn', 'superseded')),
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  accepted_at timestamptz
);
create index journey_quotes_request_idx on public.journey_quotes (request_id, created_at);
create unique index journey_quotes_one_accepted on public.journey_quotes (request_id) where status = 'accepted';
alter table public.journey_requests add constraint journey_requests_quote_fk
  foreign key (accepted_quote_id) references public.journey_quotes (id);

-- ---------------------------------------------------------------------------------------------------------------
-- Who may read what. Everything is also answered by the functions below, which are what the apps use.
-- ---------------------------------------------------------------------------------------------------------------

alter table public.business_accounts enable row level security;
alter table public.business_members enable row level security;
alter table public.invoice_counters enable row level security;
alter table public.invoices enable row level security;
alter table public.journey_requests enable row level security;
alter table public.journey_quotes enable row level security;

create policy business_members_self on public.business_members for select
  using (user_id = auth.uid() or public.is_admin());
create policy business_accounts_member on public.business_accounts for select using (
  public.is_admin() or created_by = auth.uid()
  or exists (select 1 from public.business_members m where m.account_id = business_accounts.id and m.user_id = auth.uid()));
create policy invoices_admin on public.invoices for select using (
  public.is_admin()
  or exists (select 1 from public.business_members m where m.account_id = invoices.account_id
             and m.user_id = auth.uid() and m.role = 'admin'));
create policy journey_requests_own on public.journey_requests for select
  using (customer_id = auth.uid() or public.is_admin());
create policy journey_quotes_own on public.journey_quotes for select using (
  public.is_admin()
  or exists (select 1 from public.journey_requests r where r.id = journey_quotes.request_id and r.customer_id = auth.uid()));

-- ---------------------------------------------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------------------------------------------

create function public.toronto_date(p timestamptz) returns date
language sql immutable set search_path = public, pg_temp as $$
  select (p at time zone 'America/Toronto')::date
$$;

-- This person's role on an account that can be used now (active), or null.
create function public.business_role(p_account uuid, p_user uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select m.role from public.business_members m join public.business_accounts a on a.id = m.account_id
  where m.account_id = p_account and m.user_id = p_user and a.status = 'active'
$$;

create function public.uuid_or_null(v text) returns uuid
language sql immutable set search_path = public, pg_temp as $$
  select case when v ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then v::uuid end
$$;

-- May this person see and act on this journey: whoever asked for it, or an admin of its business account.
create function public.can_manage_journey(r public.journey_requests, p_user uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select r.customer_id = p_user
      or (r.business_account_id is not null and public.business_role(r.business_account_id, p_user) = 'admin')
$$;

create function public.quote_json(q public.journey_quotes) returns jsonb
language sql stable set search_path = public, pg_temp as $$
  select jsonb_build_object('id', q.id, 'category', q.category, 'lines', q.lines, 'subtotal_minor', q.subtotal_minor,
    'tax_minor', q.tax_minor, 'total_minor', q.total_minor, 'cancel_fee_minor', q.cancel_fee_minor,
    'free_cancel_hours', q.free_cancel_hours, 'valid_until', q.valid_until, 'note', q.note,
    -- An open quote past its date reads as expired; nothing needs to run to expire it.
    'status', case when q.status = 'open' and q.valid_until < now() then 'expired' else q.status end,
    'created_at', q.created_at)
$$;

create function public.journey_json(r public.journey_requests, p_with_customer boolean) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', r.id, 'occasion', r.occasion, 'category', r.category, 'pickup', r.pickup,
    'dropoff', r.dropoff, 'starts_at', r.starts_at, 'ends_at', r.ends_at, 'passengers', r.passengers, 'bags', r.bags,
    'vehicles', r.vehicles, 'notes', r.notes, 'status', r.status, 'closed_note', r.closed_note,
    'accepted_quote_id', r.accepted_quote_id, 'cancellation_charged_minor', r.cancellation_charged_minor,
    'business_account', (select jsonb_build_object('id', a.id, 'name', a.name) from public.business_accounts a
                         where a.id = r.business_account_id),
    'booked_by', (select full_name from public.profiles where id = r.customer_id),
    'customer_email', case when p_with_customer then (select email from auth.users where id = r.customer_id) end,
    'created_at', r.created_at,
    -- The customer sees the quotes that are open, accepted or expired; the desk sees every one.
    'quotes', (select coalesce(jsonb_agg(public.quote_json(q) order by q.created_at), '[]')
               from public.journey_quotes q where q.request_id = r.id
                 and (p_with_customer or q.status in ('open', 'accepted'))))
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Booking a ride on a business account: book_ride reads p.business_account (unchanged otherwise)
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.book_ride(p jsonb, p_idempotency_key text, p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  q jsonb;
  v_id uuid;
  v_existing public.rides;
  v_account uuid;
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

  q := public.quote_ride(p);
  if jsonb_array_length(q -> 'errors') > 0 then
    raise exception '%', q -> 'errors' ->> 0 using errcode = 'P0001';
  end if;
  if (q ->> 'total_minor')::bigint <> p_expected_total_minor then
    raise exception 'The price has changed to %. Check it and book again.', public.cad((q ->> 'total_minor')::bigint)
      using errcode = 'P0001';
  end if;

  insert into public.rides (customer_id, idempotency_key, category, kind, mode, pickup, dropoff, pickup_at, hours,
    passengers, bags, km, minutes, lines, subtotal_minor, tax_minor, total_minor, cancel_fee_minor, free_cancel_minutes,
    business_account_id)
  values (me, p_idempotency_key, q ->> 'category', q ->> 'kind', q ->> 'mode', q -> 'pickup',
    nullif(q -> 'dropoff', 'null'::jsonb), (q ->> 'pickup_at')::timestamptz, (q ->> 'hours')::int,
    (q ->> 'passengers')::int, (q ->> 'bags')::int, (q ->> 'km')::numeric, (q ->> 'minutes')::int, q -> 'lines',
    (q ->> 'subtotal_minor')::bigint, (q ->> 'tax_minor')::bigint, (q ->> 'total_minor')::bigint,
    (q ->> 'cancel_fee_minor')::bigint, (q ->> 'free_cancel_minutes')::int, v_account)
  on conflict (customer_id, idempotency_key) do nothing
  returning id into v_id;
  if v_id is null then -- the same key arrived twice at once
    select * into v_existing from public.rides where customer_id = me and idempotency_key = p_idempotency_key;
    return jsonb_build_object('ride_id', v_existing.id, 'status', v_existing.status, 'already', true);
  end if;
  perform public.log_ride(v_id, 'customer', null, 'searching',
    case when v_account is null then 'Booked.' else 'Booked on a business account.' end);
  perform public.offer_next(v_id);
  return jsonb_build_object('ride_id', v_id, 'status', (select status from public.rides where id = v_id),
    'already', false);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Journeys: the customer
-- ---------------------------------------------------------------------------------------------------------------

-- p: {occasion, category?, pickup, dropoff?, starts_at, ends_at?, passengers, bags, vehicles, notes, business_account?}
create function public.request_journey(p jsonb, p_idempotency_key text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  k text;
  v_existing public.journey_requests;
  v_pickup jsonb := public.clean_place(p -> 'pickup');
  v_dropoff jsonb := public.clean_place(p -> 'dropoff');
  v_starts timestamptz;
  v_ends timestamptz;
  v_passengers int := public.int_or_null(p -> 'passengers');
  v_bags int := coalesce(public.int_or_null(p -> 'bags'), 0);
  v_vehicles int := coalesce(public.int_or_null(p -> 'vehicles'), 1);
  v_notes text := trim(coalesce(p ->> 'notes', ''));
  v_account uuid;
  v_id uuid;
begin
  if me is null or not exists (select 1 from public.profiles where id = me) then
    raise exception 'Sign in to ask for a quote.' using errcode = 'P0001';
  end if;
  if p_idempotency_key is null or char_length(p_idempotency_key) not between 8 and 80 then
    raise exception 'This request could not be sent. Try again.' using errcode = 'P0001';
  end if;
  select * into v_existing from public.journey_requests where customer_id = me and idempotency_key = p_idempotency_key;
  if v_existing.id is not null then return jsonb_build_object('id', v_existing.id, 'already', true); end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('occasion', 'category', 'pickup', 'dropoff', 'starts_at', 'ends_at', 'passengers', 'bags', 'vehicles',
                 'notes', 'business_account') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  if coalesce(p ->> 'occasion', '') not in ('airport', 'wedding', 'corporate', 'group', 'tour', 'other') then
    raise exception 'Choose the occasion.' using errcode = 'P0001';
  end if;
  if p ? 'category' and jsonb_typeof(p -> 'category') <> 'null'
     and not exists (select 1 from public.rates where category = p ->> 'category' and active) then
    raise exception 'Choose a car class.' using errcode = 'P0001';
  end if;
  if v_pickup is null then raise exception 'Choose where the journey starts.' using errcode = 'P0001'; end if;
  if p ? 'dropoff' and jsonb_typeof(p -> 'dropoff') <> 'null' and v_dropoff is null then
    raise exception 'The destination could not be read. Choose it again.' using errcode = 'P0001';
  end if;
  begin
    v_starts := (p ->> 'starts_at')::timestamptz;
    v_ends := (p ->> 'ends_at')::timestamptz;
  exception when others then
    raise exception 'Choose the date and time.' using errcode = 'P0001';
  end;
  if v_starts is null or v_starts < now() + interval '24 hours' then
    raise exception 'Bespoke journeys are arranged at least 24 hours ahead. For sooner, book a ride.' using errcode = 'P0001';
  end if;
  if v_starts > now() + interval '365 days' then
    raise exception 'Choose a date within the next year.' using errcode = 'P0001';
  end if;
  if v_ends is not null and (v_ends <= v_starts or v_ends > v_starts + interval '14 days') then
    raise exception 'The journey must end after it starts, within 14 days.' using errcode = 'P0001';
  end if;
  if v_passengers is null or v_passengers not between 1 and 60 then
    raise exception 'Passengers: 1 to 60.' using errcode = 'P0001';
  end if;
  if v_bags not between 0 and 60 then raise exception 'Bags: 0 to 60.' using errcode = 'P0001'; end if;
  if v_vehicles not between 1 and 20 then raise exception 'Cars: 1 to 20.' using errcode = 'P0001'; end if;
  if char_length(v_notes) not between 10 and 1000 then
    raise exception 'Tell us about the journey in a few words (up to 1,000 characters).' using errcode = 'P0001';
  end if;
  if p ? 'business_account' and jsonb_typeof(p -> 'business_account') <> 'null' then
    v_account := public.uuid_or_null(p ->> 'business_account');
    if v_account is null or public.business_role(v_account, me) is null then
      raise exception 'This business account cannot be used. Choose another way to pay.' using errcode = 'P0001';
    end if;
  end if;

  insert into public.journey_requests (customer_id, business_account_id, idempotency_key, occasion, category, pickup,
    dropoff, starts_at, ends_at, passengers, bags, vehicles, notes)
  values (me, v_account, p_idempotency_key, p ->> 'occasion', nullif(p ->> 'category', ''), v_pickup, v_dropoff,
    v_starts, v_ends, v_passengers, v_bags, v_vehicles, v_notes)
  on conflict (customer_id, idempotency_key) do nothing
  returning id into v_id;
  if v_id is null then
    select id into v_id from public.journey_requests where customer_id = me and idempotency_key = p_idempotency_key;
    return jsonb_build_object('id', v_id, 'already', true);
  end if;
  return jsonb_build_object('id', v_id, 'already', false);
end $$;

-- The journeys this person asked for, and those of business accounts they administer.
create function public.my_journeys() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return (select coalesce(jsonb_agg(public.journey_json(r, false) order by r.starts_at desc), '[]')
    from (select * from public.journey_requests r
          where r.customer_id = me
             or (r.business_account_id is not null and public.business_role(r.business_account_id, me) = 'admin')
          order by r.starts_at desc limit 200) r);
end $$;

create function public.accept_journey_quote(p_quote uuid, p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  q public.journey_quotes;
  r public.journey_requests;
begin
  select * into q from public.journey_quotes where id = p_quote;
  select * into r from public.journey_requests where id = q.request_id for update;
  if q.id is null or r.id is null or not public.can_manage_journey(r, auth.uid()) then
    raise exception 'This quote was not found.' using errcode = 'P0001';
  end if;
  select * into q from public.journey_quotes where id = p_quote for update;
  if q.status = 'accepted' then return jsonb_build_object('status', 'booked', 'already', true); end if;
  if q.status <> 'open' or r.status <> 'quoted' then
    raise exception 'This quote is no longer available.' using errcode = 'P0001';
  end if;
  if q.valid_until < now() then
    raise exception 'This quote has expired. Ask the desk for a new one.' using errcode = 'P0001';
  end if;
  if q.total_minor <> coalesce(p_expected_total_minor, -1) then
    raise exception 'This quote is %. Check it and accept again.', public.cad(q.total_minor) using errcode = 'P0001';
  end if;
  update public.journey_quotes set status = 'accepted', accepted_at = now() where id = q.id;
  update public.journey_quotes set status = 'superseded' where request_id = r.id and status = 'open';
  update public.journey_requests set status = 'booked', accepted_quote_id = q.id where id = r.id;
  return jsonb_build_object('status', 'booked', 'already', false);
end $$;

create function public.journey_cancel_terms(p_request uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  r public.journey_requests;
  q public.journey_quotes;
  v_late boolean;
begin
  select * into r from public.journey_requests where id = p_request;
  if r.id is null or not (public.can_manage_journey(r, auth.uid()) or public.is_admin()) then
    raise exception 'This journey was not found.' using errcode = 'P0001';
  end if;
  if r.status in ('requested', 'quoted') then
    return jsonb_build_object('can_cancel', true, 'fee_minor', 0, 'message', 'Nothing is booked yet, so cancelling is free.');
  end if;
  if r.status <> 'booked' or r.starts_at <= now() then
    return jsonb_build_object('can_cancel', false, 'fee_minor', 0,
      'message', case when r.status = 'booked' then 'Your journey has started. Call the desk.' else 'This journey is over.' end);
  end if;
  select * into q from public.journey_quotes where id = r.accepted_quote_id;
  v_late := now() > r.starts_at - make_interval(hours => q.free_cancel_hours);
  return jsonb_build_object('can_cancel', true, 'fee_minor', case when v_late then q.cancel_fee_minor else 0 end,
    'message', case when v_late
      then format('Cancelling now costs %s: it is less than %s hours before the journey.', public.cad(q.cancel_fee_minor),
                  q.free_cancel_hours)
      else format('Cancelling now is free (until %s hours before the journey).', q.free_cancel_hours) end);
end $$;

create function public.cancel_journey(p_request uuid, p_expected_fee_minor bigint, p_reason text default null)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.journey_requests;
  t jsonb;
  v_fee bigint;
  v_by text;
begin
  select * into r from public.journey_requests where id = p_request for update;
  if r.id is null or not (public.can_manage_journey(r, auth.uid()) or public.is_admin()) then
    raise exception 'This journey was not found.' using errcode = 'P0001';
  end if;
  if r.status = 'cancelled' then
    return jsonb_build_object('status', 'cancelled', 'fee_minor', coalesce(r.cancellation_charged_minor, 0), 'already', true);
  end if;
  t := public.journey_cancel_terms(p_request);
  if not (t ->> 'can_cancel')::boolean then raise exception '%', t ->> 'message' using errcode = 'P0001'; end if;
  v_fee := (t ->> 'fee_minor')::bigint;
  if v_fee <> coalesce(p_expected_fee_minor, -1) then
    raise exception 'The cancellation fee is now %. Check it and try again.', public.cad(v_fee) using errcode = 'P0001';
  end if;
  v_by := case when public.can_manage_journey(r, auth.uid()) then 'customer' else 'admin' end;
  update public.journey_quotes set status = 'withdrawn' where request_id = r.id and status = 'open';
  update public.journey_requests set status = 'cancelled', cancelled_at = now(), cancelled_by = v_by,
    cancel_reason = left(nullif(trim(p_reason), ''), 300), cancellation_charged_minor = v_fee
  where id = r.id;
  if v_by = 'admin' then
    perform public.audit('cancel_journey', r.id::text, jsonb_build_object('fee_minor', v_fee, 'reason', p_reason));
  end if;
  return jsonb_build_object('status', 'cancelled', 'fee_minor', v_fee, 'already', false);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Journeys: the desk
-- ---------------------------------------------------------------------------------------------------------------

create function public.admin_journeys(p_open_only boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(public.journey_json(r, true) order by r.starts_at), '[]')
    from (select * from public.journey_requests
          where not p_open_only or status in ('requested', 'quoted', 'booked')
          order by starts_at limit 300) r);
end $$;

-- p: {category, lines: [{label, amount_minor}], valid_days, cancel_fee_minor, free_cancel_hours, note?}.
-- The server adds the tax line and the totals.
create function public.admin_quote_journey(p_request uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.journey_requests;
  s public.app_settings;
  k text;
  l jsonb;
  v_lines jsonb := '[]';
  v_sub bigint := 0;
  v_tax bigint;
  v_days int := public.int_or_null(p -> 'valid_days');
  v_fee bigint;
  v_free int := public.int_or_null(p -> 'free_cancel_hours');
  v_note text := nullif(trim(coalesce(p ->> 'note', '')), '');
  v_id uuid;
begin
  perform public.require_admin();
  select * into s from public.app_settings;
  select * into r from public.journey_requests where id = p_request for update;
  if r.id is null then raise exception 'That request was not found.' using errcode = 'P0001'; end if;
  if r.status not in ('requested', 'quoted') then
    raise exception 'This request is no longer waiting for a quote.' using errcode = 'P0001';
  end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('category', 'lines', 'valid_days', 'cancel_fee_minor', 'free_cancel_hours', 'note') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  if not exists (select 1 from public.rates where category = p ->> 'category') then
    raise exception 'Choose the car class.' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p -> 'lines') is distinct from 'array' or jsonb_array_length(p -> 'lines') not between 1 and 12 then
    raise exception 'Add 1 to 12 lines.' using errcode = 'P0001';
  end if;
  for l in select * from jsonb_array_elements(p -> 'lines') loop
    if char_length(trim(coalesce(l ->> 'label', ''))) not between 1 and 120
       or jsonb_typeof(l -> 'amount_minor') is distinct from 'number'
       or (l ->> 'amount_minor')::numeric <> trunc((l ->> 'amount_minor')::numeric)
       or (l ->> 'amount_minor')::numeric not between 0 and 100000000 then
      raise exception 'Each line needs a description and an amount.' using errcode = 'P0001';
    end if;
    v_sub := v_sub + (l ->> 'amount_minor')::bigint;
    v_lines := v_lines || jsonb_build_object('label', trim(l ->> 'label'), 'amount_minor', (l ->> 'amount_minor')::bigint,
      'kind', 'service');
  end loop;
  if v_sub <= 0 then raise exception 'The quote must be more than $0.' using errcode = 'P0001'; end if;
  v_tax := (v_sub * s.tax_bps + 5000) / 10000;
  v_lines := v_lines || jsonb_build_object('label', s.tax_label, 'amount_minor', v_tax, 'kind', 'tax');
  if v_days is null or v_days not between 1 and 30 then
    raise exception 'A quote is valid for 1 to 30 days.' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p -> 'cancel_fee_minor') is distinct from 'number'
     or (p ->> 'cancel_fee_minor')::numeric <> trunc((p ->> 'cancel_fee_minor')::numeric)
     or (p ->> 'cancel_fee_minor')::numeric < 0 or (p ->> 'cancel_fee_minor')::numeric > v_sub + v_tax then
    raise exception 'The cancellation fee must be between $0 and the quote''s total.' using errcode = 'P0001';
  end if;
  v_fee := (p ->> 'cancel_fee_minor')::bigint;
  if v_free is null or v_free not between 0 and 720 then
    raise exception 'Free cancellation: 0 to 720 hours before the journey.' using errcode = 'P0001';
  end if;
  if char_length(v_note) > 500 then raise exception 'Keep the note under 500 characters.' using errcode = 'P0001'; end if;
  if (select count(*) from public.journey_quotes where request_id = r.id and status = 'open' and valid_until >= now()) >= 3 then
    raise exception 'Withdraw a quote before sending a fourth.' using errcode = 'P0001';
  end if;
  insert into public.journey_quotes (request_id, category, lines, subtotal_minor, tax_minor, total_minor, cancel_fee_minor,
    free_cancel_hours, valid_until, note, created_by)
  values (r.id, p ->> 'category', v_lines, v_sub, v_tax, v_sub + v_tax, v_fee, v_free,
    least(now() + make_interval(days => v_days), r.starts_at), v_note, auth.uid())
  returning id into v_id;
  update public.journey_requests set status = 'quoted' where id = r.id;
  perform public.audit('quote_journey', r.id::text, jsonb_build_object('quote', v_id, 'total_minor', v_sub + v_tax));
  return v_id;
end $$;

create function public.admin_withdraw_quote(p_quote uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  q public.journey_quotes;
begin
  perform public.require_admin();
  select * into q from public.journey_quotes where id = p_quote for update;
  if q.id is null then raise exception 'That quote was not found.' using errcode = 'P0001'; end if;
  if q.status = 'withdrawn' then return; end if;
  if q.status <> 'open' then raise exception 'Only an open quote can be withdrawn.' using errcode = 'P0001'; end if;
  update public.journey_quotes set status = 'withdrawn' where id = q.id;
  update public.journey_requests set status = 'requested'
  where id = q.request_id and status = 'quoted'
    and not exists (select 1 from public.journey_quotes where request_id = q.request_id and status = 'open');
  perform public.audit('withdraw_quote', q.request_id::text, jsonb_build_object('quote', q.id));
end $$;

-- The desk cannot arrange it: says why, withdraws open quotes.
create function public.admin_close_journey(p_request uuid, p_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.journey_requests;
begin
  perform public.require_admin();
  select * into r from public.journey_requests where id = p_request for update;
  if r.id is null then raise exception 'That request was not found.' using errcode = 'P0001'; end if;
  if r.status not in ('requested', 'quoted') then
    raise exception 'Only a request not yet booked can be closed.' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p_note, ''))) < 3 then
    raise exception 'Say why, so the customer knows.' using errcode = 'P0001';
  end if;
  update public.journey_quotes set status = 'withdrawn' where request_id = r.id and status = 'open';
  update public.journey_requests set status = 'closed', closed_note = left(trim(p_note), 500) where id = r.id;
  perform public.audit('close_journey', r.id::text, jsonb_build_object('note', p_note));
end $$;

create function public.admin_complete_journey(p_request uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.journey_requests;
begin
  perform public.require_admin();
  select * into r from public.journey_requests where id = p_request for update;
  if r.id is null then raise exception 'That request was not found.' using errcode = 'P0001'; end if;
  if r.status = 'completed' then return; end if;
  if r.status <> 'booked' then raise exception 'Only a booked journey can be completed.' using errcode = 'P0001'; end if;
  if r.starts_at > now() then raise exception 'This journey has not started yet.' using errcode = 'P0001'; end if;
  update public.journey_requests set status = 'completed', completed_at = now() where id = r.id;
  perform public.audit('complete_journey', r.id::text, '{}');
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Business accounts: the customer side
-- ---------------------------------------------------------------------------------------------------------------

-- p: {name, billing_email, tax_number?}. Sending again while it waits changes the same application.
create function public.apply_business_account(p jsonb) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  k text;
  v_name text := trim(coalesce(p ->> 'name', ''));
  v_email text := lower(trim(coalesce(p ->> 'billing_email', '')));
  v_tax text := nullif(trim(coalesce(p ->> 'tax_number', '')), '');
  v_id uuid;
begin
  if me is null or not exists (select 1 from public.profiles where id = me) then
    raise exception 'Sign in first.' using errcode = 'P0001';
  end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('name', 'billing_email', 'tax_number') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  if char_length(v_name) not between 2 and 120 then
    raise exception 'Enter the company name (2 to 120 characters).' using errcode = 'P0001';
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Enter the email invoices go to.' using errcode = 'P0001';
  end if;
  if char_length(v_tax) > 30 then raise exception 'Check the tax number.' using errcode = 'P0001'; end if;
  select id into v_id from public.business_accounts where created_by = me and status = 'pending' for update;
  if v_id is not null then
    update public.business_accounts set name = v_name, billing_email = v_email, tax_number = v_tax where id = v_id;
    return v_id;
  end if;
  insert into public.business_accounts (name, billing_email, tax_number, created_by)
  values (v_name, v_email, v_tax, me) returning id into v_id;
  insert into public.business_members (account_id, user_id, role) values (v_id, me, 'admin');
  return v_id;
end $$;

create function public.my_business_accounts() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'status', a.status, 'role', m.role,
    'review_note', a.review_note) order by a.name), '[]')
  from public.business_members m join public.business_accounts a on a.id = m.account_id
  where m.user_id = auth.uid() and a.status <> 'rejected'
$$;

-- An account as a member sees it. Bookers see their own rides and journeys on it; admins see everything,
-- including members and invoices.
create function public.business_overview(p_account uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  a public.business_accounts;
  v_role text;
  v_admin boolean;
begin
  select m.role into v_role from public.business_members m where m.account_id = p_account and m.user_id = me;
  select * into a from public.business_accounts where id = p_account;
  if a.id is null or v_role is null then raise exception 'This account was not found.' using errcode = 'P0001'; end if;
  v_admin := v_role = 'admin';
  return jsonb_build_object(
    'id', a.id, 'name', a.name, 'status', a.status, 'billing_email', a.billing_email, 'tax_number', a.tax_number,
    'payment_terms_days', a.payment_terms_days, 'review_note', a.review_note, 'role', v_role,
    'members', case when v_admin then (select coalesce(jsonb_agg(jsonb_build_object('user_id', m.user_id,
        'name', p.full_name, 'email', u.email, 'role', m.role, 'is_me', m.user_id = me) order by m.added_at), '[]')
      from public.business_members m join public.profiles p on p.id = m.user_id join auth.users u on u.id = m.user_id
      where m.account_id = a.id) else '[]'::jsonb end,
    'rides', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'status', r.status, 'category', r.category,
        'kind', r.kind, 'mode', r.mode, 'pickup', r.pickup, 'dropoff', r.dropoff, 'pickup_at', r.pickup_at,
        'hours', r.hours, 'total_minor', r.total_minor, 'final_total_minor', r.final_total_minor, 'cancellation_charged_minor', r.cancellation_charged_minor,
        'booked_by', (select full_name from public.profiles where id = r.customer_id),
        'invoiced', r.invoice_id is not null) order by r.pickup_at desc), '[]')
      from (select * from public.rides where business_account_id = a.id and (v_admin or customer_id = me)
            order by pickup_at desc limit 200) r),
    'invoices', case when v_admin then (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number,
        'period_start', i.period_start, 'period_end', i.period_end, 'lines', i.lines, 'subtotal_minor', i.subtotal_minor,
        'tax_minor', i.tax_minor, 'total_minor', i.total_minor, 'status', i.status, 'issued_at', i.issued_at,
        'due_on', i.due_on, 'paid_at', i.paid_at) order by i.issued_at desc), '[]')
      from public.invoices i where i.account_id = a.id) else '[]'::jsonb end);
end $$;

-- An admin of the account adds someone who already has a CONCIERGE account, or changes their role.
create function public.business_add_member(p_account uuid, p_email text, p_role text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  v_user uuid;
  v_old text;
begin
  if public.business_role(p_account, me) is distinct from 'admin' then
    raise exception 'Only an admin of an active account can add people.' using errcode = 'P0001';
  end if;
  if p_role is null or p_role not in ('admin', 'booker') then
    raise exception 'Choose admin or booker.' using errcode = 'P0001';
  end if;
  select id into v_user from auth.users where lower(email) = lower(trim(coalesce(p_email, '')));
  if v_user is null then
    raise exception 'Nobody with that email has a CONCIERGE account yet. Ask them to sign up first.' using errcode = 'P0001';
  end if;
  select role into v_old from public.business_members where account_id = p_account and user_id = v_user for update;
  if v_old = p_role then return 'unchanged'; end if;
  if v_old = 'admin' and (select count(*) from public.business_members where account_id = p_account and role = 'admin') = 1 then
    raise exception 'An account needs at least one admin.' using errcode = 'P0001';
  end if;
  insert into public.business_members (account_id, user_id, role) values (p_account, v_user, p_role)
  on conflict (account_id, user_id) do update set role = excluded.role;
  return case when v_old is null then 'added' else 'changed' end;
end $$;

-- An admin removes someone, or anyone leaves. Never the last admin.
create function public.business_remove_member(p_account uuid, p_user uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  v_role text;
begin
  if p_user is distinct from me and public.business_role(p_account, me) is distinct from 'admin' then
    raise exception 'Only an admin can remove people.' using errcode = 'P0001';
  end if;
  perform 1 from public.business_accounts where id = p_account for update;
  select role into v_role from public.business_members where account_id = p_account and user_id = p_user;
  if v_role is null then return; end if;
  if v_role = 'admin' and (select count(*) from public.business_members where account_id = p_account and role = 'admin') = 1 then
    raise exception 'An account needs at least one admin.' using errcode = 'P0001';
  end if;
  delete from public.business_members where account_id = p_account and user_id = p_user;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Business accounts and invoices: the desk
-- ---------------------------------------------------------------------------------------------------------------

-- What is waiting to be invoiced on an account up to a date (Toronto): completed rides and journeys, and
-- cancellations that cost a fee. Cancellation fees are shown as charged, with no tax split.
create function public.uninvoiced_lines(p_account uuid, p_until date) returns table (
  source text, source_id uuid, on_date date, label text, amount_minor bigint, tax_minor bigint)
language sql stable security definer set search_path = public, pg_temp as $$
  select 'ride', r.id, public.toronto_date(coalesce(r.completed_at, r.cancelled_at)),
    format('%s · %s%s · %s', to_char(public.toronto_date(r.pickup_at), 'Mon DD'), r.pickup ->> 'label',
      case when r.dropoff is not null then ' → ' || (r.dropoff ->> 'label') else format(' · %s h', r.hours) end,
      coalesce((select full_name from public.profiles where id = r.customer_id), 'Unknown'))
      || case when r.status = 'cancelled' then ' · cancellation fee' else '' end,
    case when r.status = 'completed' then r.subtotal_minor else r.cancellation_charged_minor end,
    case when r.status = 'completed' then r.tax_minor else 0 end
  from public.rides r
  where r.business_account_id = p_account and r.invoice_id is null
    and ((r.status = 'completed' and public.toronto_date(r.completed_at) <= p_until)
      or (r.status = 'cancelled' and r.cancellation_charged_minor > 0 and public.toronto_date(r.cancelled_at) <= p_until))
  union all
  select 'journey', j.id, public.toronto_date(coalesce(j.completed_at, j.cancelled_at)),
    format('%s · Bespoke journey (%s) from %s · %s', to_char(public.toronto_date(j.starts_at), 'Mon DD'), j.occasion,
      j.pickup ->> 'label', coalesce((select full_name from public.profiles where id = j.customer_id), 'Unknown'))
      || case when j.status = 'cancelled' then ' · cancellation fee' else '' end,
    case when j.status = 'completed' then q.subtotal_minor else j.cancellation_charged_minor end,
    case when j.status = 'completed' then q.tax_minor else 0 end
  from public.journey_requests j left join public.journey_quotes q on q.id = j.accepted_quote_id
  where j.business_account_id = p_account and j.invoice_id is null
    and ((j.status = 'completed' and public.toronto_date(j.completed_at) <= p_until)
      or (j.status = 'cancelled' and j.cancellation_charged_minor > 0 and public.toronto_date(j.cancelled_at) <= p_until))
$$;

create function public.admin_business_accounts() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'status', a.status,
      'billing_email', a.billing_email, 'tax_number', a.tax_number, 'payment_terms_days', a.payment_terms_days,
      'review_note', a.review_note, 'created_at', a.created_at,
      'applicant', (select jsonb_build_object('name', p.full_name, 'email', u.email)
                    from public.profiles p join auth.users u on u.id = p.id where p.id = a.created_by),
      'members', (select count(*) from public.business_members where account_id = a.id),
      'uninvoiced_minor', (select coalesce(sum(amount_minor + tax_minor), 0)
                           from public.uninvoiced_lines(a.id, public.toronto_today())),
      'uninvoiced_count', (select count(*) from public.uninvoiced_lines(a.id, public.toronto_today())),
      'invoices', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number,
          'period_start', i.period_start, 'period_end', i.period_end, 'lines', i.lines,
          'subtotal_minor', i.subtotal_minor, 'tax_minor', i.tax_minor, 'total_minor', i.total_minor,
          'status', i.status, 'issued_at', i.issued_at, 'due_on', i.due_on, 'paid_at', i.paid_at,
          'paid_reference', i.paid_reference, 'void_reason', i.void_reason) order by i.issued_at desc), '[]')
        from public.invoices i where i.account_id = a.id))
    order by case a.status when 'pending' then 0 when 'active' then 1 when 'suspended' then 2 else 3 end, a.name), '[]')
    from public.business_accounts a);
end $$;

-- pending -> active or rejected (with a note); active <-> suspended. Terms (days to pay) may be set when activating.
create function public.admin_set_business_status(p_account uuid, p_status text, p_note text default null,
  p_terms_days int default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  a public.business_accounts;
begin
  perform public.require_admin();
  select * into a from public.business_accounts where id = p_account for update;
  if a.id is null then raise exception 'That account was not found.' using errcode = 'P0001'; end if;
  if a.status = p_status then return; end if;
  if not ((a.status = 'pending' and p_status in ('active', 'rejected'))
       or (a.status = 'active' and p_status = 'suspended')
       or (a.status = 'suspended' and p_status = 'active')) then
    raise exception 'An account that is % cannot become %.', a.status, coalesce(p_status, 'that') using errcode = 'P0001';
  end if;
  if p_status in ('rejected', 'suspended') and char_length(trim(coalesce(p_note, ''))) < 3 then
    raise exception 'Say why, so they know.' using errcode = 'P0001';
  end if;
  if p_terms_days is not null and p_terms_days not between 0 and 90 then
    raise exception 'Payment terms: 0 to 90 days.' using errcode = 'P0001';
  end if;
  update public.business_accounts set status = p_status, reviewed_at = now(),
    review_note = case when p_status in ('rejected', 'suspended') then left(trim(p_note), 500) else null end,
    payment_terms_days = coalesce(p_terms_days, payment_terms_days)
  where id = a.id;
  perform public.audit('business_status', a.id::text, jsonb_build_object('from', a.status, 'to', p_status, 'note', p_note));
end $$;

-- Issues one invoice for everything not yet invoiced up to p_period_end (a Toronto date, not in the future).
create function public.admin_issue_invoice(p_account uuid, p_period_end date) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  a public.business_accounts;
  v_year int := extract(year from public.toronto_today())::int;
  v_n int;
  v_number text;
  v_lines jsonb;
  v_sub bigint;
  v_tax bigint;
  v_start date;
  v_id uuid;
begin
  perform public.require_admin();
  select * into a from public.business_accounts where id = p_account for update;
  if a.id is null then raise exception 'That account was not found.' using errcode = 'P0001'; end if;
  if p_period_end is null or p_period_end > public.toronto_today() then
    raise exception 'Choose an end date that is not in the future.' using errcode = 'P0001';
  end if;
  select jsonb_agg(jsonb_build_object('label', label, 'amount_minor', amount_minor, 'tax_minor', tax_minor,
           'source', source, 'source_id', source_id, 'on_date', on_date) order by on_date, label),
         sum(amount_minor), sum(tax_minor), min(on_date)
    into v_lines, v_sub, v_tax, v_start
  from public.uninvoiced_lines(a.id, p_period_end);
  if v_lines is null then raise exception 'Nothing to invoice up to that date.' using errcode = 'P0001'; end if;
  insert into public.invoice_counters (year, last_number) values (v_year, 1)
  on conflict (year) do update set last_number = invoice_counters.last_number + 1
  returning last_number into v_n;
  v_number := format('CNC-%s-%s', v_year, lpad(v_n::text, 4, '0'));
  insert into public.invoices (account_id, number, period_start, period_end, lines, subtotal_minor, tax_minor, total_minor,
    due_on)
  values (a.id, v_number, v_start, p_period_end, v_lines, v_sub, v_tax, v_sub + v_tax,
    public.toronto_today() + a.payment_terms_days)
  returning id into v_id;
  update public.rides set invoice_id = v_id
  where id in (select (e ->> 'source_id')::uuid from jsonb_array_elements(v_lines) e where e ->> 'source' = 'ride');
  update public.journey_requests set invoice_id = v_id
  where id in (select (e ->> 'source_id')::uuid from jsonb_array_elements(v_lines) e where e ->> 'source' = 'journey');
  perform public.audit('issue_invoice', a.id::text, jsonb_build_object('invoice', v_number, 'total_minor', v_sub + v_tax));
  return jsonb_build_object('id', v_id, 'number', v_number, 'total_minor', v_sub + v_tax, 'lines', jsonb_array_length(v_lines));
end $$;

create function public.admin_mark_invoice_paid(p_invoice uuid, p_reference text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  i public.invoices;
begin
  perform public.require_admin();
  select * into i from public.invoices where id = p_invoice for update;
  if i.id is null then raise exception 'That invoice was not found.' using errcode = 'P0001'; end if;
  if i.status = 'paid' then return; end if;
  if i.status = 'void' then raise exception 'This invoice is void.' using errcode = 'P0001'; end if;
  if char_length(trim(coalesce(p_reference, ''))) not between 2 and 80 then
    raise exception 'Enter the payment reference (cheque, transfer or receipt number).' using errcode = 'P0001';
  end if;
  update public.invoices set status = 'paid', paid_at = now(), paid_reference = trim(p_reference) where id = i.id;
  perform public.audit('invoice_paid', i.number, jsonb_build_object('reference', p_reference));
end $$;

-- Voids an unpaid invoice; what it held can be invoiced again.
create function public.admin_void_invoice(p_invoice uuid, p_reason text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  i public.invoices;
begin
  perform public.require_admin();
  select * into i from public.invoices where id = p_invoice for update;
  if i.id is null then raise exception 'That invoice was not found.' using errcode = 'P0001'; end if;
  if i.status = 'void' then return; end if;
  if i.status = 'paid' then raise exception 'A paid invoice cannot be voided.' using errcode = 'P0001'; end if;
  if char_length(trim(coalesce(p_reason, ''))) < 3 then raise exception 'Say why it is void.' using errcode = 'P0001'; end if;
  update public.invoices set status = 'void', void_reason = left(trim(p_reason), 300) where id = i.id;
  update public.rides set invoice_id = null where invoice_id = i.id;
  update public.journey_requests set invoice_id = null where invoice_id = i.id;
  perform public.audit('invoice_void', i.number, jsonb_build_object('reason', p_reason));
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What the apps may call. New functions start closed; then the API ones are opened.
-- ---------------------------------------------------------------------------------------------------------------

revoke execute on function public.toronto_date(timestamptz), public.business_role(uuid, uuid), public.uuid_or_null(text),
  public.can_manage_journey(public.journey_requests, uuid), public.quote_json(public.journey_quotes),
  public.journey_json(public.journey_requests, boolean), public.uninvoiced_lines(uuid, date),
  public.request_journey(jsonb, text), public.my_journeys(), public.accept_journey_quote(uuid, bigint),
  public.journey_cancel_terms(uuid), public.cancel_journey(uuid, bigint, text),
  public.admin_journeys(boolean), public.admin_quote_journey(uuid, jsonb), public.admin_withdraw_quote(uuid),
  public.admin_close_journey(uuid, text), public.admin_complete_journey(uuid),
  public.apply_business_account(jsonb), public.my_business_accounts(), public.business_overview(uuid),
  public.business_add_member(uuid, text, text), public.business_remove_member(uuid, uuid),
  public.admin_business_accounts(), public.admin_set_business_status(uuid, text, text, int),
  public.admin_issue_invoice(uuid, date), public.admin_mark_invoice_paid(uuid, text), public.admin_void_invoice(uuid, text)
  from public, anon, authenticated;

grant execute on function
  public.request_journey(jsonb, text), public.my_journeys(), public.accept_journey_quote(uuid, bigint),
  public.journey_cancel_terms(uuid), public.cancel_journey(uuid, bigint, text),
  public.admin_journeys(boolean), public.admin_quote_journey(uuid, jsonb), public.admin_withdraw_quote(uuid),
  public.admin_close_journey(uuid, text), public.admin_complete_journey(uuid),
  public.apply_business_account(jsonb), public.my_business_accounts(), public.business_overview(uuid),
  public.business_add_member(uuid, text, text), public.business_remove_member(uuid, uuid),
  public.admin_business_accounts(), public.admin_set_business_status(uuid, text, text, int),
  public.admin_issue_invoice(uuid, date), public.admin_mark_invoice_paid(uuid, text), public.admin_void_invoice(uuid, text)
  to authenticated;
