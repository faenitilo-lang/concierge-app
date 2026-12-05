-- CONCIERGE phase 1: rides.
-- Profiles and roles, rates, chauffeurs and vehicles, quotes, bookings, offers to chauffeurs, ride states,
-- cancellation fees and an audit trail. The database decides every price, permission and state change; the apps
-- only call the functions below and show the answer. Money is whole cents (CAD); times are instants.
--
-- Stand-ins, clearly labelled until the real providers are connected (phase 1+):
--   * distance and time are estimated from the straight line between the two points (x road factor), not a route;
--   * nothing is charged: amounts are recorded, Stripe is not called.

-- ---------------------------------------------------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  role text not null default 'customer' check (role in ('customer', 'chauffeur', 'admin')),
  full_name text check (char_length(full_name) <= 120),
  phone text check (char_length(phone) <= 32),
  created_at timestamptz not null default now()
);

-- Every new sign-in gets a customer profile. Nobody can make themselves a chauffeur or an admin.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.profiles (id, full_name)
  values (new.id, nullif(left(trim(new.raw_user_meta_data ->> 'full_name'), 120), ''))
  on conflict (id) do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create function public.my_role() returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select role from public.profiles where id = auth.uid()
$$;

create function public.is_admin() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select role = 'admin' from public.profiles where id = auth.uid()), false)
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Settings and rates
-- ---------------------------------------------------------------------------------------------------------------

create table public.app_settings (
  id boolean primary key default true check (id),
  tax_bps int not null default 1300 check (tax_bps between 0 and 5000),
  tax_label text not null default 'HST 13%',
  reserve_notice_minutes int not null default 60 check (reserve_notice_minutes between 0 and 1440),
  reserve_max_days int not null default 180 check (reserve_max_days between 1 and 730),
  now_lead_minutes int not null default 10 check (now_lead_minutes between 0 and 120),
  offer_seconds_now int not null default 60 check (offer_seconds_now between 15 and 3600),
  offer_seconds_reserve int not null default 900 check (offer_seconds_reserve between 60 and 86400),
  busy_buffer_minutes int not null default 15 check (busy_buffer_minutes between 0 and 240),
  -- Straight-line distance x road_factor_permille / 1000 until real routes are connected.
  road_factor_permille int not null default 1300 check (road_factor_permille between 1000 and 3000),
  max_trip_km int not null default 500 check (max_trip_km between 1 and 5000),
  max_hours int not null default 12 check (max_hours between 1 and 48)
);
insert into public.app_settings default values;

