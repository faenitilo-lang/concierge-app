-- CONCIERGE phase 6: travel.
-- Two ways to travel with CONCIERGE:
--   * Places hosted by partners: villas, private residences and yachts. Hosts apply in the Partner app like every
--     other partner, upload their documents, and once approved list their places (a price per night, or per hour for
--     a yacht, a fixed fee, how many guests, the notice they need and their cancellation terms) and block dates. A
--     guest asks for dates; the host accepts or declines before a deadline; accepting one request declines the others
--     for the same dates. The address is shown to the guest once the host accepts.
--   * Hotels and flights through the desk: the customer asks (where, when, how many), the desk finds options with its
--     suppliers and sends quotes with the supplier's terms; the customer accepts one, the desk books it with the
--     supplier and records the booking reference.
--
-- Stand-ins, clearly labelled:
--   * nothing is charged: prices, tax and cancellation fees are recorded, Stripe is not called (phase 1+);
--   * hotels and flights are booked by the desk by hand with its suppliers; no supplier API is connected, and selling
--     travel in Ontario needs registration with TICO before launch;
--   * tax on a stay is the app's single tax line (HST 13%); a municipal accommodation tax is not added yet;
--   * check-in is from 3 PM and check-out by 11 AM, Toronto time, for every place.

-- ---------------------------------------------------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------------------------------------------------

alter table public.app_settings
  add column stay_respond_hours int not null default 24 check (stay_respond_hours between 1 and 72),
  add column stay_max_nights int not null default 28 check (stay_max_nights between 1 and 90),
  add column stay_max_days_ahead int not null default 365 check (stay_max_days_ahead between 30 and 730);

-- ---------------------------------------------------------------------------------------------------------------
-- Hosts: a new kind of application and its documents
-- ---------------------------------------------------------------------------------------------------------------

alter table public.partner_applications drop constraint partner_applications_kind_check;
alter table public.partner_applications add constraint partner_applications_kind_check
  check (kind in ('chauffeur', 'owner_driver', 'vehicle_owner', 'fleet', 'services', 'host'));
alter table public.required_documents drop constraint required_documents_kind_check;
alter table public.required_documents add constraint required_documents_kind_check
  check (kind in ('chauffeur', 'owner_driver', 'vehicle_owner', 'fleet', 'services', 'host'));

insert into public.document_types values
  ('host_insurance', 'Liability insurance for the place or the boat', false, 7),
  ('vessel_papers', 'Vessel licence and operator''s proficiency (for yachts)', false, 8);
insert into public.required_documents values ('host', 'host_insurance');

-- What can be listed. unit: what the price is per. A kind may need one more document of the host (doc_type).
create table public.listing_kinds (
  kind text primary key,
  label text not null,
  unit text not null check (unit in ('night', 'hour')),
  fee_label text not null,
  doc_type text references public.document_types (doc_type),
  sort int not null
);
insert into public.listing_kinds values
  ('villa', 'Villa', 'night', 'Cleaning', null, 1),
  ('residence', 'Private residence', 'night', 'Cleaning', null, 2),
  ('yacht', 'Yacht', 'hour', 'Crew and fuel', 'vessel_papers', 3);

