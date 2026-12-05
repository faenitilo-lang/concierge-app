-- CONCIERGE phase 2: supply.
-- People apply to drive or to provide cars (chauffeur, owner-driver, car owner, fleet), upload their documents to a
-- private bucket, and the desk reviews them. A car owner's car is paired with an approved chauffeur. Chauffeurs set
-- the hours they take reservations. Dispatch only ever offers a ride to a chauffeur whose documents and car are
-- valid today.
--
-- The documents required are placeholders until the city's licensing rules are confirmed (docs/PLAN.md).

-- ---------------------------------------------------------------------------------------------------------------
-- Roles, dates
-- ---------------------------------------------------------------------------------------------------------------

alter table public.profiles drop constraint profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role in ('customer', 'chauffeur', 'provider', 'admin'));

-- Dates on documents are Toronto dates.
create function public.toronto_today() returns date
language sql stable set search_path = public, pg_temp as $$
  select (now() at time zone 'America/Toronto')::date
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Document types and what each kind of partner needs
-- ---------------------------------------------------------------------------------------------------------------

create table public.document_types (
  doc_type text primary key,
  label text not null,
  for_vehicle boolean not null,
  sort int not null
);
insert into public.document_types values
  ('drivers_licence', 'Driver''s licence (Ontario G)', false, 1),
  ('vfh_licence', 'Toronto vehicle-for-hire driver licence', false, 2),
  ('background_check', 'Police background check', false, 3),
  ('business_licence', 'Business licence or registration', false, 4),
  ('vehicle_registration', 'Vehicle registration (ownership)', true, 10),
  ('vehicle_insurance', 'Commercial vehicle insurance', true, 11),
  ('vehicle_inspection', 'Safety inspection certificate', true, 12);

create table public.required_documents (
  kind text not null check (kind in ('chauffeur', 'owner_driver', 'vehicle_owner', 'fleet')),
  doc_type text not null references public.document_types (doc_type),
  primary key (kind, doc_type)
);
insert into public.required_documents values
  ('chauffeur', 'drivers_licence'), ('chauffeur', 'vfh_licence'), ('chauffeur', 'background_check'),
  ('owner_driver', 'drivers_licence'), ('owner_driver', 'vfh_licence'), ('owner_driver', 'background_check'),
  ('fleet', 'business_licence');
-- Every car a partner owns needs the three vehicle documents (for_vehicle = true).

-- ---------------------------------------------------------------------------------------------------------------
-- Applications
-- ---------------------------------------------------------------------------------------------------------------

create table public.partner_applications (
  id uuid primary key default gen_random_uuid(),
  applicant_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null check (kind in ('chauffeur', 'owner_driver', 'vehicle_owner', 'fleet')),
  display_name text not null check (char_length(display_name) between 1 and 60),
  phone text not null check (phone ~ '^\+?[0-9 ()-]{7,20}$'),
  company_name text check (char_length(company_name) between 1 and 120),
  status text not null default 'submitted' check (status in ('submitted', 'changes_requested', 'approved', 'rejected')),
  review_note text check (char_length(review_note) <= 500),
  submitted_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users (id) on delete set null,
  check (kind <> 'fleet' or company_name is not null)
);
create unique index partner_applications_one_open on public.partner_applications (applicant_id)
  where status in ('submitted', 'changes_requested');
create index partner_applications_status_idx on public.partner_applications (status, submitted_at);

-- ---------------------------------------------------------------------------------------------------------------
-- Cars owned by partners, pairing with a driver, availability
-- ---------------------------------------------------------------------------------------------------------------