create table public.rates (
  category text primary key check (category in ('black_suv', 'executive', 'prestige', 'group')),
  label text not null,
  seats int not null check (seats between 1 and 60),
  bags int not null check (bags between 0 and 60),
  base_minor bigint not null check (base_minor >= 0),
  per_km_minor bigint not null check (per_km_minor >= 0),
  per_min_minor bigint not null check (per_min_minor >= 0),
  min_fare_minor bigint not null check (min_fare_minor >= 0),
  hourly_minor bigint not null check (hourly_minor >= 0),
  min_hours int not null check (min_hours between 1 and 24),
  cancel_fee_minor bigint not null check (cancel_fee_minor >= 0),
  free_cancel_minutes int not null check (free_cancel_minutes between 0 and 10080),
  included_km_per_hour int not null default 25 check (included_km_per_hour >= 0),
  free_wait_minutes int not null default 10 check (free_wait_minutes >= 0),
  wait_per_min_minor bigint not null default 150 check (wait_per_min_minor >= 0),
  extra_stop_minor bigint not null default 1500 check (extra_stop_minor >= 0),
  over_km_minor bigint not null default 300 check (over_km_minor >= 0),
  active boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users (id) on delete set null
);
-- Sample rates (the prototype's). Placeholders until the business sets its own.
insert into public.rates (category, label, seats, bags, base_minor, per_km_minor, per_min_minor, min_fare_minor,
    hourly_minor, min_hours, cancel_fee_minor, free_cancel_minutes, wait_per_min_minor, extra_stop_minor, over_km_minor) values
  ('black_suv', 'Black SUV', 6, 6, 2500, 285, 75, 9500, 13500, 2, 2500, 60, 150, 1500, 300),
  ('executive', 'Executive', 3, 3, 2000, 245, 65, 8000, 11500, 2, 2000, 60, 125, 1500, 300),
  ('prestige', 'Prestige', 3, 3, 6000, 520, 130, 22500, 29500, 3, 7500, 180, 300, 3000, 500),
  ('group', 'Group', 12, 12, 4500, 390, 95, 16500, 19500, 3, 5000, 120, 200, 2000, 400);

-- ---------------------------------------------------------------------------------------------------------------
-- Chauffeurs and vehicles
-- ---------------------------------------------------------------------------------------------------------------

create table public.chauffeurs (
  id uuid primary key references public.profiles (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 60),
  approved boolean not null default false,
  online boolean not null default false,
  last_lat double precision check (last_lat between -90 and 90),
  last_lng double precision check (last_lng between -180 and 180),
  last_seen_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.vehicles (
  id uuid primary key default gen_random_uuid(),
  chauffeur_id uuid not null references public.chauffeurs (id) on delete cascade,
  category text not null references public.rates (category),
  make text not null check (char_length(make) between 1 and 40),
  model text not null check (char_length(model) between 1 and 40),
  colour text not null check (char_length(colour) between 1 and 30),
  plate text not null check (char_length(plate) between 1 and 12),
  seats int not null check (seats between 1 and 60),
  bags int not null check (bags between 0 and 60),
  approved boolean not null default false,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create index vehicles_chauffeur_idx on public.vehicles (chauffeur_id);
-- A chauffeur drives one car at a time.
create unique index vehicles_one_active on public.vehicles (chauffeur_id) where active;

-- ---------------------------------------------------------------------------------------------------------------
-- Rides, their history, and offers
-- ---------------------------------------------------------------------------------------------------------------

create type public.ride_status as enum
  ('searching', 'offered', 'accepted', 'en_route', 'arrived', 'in_progress', 'completed', 'cancelled', 'no_driver');

create table public.rides (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles (id) on delete restrict,
  idempotency_key text not null check (char_length(idempotency_key) between 8 and 80),
  category text not null references public.rates (category),
  kind text not null check (kind in ('trip', 'hourly')),
  mode text not null check (mode in ('now', 'reserve')),
  pickup jsonb not null,
  dropoff jsonb,
  pickup_at timestamptz not null,
  hours int check (hours between 1 and 48),
  passengers int not null check (passengers between 1 and 60),
  bags int not null check (bags between 0 and 60),
  km numeric(8, 1) not null check (km >= 0),
  minutes int not null check (minutes >= 0),
  lines jsonb not null,
  subtotal_minor bigint not null check (subtotal_minor >= 0),
  tax_minor bigint not null check (tax_minor >= 0),
  total_minor bigint not null check (total_minor = subtotal_minor + tax_minor),
  -- The cancellation terms the ride was booked under (a later rate change never rewrites a booking).
  cancel_fee_minor bigint not null check (cancel_fee_minor >= 0),
  free_cancel_minutes int not null check (free_cancel_minutes >= 0),
  status public.ride_status not null default 'searching',
  chauffeur_id uuid references public.chauffeurs (id) on delete set null,
  vehicle_id uuid references public.vehicles (id) on delete set null,
  accepted_at timestamptz,
  en_route_at timestamptz,
  arrived_at timestamptz,
  started_at timestamptz,
  completed_at timestamptz,
  cancelled_at timestamptz,
  cancelled_by text check (cancelled_by in ('customer', 'admin', 'system')),
  cancel_reason text check (char_length(cancel_reason) <= 300),
  cancellation_charged_minor bigint check (cancellation_charged_minor >= 0),
  final_total_minor bigint check (final_total_minor >= 0),
  created_at timestamptz not null default now(),
  unique (customer_id, idempotency_key),
  check ((kind = 'trip') = (dropoff is not null)),
  check ((kind = 'hourly') = (hours is not null)),
  check (status not in ('accepted', 'en_route', 'arrived', 'in_progress', 'completed')
         or (chauffeur_id is not null and vehicle_id is not null))
);
create index rides_customer_idx on public.rides (customer_id, pickup_at desc);
create index rides_chauffeur_idx on public.rides (chauffeur_id, pickup_at) where chauffeur_id is not null;
create index rides_open_idx on public.rides (status, pickup_at) where status in ('searching', 'offered');

create table public.ride_events (
  id bigint generated always as identity primary key,
  ride_id uuid not null references public.rides (id) on delete cascade,
  at timestamptz not null default now(),
  actor uuid references auth.users (id) on delete set null,
  actor_role text not null check (actor_role in ('customer', 'chauffeur', 'admin', 'system')),
  from_status public.ride_status,
  to_status public.ride_status,
  note text not null
);
create index ride_events_ride_idx on public.ride_events (ride_id, id);

create table public.offers (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides (id) on delete cascade,
  chauffeur_id uuid not null references public.chauffeurs (id) on delete cascade,
  vehicle_id uuid not null references public.vehicles (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined', 'expired', 'withdrawn')),
  sent_at timestamptz not null default now(),
  expires_at timestamptz not null,
  answered_at timestamptz
);
create unique index offers_one_pending_per_ride on public.offers (ride_id) where status = 'pending';
create index offers_chauffeur_idx on public.offers (chauffeur_id, status);
create index offers_pending_expiry_idx on public.offers (expires_at) where status = 'pending';

create table public.audit_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor uuid references auth.users (id) on delete set null,
  action text not null,
  target text not null,
  detail jsonb not null default '{}'
);

-- ---------------------------------------------------------------------------------------------------------------
-- Who may read what (row level security). Writes go through the functions below only.
-- ---------------------------------------------------------------------------------------------------------------

alter table public.profiles enable row level security;
alter table public.app_settings enable row level security;
alter table public.rates enable row level security;
alter table public.chauffeurs enable row level security;
alter table public.vehicles enable row level security;
alter table public.rides enable row level security;
alter table public.ride_events enable row level security;
alter table public.offers enable row level security;
alter table public.audit_log enable row level security;

revoke all on public.profiles, public.app_settings, public.rates, public.chauffeurs, public.vehicles, public.rides,
  public.ride_events, public.offers, public.audit_log from anon, authenticated;

grant select on public.rates, public.app_settings to anon, authenticated;
grant select on public.profiles, public.chauffeurs, public.vehicles, public.rides, public.ride_events, public.offers,
  public.audit_log to authenticated;
-- A person may change their own name and phone, nothing else (not their role).
grant update (full_name, phone) on public.profiles to authenticated;

create policy rates_read on public.rates for select using (true);
create policy settings_read on public.app_settings for select using (true);

create policy profiles_self on public.profiles for select using (id = auth.uid() or public.is_admin());
create policy profiles_update_self on public.profiles for update using (id = auth.uid()) with check (id = auth.uid());

create policy chauffeurs_read on public.chauffeurs for select using (id = auth.uid() or public.is_admin());
create policy vehicles_read on public.vehicles for select using (chauffeur_id = auth.uid() or public.is_admin());

-- A customer sees their rides; a chauffeur the rides they drive or are offered; an admin everything.
create policy rides_read on public.rides for select using (
  customer_id = auth.uid()
  or chauffeur_id = auth.uid()
  or exists (select 1 from public.offers o where o.ride_id = rides.id and o.chauffeur_id = auth.uid() and o.status = 'pending')
  or public.is_admin()
);
create policy ride_events_read on public.ride_events for select using (
  exists (select 1 from public.rides r where r.id = ride_events.ride_id
          and (r.customer_id = auth.uid() or r.chauffeur_id = auth.uid()))
  or public.is_admin()
);
create policy offers_read on public.offers for select using (chauffeur_id = auth.uid() or public.is_admin());
create policy audit_read on public.audit_log for select using (public.is_admin());

-- ---------------------------------------------------------------------------------------------------------------
-- Helpers (not callable from the apps)
-- ---------------------------------------------------------------------------------------------------------------

-- Great-circle distance in km.
create function public.km_between(lat1 double precision, lng1 double precision, lat2 double precision,
    lng2 double precision) returns double precision
language sql immutable set search_path = public, pg_temp as $$
  select 2 * 6371.0088 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2)
    + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)))