create table public.listings (
  id uuid primary key default gen_random_uuid(),
  host_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null references public.listing_kinds (kind),
  title text not null check (char_length(title) between 3 and 80),
  description text not null default '' check (char_length(description) <= 1000),
  -- Shown to everyone (a town or a neighbourhood); the address only to a guest the host has accepted.
  area text not null check (char_length(area) between 2 and 80),
  address text not null check (char_length(address) between 5 and 200),
  max_guests int not null check (max_guests between 1 and 50),
  bedrooms int not null check (bedrooms between 0 and 30),
  price_minor bigint not null check (price_minor between 5000 and 10000000),
  fee_minor bigint not null check (fee_minor between 0 and 1000000),
  -- The fewest nights (or hours for a yacht) a booking can be.
  min_units int not null check (min_units between 1 and 30),
  notice_hours int not null check (notice_hours between 2 and 720),
  -- Free to cancel until this many days before it starts; after that, this share of the total is kept.
  free_cancel_days int not null check (free_cancel_days between 0 and 60),
  late_cancel_percent int not null check (late_cancel_percent between 0 and 100),
  active boolean not null default true,
  hidden_by_desk boolean not null default false,
  hidden_note text check (char_length(hidden_note) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index listings_host_idx on public.listings (host_id, created_at);
create index listings_live_idx on public.listings (kind) where active and not hidden_by_desk;

-- Dates a host has taken off sale: the nights (or, for a yacht, the days) from first_day to last_day.
create table public.listing_blocks (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings (id) on delete cascade,
  first_day date not null,
  last_day date not null check (last_day >= first_day),
  note text check (char_length(note) <= 120),
  created_at timestamptz not null default now()
);
create index listing_blocks_listing_idx on public.listing_blocks (listing_id, first_day);

-- A stay or charter asked for. What was listed is copied in: a later change to the listing never rewrites it.
create table public.stay_bookings (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings (id) on delete restrict,
  customer_id uuid not null references public.profiles (id) on delete restrict,
  host_id uuid not null references public.profiles (id) on delete restrict,
  idempotency_key text not null check (char_length(idempotency_key) between 8 and 80),
  kind text not null references public.listing_kinds (kind),
  title text not null,
  area text not null,
  check_in date,
  check_out date,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  -- The days it uses: the nights of a stay, the calendar days of a charter (what a block is compared with).
  days daterange not null,
  units int not null check (units > 0),
  guests int not null check (guests between 1 and 50),
  unit_price_minor bigint not null check (unit_price_minor >= 0),
  fee_minor bigint not null check (fee_minor >= 0),
  lines jsonb not null,
  subtotal_minor bigint not null check (subtotal_minor > 0),
  tax_minor bigint not null check (tax_minor >= 0),
  total_minor bigint not null check (total_minor = subtotal_minor + tax_minor),
  free_cancel_days int not null,
  late_cancel_percent int not null,
  note text check (char_length(note) <= 500),
  status text not null default 'requested'
    check (status in ('requested', 'accepted', 'declined', 'cancelled', 'expired', 'completed')),
  respond_by timestamptz not null,
  responded_at timestamptz,
  decline_reason text check (char_length(decline_reason) <= 300),
  cancelled_at timestamptz,
  cancelled_by text check (cancelled_by in ('customer', 'host', 'admin')),
  cancel_reason text check (char_length(cancel_reason) <= 300),
  cancellation_charged_minor bigint check (cancellation_charged_minor >= 0),
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (customer_id, idempotency_key),
  check (ends_at > starts_at),
  check ((kind = 'yacht') = (check_in is null) and (check_in is null) = (check_out is null))
);
create index stay_bookings_listing_idx on public.stay_bookings (listing_id, starts_at);
create index stay_bookings_customer_idx on public.stay_bookings (customer_id, starts_at desc);
create index stay_bookings_host_idx on public.stay_bookings (host_id, starts_at);
create index stay_bookings_open_idx on public.stay_bookings (respond_by) where status = 'requested';

-- ---------------------------------------------------------------------------------------------------------------
-- Hotels and flights through the desk
-- ---------------------------------------------------------------------------------------------------------------

create table public.travel_requests (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles (id) on delete restrict,
  idempotency_key text not null check (char_length(idempotency_key) between 8 and 80),
  kind text not null check (kind in ('hotel', 'flight')),
  destination text not null check (char_length(destination) between 2 and 120),
  origin text check (char_length(origin) between 2 and 120),
  depart_on date not null,
  return_on date,
  travellers int not null check (travellers between 1 and 20),
  rooms int check (rooms between 1 and 10),
  cabin text check (cabin in ('economy', 'premium_economy', 'business', 'first')),
  budget_minor bigint check (budget_minor between 0 and 100000000),
  notes text not null default '' check (char_length(notes) <= 1000),
  status text not null default 'requested'
    check (status in ('requested', 'quoted', 'accepted', 'booked', 'cancelled', 'closed')),
  accepted_quote_id uuid,
  booking_reference text check (char_length(booking_reference) <= 120),
  booked_at timestamptz,
  closed_note text check (char_length(closed_note) <= 500),
  cancelled_at timestamptz,
  cancelled_by text check (cancelled_by in ('customer', 'admin')),
  cancel_reason text check (char_length(cancel_reason) <= 300),
  created_at timestamptz not null default now(),
  unique (customer_id, idempotency_key),
  check ((kind = 'flight') = (origin is not null) and (kind = 'flight') = (cabin is not null)
         and (kind = 'hotel') = (rooms is not null)),
  check (kind = 'flight' or return_on is not null),
  check (return_on is null or return_on >= depart_on),
  check ((status in ('accepted', 'booked')) <= (accepted_quote_id is not null)),
  check ((status = 'booked') <= (booking_reference is not null))
);
create index travel_requests_customer_idx on public.travel_requests (customer_id, depart_on desc);
create index travel_requests_open_idx on public.travel_requests (status, created_at)
  where status in ('requested', 'quoted', 'accepted');

create table public.travel_quotes (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.travel_requests (id) on delete cascade,
  supplier text not null check (char_length(supplier) between 2 and 120),
  -- What the supplier charges, with its own taxes and fees in the amounts.
  lines jsonb not null,
  total_minor bigint not null check (total_minor > 0),
  terms text not null check (char_length(terms) between 3 and 1000),
  valid_until timestamptz not null,
  status text not null default 'open' check (status in ('open', 'accepted', 'withdrawn', 'superseded')),
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  accepted_at timestamptz
);
create index travel_quotes_request_idx on public.travel_quotes (request_id, created_at);
create unique index travel_quotes_one_accepted on public.travel_quotes (request_id) where status = 'accepted';
alter table public.travel_requests add constraint travel_requests_quote_fk
  foreign key (accepted_quote_id) references public.travel_quotes (id);

-- ---------------------------------------------------------------------------------------------------------------
-- Who may read what (the apps use the functions below)
-- ---------------------------------------------------------------------------------------------------------------

alter table public.listing_kinds enable row level security;
alter table public.listings enable row level security;
alter table public.listing_blocks enable row level security;
alter table public.stay_bookings enable row level security;
alter table public.travel_requests enable row level security;
alter table public.travel_quotes enable row level security;
revoke all on public.listing_kinds, public.listings, public.listing_blocks, public.stay_bookings,
  public.travel_requests, public.travel_quotes from anon, authenticated;
grant select on public.listing_kinds to anon, authenticated;
grant select on public.listings, public.listing_blocks, public.stay_bookings, public.travel_requests,
  public.travel_quotes to authenticated;
create policy listing_kinds_read on public.listing_kinds for select using (true);
create policy listings_own on public.listings for select using (host_id = auth.uid() or public.is_admin());
create policy listing_blocks_own on public.listing_blocks for select using (
  exists (select 1 from public.listings l where l.id = listing_id and l.host_id = auth.uid()) or public.is_admin());
create policy stay_bookings_own on public.stay_bookings for select
  using (customer_id = auth.uid() or host_id = auth.uid() or public.is_admin());
create policy travel_requests_own on public.travel_requests for select
  using (customer_id = auth.uid() or public.is_admin());
create policy travel_quotes_own on public.travel_quotes for select using (
  exists (select 1 from public.travel_requests r where r.id = request_id and r.customer_id = auth.uid())
  or public.is_admin());

-- ---------------------------------------------------------------------------------------------------------------
-- Applying as a host (the whitelist gains 'host'); the Partner app shows the yacht papers too
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.apply_as_partner(p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  k text;
  v_kind text := p ->> 'kind';
  v_name text := trim(coalesce(p ->> 'display_name', ''));
  v_phone text := trim(coalesce(p ->> 'phone', ''));
  v_company text := nullif(trim(coalesce(p ->> 'company_name', '')), '');
  open_app public.partner_applications;
  v_id uuid;
begin
  if me is null or not exists (select 1 from public.profiles where id = me) then
    raise exception 'Sign in to apply.' using errcode = 'P0001';
  end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('kind', 'display_name', 'phone', 'company_name') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  if v_kind is null or v_kind not in ('chauffeur', 'owner_driver', 'vehicle_owner', 'fleet', 'services', 'host') then
    raise exception 'Choose how you want to work with CONCIERGE.' using errcode = 'P0001';
  end if;
  if char_length(v_name) not between 1 and 60 then
    raise exception 'Enter the name customers will see (up to 60 characters).' using errcode = 'P0001';
  end if;
  if v_phone !~ '^\+?[0-9 ()-]{7,20}$' then
    raise exception 'Enter a phone number the desk can reach you on.' using errcode = 'P0001';
  end if;
  if v_kind = 'fleet' and (v_company is null or char_length(v_company) > 120) then
    raise exception 'Enter your company''s name.' using errcode = 'P0001';
  end if;
  if v_company is not null and char_length(v_company) > 120 then
    raise exception 'Enter your company''s name.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.partner_applications where applicant_id = me and kind = v_kind and status = 'approved') then
    raise exception 'You are already approved for this.' using errcode = 'P0001';
  end if;

  select * into open_app from public.partner_applications
  where applicant_id = me and status in ('submitted', 'changes_requested') for update;
  if open_app.id is not null then
    if open_app.status = 'submitted' and open_app.kind = v_kind and open_app.display_name = v_name
       and open_app.phone = v_phone and open_app.company_name is not distinct from v_company then
      return jsonb_build_object('id', open_app.id, 'status', 'submitted', 'already', true);
    end if;
    update public.partner_applications set kind = v_kind, display_name = v_name, phone = v_phone,
      company_name = v_company, status = 'submitted', submitted_at = now()
    where id = open_app.id;
    return jsonb_build_object('id', open_app.id, 'status', 'submitted', 'already', false);
  end if;
  insert into public.partner_applications (applicant_id, kind, display_name, phone, company_name)
  values (me, v_kind, v_name, v_phone, v_company) returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'submitted', 'already', false);
end $$;

-- As before, and a host also sees the documents some kinds of place need (a yacht's papers).
create or replace function public.partner_status() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  app public.partner_applications;
  kinds text[];
  docs jsonb := '[]';
  t record;
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  select * into app from public.partner_applications where applicant_id = me order by submitted_at desc limit 1;
  select coalesce(array_agg(distinct kind), '{}') into kinds from public.partner_applications
  where applicant_id = me and (status = 'approved' or id = app.id);
  for t in select dt.doc_type from public.document_types dt
           where not dt.for_vehicle
             and (exists (select 1 from public.required_documents r where r.doc_type = dt.doc_type and r.kind = any (kinds))
                  or ('services' = any (kinds)
                      and exists (select 1 from public.service_categories sc where sc.doc_type = dt.doc_type))
                  or ('host' = any (kinds)
                      and exists (select 1 from public.listing_kinds lk where lk.doc_type = dt.doc_type)))
           order by dt.sort loop
    docs := docs || public.document_state(me, null, t.doc_type);
  end loop;
  for t in select v.id, dt.doc_type from public.vehicles v cross join public.document_types dt
           where v.owner_id = me and v.active and dt.for_vehicle order by v.created_at, dt.sort loop
    docs := docs || public.document_state(me, t.id, t.doc_type);
  end loop;
  return jsonb_build_object(
    'role', (select role from public.profiles where id = me),
    'application', case when app.id is not null then jsonb_build_object('id', app.id, 'kind', app.kind,
      'status', app.status, 'display_name', app.display_name, 'phone', app.phone, 'company_name', app.company_name,
      'review_note', app.review_note, 'submitted_at', app.submitted_at) end,
    'approved_kinds', (select coalesce(jsonb_agg(distinct kind), '[]') from public.partner_applications
                       where applicant_id = me and status = 'approved'),
    'documents', docs,
    'vehicles', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'category', v.category, 'make', v.make,
        'model', v.model, 'colour', v.colour, 'plate', v.plate, 'year', v.year, 'approved', v.approved,
        'driver_name', (select display_name from public.chauffeurs where id = v.chauffeur_id),
        'driver_is_me', v.chauffeur_id = me,
        'invited_name', (select c.display_name from public.vehicle_pairings pr join public.chauffeurs c on c.id = pr.chauffeur_id
                         where pr.vehicle_id = v.id and pr.status = 'invited'))
        order by v.created_at), '[]')
      from public.vehicles v where v.owner_id = me and v.active),
    'invitations', (select coalesce(jsonb_agg(jsonb_build_object('id', pr.id,
        'vehicle', v.colour || ' ' || v.make || ' ' || v.model || ' · ' || v.plate,
        'owner_name', coalesce(own.company_name, own.display_name)) order by pr.invited_at), '[]')
      from public.vehicle_pairings pr join public.vehicles v on v.id = pr.vehicle_id
      left join lateral (select display_name, company_name from public.partner_applications
                         where applicant_id = v.owner_id and status = 'approved' order by reviewed_at desc limit 1) own on true
      where pr.chauffeur_id = me and pr.status = 'invited'),
    'availability', (select coalesce(jsonb_agg(jsonb_build_object('weekday', weekday, 'start_minute', start_minute,
        'end_minute', end_minute) order by weekday, start_minute), '[]') from public.availability where chauffeur_id = me));
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------------------------------------------

create function public.is_host(p_user uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.partner_applications where applicant_id = p_user and status = 'approved'
                 and kind = 'host')