-- A car added by the desk has no owner (CONCIERGE's own fleet). A partner's car has an owner and may have no driver.
alter table public.vehicles add column owner_id uuid references public.profiles (id) on delete cascade;
alter table public.vehicles add column year int check (year between 1990 and 2100);
alter table public.vehicles alter column chauffeur_id drop not null;
create index vehicles_owner_idx on public.vehicles (owner_id) where owner_id is not null;
alter table public.vehicles add constraint vehicles_has_owner_or_driver check (owner_id is not null or chauffeur_id is not null);

create table public.vehicle_pairings (
  id uuid primary key default gen_random_uuid(),
  vehicle_id uuid not null references public.vehicles (id) on delete cascade,
  chauffeur_id uuid not null references public.chauffeurs (id) on delete cascade,
  status text not null default 'invited' check (status in ('invited', 'accepted', 'declined', 'ended', 'cancelled')),
  invited_at timestamptz not null default now(),
  answered_at timestamptz,
  ended_at timestamptz,
  ended_by uuid references auth.users (id) on delete set null
);
create unique index vehicle_pairings_one_live on public.vehicle_pairings (vehicle_id) where status in ('invited', 'accepted');
create index vehicle_pairings_chauffeur_idx on public.vehicle_pairings (chauffeur_id, status);

-- The hours a chauffeur takes reservations, in Toronto time. weekday 0 = Sunday.
create table public.availability (
  chauffeur_id uuid not null references public.chauffeurs (id) on delete cascade,
  weekday int not null check (weekday between 0 and 6),
  start_minute int not null check (start_minute between 0 and 1439),
  end_minute int not null check (end_minute between 1 and 1440),
  primary key (chauffeur_id, weekday, start_minute),
  check (end_minute > start_minute)
);

-- ---------------------------------------------------------------------------------------------------------------
-- Documents (files in the private bucket partner-documents, under the uploader's own folder)
-- ---------------------------------------------------------------------------------------------------------------

create table public.partner_documents (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles (id) on delete cascade,
  vehicle_id uuid references public.vehicles (id) on delete cascade,
  doc_type text not null references public.document_types (doc_type),
  file_path text not null check (file_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|png|pdf)$'),
  expires_on date not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  review_note text check (char_length(review_note) <= 500),
  uploaded_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users (id) on delete set null
);
create index partner_documents_owner_idx on public.partner_documents (owner_id, doc_type, uploaded_at desc);
create index partner_documents_vehicle_idx on public.partner_documents (vehicle_id) where vehicle_id is not null;
create index partner_documents_pending_idx on public.partner_documents (uploaded_at) where status = 'pending';

-- Photos and PDFs up to 10 MB.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('partner-documents', 'partner-documents', false, 10485760, array['image/jpeg', 'image/png', 'application/pdf'])
on conflict (id) do nothing;

-- A person uploads into their own folder only, and reads only their own files; the desk reads all. Nobody changes or
-- deletes a file through the API (a document is a record).
create policy partner_documents_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'partner-documents' and (storage.foldername(name))[1] = auth.uid()::text);
create policy partner_documents_read on storage.objects for select to authenticated
  using (bucket_id = 'partner-documents'
         and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

-- ---------------------------------------------------------------------------------------------------------------
-- Row level security: read your own; the desk reads everything. Writes only through the functions below.
-- ---------------------------------------------------------------------------------------------------------------

alter table public.document_types enable row level security;
alter table public.required_documents enable row level security;
alter table public.partner_applications enable row level security;
alter table public.vehicle_pairings enable row level security;
alter table public.availability enable row level security;
alter table public.partner_documents enable row level security;
revoke all on public.document_types, public.required_documents, public.partner_applications, public.vehicle_pairings,
  public.availability, public.partner_documents from anon, authenticated;
grant select on public.document_types, public.required_documents to anon, authenticated;
grant select on public.partner_applications, public.vehicle_pairings, public.availability, public.partner_documents
  to authenticated;
create policy document_types_read on public.document_types for select using (true);
create policy required_documents_read on public.required_documents for select using (true);
create policy applications_read on public.partner_applications for select
  using (applicant_id = auth.uid() or public.is_admin());
create policy documents_read on public.partner_documents for select using (owner_id = auth.uid() or public.is_admin());
create policy availability_read on public.availability for select using (chauffeur_id = auth.uid() or public.is_admin());
create policy pairings_read on public.vehicle_pairings for select using (
  chauffeur_id = auth.uid() or public.is_admin()
  or exists (select 1 from public.vehicles v where v.id = vehicle_pairings.vehicle_id and v.owner_id = auth.uid())
);
-- Owners see their cars.
drop policy vehicles_read on public.vehicles;
create policy vehicles_read on public.vehicles for select
  using (chauffeur_id = auth.uid() or owner_id = auth.uid() or public.is_admin());

-- ---------------------------------------------------------------------------------------------------------------
-- Where a document stands
-- ---------------------------------------------------------------------------------------------------------------

-- {doc_type, label, vehicle_id, state, expires_on, note}. state: approved (one approved and valid today),
-- otherwise what happened to the newest one: pending, rejected, expired; or missing.
create function public.document_state(p_owner uuid, p_vehicle uuid, p_type text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  ok public.partner_documents;
  newest public.partner_documents;
  t public.document_types;
begin
  select * into t from public.document_types where doc_type = p_type;
  select * into ok from public.partner_documents
  where owner_id = p_owner and vehicle_id is not distinct from p_vehicle and doc_type = p_type
    and status = 'approved' and expires_on >= public.toronto_today()
  order by expires_on desc limit 1;
  select * into newest from public.partner_documents
  where owner_id = p_owner and vehicle_id is not distinct from p_vehicle and doc_type = p_type
  order by uploaded_at desc, id desc limit 1;
  return jsonb_build_object('doc_type', p_type, 'label', t.label, 'vehicle_id', p_vehicle,
    'state', case
      when ok.id is not null then 'approved'
      when newest.id is null then 'missing'
      when newest.status = 'approved' then 'expired'
      else newest.status end,
    'expires_on', coalesce(ok.expires_on, newest.expires_on),
    'renewal_pending', ok.id is not null and newest.id <> ok.id and newest.status = 'pending',
    'note', case when ok.id is null and newest.status = 'rejected' then newest.review_note end,
    'latest_id', newest.id);
end $$;

-- The labels of the documents this person (or this car) still needs, in order. Empty: all valid today.
create function public.missing_documents(p_owner uuid, p_vehicle uuid, p_kind text) returns text[]
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(array_agg(t.label order by t.sort), '{}')
  from public.document_types t
  where (case when p_vehicle is null
              then exists (select 1 from public.required_documents r where r.kind = p_kind and r.doc_type = t.doc_type)
              else t.for_vehicle end)
    and public.document_state(p_owner, p_vehicle, t.doc_type) ->> 'state' <> 'approved'
$$;

-- A chauffeur may drive today: their own documents (as a chauffeur) are valid.
create function public.chauffeur_documents_ok(p_chauffeur uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select cardinality(public.missing_documents(p_chauffeur, null, 'chauffeur')) = 0
$$;

-- A car may be used today: CONCIERGE's own cars (no owner) are vouched for by the desk; a partner's car needs its
-- three documents valid.
create function public.vehicle_documents_ok(p_vehicle uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select v.owner_id is null or cardinality(public.missing_documents(v.owner_id, v.id, null)) = 0
                   from public.vehicles v where v.id = p_vehicle), false)
$$;

-- Is the pickup inside one of the chauffeur's reservation hours (Toronto time)?
create function public.available_at(p_chauffeur uuid, p_at timestamptz) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.availability a,
      lateral (select p_at at time zone 'America/Toronto' as local) l
    where a.chauffeur_id = p_chauffeur
      and a.weekday = extract(dow from l.local)::int
      and extract(hour from l.local) * 60 + extract(minute from l.local) >= a.start_minute
      and extract(hour from l.local) * 60 + extract(minute from l.local) < a.end_minute
  )
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Dispatch and going online now check documents; reservations go to chauffeurs available at the time
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.offer_next(p_ride uuid) returns uuid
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
  where c.approved
    -- A ride now goes to someone online; a reservation also to someone who takes reservations at that hour.
    and (c.online or (r.mode = 'reserve' and public.available_at(c.id, r.pickup_at)))
    and v.category = r.category and v.seats >= r.passengers and v.bags >= r.bags
    and not exists (select 1 from public.offers o where o.ride_id = r.id and o.chauffeur_id = c.id)
    and not public.chauffeur_busy(c.id, r)
    and c.id <> r.customer_id
    and public.chauffeur_documents_ok(c.id)
    and public.vehicle_documents_ok(v.id)
  order by case when c.online then 0 else 1 end,
           case when c.last_lat is null then 1 else 0 end,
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

create or replace function public.set_online(p_online boolean, p_lat double precision default null,
    p_lng double precision default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
  v public.vehicles;
  missing text[];
begin
  if p_online then
    if not c.approved then raise exception 'Your account is waiting for approval.' using errcode = 'P0001'; end if;
    missing := public.missing_documents(c.id, null, 'chauffeur');
    if cardinality(missing) > 0 then
      raise exception 'Not ready to drive: %. Upload it in Documents, or wait for the desk to approve it.', missing[1]
        using errcode = 'P0001';
    end if;
    select * into v from public.vehicles where chauffeur_id = c.id and active;
    if v.id is null then raise exception 'You have no car to drive yet.' using errcode = 'P0001'; end if;
    if not v.approved then raise exception 'Your car is waiting for approval.' using errcode = 'P0001'; end if;
    if not public.vehicle_documents_ok(v.id) then
      raise exception 'Your car''s documents are missing, waiting for review or expired.' using errcode = 'P0001';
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

-- A partner's car is approved only with its documents valid.
create or replace function public.admin_approve_vehicle(p_vehicle uuid, p_approved boolean) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v public.vehicles;
  missing text[];
begin
  perform public.require_admin();
  select * into v from public.vehicles where id = p_vehicle for update;
  if v.id is null then raise exception 'That car was not found.' using errcode = 'P0001'; end if;
  if p_approved and v.owner_id is not null then
    missing := public.missing_documents(v.owner_id, v.id, null);
    if cardinality(missing) > 0 then
      raise exception 'Not approved yet: %.', array_to_string(missing, ', ') using errcode = 'P0001';
    end if;
  end if;
  update public.vehicles set approved = p_approved where id = p_vehicle;
  perform public.audit(case when p_approved then 'vehicle.approve' else 'vehicle.suspend' end, p_vehicle::text, '{}');
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Applying
-- ---------------------------------------------------------------------------------------------------------------

-- p: {kind, display_name, phone, company_name}. Sends a new application, or sends again one the desk asked to change.
create function public.apply_as_partner(p jsonb) returns jsonb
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
  if v_kind is null or v_kind not in ('chauffeur', 'owner_driver', 'vehicle_owner', 'fleet') then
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

-- Records an uploaded file as a document. The file must already be in this person's folder of the bucket.
create function public.add_document(p_doc_type text, p_file_path text, p_expires_on date, p_vehicle uuid default null)
returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  t public.document_types;
  v_id uuid;
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  select * into t from public.document_types where doc_type = p_doc_type;
  if t.doc_type is null then raise exception 'Choose which document this is.' using errcode = 'P0001'; end if;
  if t.for_vehicle and p_vehicle is null then raise exception 'Choose the car this document is for.' using errcode = 'P0001'; end if;
  if not t.for_vehicle and p_vehicle is not null then
    raise exception 'This document is about you, not a car.' using errcode = 'P0001';
  end if;
  if p_vehicle is not null and not exists (select 1 from public.vehicles where id = p_vehicle and owner_id = me) then
    raise exception 'That car was not found.' using errcode = 'P0001';
  end if;
  if p_file_path is null or split_part(p_file_path, '/', 1) <> me::text
     or not exists (select 1 from storage.objects where bucket_id = 'partner-documents' and name = p_file_path) then
    raise exception 'The file was not uploaded. Try again.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.partner_documents where file_path = p_file_path) then
    select id into v_id from public.partner_documents where file_path = p_file_path;
    return v_id; -- the same upload sent twice
  end if;
  if p_expires_on is null or p_expires_on < public.toronto_today() then
    raise exception 'This document has expired. Upload a current one.' using errcode = 'P0001';
  end if;
  if p_expires_on > public.toronto_today() + 3653 then
    raise exception 'Check the expiry date: it is more than ten years away.' using errcode = 'P0001';
  end if;
  begin
    insert into public.partner_documents (owner_id, vehicle_id, doc_type, file_path, expires_on)
    values (me, p_vehicle, p_doc_type, p_file_path, p_expires_on) returning id into v_id;
  exception when check_violation then
    raise exception 'Upload a JPG, PNG or PDF.' using errcode = 'P0001';
  end;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Partners' cars, pairing, availability
-- ---------------------------------------------------------------------------------------------------------------

create function public.is_vehicle_provider(p_user uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.partner_applications where applicant_id = p_user and status = 'approved'
                 and kind in ('owner_driver', 'vehicle_owner', 'fleet'))
$$;

-- p: {id?, category, make, model, colour, plate, year}. A car is changed only until the desk approves it.
create function public.partner_save_vehicle(p jsonb) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  k text;
  r public.rates;
  v public.vehicles;
  v_id uuid;
  v_driver uuid;
begin
  if not public.is_vehicle_provider(me) then
    raise exception 'Cars are added once your application as an owner is approved.' using errcode = 'P0001';
  end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('id', 'category', 'make', 'model', 'colour', 'plate', 'year') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  select * into r from public.rates where category = p ->> 'category';
  if r.category is null then raise exception 'Choose the car''s class.' using errcode = 'P0001'; end if;
  if char_length(trim(coalesce(p ->> 'make', ''))) not between 1 and 40
     or char_length(trim(coalesce(p ->> 'model', ''))) not between 1 and 40
     or char_length(trim(coalesce(p ->> 'colour', ''))) not between 1 and 30
     or upper(regexp_replace(coalesce(p ->> 'plate', ''), '\s', '', 'g')) !~ '^[A-Z0-9]{2,8}$' then
    raise exception 'Fill in the make, model, colour and plate.' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p -> 'year') is distinct from 'number' or (p ->> 'year')::numeric not between 1990 and extract(year from now()) + 1
     or (p ->> 'year')::numeric <> trunc((p ->> 'year')::numeric) then
    raise exception 'Enter the car''s model year.' using errcode = 'P0001';
  end if;

  if p ? 'id' then
    select * into v from public.vehicles where id = (p ->> 'id')::uuid and owner_id = me for update;
    if v.id is null then raise exception 'That car was not found.' using errcode = 'P0001'; end if;
    if v.approved then raise exception 'This car is approved. Ask the desk to change it.' using errcode = 'P0001'; end if;
    update public.vehicles set category = r.category, make = trim(p ->> 'make'), model = trim(p ->> 'model'),
      colour = trim(p ->> 'colour'), plate = upper(regexp_replace(p ->> 'plate', '\s', '', 'g')),
      year = (p ->> 'year')::int, seats = r.seats, bags = r.bags
    where id = v.id;
    return v.id;
  end if;

  -- An owner-driver drives their own car unless they already drive another.
  if exists (select 1 from public.partner_applications where applicant_id = me and status = 'approved' and kind = 'owner_driver')
     and exists (select 1 from public.chauffeurs where id = me)
     and not exists (select 1 from public.vehicles where chauffeur_id = me and active) then
    v_driver := me;
  end if;
  insert into public.vehicles (owner_id, chauffeur_id, category, make, model, colour, plate, year, seats, bags)
  values (me, v_driver, r.category, trim(p ->> 'make'), trim(p ->> 'model'), trim(p ->> 'colour'),
    upper(regexp_replace(p ->> 'plate', '\s', '', 'g')), (p ->> 'year')::int, r.seats, r.bags)
  returning id into v_id;
  if v_driver is not null then
    insert into public.vehicle_pairings (vehicle_id, chauffeur_id, status, answered_at) values (v_id, me, 'accepted', now());
  end if;
  return v_id;
end $$;

-- The owner asks an approved chauffeur (found by their account email) to drive this car.
create function public.invite_driver(p_vehicle uuid, p_email text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  v public.vehicles;
  v_driver uuid;
  v_id uuid;
begin
  select * into v from public.vehicles where id = p_vehicle and owner_id = me for update;
  if v.id is null then raise exception 'That car was not found.' using errcode = 'P0001'; end if;
  select c.id into v_driver from auth.users u join public.chauffeurs c on c.id = u.id
  where lower(u.email) = lower(trim(coalesce(p_email, ''))) and c.approved;
  if v_driver is null then
    raise exception 'Nobody with that email drives with CONCIERGE yet.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.vehicle_pairings where vehicle_id = v.id and status = 'accepted') then
    raise exception 'This car already has a driver. End that first.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.vehicle_pairings where vehicle_id = v.id and status = 'invited') then
    raise exception 'An invitation for this car is already waiting. Cancel it first.' using errcode = 'P0001';
  end if;
  insert into public.vehicle_pairings (vehicle_id, chauffeur_id) values (v.id, v_driver) returning id into v_id;
  return v_id;
end $$;

-- The invited chauffeur accepts or declines.
create function public.answer_pairing(p_pairing uuid, p_accept boolean) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
  pr public.vehicle_pairings;
begin
  perform 1 from public.chauffeurs where id = c.id for update;
  select * into pr from public.vehicle_pairings where id = p_pairing and chauffeur_id = c.id for update;
  if pr.id is null then raise exception 'This invitation was not found.' using errcode = 'P0001'; end if;
  if pr.status = 'accepted' and p_accept then return 'accepted'; end if;
  if pr.status = 'declined' and not p_accept then return 'declined'; end if;
  if pr.status <> 'invited' then raise exception 'This invitation is no longer open.' using errcode = 'P0001'; end if;
  if not p_accept then
    update public.vehicle_pairings set status = 'declined', answered_at = now() where id = pr.id;
    return 'declined';
  end if;
  if exists (select 1 from public.vehicles where chauffeur_id = c.id and active) then
    raise exception 'You already drive another car. Stop driving it first.' using errcode = 'P0001';
  end if;
  update public.vehicle_pairings set status = 'accepted', answered_at = now() where id = pr.id;
  update public.vehicles set chauffeur_id = c.id where id = pr.vehicle_id;
  return 'accepted';
end $$;

-- The owner, or the car's driver, ends the pairing (or the owner cancels an invitation). Not while the car has a
-- ride booked.
create function public.end_pairing(p_vehicle uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  v public.vehicles;
  pr public.vehicle_pairings;
begin
  select * into v from public.vehicles where id = p_vehicle for update;
  if v.id is null or (v.owner_id is distinct from me and v.chauffeur_id is distinct from me) then
    raise exception 'That car was not found.' using errcode = 'P0001';
  end if;
  select * into pr from public.vehicle_pairings where vehicle_id = v.id and status in ('invited', 'accepted') for update;
  if pr.id is null then raise exception 'Nobody is driving this car.' using errcode = 'P0001'; end if;
  if pr.status = 'invited' then
    if v.owner_id is distinct from me then raise exception 'That car was not found.' using errcode = 'P0001'; end if;
    update public.vehicle_pairings set status = 'cancelled', ended_at = now(), ended_by = me where id = pr.id;
    return;
  end if;
  if exists (select 1 from public.rides where vehicle_id = v.id and status in ('accepted', 'en_route', 'arrived', 'in_progress')) then
    raise exception 'This car has a ride booked. Finish it or give it back first.' using errcode = 'P0001';
  end if;
  update public.vehicle_pairings set status = 'ended', ended_at = now(), ended_by = me where id = pr.id;
  update public.vehicles set chauffeur_id = null where id = v.id;
  update public.chauffeurs set online = false where id = pr.chauffeur_id;
end $$;

-- Replaces the chauffeur's reservation hours. p: [{weekday, start_minute, end_minute}], no overlaps.
create function public.set_availability(p jsonb) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
  w jsonb;
  n int := 0;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 28 then
    raise exception 'Send up to 28 time windows.' using errcode = 'P0001';
  end if;
  delete from public.availability where chauffeur_id = c.id;
  for w in select * from jsonb_array_elements(p) loop
    if public.int_or_null(w -> 'weekday') is null or public.int_or_null(w -> 'start_minute') is null
       or public.int_or_null(w -> 'end_minute') is null then
      raise exception 'Each window needs a day, a start and an end.' using errcode = 'P0001';
    end if;
    if (w ->> 'weekday')::int not between 0 and 6 or (w ->> 'start_minute')::int not between 0 and 1439
       or (w ->> 'end_minute')::int not between 1 and 1440 or (w ->> 'end_minute')::int <= (w ->> 'start_minute')::int then
      raise exception 'Each window must end after it starts, within the day.' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.availability a where a.chauffeur_id = c.id
               and a.weekday = (w ->> 'weekday')::int
               and int4range(a.start_minute, a.end_minute) && int4range((w ->> 'start_minute')::int, (w ->> 'end_minute')::int)) then
      raise exception 'Two of your windows overlap on the same day.' using errcode = 'P0001';
    end if;
    insert into public.availability values (c.id, (w ->> 'weekday')::int, (w ->> 'start_minute')::int, (w ->> 'end_minute')::int);
    n := n + 1;
  end loop;
  perform public.dispatch_tick();
  return n;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What the partner app shows: one call
-- ---------------------------------------------------------------------------------------------------------------

create function public.partner_status() returns jsonb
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
  -- The person's own documents for every kind applied or approved for; then each owned car's.
  for t in select dt.doc_type from public.document_types dt
           where not dt.for_vehicle
             and exists (select 1 from public.required_documents r where r.doc_type = dt.doc_type and r.kind = any (kinds))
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
-- The desk: review documents and applications
-- ---------------------------------------------------------------------------------------------------------------

create function public.admin_review_document(p_document uuid, p_approve boolean, p_note text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  d public.partner_documents;
begin
  perform public.require_admin();
  select * into d from public.partner_documents where id = p_document for update;
  if d.id is null then raise exception 'That document was not found.' using errcode = 'P0001'; end if;
  if not p_approve and char_length(trim(coalesce(p_note, ''))) < 3 then
    raise exception 'Say what is wrong, so they can fix it.' using errcode = 'P0001';
  end if;
  if p_approve and d.expires_on < public.toronto_today() then
    raise exception 'This document has expired; it cannot be approved.' using errcode = 'P0001';
  end if;
  update public.partner_documents set status = case when p_approve then 'approved' else 'rejected' end,
    review_note = left(nullif(trim(p_note), ''), 500), reviewed_at = now(), reviewed_by = auth.uid()
  where id = d.id;
  perform public.audit(case when p_approve then 'document.approve' else 'document.reject' end, d.id::text,
    jsonb_build_object('owner', d.owner_id, 'doc_type', d.doc_type, 'note', p_note));
end $$;

-- p_decision: approve, changes (ask for changes) or reject. Approving needs every required document valid; it makes
-- the person a chauffeur (chauffeur, owner-driver) or a provider (car owner, fleet).
create function public.admin_review_application(p_application uuid, p_decision text, p_note text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  a public.partner_applications;
  missing text[];
begin
  perform public.require_admin();
  select * into a from public.partner_applications where id = p_application for update;
  if a.id is null then raise exception 'That application was not found.' using errcode = 'P0001'; end if;
  if a.status not in ('submitted', 'changes_requested') then
    raise exception 'This application has already been decided.' using errcode = 'P0001';
  end if;
  if p_decision not in ('approve', 'changes', 'reject') then
    raise exception 'Choose approve, ask for changes, or reject.' using errcode = 'P0001';
  end if;
  if p_decision <> 'approve' and char_length(trim(coalesce(p_note, ''))) < 3 then
    raise exception 'Say why, so they know what to do.' using errcode = 'P0001';
  end if;
  if p_decision = 'approve' then
    missing := public.missing_documents(a.applicant_id, null, a.kind);
    if cardinality(missing) > 0 then
      raise exception 'Not approved yet: %.', array_to_string(missing, ', ') using errcode = 'P0001';
    end if;
    if a.kind in ('chauffeur', 'owner_driver') then
      insert into public.chauffeurs (id, display_name, approved) values (a.applicant_id, a.display_name, true)
      on conflict (id) do update set approved = true, display_name = excluded.display_name;
      update public.profiles set role = 'chauffeur' where id = a.applicant_id and role in ('customer', 'provider');
    else
      update public.profiles set role = 'provider' where id = a.applicant_id and role = 'customer';
    end if;
  end if;
  update public.partner_applications set
    status = case p_decision when 'approve' then 'approved' when 'changes' then 'changes_requested' else 'rejected' end,
    review_note = left(nullif(trim(p_note), ''), 500), reviewed_at = now(), reviewed_by = auth.uid()
  where id = a.id;
  perform public.audit('application.' || p_decision, a.id::text,
    jsonb_build_object('applicant', a.applicant_id, 'kind', a.kind, 'note', p_note));
end $$;

-- The applications waiting (or all), each with the applicant's documents and cars.
create function public.admin_applications(p_open_only boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(x.j order by x.submitted_at), '[]') from (
    select a.submitted_at, jsonb_build_object('id', a.id, 'applicant_id', a.applicant_id, 'kind', a.kind,
      'status', a.status, 'display_name', a.display_name, 'phone', a.phone, 'company_name', a.company_name,
      'review_note', a.review_note, 'submitted_at', a.submitted_at,
      'email', (select email from auth.users where id = a.applicant_id),
      'missing', to_jsonb(public.missing_documents(a.applicant_id, null, a.kind)),
      'documents', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'doc_type', d.doc_type,
          'label', t.label, 'vehicle_id', d.vehicle_id, 'file_path', d.file_path, 'expires_on', d.expires_on,
          'status', d.status, 'review_note', d.review_note, 'uploaded_at', d.uploaded_at)
          order by t.sort, d.uploaded_at desc), '[]')
        from public.partner_documents d join public.document_types t using (doc_type) where d.owner_id = a.applicant_id))
      as j
    from public.partner_applications a
    where not p_open_only or a.status in ('submitted', 'changes_requested')
    order by a.submitted_at limit 200) x);