$$;

-- A place sent by an app: {label, address, lat, lng}. Returns it cleaned, or null if it is not a usable place.
create function public.clean_place(p jsonb) returns jsonb
language plpgsql immutable set search_path = public, pg_temp as $$
declare
  v_lat double precision;
  v_lng double precision;
  v_address text;
begin
  if p is null or jsonb_typeof(p) <> 'object' then return null; end if;
  if jsonb_typeof(p -> 'lat') is distinct from 'number' or jsonb_typeof(p -> 'lng') is distinct from 'number' then
    return null;
  end if;
  v_lat := (p ->> 'lat')::double precision;
  v_lng := (p ->> 'lng')::double precision;
  v_address := left(trim(coalesce(p ->> 'address', '')), 200);
  if v_lat not between -90 and 90 or v_lng not between -180 and 180 or v_address = '' then return null; end if;
  return jsonb_build_object('label', left(trim(coalesce(nullif(p ->> 'label', ''), v_address)), 120),
    'address', v_address, 'lat', v_lat, 'lng', v_lng);
end $$;

create function public.int_or_null(v jsonb) returns int
language sql immutable set search_path = public, pg_temp as $$
  select case when jsonb_typeof(v) = 'number' and (v #>> '{}')::numeric = trunc((v #>> '{}')::numeric)
                and abs((v #>> '{}')::numeric) < 100000
              then (v #>> '{}')::int end
$$;

create function public.cad(minor bigint) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case when minor < 0 then '-' else '' end || 'CA$'
    || to_char(abs(minor) / 100, 'FM999,999,999,990') || '.' || lpad((abs(minor) % 100)::text, 2, '0')
$$;

create function public.log_ride(p_ride uuid, p_role text, p_from public.ride_status, p_to public.ride_status,
    p_note text) returns void
language sql security definer set search_path = public, pg_temp as $$
  insert into public.ride_events (ride_id, actor, actor_role, from_status, to_status, note)
  values (p_ride, auth.uid(), p_role, p_from, p_to, p_note)
$$;

create function public.ride_duration(r public.rides) returns interval
language sql immutable set search_path = public, pg_temp as $$
  select case when r.kind = 'hourly' then make_interval(hours => r.hours) else make_interval(mins => r.minutes) end
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Quote: the price of a ride before it is booked
-- ---------------------------------------------------------------------------------------------------------------

-- p: {category, kind: trip|hourly, mode: now|reserve, pickup, dropoff, pickup_at, hours, passengers, bags}
-- Returns {lines, subtotal_minor, tax_minor, total_minor, km, minutes, cancel_fee_minor, free_cancel_minutes,
--          pickup_at, distance_source, errors}. `errors` are sentences for the customer; empty means bookable.
create function public.quote_ride(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  s public.app_settings;
  r public.rates;
  v_errors text[] := '{}';
  v_kind text := coalesce(p ->> 'kind', 'trip');
  v_mode text := coalesce(p ->> 'mode', 'now');
  v_pickup jsonb := public.clean_place(p -> 'pickup');
  v_dropoff jsonb := public.clean_place(p -> 'dropoff');
  v_passengers int := coalesce(public.int_or_null(p -> 'passengers'), 1);
  v_bags int := coalesce(public.int_or_null(p -> 'bags'), 0);
  v_hours int := public.int_or_null(p -> 'hours');
  v_at timestamptz;
  v_km numeric := 0;
  v_minutes int := 0;
  v_fare bigint := 0;
  v_label text;
  v_bill_hours int;
  v_tax bigint;
  v_lines jsonb := '[]';
begin
  select * into s from public.app_settings;
  select * into r from public.rates where category = p ->> 'category' and active;
  if r.category is null then
    return jsonb_build_object('lines', '[]'::jsonb, 'subtotal_minor', 0, 'tax_minor', 0, 'total_minor', 0,
      'errors', jsonb_build_array('Choose a car.'));
  end if;
  if v_kind not in ('trip', 'hourly') then v_kind := 'trip'; end if;
  if v_mode not in ('now', 'reserve') then v_mode := 'now'; end if;

  if v_pickup is null then v_errors := v_errors || 'Choose a pickup.'::text; end if;
  if v_kind = 'trip' and v_dropoff is null then v_errors := v_errors || 'Choose a destination.'::text; end if;
  if v_kind = 'trip' and v_pickup is not null and v_dropoff is not null
     and v_pickup ->> 'address' = v_dropoff ->> 'address' then
    v_errors := v_errors || 'Pickup and destination are the same place.'::text;
  end if;
  if v_passengers < 1 then v_errors := v_errors || 'At least one passenger.'::text; end if;
  if v_passengers > r.seats then
    v_errors := v_errors || format('%s seats up to %s. Choose Group for more passengers.', r.label, r.seats);
  end if;
  if v_bags < 0 then v_bags := 0; end if;
  if v_bags > r.bags then v_errors := v_errors || format('%s takes up to %s bags.', r.label, r.bags); end if;
  if v_kind = 'hourly' then
    if v_hours is null or v_hours < r.min_hours then
      v_errors := v_errors || format('%s by the hour has a %s-hour minimum.', r.label, r.min_hours);
    elsif v_hours > s.max_hours then
      v_errors := v_errors || format('By the hour is up to %s hours. Ask the concierge for longer.', s.max_hours);
    end if;
  end if;

  if v_mode = 'now' then
    v_at := now() + make_interval(mins => s.now_lead_minutes);
  else
    begin
      v_at := (p ->> 'pickup_at')::timestamptz;
    exception when others then
      v_at := null;
    end;
    if v_at is null then
      v_errors := v_errors || 'Choose a date and time.'::text;
    elsif v_at < now() + make_interval(mins => s.reserve_notice_minutes) then
      v_errors := v_errors || format('Reservations need at least %s minutes. Choose Ride now for sooner.',
        s.reserve_notice_minutes);
    elsif v_at > now() + make_interval(days => s.reserve_max_days) then
      v_errors := v_errors || format('Reservations can be made up to %s days ahead.', s.reserve_max_days);
    end if;
  end if;

  -- Distance and time (estimate until routes are connected).
  if v_kind = 'trip' and v_pickup is not null and v_dropoff is not null then
    v_km := round((public.km_between((v_pickup ->> 'lat')::float8, (v_pickup ->> 'lng')::float8,
      (v_dropoff ->> 'lat')::float8, (v_dropoff ->> 'lng')::float8) * s.road_factor_permille / 1000.0)::numeric, 1);
    v_minutes := round(v_km / 0.6 + 4)::int;
    if v_km > s.max_trip_km then
      v_errors := v_errors || 'This trip is too long to book here. Ask the concierge for a quote.'::text;
    end if;
  end if;

  if v_kind = 'trip' then
    v_fare := greatest(r.min_fare_minor, r.base_minor + round(v_km * r.per_km_minor)::bigint + v_minutes * r.per_min_minor);
    v_label := format('%s fare · %s km, about %s min (estimated)', r.label, v_km, v_minutes);
  else
    v_bill_hours := greatest(coalesce(v_hours, r.min_hours), r.min_hours);
    v_minutes := v_bill_hours * 60;
    v_fare := v_bill_hours * r.hourly_minor;
    v_label := format('%s by the hour · %s h, includes %s km', r.label, v_bill_hours,
      v_bill_hours * r.included_km_per_hour);
  end if;
  v_tax := (v_fare * s.tax_bps + 5000) / 10000;
  v_lines := jsonb_build_array(
    jsonb_build_object('label', v_label, 'amount_minor', v_fare, 'kind', 'service'),
    jsonb_build_object('label', s.tax_label, 'amount_minor', v_tax, 'kind', 'tax'));

  return jsonb_build_object(
    'category', r.category, 'kind', v_kind, 'mode', v_mode,
    'pickup', v_pickup, 'dropoff', case when v_kind = 'trip' then v_dropoff end,
    'hours', case when v_kind = 'hourly' then v_bill_hours end,
    'passengers', v_passengers, 'bags', v_bags,
    'lines', v_lines, 'subtotal_minor', v_fare, 'tax_minor', v_tax, 'total_minor', v_fare + v_tax,
    'km', v_km, 'minutes', v_minutes,
    'cancel_fee_minor', r.cancel_fee_minor, 'free_cancel_minutes', r.free_cancel_minutes,
    'pickup_at', v_at, 'distance_source', 'estimate',
    'errors', to_jsonb(v_errors));
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Dispatch: offering a ride to one chauffeur at a time
-- ---------------------------------------------------------------------------------------------------------------

-- Is this chauffeur already driving something that overlaps this ride (with the buffer either side)?
create function public.chauffeur_busy(p_chauffeur uuid, p_ride public.rides) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.rides o, public.app_settings s
    where o.chauffeur_id = p_chauffeur and o.id <> p_ride.id
      and o.status in ('accepted', 'en_route', 'arrived', 'in_progress')
      and tstzrange(o.pickup_at - make_interval(mins => s.busy_buffer_minutes),
                    o.pickup_at + public.ride_duration(o) + make_interval(mins => s.busy_buffer_minutes))
          && tstzrange(p_ride.pickup_at, p_ride.pickup_at + public.ride_duration(p_ride))
  )
$$;

-- Offers the ride to the nearest free chauffeur who has not been asked yet. Call with the ride locked.
-- With nobody to ask: a ride for now ends as no_driver; a reservation keeps searching (asked again when a
-- chauffeur comes online or an admin dispatches it).
create function public.offer_next(p_ride uuid) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
  s public.app_settings;
  v_chauffeur uuid;
  v_vehicle uuid;
  v_offer uuid;
begin
  select * into r from public.rides where id = p_ride;
  if r.status not in ('searching', 'offered') then return null; end if;
  if exists (select 1 from public.offers where ride_id = p_ride and status = 'pending') then return null; end if;
  select * into s from public.app_settings;

  select c.id, v.id into v_chauffeur, v_vehicle
  from public.chauffeurs c
  join public.vehicles v on v.chauffeur_id = c.id and v.active and v.approved
  where c.approved and c.online
    and v.category = r.category and v.seats >= r.passengers and v.bags >= r.bags
    and not exists (select 1 from public.offers o where o.ride_id = r.id and o.chauffeur_id = c.id)
    and not public.chauffeur_busy(c.id, r)
    and c.id <> r.customer_id
  order by case when c.last_lat is null then 1 else 0 end,
           public.km_between(coalesce(c.last_lat, 0), coalesce(c.last_lng, 0),
             (r.pickup ->> 'lat')::float8, (r.pickup ->> 'lng')::float8),
           c.id
  limit 1;

  if v_chauffeur is null then
    if r.mode = 'now' then
      update public.rides set status = 'no_driver' where id = r.id;
      perform public.log_ride(r.id, 'system', r.status, 'no_driver', 'No chauffeur was free for this ride.');
    elsif r.status <> 'searching' then
      update public.rides set status = 'searching' where id = r.id;
      perform public.log_ride(r.id, 'system', r.status, 'searching', 'Still looking for a chauffeur.');
    end if;
    return null;
  end if;

  insert into public.offers (ride_id, chauffeur_id, vehicle_id, expires_at)
  values (r.id, v_chauffeur, v_vehicle, now() + make_interval(secs =>
    case when r.mode = 'now' then s.offer_seconds_now else s.offer_seconds_reserve end))
  returning id into v_offer;
  if r.status <> 'offered' then
    update public.rides set status = 'offered' where id = r.id;
    perform public.log_ride(r.id, 'system', r.status, 'offered', 'Offered to a chauffeur.');
  end if;
  return v_offer;
end $$;

-- Expires offers nobody answered in time and asks the next chauffeur; then asks again for reservations still
-- searching. Run every minute (pg_cron on Supabase) and whenever a chauffeur comes online.
create function public.dispatch_tick() returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_ride uuid;
  n int := 0;
begin
  -- Lock the ride first (the same order as everyone else: ride, then its offers); skip a ride someone is answering.
  for v_ride in select distinct ride_id from public.offers where status = 'pending' and expires_at <= now() limit 200 loop
    perform 1 from public.rides where id = v_ride for update skip locked;
    if not found then continue; end if;
    update public.offers set status = 'expired', answered_at = now()
    where ride_id = v_ride and status = 'pending' and expires_at <= now();
    if found then
      perform public.offer_next(v_ride);
      n := n + 1;
    end if;
  end loop;
  for v_ride in select id from public.rides where status = 'searching' and pickup_at > now()
                order by pickup_at limit 200 for update skip locked loop
    perform public.offer_next(v_ride);
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Customer: book, see the fee before cancelling, cancel
-- ---------------------------------------------------------------------------------------------------------------

-- Books the ride priced by quote_ride. p_expected_total_minor is the total the customer saw: if the price has
-- changed since, nothing is booked. The same idempotency key returns the ride already booked (a lost answer
-- retried never books twice).
create function public.book_ride(p jsonb, p_idempotency_key text, p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  q jsonb;
  v_id uuid;
  v_existing public.rides;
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

  q := public.quote_ride(p);
  if jsonb_array_length(q -> 'errors') > 0 then
    raise exception '%', q -> 'errors' ->> 0 using errcode = 'P0001';
  end if;
  if (q ->> 'total_minor')::bigint <> p_expected_total_minor then
    raise exception 'The price has changed to %. Check it and book again.', public.cad((q ->> 'total_minor')::bigint)
      using errcode = 'P0001';
  end if;

  insert into public.rides (customer_id, idempotency_key, category, kind, mode, pickup, dropoff, pickup_at, hours,
    passengers, bags, km, minutes, lines, subtotal_minor, tax_minor, total_minor, cancel_fee_minor, free_cancel_minutes)
  values (me, p_idempotency_key, q ->> 'category', q ->> 'kind', q ->> 'mode', q -> 'pickup',
    nullif(q -> 'dropoff', 'null'::jsonb), (q ->> 'pickup_at')::timestamptz, (q ->> 'hours')::int,
    (q ->> 'passengers')::int, (q ->> 'bags')::int, (q ->> 'km')::numeric, (q ->> 'minutes')::int, q -> 'lines',
    (q ->> 'subtotal_minor')::bigint, (q ->> 'tax_minor')::bigint, (q ->> 'total_minor')::bigint,
    (q ->> 'cancel_fee_minor')::bigint, (q ->> 'free_cancel_minutes')::int)
  on conflict (customer_id, idempotency_key) do nothing
  returning id into v_id;
  if v_id is null then -- the same key arrived twice at once
    select * into v_existing from public.rides where customer_id = me and idempotency_key = p_idempotency_key;
    return jsonb_build_object('ride_id', v_existing.id, 'status', v_existing.status, 'already', true);
  end if;
  perform public.log_ride(v_id, 'customer', null, 'searching', 'Booked.');
  perform public.offer_next(v_id);
  return jsonb_build_object('ride_id', v_id, 'status', (select status from public.rides where id = v_id),
    'already', false);
end $$;

-- The fee that cancelling now would cost (0 if free), and whether this person may cancel at all.
create function public.cancel_terms(p_ride uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
  v_late boolean;
begin
  select * into r from public.rides where id = p_ride;
  if r.id is null or (r.customer_id is distinct from auth.uid() and not public.is_admin()) then
    raise exception 'This ride was not found.' using errcode = 'P0001';
  end if;
  if r.status in ('in_progress', 'completed', 'cancelled', 'no_driver') then
    return jsonb_build_object('can_cancel', false, 'fee_minor', 0,
      'message', case when r.status = 'in_progress' then 'Your journey has started; your chauffeur will end it.'
                      else 'This ride is over.' end);
  end if;
  v_late := r.status in ('accepted', 'en_route', 'arrived')
            and now() > r.pickup_at - make_interval(mins => r.free_cancel_minutes);
  return jsonb_build_object('can_cancel', true, 'fee_minor', case when v_late then r.cancel_fee_minor else 0 end,
    'message', case when v_late
      then format('Cancelling now costs %s: your chauffeur is assigned and it is less than %s minutes before pickup.',
                  public.cad(r.cancel_fee_minor), r.free_cancel_minutes)
      else 'Cancelling now is free.' end);
end $$;

-- Cancels; p_expected_fee_minor is the fee the customer was shown. If it has changed (the free window ended in
-- between), nothing is cancelled and the new fee is said.
create function public.cancel_ride(p_ride uuid, p_expected_fee_minor bigint, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
  t jsonb;
  v_fee bigint;
  v_admin boolean := public.is_admin();
begin
  select * into r from public.rides where id = p_ride for update;
  if r.id is null or (r.customer_id is distinct from auth.uid() and not v_admin) then
    raise exception 'This ride was not found.' using errcode = 'P0001';
  end if;
  if r.status = 'cancelled' then
    return jsonb_build_object('status', 'cancelled', 'fee_minor', coalesce(r.cancellation_charged_minor, 0),
      'already', true);
  end if;
  t := public.cancel_terms(p_ride);
  if not (t ->> 'can_cancel')::boolean then
    raise exception '%', t ->> 'message' using errcode = 'P0001';
  end if;
  v_fee := (t ->> 'fee_minor')::bigint;
  if v_fee <> coalesce(p_expected_fee_minor, -1) then
    raise exception 'The cancellation fee is now %. Check it and try again.', public.cad(v_fee) using errcode = 'P0001';
  end if;
  update public.offers set status = 'withdrawn', answered_at = now() where ride_id = r.id and status = 'pending';
  update public.rides set status = 'cancelled', cancelled_at = now(),
    cancelled_by = case when r.customer_id = auth.uid() then 'customer' else 'admin' end,
    cancel_reason = left(nullif(trim(p_reason), ''), 300), cancellation_charged_minor = v_fee
  where id = r.id;
  perform public.log_ride(r.id, case when r.customer_id = auth.uid() then 'customer' else 'admin' end, r.status,
    'cancelled', case when v_fee > 0 then format('Cancelled. Fee %s.', public.cad(v_fee)) else 'Cancelled. No fee.' end);
  return jsonb_build_object('status', 'cancelled', 'fee_minor', v_fee, 'already', false);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Chauffeur: online, location, offers, the next step, withdrawing
-- ---------------------------------------------------------------------------------------------------------------

create function public.me_chauffeur() returns public.chauffeurs
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs;
begin
  select * into c from public.chauffeurs where id = auth.uid();
  if c.id is null then raise exception 'This is for chauffeurs.' using errcode = 'P0001'; end if;
  return c;
end $$;

create function public.set_online(p_online boolean, p_lat double precision default null,
    p_lng double precision default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
begin
  if p_online then
    if not c.approved then raise exception 'Your account is waiting for approval.' using errcode = 'P0001'; end if;
    if not exists (select 1 from public.vehicles where chauffeur_id = c.id and active and approved) then
      raise exception 'Your car is waiting for approval.' using errcode = 'P0001';
    end if;
  end if;
  update public.chauffeurs set online = p_online,
    last_lat = case when p_lat between -90 and 90 and p_lng between -180 and 180 then p_lat else last_lat end,
    last_lng = case when p_lat between -90 and 90 and p_lng between -180 and 180 then p_lng else last_lng end,
    last_seen_at = now()
  where id = c.id;
  if p_online then perform public.dispatch_tick(); end if;
  return jsonb_build_object('online', p_online);
end $$;

create function public.update_location(p_lat double precision, p_lng double precision) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
begin
  if p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'That location is not valid.' using errcode = 'P0001';
  end if;
  update public.chauffeurs set last_lat = p_lat, last_lng = p_lng, last_seen_at = now() where id = c.id;
end $$;

create function public.respond_offer(p_offer uuid, p_accept boolean) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
  o public.offers;
  r public.rides;
begin
  perform 1 from public.chauffeurs where id = c.id for update; -- one acceptance at a time per chauffeur
  select * into o from public.offers where id = p_offer and chauffeur_id = c.id;
  if o.id is null then raise exception 'This offer was not found.' using errcode = 'P0001'; end if;
  select * into r from public.rides where id = o.ride_id for update;
  select * into o from public.offers where id = p_offer;
  if o.status = 'accepted' and p_accept then return jsonb_build_object('status', 'accepted', 'already', true); end if;
  if o.status = 'declined' and not p_accept then return jsonb_build_object('status', 'declined', 'already', true); end if;
  if o.status = 'pending' and o.expires_at <= now() then
    update public.offers set status = 'expired', answered_at = now() where id = o.id;
    perform public.offer_next(r.id);
    -- Answered, not raised: an error would undo the expiry and the offer to the next chauffeur.
    return jsonb_build_object('status', 'expired', 'already', false, 'message', 'This offer has expired.');
  end if;
  if o.status <> 'pending' then
    raise exception 'This offer is no longer open.' using errcode = 'P0001';
  end if;

  if not p_accept then
    update public.offers set status = 'declined', answered_at = now() where id = o.id;
    perform public.log_ride(r.id, 'chauffeur', r.status, r.status, 'A chauffeur declined the offer.');
    perform public.offer_next(r.id);
    return jsonb_build_object('status', 'declined', 'already', false);
  end if;

  if public.chauffeur_busy(c.id, r) then
    raise exception 'You already have a ride at that time.' using errcode = 'P0001';
  end if;
  update public.offers set status = 'accepted', answered_at = now() where id = o.id;
  update public.rides set status = 'accepted', chauffeur_id = c.id, vehicle_id = o.vehicle_id, accepted_at = now()
  where id = r.id;
  perform public.log_ride(r.id, 'chauffeur', r.status, 'accepted', format('Accepted by %s.', c.display_name));
  return jsonb_build_object('status', 'accepted', 'already', false);
end $$;

-- Moves the ride on to p_to, which must be the next step from where it is. Asking again for the step already made
-- changes nothing (a repeated tap or a retry).
create function public.advance_ride(p_ride uuid, p_to public.ride_status) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
  r public.rides;
  v_next public.ride_status;
begin
  select * into r from public.rides where id = p_ride for update;
  if r.id is null or r.chauffeur_id is distinct from c.id then
    raise exception 'This ride was not found.' using errcode = 'P0001';
  end if;
  if r.status = p_to then return jsonb_build_object('status', r.status, 'already', true); end if;
  v_next := case r.status when 'accepted' then 'en_route' when 'en_route' then 'arrived'
                          when 'arrived' then 'in_progress' when 'in_progress' then 'completed' end;
  if v_next is null then
    raise exception 'This ride is %.', replace(r.status::text, '_', ' ') using errcode = 'P0001';
  end if;
  if p_to is distinct from v_next then
    raise exception 'This ride is not ready for that step.' using errcode = 'P0001';
  end if;
  update public.rides set status = v_next,
    en_route_at = case when v_next = 'en_route' then now() else en_route_at end,
    arrived_at = case when v_next = 'arrived' then now() else arrived_at end,
    started_at = case when v_next = 'in_progress' then now() else started_at end,
    completed_at = case when v_next = 'completed' then now() else completed_at end,
    -- Waiting time, extra stops and kilometres over the hourly allowance are added here once routes are connected.
    final_total_minor = case when v_next = 'completed' then total_minor else final_total_minor end
  where id = r.id;
  perform public.log_ride(r.id, 'chauffeur', r.status, v_next, case v_next
    when 'en_route' then 'Chauffeur on the way.' when 'arrived' then 'Chauffeur has arrived.'
    when 'in_progress' then 'Journey started.' else 'Journey completed.' end);
  return jsonb_build_object('status', v_next, 'already', false);
end $$;

-- A chauffeur who can no longer do a ride gives it back before the journey starts; it is offered to someone else.
create function public.withdraw_from_ride(p_ride uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
  r public.rides;
begin
  if char_length(trim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Say why you cannot do this ride.' using errcode = 'P0001';
  end if;
  select * into r from public.rides where id = p_ride for update;
  if r.id is null or r.chauffeur_id is distinct from c.id then
    raise exception 'This ride was not found.' using errcode = 'P0001';
  end if;
  if r.status not in ('accepted', 'en_route', 'arrived') then
    raise exception 'This ride can no longer be given back.' using errcode = 'P0001';
  end if;
  update public.offers set status = 'withdrawn', answered_at = now()
  where ride_id = r.id and chauffeur_id = c.id and status = 'accepted';
  update public.rides set status = 'searching', chauffeur_id = null, vehicle_id = null, accepted_at = null,
    en_route_at = null, arrived_at = null
  where id = r.id;
  perform public.log_ride(r.id, 'chauffeur', r.status, 'searching',
    format('The chauffeur gave the ride back: %s', left(trim(p_reason), 200)));
  perform public.offer_next(r.id);
  return jsonb_build_object('status', (select status from public.rides where id = r.id));
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What each side sees of a ride
-- ---------------------------------------------------------------------------------------------------------------

-- The customer sees their chauffeur's name, car and (once on the way) location; the chauffeur sees the customer's
-- first name only. Nobody sees the other's phone or email here.
create function public.ride_detail(p_ride uuid) returns jsonb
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
-- Admin
-- ---------------------------------------------------------------------------------------------------------------

create function public.require_admin() returns void
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_admin() then raise exception 'This is for admins.' using errcode = 'P0001'; end if;
end $$;

create function public.audit(p_action text, p_target text, p_detail jsonb) returns void
language sql security definer set search_path = public, pg_temp as $$
  insert into public.audit_log (actor, action, target, detail) values (auth.uid(), p_action, p_target, p_detail)
$$;

-- Changes a rate. Only the fields named in p are changed; any other key is refused. Existing bookings keep the
-- price and cancellation terms they were booked under.
create function public.admin_set_rate(p_category text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  k text;
  allowed text[] := array['base_minor', 'per_km_minor', 'per_min_minor', 'min_fare_minor', 'hourly_minor',
    'min_hours', 'cancel_fee_minor', 'free_cancel_minutes', 'included_km_per_hour', 'free_wait_minutes',
    'wait_per_min_minor', 'extra_stop_minor', 'over_km_minor', 'seats', 'bags', 'active'];
  before jsonb;
  after jsonb;
begin
  perform public.require_admin();
  select to_jsonb(r) into before from public.rates r where category = p_category for update;
  if before is null then raise exception 'That car class does not exist.' using errcode = 'P0001'; end if;
  if p is null or jsonb_typeof(p) <> 'object' or p = '{}'::jsonb then
    raise exception 'Nothing to change.' using errcode = 'P0001';
  end if;
  for k in select jsonb_object_keys(p) loop
    if not k = any (allowed) then raise exception 'The field % cannot be changed here.', k using errcode = 'P0001'; end if;
    if k = 'active' then
      if jsonb_typeof(p -> k) <> 'boolean' then raise exception 'active must be true or false.' using errcode = 'P0001'; end if;
    elsif jsonb_typeof(p -> k) <> 'number' or (p ->> k)::numeric <> trunc((p ->> k)::numeric) then
      raise exception '% must be a whole number.', k using errcode = 'P0001';
    end if;
  end loop;
  begin
    update public.rates set
      base_minor = coalesce((p ->> 'base_minor')::bigint, base_minor),
      per_km_minor = coalesce((p ->> 'per_km_minor')::bigint, per_km_minor),
      per_min_minor = coalesce((p ->> 'per_min_minor')::bigint, per_min_minor),
      min_fare_minor = coalesce((p ->> 'min_fare_minor')::bigint, min_fare_minor),
      hourly_minor = coalesce((p ->> 'hourly_minor')::bigint, hourly_minor),
      min_hours = coalesce((p ->> 'min_hours')::int, min_hours),
      cancel_fee_minor = coalesce((p ->> 'cancel_fee_minor')::bigint, cancel_fee_minor),
      free_cancel_minutes = coalesce((p ->> 'free_cancel_minutes')::int, free_cancel_minutes),
      included_km_per_hour = coalesce((p ->> 'included_km_per_hour')::int, included_km_per_hour),
      free_wait_minutes = coalesce((p ->> 'free_wait_minutes')::int, free_wait_minutes),
      wait_per_min_minor = coalesce((p ->> 'wait_per_min_minor')::bigint, wait_per_min_minor),
      extra_stop_minor = coalesce((p ->> 'extra_stop_minor')::bigint, extra_stop_minor),
      over_km_minor = coalesce((p ->> 'over_km_minor')::bigint, over_km_minor),
      seats = coalesce((p ->> 'seats')::int, seats),
      bags = coalesce((p ->> 'bags')::int, bags),
      active = coalesce((p ->> 'active')::boolean, active),
      updated_at = now(), updated_by = auth.uid()
    where category = p_category;
  exception when check_violation or numeric_value_out_of_range then
    raise exception 'One of the values is out of range.' using errcode = 'P0001';
  end;
  select to_jsonb(r) into after from public.rates r where category = p_category;
  perform public.audit('rate.update', p_category, jsonb_build_object('before', before, 'after', after));
  return after;
end $$;

-- Makes a signed-up person a chauffeur (not yet approved to drive).
create function public.admin_make_chauffeur(p_user uuid, p_display_name text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'That person was not found.' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p_display_name, ''))) not between 1 and 60 then
    raise exception 'Give a display name of up to 60 characters.' using errcode = 'P0001';
  end if;
  update public.profiles set role = 'chauffeur' where id = p_user and role = 'customer';
  insert into public.chauffeurs (id, display_name) values (p_user, trim(p_display_name))
  on conflict (id) do update set display_name = excluded.display_name;
  perform public.audit('chauffeur.create', p_user::text, jsonb_build_object('display_name', trim(p_display_name)));
end $$;

create function public.admin_approve_chauffeur(p_chauffeur uuid, p_approved boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  update public.chauffeurs set approved = p_approved, online = case when p_approved then online else false end
  where id = p_chauffeur;
  if not found then raise exception 'That chauffeur was not found.' using errcode = 'P0001'; end if;
  perform public.audit(case when p_approved then 'chauffeur.approve' else 'chauffeur.suspend' end, p_chauffeur::text, '{}');
end $$;

-- Adds or changes a chauffeur's car (p: {id?, chauffeur_id, category, make, model, colour, plate, seats, bags, active}).
create function public.admin_save_vehicle(p jsonb) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_id uuid;
begin
  perform public.require_admin();
  begin
    if p ? 'id' then
      update public.vehicles set category = coalesce(p ->> 'category', category), make = coalesce(p ->> 'make', make),
        model = coalesce(p ->> 'model', model), colour = coalesce(p ->> 'colour', colour),
        plate = coalesce(upper(p ->> 'plate'), plate), seats = coalesce((p ->> 'seats')::int, seats),
        bags = coalesce((p ->> 'bags')::int, bags), active = coalesce((p ->> 'active')::boolean, active)
      where id = (p ->> 'id')::uuid returning id into v_id;
      if v_id is null then raise exception 'That car was not found.' using errcode = 'P0001'; end if;
    else
      insert into public.vehicles (chauffeur_id, category, make, model, colour, plate, seats, bags)
      values ((p ->> 'chauffeur_id')::uuid, p ->> 'category', p ->> 'make', p ->> 'model', p ->> 'colour',
        upper(p ->> 'plate'), (p ->> 'seats')::int, (p ->> 'bags')::int)
      returning id into v_id;
    end if;
  exception
    when unique_violation then raise exception 'This chauffeur already has an active car.' using errcode = 'P0001';
    when foreign_key_violation then raise exception 'The chauffeur or car class does not exist.' using errcode = 'P0001';
    when not_null_violation or check_violation or invalid_text_representation then
      raise exception 'Fill in every field with a valid value.' using errcode = 'P0001';
  end;
  perform public.audit('vehicle.save', v_id::text, p);
  return v_id;
end $$;

create function public.admin_approve_vehicle(p_vehicle uuid, p_approved boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  update public.vehicles set approved = p_approved where id = p_vehicle;
  if not found then raise exception 'That car was not found.' using errcode = 'P0001'; end if;
  perform public.audit(case when p_approved then 'vehicle.approve' else 'vehicle.suspend' end, p_vehicle::text, '{}');
end $$;

-- Sends a ride that is still looking for a chauffeur out again (after more chauffeurs come online).
create function public.admin_dispatch(p_ride uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
begin
  perform public.require_admin();
  select * into r from public.rides where id = p_ride for update;
  if r.id is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  if r.status = 'no_driver' then
    update public.rides set status = 'searching' where id = r.id;
    perform public.log_ride(r.id, 'admin', 'no_driver', 'searching', 'Sent out again by the desk.');
  elsif r.status not in ('searching', 'offered') then
    raise exception 'This ride already has a chauffeur or is over.' using errcode = 'P0001';
  end if;
  perform public.offer_next(r.id);
  return jsonb_build_object('status', (select status from public.rides where id = r.id));
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What the apps may call
-- ---------------------------------------------------------------------------------------------------------------

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.quote_ride(jsonb), public.cad(bigint) to anon, authenticated;
grant execute on function public.my_role(), public.is_admin(),
  public.book_ride(jsonb, text, bigint), public.cancel_terms(uuid), public.cancel_ride(uuid, bigint, text),
  public.set_online(boolean, double precision, double precision), public.update_location(double precision, double precision),
  public.respond_offer(uuid, boolean), public.advance_ride(uuid, public.ride_status), public.withdraw_from_ride(uuid, text),
  public.ride_detail(uuid),
  public.admin_set_rate(text, jsonb), public.admin_make_chauffeur(uuid, text), public.admin_approve_chauffeur(uuid, boolean),
  public.admin_save_vehicle(jsonb), public.admin_approve_vehicle(uuid, boolean), public.admin_dispatch(uuid)
  to authenticated;
grant execute on function public.dispatch_tick() to service_role;