$$;

-- The name guests see: the company if there is one, else the name on the approved application.
create function public.host_name(p_user uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(company_name, display_name) from public.partner_applications
  where applicant_id = p_user and status = 'approved' and kind = 'host'
  order by reviewed_at desc nulls last limit 1
$$;

-- The labels of what a host still needs to take bookings for this kind of place today. Empty: ready.
create function public.host_missing(p_user uuid, p_kind text) returns text[]
language sql stable security definer set search_path = public, pg_temp as $$
  select public.missing_documents(p_user, null, 'host')
    || coalesce((select array[t.label] from public.listing_kinds lk join public.document_types t using (doc_type)
                 where lk.kind = p_kind
                   and public.document_state(p_user, null, lk.doc_type) ->> 'state' <> 'approved'), '{}')
$$;

-- Guests can see it and ask for it.
create function public.listing_live(l public.listings) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select l.active and not l.hidden_by_desk and public.is_host(l.host_id)
     and cardinality(public.host_missing(l.host_id, l.kind)) = 0
$$;

-- An accepted booking at this time, or a block on these days. 'booked', 'blocked' or null. (A request being
-- accepted is not itself accepted yet, so it never conflicts with itself.)
create function public.listing_conflict(p_listing uuid, p_span tstzrange, p_days daterange) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when exists (select 1 from public.stay_bookings b where b.listing_id = p_listing and b.status = 'accepted'
                 and tstzrange(b.starts_at, b.ends_at) && p_span) then 'booked'
    when exists (select 1 from public.listing_blocks k where k.listing_id = p_listing
                 and daterange(k.first_day, k.last_day + 1) && p_days) then 'blocked'
  end
$$;

-- The terms a booking would have, worked out from the listing and what the guest chose, or a refusal in plain words.
-- p: {check_in, check_out, guests} for a villa or residence; {starts_at, hours, guests} for a yacht; and note.
create function public.stay_terms(l public.listings, p jsonb, p_me uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  s public.app_settings;
  lk public.listing_kinds;
  k text;
  v_in date;
  v_out date;
  v_start timestamptz;
  v_end timestamptz;
  v_days daterange;
  v_units int;
  v_guests int := public.int_or_null(p -> 'guests');
  v_note text := nullif(trim(coalesce(p ->> 'note', '')), '');
  v_sub bigint;
  v_tax bigint;
  v_lines jsonb;
begin
  select * into s from public.app_settings;
  select * into lk from public.listing_kinds where kind = l.kind;
  if l.id is null or not public.listing_live(l) then
    raise exception 'This place is not available any more.' using errcode = 'P0001';
  end if;
  if l.host_id = p_me then raise exception 'You cannot book your own place.' using errcode = 'P0001'; end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('check_in', 'check_out', 'starts_at', 'hours', 'guests', 'note') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  if lk.unit = 'night' then
    if coalesce(p ->> 'check_in', '') !~ '^\d{4}-\d{2}-\d{2}$' or coalesce(p ->> 'check_out', '') !~ '^\d{4}-\d{2}-\d{2}$' then
      raise exception 'Choose the day you arrive and the day you leave.' using errcode = 'P0001';
    end if;
    begin
      v_in := (p ->> 'check_in')::date;
      v_out := (p ->> 'check_out')::date;
    exception when others then
      raise exception 'Choose the day you arrive and the day you leave.' using errcode = 'P0001';
    end;
    if v_out <= v_in then raise exception 'You leave after the day you arrive.' using errcode = 'P0001'; end if;
    v_units := v_out - v_in;
    if v_units < l.min_units then
      raise exception 'This place needs at least % nights.', l.min_units using errcode = 'P0001';
    end if;
    if v_units > s.stay_max_nights then
      raise exception 'Stays are up to % nights. Ask the desk for longer.', s.stay_max_nights using errcode = 'P0001';
    end if;
    v_start := (v_in + time '15:00')::timestamp at time zone 'America/Toronto';
    v_end := (v_out + time '11:00')::timestamp at time zone 'America/Toronto';
    v_days := daterange(v_in, v_out);
  else
    if p ? 'check_in' or p ? 'check_out' then
      raise exception 'A charter has a start time and hours, not nights.' using errcode = 'P0001';
    end if;
    begin
      v_start := (p ->> 'starts_at')::timestamptz;
    exception when others then
      v_start := null;
    end;
    if v_start is null then raise exception 'Choose when the charter starts.' using errcode = 'P0001'; end if;
    if extract(second from v_start) <> 0
       or extract(minute from v_start at time zone 'America/Toronto') not in (0, 30) then
      raise exception 'Start on the hour or the half hour.' using errcode = 'P0001';
    end if;
    v_units := public.int_or_null(p -> 'hours');
    if v_units is null or v_units < l.min_units or v_units > 12 then
      raise exception 'Charters are % to 12 hours.', l.min_units using errcode = 'P0001';
    end if;
    v_end := v_start + make_interval(hours => v_units);
    v_days := daterange(public.toronto_date(v_start), public.toronto_date(v_end - interval '1 second') + 1);
  end if;
  if v_start < now() + make_interval(hours => l.notice_hours) then
    raise exception 'This needs at least % hours'' notice before it starts.', l.notice_hours using errcode = 'P0001';
  end if;
  if v_start > now() + make_interval(days => s.stay_max_days_ahead) then
    raise exception 'You can book up to % days ahead.', s.stay_max_days_ahead using errcode = 'P0001';
  end if;
  if v_guests is null or v_guests < 1 or v_guests > l.max_guests then
    raise exception 'This place takes 1 to % guests.', l.max_guests using errcode = 'P0001';
  end if;
  if v_note is not null and char_length(v_note) > 500 then
    raise exception 'Keep the note to 500 characters.' using errcode = 'P0001';
  end if;
  if public.listing_conflict(l.id, tstzrange(v_start, v_end), v_days) is not null then
    raise exception '%', case when lk.unit = 'night' then 'Those dates are not available. Choose others.'
                              else 'That time is not available. Choose another.' end using errcode = 'P0001';
  end if;
  v_sub := l.price_minor * v_units + l.fee_minor;
  v_tax := (v_sub * s.tax_bps + 5000) / 10000;
  v_lines := jsonb_build_array(jsonb_build_object(
    'label', format('%s %s × %s', v_units, case when v_units = 1 then lk.unit else lk.unit || 's' end, public.cad(l.price_minor)),
    'amount_minor', l.price_minor * v_units, 'kind', 'price'));
  if l.fee_minor > 0 then
    v_lines := v_lines || jsonb_build_object('label', lk.fee_label, 'amount_minor', l.fee_minor, 'kind', 'fee');
  end if;
  v_lines := v_lines || jsonb_build_object('label', s.tax_label, 'amount_minor', v_tax, 'kind', 'tax');
  return jsonb_build_object('check_in', v_in, 'check_out', v_out, 'starts_at', v_start, 'ends_at', v_end,
    'days_from', lower(v_days), 'days_to', upper(v_days), 'units', v_units, 'unit', lk.unit, 'guests', v_guests,
    'note', v_note, 'lines', v_lines, 'subtotal_minor', v_sub, 'tax_minor', v_tax, 'total_minor', v_sub + v_tax,
    'free_cancel_days', l.free_cancel_days, 'late_cancel_percent', l.late_cancel_percent,
    'cancel_terms', public.cancel_terms_text(l.free_cancel_days, l.late_cancel_percent));
end $$;

-- The cancellation terms in one sentence.
create function public.cancel_terms_text(p_days int, p_percent int) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case
    when p_percent = 0 then 'Free to cancel until it starts.'
    when p_days = 0 then format('Free to cancel until it starts; %s%% of the total is kept after that.', p_percent)
    else format('Free to cancel until %s %s before it starts; after that %s%% of the total is kept.',
                p_days, case when p_days = 1 then 'day' else 'days' end, p_percent) end
$$;

create function public.listing_json(l public.listings, p_side text) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', l.id, 'kind', l.kind, 'kind_label', lk.label, 'unit', lk.unit,
      'fee_label', lk.fee_label, 'title', l.title, 'description', l.description, 'area', l.area,
      'max_guests', l.max_guests, 'bedrooms', l.bedrooms, 'price_minor', l.price_minor, 'fee_minor', l.fee_minor,
      'min_units', l.min_units, 'notice_hours', l.notice_hours, 'free_cancel_days', l.free_cancel_days,
      'late_cancel_percent', l.late_cancel_percent,
      'cancel_terms', public.cancel_terms_text(l.free_cancel_days, l.late_cancel_percent),
      'host_name', public.host_name(l.host_id))
    || case when p_side = 'guest' then '{}'::jsonb else jsonb_build_object('address', l.address, 'active', l.active,
         'hidden_by_desk', l.hidden_by_desk, 'hidden_note', l.hidden_note,
         'missing', to_jsonb(public.host_missing(l.host_id, l.kind))) end
  from public.listing_kinds lk where lk.kind = l.kind
$$;

-- What a guest may do about cancelling, and what it would cost now.
create function public.stay_cancel_terms_of(b public.stay_bookings) returns jsonb
language plpgsql stable set search_path = public, pg_temp as $$
declare
  v_fee bigint;
begin
  if b.status = 'requested' then
    return jsonb_build_object('can_cancel', true, 'fee_minor', 0, 'message', 'Nothing is booked yet, so cancelling is free.');
  end if;
  if b.status <> 'accepted' then
    return jsonb_build_object('can_cancel', false, 'fee_minor', 0, 'message', null);
  end if;
  if now() >= b.starts_at then
    return jsonb_build_object('can_cancel', false, 'fee_minor', 0, 'message', 'It has started. Call the desk.');
  end if;
  if now() < b.starts_at - make_interval(days => b.free_cancel_days) or b.late_cancel_percent = 0 then
    return jsonb_build_object('can_cancel', true, 'fee_minor', 0, 'message',
      case when b.free_cancel_days = 0 or b.late_cancel_percent = 0 then 'Cancelling is free until it starts.'
           else format('Cancelling now is free (until %s %s before it starts).', b.free_cancel_days,
                       case when b.free_cancel_days = 1 then 'day' else 'days' end) end);
  end if;
  v_fee := (b.total_minor * b.late_cancel_percent + 50) / 100;
  return jsonb_build_object('can_cancel', true, 'fee_minor', v_fee, 'message',
    format('Cancelling now costs %s (%s%% of the total): it is less than %s %s before it starts.', public.cad(v_fee),
           b.late_cancel_percent, b.free_cancel_days, case when b.free_cancel_days = 1 then 'day' else 'days' end));
end $$;

-- A booking as one side sees it. side: guest, host or admin.
create function public.stay_json(b public.stay_bookings, p_side text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  j jsonb;
  t jsonb;
begin
  j := jsonb_build_object('id', b.id, 'listing_id', b.listing_id, 'kind', b.kind,
    'kind_label', (select label from public.listing_kinds where kind = b.kind),
    'unit', (select unit from public.listing_kinds where kind = b.kind),
    'title', b.title, 'area', b.area, 'host_name', public.host_name(b.host_id),
    'check_in', b.check_in, 'check_out', b.check_out, 'starts_at', b.starts_at, 'ends_at', b.ends_at,
    'units', b.units, 'guests', b.guests, 'lines', b.lines, 'subtotal_minor', b.subtotal_minor,
    'tax_minor', b.tax_minor, 'total_minor', b.total_minor, 'free_cancel_days', b.free_cancel_days,
    'late_cancel_percent', b.late_cancel_percent,
    'cancel_terms', public.cancel_terms_text(b.free_cancel_days, b.late_cancel_percent),
    'note', b.note, 'status', b.status, 'respond_by', b.respond_by, 'decline_reason', b.decline_reason,
    'cancelled_by', b.cancelled_by, 'cancel_reason', b.cancel_reason,
    'cancellation_charged_minor', b.cancellation_charged_minor, 'created_at', b.created_at,
    -- The address once the host has accepted (and for the host and the desk).
    'address', case when p_side <> 'guest' or b.status in ('accepted', 'completed')
                    then (select address from public.listings where id = b.listing_id) end);
  if p_side = 'guest' then
    t := public.stay_cancel_terms_of(b);
    j := j || jsonb_build_object('can_cancel', t -> 'can_cancel', 'cancel_fee_minor', t -> 'fee_minor',
      'cancel_message', t -> 'message');
  else
    j := j || jsonb_build_object(
      'guest_first_name', (select nullif(split_part(coalesce(full_name, ''), ' ', 1), '') from public.profiles
                           where id = b.customer_id),
      'can_cancel', b.status = 'accepted' and now() < b.starts_at);
  end if;
  if p_side = 'admin' then
    j := j || jsonb_build_object(
      'guest_name', (select full_name from public.profiles where id = b.customer_id),
      'guest_email', (select email from auth.users where id = b.customer_id),
      'host_email', (select email from auth.users where id = b.host_id));
  end if;
  return j;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- The host: listings, blocked dates, requests
-- ---------------------------------------------------------------------------------------------------------------

-- p: {id?, kind, title, description, area, address, max_guests, bedrooms, price_minor, fee_minor, min_units,
-- notice_hours, free_cancel_days, late_cancel_percent, active}. A change applies to bookings asked for afterwards.
create function public.save_listing(p jsonb) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  k text;
  lk public.listing_kinds;
  l public.listings;
  v_active boolean;
  v_id uuid;
begin
  if me is null or not public.is_host(me) then
    raise exception 'Places are listed once your application as a host is approved.' using errcode = 'P0001';
  end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('id', 'kind', 'title', 'description', 'area', 'address', 'max_guests', 'bedrooms', 'price_minor',
                 'fee_minor', 'min_units', 'notice_hours', 'free_cancel_days', 'late_cancel_percent', 'active') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  select * into lk from public.listing_kinds where kind = p ->> 'kind';
  if lk.kind is null then raise exception 'Choose what kind of place this is.' using errcode = 'P0001'; end if;
  if char_length(trim(coalesce(p ->> 'title', ''))) not between 3 and 80 then
    raise exception 'Give the place a title (3 to 80 characters).' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p ->> 'description', ''))) > 1000 then
    raise exception 'Keep the description to 1,000 characters.' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p ->> 'area', ''))) not between 2 and 80 then
    raise exception 'Say where it is, as guests will see it (a town or a neighbourhood).' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p ->> 'address', ''))) not between 5 and 200 then
    raise exception 'Enter the address (or the marina and berth) guests are given once you accept.' using errcode = 'P0001';
  end if;
  if public.int_or_null(p -> 'max_guests') is null or (p ->> 'max_guests')::int not between 1 and 50 then
    raise exception 'Guests: 1 to 50.' using errcode = 'P0001';
  end if;
  if public.int_or_null(p -> 'bedrooms') is null or (p ->> 'bedrooms')::int not between 0 and 30 then
    raise exception 'Bedrooms (or cabins): 0 to 30.' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p -> 'price_minor') is distinct from 'number'
     or (p ->> 'price_minor')::numeric <> trunc((p ->> 'price_minor')::numeric)
     or (p ->> 'price_minor')::numeric not between 5000 and 10000000 then
    raise exception 'Set a price per % between $50 and $100,000.', lk.unit using errcode = 'P0001';
  end if;
  if jsonb_typeof(p -> 'fee_minor') is distinct from 'number'
     or (p ->> 'fee_minor')::numeric <> trunc((p ->> 'fee_minor')::numeric)
     or (p ->> 'fee_minor')::numeric not between 0 and 1000000 then
    raise exception 'Set the % fee between $0 and $10,000.', lower(lk.fee_label) using errcode = 'P0001';
  end if;
  if public.int_or_null(p -> 'min_units') is null
     or (p ->> 'min_units')::int not between 1 and (case when lk.unit = 'hour' then 12 else 30 end) then
    raise exception '%', case when lk.unit = 'hour' then 'The shortest charter: 1 to 12 hours.'
                              else 'The shortest stay: 1 to 30 nights.' end using errcode = 'P0001';
  end if;
  if public.int_or_null(p -> 'notice_hours') is null or (p ->> 'notice_hours')::int not between 2 and 720 then
    raise exception 'Set the notice you need: 2 hours to 30 days.' using errcode = 'P0001';
  end if;
  if public.int_or_null(p -> 'free_cancel_days') is null or (p ->> 'free_cancel_days')::int not between 0 and 60 then
    raise exception 'Free cancellation: 0 to 60 days before it starts.' using errcode = 'P0001';
  end if;
  if public.int_or_null(p -> 'late_cancel_percent') is null or (p ->> 'late_cancel_percent')::int not between 0 and 100 then
    raise exception 'What is kept after that: 0 to 100 percent.' using errcode = 'P0001';
  end if;
  if p ? 'active' and jsonb_typeof(p -> 'active') <> 'boolean' then
    raise exception 'Say whether the place is shown to guests.' using errcode = 'P0001';
  end if;
  v_active := coalesce((p ->> 'active')::boolean, true);
  if v_active and lk.doc_type is not null
     and public.document_state(me, null, lk.doc_type) ->> 'state' <> 'approved' then
    raise exception 'This needs your % approved first. Upload it in Documents.',
      (select label from public.document_types where doc_type = lk.doc_type) using errcode = 'P0001';
  end if;

  if p ? 'id' then
    select * into l from public.listings where id = public.uuid_or_null(p ->> 'id') and host_id = me for update;
    if l.id is null then raise exception 'That place was not found.' using errcode = 'P0001'; end if;
    if l.kind <> lk.kind and exists (select 1 from public.stay_bookings where listing_id = l.id) then
      raise exception 'A place that has been booked keeps its kind. List a new one instead.' using errcode = 'P0001';
    end if;
    update public.listings set kind = lk.kind, title = trim(p ->> 'title'), description = trim(coalesce(p ->> 'description', '')),
      area = trim(p ->> 'area'), address = trim(p ->> 'address'), max_guests = (p ->> 'max_guests')::int,
      bedrooms = (p ->> 'bedrooms')::int, price_minor = (p ->> 'price_minor')::bigint, fee_minor = (p ->> 'fee_minor')::bigint,
      min_units = (p ->> 'min_units')::int, notice_hours = (p ->> 'notice_hours')::int,
      free_cancel_days = (p ->> 'free_cancel_days')::int, late_cancel_percent = (p ->> 'late_cancel_percent')::int,
      active = v_active, updated_at = now()
    where id = l.id;
    return l.id;
  end if;
  perform 1 from public.profiles where id = me for update;
  if (select count(*) from public.listings where host_id = me) >= 10 then
    raise exception 'You can list up to 10 places. Change or switch off one you have.' using errcode = 'P0001';
  end if;
  insert into public.listings (host_id, kind, title, description, area, address, max_guests, bedrooms, price_minor,
    fee_minor, min_units, notice_hours, free_cancel_days, late_cancel_percent, active)
  values (me, lk.kind, trim(p ->> 'title'), trim(coalesce(p ->> 'description', '')), trim(p ->> 'area'),
    trim(p ->> 'address'), (p ->> 'max_guests')::int, (p ->> 'bedrooms')::int, (p ->> 'price_minor')::bigint,
    (p ->> 'fee_minor')::bigint, (p ->> 'min_units')::int, (p ->> 'notice_hours')::int,
    (p ->> 'free_cancel_days')::int, (p ->> 'late_cancel_percent')::int, v_active)
  returning id into v_id;
  return v_id;