end $$;

-- Documents waiting for review across everyone (renewals and cars as well as applications).
create function public.admin_pending_documents() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'owner_id', d.owner_id,
      'owner_name', coalesce((select display_name from public.partner_applications where applicant_id = d.owner_id
                              order by submitted_at desc limit 1), (select full_name from public.profiles where id = d.owner_id)),
      'doc_type', d.doc_type, 'label', t.label, 'vehicle_id', d.vehicle_id,
      'vehicle', (select v.colour || ' ' || v.make || ' ' || v.model || ' · ' || v.plate from public.vehicles v where v.id = d.vehicle_id),
      'file_path', d.file_path, 'expires_on', d.expires_on, 'status', d.status, 'uploaded_at', d.uploaded_at)
      order by d.uploaded_at), '[]')
    from public.partner_documents d join public.document_types t using (doc_type)
    where d.status = 'pending' limit 500);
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
  public.admin_save_vehicle(jsonb), public.admin_approve_vehicle(uuid, boolean), public.admin_dispatch(uuid),
  public.admin_find_person(text), public.admin_chauffeurs(),
  public.apply_as_partner(jsonb), public.add_document(text, text, date, uuid), public.partner_save_vehicle(jsonb),
  public.invite_driver(uuid, text), public.answer_pairing(uuid, boolean), public.end_pairing(uuid),
  public.set_availability(jsonb), public.partner_status(),
  public.admin_review_document(uuid, boolean, text), public.admin_review_application(uuid, text, text),
  public.admin_applications(boolean), public.admin_pending_documents()
  to authenticated;
grant execute on function public.dispatch_tick() to service_role;