end $$;

-- Takes days off sale (the nights from p_first to p_last, or those days for a yacht). Never over an accepted booking.
create function public.block_dates(p_listing uuid, p_first date, p_last date, p_note text default null) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  l public.listings;
  v_id uuid;
begin
  select * into l from public.listings where id = p_listing and host_id = auth.uid() for update;
  if l.id is null then raise exception 'That place was not found.' using errcode = 'P0001'; end if;
  if p_first is null or p_last is null or p_first < public.toronto_today() or p_last < p_first
     or p_last > public.toronto_today() + 365 then
    raise exception 'Choose days from today, up to a year ahead.' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p_note, ''))) > 120 then
    raise exception 'Keep the note to 120 characters.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.stay_bookings b where b.listing_id = l.id and b.status = 'accepted'
             and b.days && daterange(p_first, p_last + 1)) then
    raise exception 'You have a booking on those days. Cancel it first if you must.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.listing_blocks where listing_id = l.id and last_day >= public.toronto_today()) >= 50 then
    raise exception 'A place can have up to 50 blocks ahead. Remove one first.' using errcode = 'P0001';
  end if;
  insert into public.listing_blocks (listing_id, first_day, last_day, note)
  values (l.id, p_first, p_last, nullif(trim(coalesce(p_note, '')), '')) returning id into v_id;
  return v_id;
end $$;

create function public.unblock_dates(p_block uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  delete from public.listing_blocks k using public.listings l
  where k.id = p_block and l.id = k.listing_id and l.host_id = auth.uid();
  if not found then raise exception 'That block was not found.' using errcode = 'P0001'; end if;
end $$;

-- What the Partner app's Places and Stays tabs show: one call.
create function public.my_host_desk() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return jsonb_build_object(
    'approved', public.is_host(me),
    'missing', to_jsonb(public.missing_documents(me, null, 'host')),
    'listings', (select coalesce(jsonb_agg(public.listing_json(l, 'host') || jsonb_build_object(
        'blocks', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'first_day', k.first_day,
            'last_day', k.last_day, 'note', k.note) order by k.first_day), '[]')
          from public.listing_blocks k where k.listing_id = l.id and k.last_day >= public.toronto_today()))
        order by l.created_at), '[]')
      from public.listings l where l.host_id = me),
    'bookings', (select coalesce(jsonb_agg(public.stay_json(b, 'host')
        order by case b.status when 'requested' then 0 when 'accepted' then 1 else 2 end, b.starts_at, b.id), '[]')
      from public.stay_bookings b
      where b.host_id = me and (b.status in ('requested', 'accepted') or b.ends_at > now() - interval '30 days')));
end $$;

-- p_accept false declines (the reason is optional; the guest sees it). Accepting checks the host is ready and the
-- dates are free, then declines every other request for the same dates.
create function public.respond_stay(p_booking uuid, p_accept boolean, p_reason text default null) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  b public.stay_bookings;
  l public.listings;
  missing text[];
begin
  select * into b from public.stay_bookings where id = p_booking and host_id = me;
  if b.id is null then raise exception 'This request was not found.' using errcode = 'P0001'; end if;
  -- One decision at a time per place, so two overlapping requests can never both be accepted.
  select * into l from public.listings where id = b.listing_id for update;
  select * into b from public.stay_bookings where id = p_booking for update;
  if b.status = 'accepted' and p_accept then return 'accepted'; end if;
  if b.status = 'declined' and not p_accept then return 'declined'; end if;
  if b.status = 'expired' or (b.status = 'requested' and now() > b.respond_by) then
    raise exception 'This request has expired.' using errcode = 'P0001';
  end if;
  if b.status <> 'requested' then raise exception 'This request is no longer open.' using errcode = 'P0001'; end if;
  if not p_accept then
    update public.stay_bookings set status = 'declined', responded_at = now(),
      decline_reason = left(nullif(trim(p_reason), ''), 300) where id = b.id;
    return 'declined';
  end if;
  missing := public.host_missing(me, b.kind);
  if cardinality(missing) > 0 then
    raise exception 'Not ready: %. Upload it in Documents, or wait for the desk to approve it.', missing[1]
      using errcode = 'P0001';
  end if;
  if l.hidden_by_desk then
    raise exception 'The desk has hidden this place. Ask the desk.' using errcode = 'P0001';
  end if;
  if public.listing_conflict(l.id, tstzrange(b.starts_at, b.ends_at), b.days) is not null then
    raise exception 'You already have a booking or a block then.' using errcode = 'P0001';
  end if;
  update public.stay_bookings set status = 'accepted', responded_at = now() where id = b.id;
  update public.stay_bookings set status = 'declined', responded_at = now(),
    decline_reason = 'Those dates were just booked by another guest.'
  where listing_id = l.id and status = 'requested' and id <> b.id
    and tstzrange(starts_at, ends_at) && tstzrange(b.starts_at, b.ends_at);
  return 'accepted';
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- The guest: browsing, a price for chosen dates, asking, cancelling
-- ---------------------------------------------------------------------------------------------------------------

-- The places guests can ask for (optionally one kind), cheapest first within each kind.
create function public.browse_stays(p_kind text default null) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return (select coalesce(jsonb_agg(public.listing_json(l, 'guest')
      order by (select sort from public.listing_kinds where kind = l.kind), l.price_minor, l.id), '[]')
    from (select * from public.listings x
          where (p_kind is null or x.kind = p_kind) and x.host_id <> me and public.listing_live(x)
          order by x.price_minor limit 200) l);
end $$;

-- One place, and when it is taken in the next year (without saying by whom).
create function public.stay_listing(p_listing uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  l public.listings;
begin
  select * into l from public.listings where id = p_listing;
  if l.id is null or not public.listing_live(l) then
    raise exception 'This place is not available any more.' using errcode = 'P0001';
  end if;
  return public.listing_json(l, 'guest') || jsonb_build_object(
    'taken_days', (select coalesce(jsonb_agg(jsonb_build_object('first_day', x.f, 'last_day', x.t) order by x.f), '[]')
      from (select lower(b.days) f, upper(b.days) - 1 t from public.stay_bookings b
            where b.listing_id = l.id and b.status = 'accepted' and upper(b.days) > public.toronto_today()
            union all
            select k.first_day, k.last_day from public.listing_blocks k
            where k.listing_id = l.id and k.last_day >= public.toronto_today()) x),
    'taken_times', case when l.kind = 'yacht' then (
      select coalesce(jsonb_agg(jsonb_build_object('starts_at', b.starts_at, 'ends_at', b.ends_at) order by b.starts_at), '[]')
      from public.stay_bookings b where b.listing_id = l.id and b.status = 'accepted' and b.ends_at > now()) end);
end $$;

-- The price and terms for chosen dates, or why they cannot be booked.
create function public.quote_stay(p_listing uuid, p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  l public.listings;
begin
  if auth.uid() is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  select * into l from public.listings where id = p_listing;
  return public.stay_terms(l, p, auth.uid());
end $$;

-- Asks the host. p_expected_total_minor is the total the guest saw. The same key sent again returns the first answer.
create function public.request_stay(p_listing uuid, p jsonb, p_idempotency_key text, p_expected_total_minor bigint)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  s public.app_settings;
  l public.listings;
  b public.stay_bookings;
  q jsonb;
  v_id uuid;
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  select * into s from public.app_settings;
  if p_idempotency_key is null or char_length(p_idempotency_key) not between 8 and 80 then
    raise exception 'Something went wrong. Try again.' using errcode = 'P0001';
  end if;
  perform 1 from public.profiles where id = me for update;
  select * into b from public.stay_bookings where customer_id = me and idempotency_key = p_idempotency_key;
  if b.id is not null then
    if b.listing_id <> p_listing then raise exception 'Something went wrong. Try again.' using errcode = 'P0001'; end if;
    return jsonb_build_object('id', b.id, 'status', b.status, 'already', true);
  end if;
  select * into l from public.listings where id = p_listing;
  q := public.stay_terms(l, p, me);
  if exists (select 1 from public.stay_bookings where listing_id = l.id and customer_id = me
             and status in ('requested', 'accepted')
             and tstzrange(starts_at, ends_at) && tstzrange((q ->> 'starts_at')::timestamptz, (q ->> 'ends_at')::timestamptz)) then
    raise exception 'You have already asked for these dates.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.stay_bookings where customer_id = me and status = 'requested') >= 5 then
    raise exception 'You have 5 requests waiting. Wait for an answer or cancel one.' using errcode = 'P0001';
  end if;
  if (q ->> 'total_minor')::bigint <> coalesce(p_expected_total_minor, -1) then
    raise exception 'The price is now %. Check it and try again.', public.cad((q ->> 'total_minor')::bigint)
      using errcode = 'P0001';
  end if;
  insert into public.stay_bookings (listing_id, customer_id, host_id, idempotency_key, kind, title, area, check_in,
    check_out, starts_at, ends_at, days, units, guests, unit_price_minor, fee_minor, lines, subtotal_minor, tax_minor,
    total_minor, free_cancel_days, late_cancel_percent, note, respond_by)
  values (l.id, me, l.host_id, p_idempotency_key, l.kind, l.title, l.area, (q ->> 'check_in')::date,
    (q ->> 'check_out')::date, (q ->> 'starts_at')::timestamptz, (q ->> 'ends_at')::timestamptz,
    daterange((q ->> 'days_from')::date, (q ->> 'days_to')::date), (q ->> 'units')::int, (q ->> 'guests')::int,
    l.price_minor, l.fee_minor, q -> 'lines', (q ->> 'subtotal_minor')::bigint, (q ->> 'tax_minor')::bigint,
    (q ->> 'total_minor')::bigint, l.free_cancel_days, l.late_cancel_percent, q ->> 'note',
    least(now() + make_interval(hours => s.stay_respond_hours), (q ->> 'starts_at')::timestamptz - interval '1 hour'))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'requested', 'already', false);
end $$;

create function public.my_stays() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return (select coalesce(jsonb_agg(public.stay_json(b, 'guest') order by b.starts_at desc, b.id), '[]')
    from (select * from public.stay_bookings where customer_id = me order by starts_at desc limit 200) b);
end $$;

-- The guest cancels (free while it waits; then by the place's terms, with the fee they saw); the host cancels an
-- accepted one with a reason before it starts; the desk cancels any open one with a reason, at no fee.
create function public.cancel_stay(p_booking uuid, p_expected_fee_minor bigint, p_reason text default null)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  b public.stay_bookings;
  t jsonb;
  v_side text;
  v_fee bigint := 0;
  v_reason text := left(nullif(trim(coalesce(p_reason, '')), ''), 300);
begin
  select * into b from public.stay_bookings where id = p_booking for update;
  v_side := case when b.id is null then null when public.is_admin() then 'admin' when b.customer_id = me then 'customer'
                 when b.host_id = me then 'host' end;
  if v_side is null then raise exception 'This booking was not found.' using errcode = 'P0001'; end if;
  if b.status = 'cancelled' then
    return jsonb_build_object('status', 'cancelled', 'fee_minor', coalesce(b.cancellation_charged_minor, 0), 'already', true);
  end if;
  if b.status not in ('requested', 'accepted') then
    raise exception 'This booking is no longer open.' using errcode = 'P0001';
  end if;
  if v_side = 'customer' then
    t := public.stay_cancel_terms_of(b);
    if not (t ->> 'can_cancel')::boolean then raise exception '%', t ->> 'message' using errcode = 'P0001'; end if;
    v_fee := (t ->> 'fee_minor')::bigint;
    if v_fee <> coalesce(p_expected_fee_minor, -1) then
      raise exception 'The cancellation fee is now %. Check it and try again.', public.cad(v_fee) using errcode = 'P0001';
    end if;
  else
    if char_length(coalesce(v_reason, '')) < 3 then
      raise exception 'Say why, so the guest knows.' using errcode = 'P0001';
    end if;
    if v_side = 'host' and b.status = 'requested' then
      raise exception 'Decline the request instead.' using errcode = 'P0001';
    end if;
    if v_side = 'host' and now() >= b.starts_at then
      raise exception 'It has started. Call the desk.' using errcode = 'P0001';
    end if;
  end if;
  update public.stay_bookings set status = 'cancelled', cancelled_at = now(), cancelled_by = v_side,
    cancel_reason = v_reason, cancellation_charged_minor = v_fee where id = b.id;
  if v_side = 'admin' then
    perform public.audit('stay.cancel', b.id::text, jsonb_build_object('listing', b.listing_id, 'reason', v_reason));
  end if;
  return jsonb_build_object('status', 'cancelled', 'fee_minor', v_fee, 'already', false);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Hotels and flights: the customer
-- ---------------------------------------------------------------------------------------------------------------

create function public.travel_quote_json(q public.travel_quotes) returns jsonb
language sql stable set search_path = public, pg_temp as $$
  select jsonb_build_object('id', q.id, 'supplier', q.supplier, 'lines', q.lines, 'total_minor', q.total_minor,
    'terms', q.terms, 'valid_until', q.valid_until,
    'status', case when q.status = 'open' and q.valid_until < now() then 'expired' else q.status end,
    'created_at', q.created_at)
$$;

create function public.travel_json(r public.travel_requests, p_admin boolean) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', r.id, 'kind', r.kind, 'destination', r.destination, 'origin', r.origin,
    'depart_on', r.depart_on, 'return_on', r.return_on, 'travellers', r.travellers, 'rooms', r.rooms, 'cabin', r.cabin,
    'budget_minor', r.budget_minor, 'notes', r.notes, 'status', r.status, 'accepted_quote_id', r.accepted_quote_id,
    'booking_reference', r.booking_reference, 'closed_note', r.closed_note, 'cancelled_by', r.cancelled_by,
    'cancel_reason', r.cancel_reason, 'created_at', r.created_at,
    'customer_name', case when p_admin then (select full_name from public.profiles where id = r.customer_id) end,
    'customer_email', case when p_admin then (select email from auth.users where id = r.customer_id) end,
    'quotes', (select coalesce(jsonb_agg(public.travel_quote_json(q) order by q.created_at), '[]')
               from public.travel_quotes q where q.request_id = r.id and (p_admin or q.status in ('open', 'accepted'))))
$$;

-- p: {kind: hotel|flight, destination, origin (flights), depart_on, return_on (hotels; optional for a flight),
-- travellers, rooms (hotels), cabin (flights), budget_minor?, notes?}.
create function public.request_travel(p jsonb, p_idempotency_key text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  k text;
  r public.travel_requests;
  v_kind text := p ->> 'kind';
  v_dest text := trim(coalesce(p ->> 'destination', ''));
  v_origin text := nullif(trim(coalesce(p ->> 'origin', '')), '');
  v_depart date;
  v_return date;
  v_trav int := public.int_or_null(p -> 'travellers');
  v_rooms int;
  v_cabin text;
  v_budget bigint;
  v_notes text := trim(coalesce(p ->> 'notes', ''));
  v_today date := public.toronto_today();
  v_id uuid;
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  if p_idempotency_key is null or char_length(p_idempotency_key) not between 8 and 80 then
    raise exception 'Something went wrong. Try again.' using errcode = 'P0001';
  end if;
  perform 1 from public.profiles where id = me for update;
  select * into r from public.travel_requests where customer_id = me and idempotency_key = p_idempotency_key;
  if r.id is not null then return jsonb_build_object('id', r.id, 'status', r.status, 'already', true); end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('kind', 'destination', 'origin', 'depart_on', 'return_on', 'travellers', 'rooms', 'cabin',
                 'budget_minor', 'notes') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  if v_kind is null or v_kind not in ('hotel', 'flight') then
    raise exception 'Choose a hotel or a flight.' using errcode = 'P0001';
  end if;
  if char_length(v_dest) not between 2 and 120 then
    raise exception 'Say where you are going (2 to 120 characters).' using errcode = 'P0001';
  end if;
  if v_kind = 'flight' and char_length(coalesce(v_origin, '')) not between 2 and 120 then
    raise exception 'Say where you fly from (2 to 120 characters).' using errcode = 'P0001';
  end if;
  begin
    v_depart := case when coalesce(p ->> 'depart_on', '') ~ '^\d{4}-\d{2}-\d{2}$' then (p ->> 'depart_on')::date end;
    v_return := case when coalesce(p ->> 'return_on', '') ~ '^\d{4}-\d{2}-\d{2}$' then (p ->> 'return_on')::date end;
  exception when others then
    v_depart := null;
  end;
  if v_depart is null or v_depart <= v_today or v_depart > v_today + 365 then
    raise exception 'Choose a date from tomorrow, up to a year ahead.' using errcode = 'P0001';
  end if;
  if v_kind = 'hotel' and (v_return is null or v_return <= v_depart or v_return > v_depart + 60) then
    raise exception 'Choose the day you leave: after the day you arrive, within 60 nights.' using errcode = 'P0001';
  end if;
  if v_kind = 'flight' and p ? 'return_on' and jsonb_typeof(p -> 'return_on') <> 'null'
     and (v_return is null or v_return < v_depart or v_return > v_depart + 365) then
    raise exception 'The return is on or after the day you leave, or leave it empty for one way.' using errcode = 'P0001';
  end if;
  if v_trav is null or v_trav not between 1 and 20 then
    raise exception 'Travellers: 1 to 20.' using errcode = 'P0001';
  end if;
  if v_kind = 'hotel' then
    v_rooms := coalesce(public.int_or_null(p -> 'rooms'), -1);
    if v_rooms not between 1 and 10 then raise exception 'Rooms: 1 to 10.' using errcode = 'P0001'; end if;
    v_origin := null;
  else
    v_cabin := p ->> 'cabin';
    if v_cabin is null or v_cabin not in ('economy', 'premium_economy', 'business', 'first') then
      raise exception 'Choose the cabin.' using errcode = 'P0001';
    end if;
  end if;
  if p ? 'budget_minor' and jsonb_typeof(p -> 'budget_minor') <> 'null' then
    if jsonb_typeof(p -> 'budget_minor') <> 'number'
       or (p ->> 'budget_minor')::numeric <> trunc((p ->> 'budget_minor')::numeric)
       or (p ->> 'budget_minor')::numeric not between 0 and 100000000 then
      raise exception 'Set a budget up to $1,000,000, or leave it empty.' using errcode = 'P0001';
    end if;
    v_budget := (p ->> 'budget_minor')::bigint;
  end if;
  if char_length(v_notes) > 1000 then raise exception 'Keep the notes to 1,000 characters.' using errcode = 'P0001'; end if;
  if (select count(*) from public.travel_requests where customer_id = me and status in ('requested', 'quoted')) >= 10 then
    raise exception 'You have 10 requests open. Wait for an answer or cancel one.' using errcode = 'P0001';
  end if;
  insert into public.travel_requests (customer_id, idempotency_key, kind, destination, origin, depart_on, return_on,
    travellers, rooms, cabin, budget_minor, notes)
  values (me, p_idempotency_key, v_kind, v_dest, v_origin, v_depart, v_return, v_trav, v_rooms, v_cabin, v_budget, v_notes)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'requested', 'already', false);
end $$;

create function public.my_travel() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return (select coalesce(jsonb_agg(public.travel_json(r, false) order by r.depart_on desc, r.created_at desc), '[]')
    from (select * from public.travel_requests where customer_id = me order by depart_on desc limit 200) r);
end $$;

create function public.accept_travel_quote(p_quote uuid, p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  q public.travel_quotes;
  r public.travel_requests;
begin
  select * into q from public.travel_quotes where id = p_quote;
  select * into r from public.travel_requests where id = q.request_id for update;
  if q.id is null or r.id is null or r.customer_id is distinct from auth.uid() then
    raise exception 'This quote was not found.' using errcode = 'P0001';
  end if;
  select * into q from public.travel_quotes where id = p_quote for update;
  if q.status = 'accepted' then return jsonb_build_object('status', r.status, 'already', true); end if;
  if q.status <> 'open' or r.status <> 'quoted' then
    raise exception 'This quote is no longer available.' using errcode = 'P0001';
  end if;
  if q.valid_until < now() then
    raise exception 'This quote has expired. Ask the desk for a new one.' using errcode = 'P0001';
  end if;
  if q.total_minor <> coalesce(p_expected_total_minor, -1) then
    raise exception 'This quote is %. Check it and accept again.', public.cad(q.total_minor) using errcode = 'P0001';
  end if;
  update public.travel_quotes set status = 'accepted', accepted_at = now() where id = q.id;
  update public.travel_quotes set status = 'superseded' where request_id = r.id and status = 'open';
  update public.travel_requests set status = 'accepted', accepted_quote_id = q.id where id = r.id;
  return jsonb_build_object('status', 'accepted', 'already', false);
end $$;

-- The customer cancels while nothing is booked (free); the desk cancels any open one with a reason (the supplier's
-- terms decide what is refunded, outside the app).
create function public.cancel_travel(p_request uuid, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.travel_requests;
  v_admin boolean := public.is_admin();
  v_reason text := left(nullif(trim(coalesce(p_reason, '')), ''), 300);
begin
  select * into r from public.travel_requests where id = p_request for update;
  if r.id is null or not (v_admin or r.customer_id = auth.uid()) then
    raise exception 'This request was not found.' using errcode = 'P0001';
  end if;
  if r.status = 'cancelled' then return jsonb_build_object('status', 'cancelled', 'already', true); end if;
  if r.status not in ('requested', 'quoted', 'accepted', 'booked') then
    raise exception 'This request is no longer open.' using errcode = 'P0001';
  end if;
  if not v_admin and r.status in ('accepted', 'booked') then
    raise exception 'This is being booked with the supplier. Ask the desk to change or cancel it.' using errcode = 'P0001';
  end if;
  if v_admin and char_length(coalesce(v_reason, '')) < 3 then
    raise exception 'Say why, so the customer knows.' using errcode = 'P0001';
  end if;
  update public.travel_quotes set status = 'withdrawn' where request_id = r.id and status = 'open';
  update public.travel_requests set status = 'cancelled', cancelled_at = now(),
    cancelled_by = case when v_admin then 'admin' else 'customer' end, cancel_reason = v_reason
  where id = r.id;
  if v_admin then perform public.audit('travel.cancel', r.id::text, jsonb_build_object('reason', v_reason)); end if;
  return jsonb_build_object('status', 'cancelled', 'already', false);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Run every few minutes: unanswered requests expire, and stays that have ended are complete.
-- ---------------------------------------------------------------------------------------------------------------

create function public.travel_tick() returns int
language sql security definer set search_path = public, pg_temp as $$
  with x as (update public.stay_bookings set status = 'expired' where status = 'requested' and respond_by < now()
             returning 1),
       y as (update public.stay_bookings set status = 'completed', completed_at = now()
             where status = 'accepted' and ends_at < now() returning 1)
  select ((select count(*) from x) + (select count(*) from y))::int
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- The desk
-- ---------------------------------------------------------------------------------------------------------------

create function public.admin_listings() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(public.listing_json(l, 'admin') || jsonb_build_object(
      'host_id', l.host_id, 'host_email', (select email from auth.users where id = l.host_id),
      'open_bookings', (select count(*) from public.stay_bookings b where b.listing_id = l.id
                        and b.status in ('requested', 'accepted')))
      order by l.hidden_by_desk, l.created_at desc), '[]')
    from (select * from public.listings order by created_at desc limit 500) l);
end $$;

-- Hides a place from guests (with a note the host sees), or shows it again. Bookings already made stand.
create function public.admin_hide_listing(p_listing uuid, p_hidden boolean, p_note text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  l public.listings;
begin
  perform public.require_admin();
  select * into l from public.listings where id = p_listing for update;
  if l.id is null then raise exception 'That place was not found.' using errcode = 'P0001'; end if;
  if p_hidden and char_length(trim(coalesce(p_note, ''))) < 3 then
    raise exception 'Say why, so the host knows.' using errcode = 'P0001';
  end if;
  update public.listings set hidden_by_desk = p_hidden, hidden_note = case when p_hidden then left(trim(p_note), 500) end
  where id = l.id;
  perform public.audit(case when p_hidden then 'listing.hide' else 'listing.show' end, l.id::text,
    jsonb_build_object('host', l.host_id, 'note', p_note));
end $$;

-- Stays and charters: the open ones (waiting or accepted), or all, soonest first.
create function public.admin_stays(p_open_only boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(public.stay_json(b, 'admin') order by b.starts_at, b.id), '[]')
    from (select * from public.stay_bookings where not p_open_only or status in ('requested', 'accepted')
          order by starts_at limit 500) b);
end $$;

create function public.admin_travel(p_open_only boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(public.travel_json(r, true) order by r.depart_on, r.created_at), '[]')
    from (select * from public.travel_requests where not p_open_only or status in ('requested', 'quoted', 'accepted')
          order by depart_on limit 300) r);
end $$;

-- p: {supplier, lines: [{label, amount_minor}], valid_days, terms}. Amounts are the supplier's, taxes included.
create function public.admin_quote_travel(p_request uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.travel_requests;
  k text;
  l jsonb;
  v_lines jsonb := '[]';
  v_total bigint := 0;
  v_days int := public.int_or_null(p -> 'valid_days');
  v_id uuid;
begin
  perform public.require_admin();
  select * into r from public.travel_requests where id = p_request for update;
  if r.id is null then raise exception 'That request was not found.' using errcode = 'P0001'; end if;
  if r.status not in ('requested', 'quoted') then
    raise exception 'This request is no longer waiting for a quote.' using errcode = 'P0001';
  end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('supplier', 'lines', 'valid_days', 'terms') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  if char_length(trim(coalesce(p ->> 'supplier', ''))) not between 2 and 120 then
    raise exception 'Name the supplier (the hotel or the airline).' using errcode = 'P0001';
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
    v_total := v_total + (l ->> 'amount_minor')::bigint;
    v_lines := v_lines || jsonb_build_object('label', trim(l ->> 'label'), 'amount_minor', (l ->> 'amount_minor')::bigint);
  end loop;
  if v_total <= 0 then raise exception 'The quote must be more than $0.' using errcode = 'P0001'; end if;
  if v_days is null or v_days not between 1 and 14 then
    raise exception 'A quote is valid for 1 to 14 days.' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p ->> 'terms', ''))) not between 3 and 1000 then
    raise exception 'Write the supplier''s terms: what can be changed or refunded.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.travel_quotes where request_id = r.id and status = 'open' and valid_until >= now()) >= 3 then
    raise exception 'Withdraw a quote before sending a fourth.' using errcode = 'P0001';
  end if;
  insert into public.travel_quotes (request_id, supplier, lines, total_minor, terms, valid_until, created_by)
  values (r.id, trim(p ->> 'supplier'), v_lines, v_total, trim(p ->> 'terms'),
    least(now() + make_interval(days => v_days), public.toronto_midnight(r.depart_on)), auth.uid())
  returning id into v_id;
  update public.travel_requests set status = 'quoted' where id = r.id;
  perform public.audit('travel.quote', r.id::text, jsonb_build_object('quote', v_id, 'total_minor', v_total));
  return v_id;
end $$;

create function public.admin_withdraw_travel_quote(p_quote uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  q public.travel_quotes;
begin
  perform public.require_admin();
  select * into q from public.travel_quotes where id = p_quote for update;
  if q.id is null then raise exception 'That quote was not found.' using errcode = 'P0001'; end if;
  if q.status = 'withdrawn' then return; end if;
  if q.status <> 'open' then raise exception 'Only an open quote can be withdrawn.' using errcode = 'P0001'; end if;
  update public.travel_quotes set status = 'withdrawn' where id = q.id;
  update public.travel_requests set status = 'requested'
  where id = q.request_id and status = 'quoted'
    and not exists (select 1 from public.travel_quotes where request_id = q.request_id and status = 'open');
  perform public.audit('travel.withdraw_quote', q.request_id::text, jsonb_build_object('quote', q.id));
end $$;

-- The desk cannot arrange it: says why, withdraws open quotes.
create function public.admin_close_travel(p_request uuid, p_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.travel_requests;
begin
  perform public.require_admin();
  select * into r from public.travel_requests where id = p_request for update;
  if r.id is null then raise exception 'That request was not found.' using errcode = 'P0001'; end if;
  if r.status not in ('requested', 'quoted') then
    raise exception 'Only a request not yet accepted can be closed.' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p_note, ''))) < 3 then
    raise exception 'Say why, so the customer knows.' using errcode = 'P0001';
  end if;
  update public.travel_quotes set status = 'withdrawn' where request_id = r.id and status = 'open';
  update public.travel_requests set status = 'closed', closed_note = left(trim(p_note), 500) where id = r.id;
  perform public.audit('travel.close', r.id::text, jsonb_build_object('note', p_note));
end $$;

-- The desk has booked it with the supplier: records the supplier's reference, which the customer sees.
create function public.admin_mark_travel_booked(p_request uuid, p_reference text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.travel_requests;
  v_ref text := trim(coalesce(p_reference, ''));
begin
  perform public.require_admin();
  select * into r from public.travel_requests where id = p_request for update;
  if r.id is null then raise exception 'That request was not found.' using errcode = 'P0001'; end if;
  if r.status = 'booked' and r.booking_reference = v_ref then return; end if;
  if r.status <> 'accepted' then
    raise exception 'Only an accepted quote can be marked booked.' using errcode = 'P0001';
  end if;
  if char_length(v_ref) not between 3 and 120 then
    raise exception 'Enter the supplier''s booking reference.' using errcode = 'P0001';
  end if;
  update public.travel_requests set status = 'booked', booking_reference = v_ref, booked_at = now() where id = r.id;
  perform public.audit('travel.booked', r.id::text, jsonb_build_object('reference', v_ref));
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What the apps may call. New functions start closed; then the API ones are opened.
-- ---------------------------------------------------------------------------------------------------------------

revoke execute on function public.is_host(uuid), public.host_name(uuid), public.host_missing(uuid, text),
  public.listing_live(public.listings), public.listing_conflict(uuid, tstzrange, daterange),
  public.stay_terms(public.listings, jsonb, uuid), public.cancel_terms_text(int, int),
  public.listing_json(public.listings, text), public.stay_cancel_terms_of(public.stay_bookings),
  public.stay_json(public.stay_bookings, text), public.travel_quote_json(public.travel_quotes),
  public.travel_json(public.travel_requests, boolean), public.travel_tick(),
  public.save_listing(jsonb), public.block_dates(uuid, date, date, text), public.unblock_dates(uuid),
  public.my_host_desk(), public.respond_stay(uuid, boolean, text), public.browse_stays(text),
  public.stay_listing(uuid), public.quote_stay(uuid, jsonb), public.request_stay(uuid, jsonb, text, bigint),
  public.my_stays(), public.cancel_stay(uuid, bigint, text), public.request_travel(jsonb, text), public.my_travel(),
  public.accept_travel_quote(uuid, bigint), public.cancel_travel(uuid, text), public.admin_listings(),
  public.admin_hide_listing(uuid, boolean, text), public.admin_stays(boolean), public.admin_travel(boolean),
  public.admin_quote_travel(uuid, jsonb), public.admin_withdraw_travel_quote(uuid), public.admin_close_travel(uuid, text),
  public.admin_mark_travel_booked(uuid, text)
  from public, anon, authenticated;

grant execute on function
  public.save_listing(jsonb), public.block_dates(uuid, date, date, text), public.unblock_dates(uuid),
  public.my_host_desk(), public.respond_stay(uuid, boolean, text), public.browse_stays(text),
  public.stay_listing(uuid), public.quote_stay(uuid, jsonb), public.request_stay(uuid, jsonb, text, bigint),
  public.my_stays(), public.cancel_stay(uuid, bigint, text), public.request_travel(jsonb, text), public.my_travel(),
  public.accept_travel_quote(uuid, bigint), public.cancel_travel(uuid, text), public.admin_listings(),
  public.admin_hide_listing(uuid, boolean, text), public.admin_stays(boolean), public.admin_travel(boolean),
  public.admin_quote_travel(uuid, jsonb), public.admin_withdraw_travel_quote(uuid), public.admin_close_travel(uuid, text),
  public.admin_mark_travel_booked(uuid, text)
  to authenticated;
grant execute on function public.travel_tick() to service_role;
