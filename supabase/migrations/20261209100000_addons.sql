-- CONCIERGE phase 5: add-ons.
-- Service partners (photographers and videographers, makeup and hair artists, spa and massage therapists, trainers,
-- private chefs, butlers) apply in the Partner app like drivers do, upload their documents, and once approved publish
-- offers: a title, a price, how long it takes, the notice they need, and whether it happens at the pickup (finishing
-- as the chauffeur arrives) or at the drop-off (starting when the ride arrives). A customer adds an offer to a ride
-- they have booked; the partner accepts or declines before a deadline; the customer can cancel for free until a set
-- time before it starts; the partner marks it done. Cancelling the ride cancels its add-ons.
--
-- Stand-ins, clearly labelled:
--   * nothing is charged: an add-on's price and tax are recorded, Stripe is not called (phase 1+);
--   * the documents asked of service partners are a starting point (professional liability insurance, a police
--     check, and Ontario's food handler certificate for chefs) until confirmed for each trade.

-- ---------------------------------------------------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------------------------------------------------

alter table public.app_settings
  add column addon_respond_hours int not null default 24 check (addon_respond_hours between 1 and 72),
  add column addon_free_cancel_hours int not null default 24 check (addon_free_cancel_hours between 0 and 168),
  add column addon_max_per_ride int not null default 3 check (addon_max_per_ride between 1 and 10);

-- ---------------------------------------------------------------------------------------------------------------
-- Service partners: a new kind of application and its documents
-- ---------------------------------------------------------------------------------------------------------------

alter table public.partner_applications drop constraint partner_applications_kind_check;
alter table public.partner_applications add constraint partner_applications_kind_check
  check (kind in ('chauffeur', 'owner_driver', 'vehicle_owner', 'fleet', 'services'));
alter table public.required_documents drop constraint required_documents_kind_check;
alter table public.required_documents add constraint required_documents_kind_check
  check (kind in ('chauffeur', 'owner_driver', 'vehicle_owner', 'fleet', 'services'));

insert into public.document_types values
  ('liability_insurance', 'Professional liability insurance', false, 5),
  ('food_handler', 'Food handler certificate (Ontario; for chef offers)', false, 6);
insert into public.required_documents values
  ('services', 'liability_insurance'), ('services', 'background_check');

-- What can be offered. A category may need one more document of the partner (doc_type).
create table public.service_categories (
  category text primary key,
  label text not null,
  doc_type text references public.document_types (doc_type),
  sort int not null
);
insert into public.service_categories values
  ('photo_video', 'Photo and video', null, 1),
  ('beauty', 'Makeup and hair', null, 2),
  ('wellness', 'Spa and massage', null, 3),
  ('fitness', 'Fitness', null, 4),
  ('chef', 'Private chef', 'food_handler', 5),
  ('butler', 'Butler', null, 6);

create table public.service_offers (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references public.profiles (id) on delete cascade,
  category text not null references public.service_categories (category),
  title text not null check (char_length(title) between 3 and 80),
  description text not null default '' check (char_length(description) <= 500),
  price_minor bigint not null check (price_minor between 1000 and 1000000),
  duration_minutes int not null check (duration_minutes between 15 and 720 and duration_minutes % 15 = 0),
  min_notice_hours int not null check (min_notice_hours between 2 and 168),
  -- pickup: done at the pickup address, finishing as the ride starts. dropoff: at the drop-off, starting on arrival.
  place text not null check (place in ('pickup', 'dropoff')),
  active boolean not null default true,
  hidden_by_desk boolean not null default false,
  hidden_note text check (char_length(hidden_note) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index service_offers_provider_idx on public.service_offers (provider_id, created_at);
create index service_offers_live_idx on public.service_offers (category) where active and not hidden_by_desk;

-- An add-on asked for on a ride. What was offered is copied in: a later change to the offer never rewrites it.
create table public.ride_addons (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides (id) on delete cascade,
  customer_id uuid not null references public.profiles (id) on delete restrict,
  offer_id uuid not null references public.service_offers (id) on delete restrict,
  provider_id uuid not null references public.profiles (id) on delete restrict,
  idempotency_key text not null check (char_length(idempotency_key) between 8 and 80),
  category text not null references public.service_categories (category),
  title text not null,
  place text not null check (place in ('pickup', 'dropoff')),
  address jsonb not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  price_minor bigint not null check (price_minor >= 0),
  tax_minor bigint not null check (tax_minor >= 0),
  total_minor bigint not null check (total_minor = price_minor + tax_minor),
  note text check (char_length(note) <= 300),
  status text not null default 'requested'
    check (status in ('requested', 'accepted', 'declined', 'cancelled', 'expired', 'completed')),
  respond_by timestamptz not null,
  responded_at timestamptz,
  decline_reason text check (char_length(decline_reason) <= 300),
  cancelled_at timestamptz,
  cancelled_by text check (cancelled_by in ('customer', 'provider', 'admin', 'system')),
  cancel_reason text check (char_length(cancel_reason) <= 300),
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (customer_id, idempotency_key),
  check (ends_at > starts_at)
);
create unique index ride_addons_one_live on public.ride_addons (ride_id, offer_id) where status in ('requested', 'accepted');
create index ride_addons_ride_idx on public.ride_addons (ride_id);
create index ride_addons_provider_idx on public.ride_addons (provider_id, starts_at);
create index ride_addons_open_idx on public.ride_addons (respond_by) where status = 'requested';

alter table public.service_categories enable row level security;
alter table public.service_offers enable row level security;
alter table public.ride_addons enable row level security;
revoke all on public.service_categories, public.service_offers, public.ride_addons from anon, authenticated;
grant select on public.service_categories to anon, authenticated;
grant select on public.service_offers, public.ride_addons to authenticated;
create policy service_categories_read on public.service_categories for select using (true);
create policy service_offers_own on public.service_offers for select using (provider_id = auth.uid() or public.is_admin());
create policy ride_addons_own on public.ride_addons for select
  using (customer_id = auth.uid() or provider_id = auth.uid() or public.is_admin());

-- ---------------------------------------------------------------------------------------------------------------
-- Applying as a service partner (the whitelist gains 'services'); the Partner app shows the chef document too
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
  if v_kind is null or v_kind not in ('chauffeur', 'owner_driver', 'vehicle_owner', 'fleet', 'services') then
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

-- As before, and a service partner also sees the documents some categories need (the chef's certificate).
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
                      and exists (select 1 from public.service_categories sc where sc.doc_type = dt.doc_type)))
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

create function public.is_service_partner(p_user uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.partner_applications where applicant_id = p_user and status = 'approved'
                 and kind = 'services')
$$;

-- The name customers see: the company if there is one, else the name on the approved application.
create function public.service_partner_name(p_user uuid) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(company_name, display_name) from public.partner_applications
  where applicant_id = p_user and status = 'approved' and kind = 'services'
  order by reviewed_at desc nulls last limit 1
$$;

-- The labels of what a service partner still needs to take this category today. Empty: ready.
create function public.service_missing(p_user uuid, p_category text) returns text[]
language sql stable security definer set search_path = public, pg_temp as $$
  select public.missing_documents(p_user, null, 'services')
    || coalesce((select array[t.label] from public.service_categories sc join public.document_types t using (doc_type)
                 where sc.category = p_category
                   and public.document_state(p_user, null, sc.doc_type) ->> 'state' <> 'approved'), '{}')
$$;

-- When an offer would happen on this ride: [starts, ends), or null if it cannot (a drop-off offer on an hourly ride).
create function public.addon_window(r public.rides, o public.service_offers) returns tstzrange
language sql stable set search_path = public, pg_temp as $$
  select case
    when o.place = 'pickup' then tstzrange(r.pickup_at - make_interval(mins => o.duration_minutes), r.pickup_at)
    when r.kind = 'trip' then tstzrange(r.pickup_at + make_interval(mins => r.minutes),
                                        r.pickup_at + make_interval(mins => r.minutes + o.duration_minutes))
  end
$$;

create function public.addon_tax(p_price bigint) returns bigint
language sql stable set search_path = public, pg_temp as $$
  select (p_price * s.tax_bps + 5000) / 10000 from public.app_settings s
$$;

-- Is the partner already booked (an accepted add-on) at any time in this window?
create function public.service_partner_busy(p_user uuid, p_window tstzrange, p_except uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.ride_addons a where a.provider_id = p_user and a.status = 'accepted'
                 and a.id is distinct from p_except and tstzrange(a.starts_at, a.ends_at) && p_window)
$$;

create function public.offer_json(o public.service_offers) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', o.id, 'category', o.category,
    'category_label', (select label from public.service_categories where category = o.category),
    'title', o.title, 'description', o.description, 'price_minor', o.price_minor,
    'duration_minutes', o.duration_minutes, 'min_notice_hours', o.min_notice_hours, 'place', o.place,
    'active', o.active, 'hidden_by_desk', o.hidden_by_desk, 'hidden_note', o.hidden_note)
$$;

-- An add-on as one side sees it. side: customer, provider or admin.
create function public.addon_json(a public.ride_addons, p_side text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  s public.app_settings;
  v_late boolean;
  j jsonb;
begin
  select * into s from public.app_settings;
  v_late := a.status = 'accepted' and now() >= a.starts_at - make_interval(hours => s.addon_free_cancel_hours);
  j := jsonb_build_object('id', a.id, 'ride_id', a.ride_id, 'offer_id', a.offer_id, 'category', a.category,
    'category_label', (select label from public.service_categories where category = a.category),
    'title', a.title, 'provider_name', public.service_partner_name(a.provider_id), 'place', a.place,
    'address', a.address, 'starts_at', a.starts_at, 'ends_at', a.ends_at, 'price_minor', a.price_minor,
    'tax_minor', a.tax_minor, 'total_minor', a.total_minor, 'note', a.note, 'status', a.status,
    'respond_by', a.respond_by, 'decline_reason', a.decline_reason, 'cancelled_by', a.cancelled_by,
    'cancel_reason', a.cancel_reason, 'created_at', a.created_at, 'completed_at', a.completed_at);
  if p_side = 'customer' then
    j := j || jsonb_build_object(
      'can_cancel', a.status = 'requested' or (a.status = 'accepted' and not v_late),
      'cancel_message', case when a.status not in ('requested', 'accepted') then null
        when v_late then format('Less than %s hours to go: ask the desk to cancel it.', s.addon_free_cancel_hours)
        else 'Cancelling is free.' end);
  else
    j := j || jsonb_build_object(
      'customer_first_name', (select nullif(split_part(coalesce(full_name, ''), ' ', 1), '') from public.profiles
                              where id = a.customer_id),
      'ride_status', (select status from public.rides where id = a.ride_id),
      'can_complete', a.status = 'accepted' and now() >= a.starts_at);
  end if;
  if p_side = 'admin' then
    j := j || jsonb_build_object(
      'customer_name', (select full_name from public.profiles where id = a.customer_id),
      'customer_email', (select email from auth.users where id = a.customer_id),
      'provider_email', (select email from auth.users where id = a.provider_id));
  end if;
  return j;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- The partner: offers and requests
-- ---------------------------------------------------------------------------------------------------------------

-- p: {id?, category, title, description, price_minor, duration_minutes, min_notice_hours, place, active}.
-- A change applies to requests made afterwards.
create function public.save_offer(p jsonb) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  k text;
  c public.service_categories;
  o public.service_offers;
  v_active boolean;
  v_id uuid;
begin
  if me is null or not public.is_service_partner(me) then
    raise exception 'Offers are added once your application for services is approved.' using errcode = 'P0001';
  end if;
  for k in select jsonb_object_keys(coalesce(p, '{}')) loop
    if k not in ('id', 'category', 'title', 'description', 'price_minor', 'duration_minutes', 'min_notice_hours',
                 'place', 'active') then
      raise exception 'The field % cannot be sent here.', k using errcode = 'P0001';
    end if;
  end loop;
  select * into c from public.service_categories where category = p ->> 'category';
  if c.category is null then raise exception 'Choose what kind of service this is.' using errcode = 'P0001'; end if;
  if char_length(trim(coalesce(p ->> 'title', ''))) not between 3 and 80 then
    raise exception 'Give the offer a title (3 to 80 characters).' using errcode = 'P0001';
  end if;
  if char_length(trim(coalesce(p ->> 'description', ''))) > 500 then
    raise exception 'Keep the description to 500 characters.' using errcode = 'P0001';
  end if;
  if jsonb_typeof(p -> 'price_minor') is distinct from 'number'
     or (p ->> 'price_minor')::numeric <> trunc((p ->> 'price_minor')::numeric)
     or (p ->> 'price_minor')::numeric not between 1000 and 1000000 then
    raise exception 'Set a price between $10 and $10,000.' using errcode = 'P0001';
  end if;
  if public.int_or_null(p -> 'duration_minutes') is null or (p ->> 'duration_minutes')::int not between 15 and 720
     or (p ->> 'duration_minutes')::int % 15 <> 0 then
    raise exception 'Set how long it takes: 15 minutes to 12 hours, in steps of 15 minutes.' using errcode = 'P0001';
  end if;
  if public.int_or_null(p -> 'min_notice_hours') is null or (p ->> 'min_notice_hours')::int not between 2 and 168 then
    raise exception 'Set the notice you need: 2 hours to 7 days.' using errcode = 'P0001';
  end if;
  if coalesce(p ->> 'place', '') not in ('pickup', 'dropoff') then
    raise exception 'Choose where it happens: at the pickup or at the drop-off.' using errcode = 'P0001';
  end if;
  if p ? 'active' and jsonb_typeof(p -> 'active') <> 'boolean' then
    raise exception 'Say whether the offer is shown to customers.' using errcode = 'P0001';
  end if;
  v_active := coalesce((p ->> 'active')::boolean, true);
  if v_active and c.doc_type is not null
     and public.document_state(me, null, c.doc_type) ->> 'state' <> 'approved' then
    raise exception 'This needs your % approved first. Upload it in Documents.',
      (select label from public.document_types where doc_type = c.doc_type) using errcode = 'P0001';
  end if;

  if p ? 'id' then
    select * into o from public.service_offers where id = public.uuid_or_null(p ->> 'id') and provider_id = me for update;
    if o.id is null then raise exception 'That offer was not found.' using errcode = 'P0001'; end if;
    update public.service_offers set category = c.category, title = trim(p ->> 'title'),
      description = trim(coalesce(p ->> 'description', '')), price_minor = (p ->> 'price_minor')::bigint,
      duration_minutes = (p ->> 'duration_minutes')::int, min_notice_hours = (p ->> 'min_notice_hours')::int,
      place = p ->> 'place', active = v_active, updated_at = now()
    where id = o.id;
    return o.id;
  end if;
  perform 1 from public.profiles where id = me for update;
  if (select count(*) from public.service_offers where provider_id = me) >= 20 then
    raise exception 'You can have up to 20 offers. Change or switch off one you have.' using errcode = 'P0001';
  end if;
  insert into public.service_offers (provider_id, category, title, description, price_minor, duration_minutes,
    min_notice_hours, place, active)
  values (me, c.category, trim(p ->> 'title'), trim(coalesce(p ->> 'description', '')), (p ->> 'price_minor')::bigint,
    (p ->> 'duration_minutes')::int, (p ->> 'min_notice_hours')::int, p ->> 'place', v_active)
  returning id into v_id;
  return v_id;
end $$;

-- What the Partner app's Offers and Requests tabs show: one call.
create function public.my_service_desk() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return jsonb_build_object(
    'approved', public.is_service_partner(me),
    'missing', to_jsonb(public.missing_documents(me, null, 'services')),
    'offers', (select coalesce(jsonb_agg(public.offer_json(o) || jsonb_build_object(
        'missing', to_jsonb(public.service_missing(me, o.category))) order by o.created_at), '[]')
      from public.service_offers o where o.provider_id = me),
    'requests', (select coalesce(jsonb_agg(public.addon_json(a, 'provider')
        order by case a.status when 'requested' then 0 when 'accepted' then 1 else 2 end, a.starts_at), '[]')
      from public.ride_addons a
      where a.provider_id = me and (a.status in ('requested', 'accepted') or a.starts_at > now() - interval '30 days')));
end $$;

-- p_accept false: declines (the reason is optional; the customer sees it). Accepting checks the partner is ready
-- and free at that time.
create function public.respond_addon(p_addon uuid, p_accept boolean, p_reason text default null) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  a public.ride_addons;
  missing text[];
begin
  perform 1 from public.profiles where id = me for update;
  select * into a from public.ride_addons where id = p_addon and provider_id = me for update;
  if a.id is null then raise exception 'This request was not found.' using errcode = 'P0001'; end if;
  if a.status = 'accepted' and p_accept then return 'accepted'; end if;
  if a.status = 'declined' and not p_accept then return 'declined'; end if;
  if a.status = 'expired' or (a.status = 'requested' and now() > a.respond_by) then
    raise exception 'This request has expired.' using errcode = 'P0001';
  end if;
  if a.status <> 'requested' then raise exception 'This request is no longer open.' using errcode = 'P0001'; end if;
  if not p_accept then
    update public.ride_addons set status = 'declined', responded_at = now(),
      decline_reason = left(nullif(trim(p_reason), ''), 300) where id = a.id;
    return 'declined';
  end if;
  missing := public.service_missing(me, a.category);
  if cardinality(missing) > 0 then
    raise exception 'Not ready: %. Upload it in Documents, or wait for the desk to approve it.', missing[1]
      using errcode = 'P0001';
  end if;
  if public.service_partner_busy(me, tstzrange(a.starts_at, a.ends_at), a.id) then
    raise exception 'You already have an add-on booked at that time.' using errcode = 'P0001';
  end if;
  update public.ride_addons set status = 'accepted', responded_at = now() where id = a.id;
  return 'accepted';
end $$;

create function public.complete_addon(p_addon uuid) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  a public.ride_addons;
begin
  select * into a from public.ride_addons where id = p_addon and provider_id = auth.uid() for update;
  if a.id is null then raise exception 'This request was not found.' using errcode = 'P0001'; end if;
  if a.status = 'completed' then return 'completed'; end if;
  if a.status <> 'accepted' then raise exception 'Only an accepted add-on can be marked done.' using errcode = 'P0001'; end if;
  if now() < a.starts_at then
    raise exception 'You can mark it done once it has started.' using errcode = 'P0001';
  end if;
  update public.ride_addons set status = 'completed', completed_at = now() where id = a.id;
  return 'completed';
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- The customer: what can be added to a ride, asking, cancelling
-- ---------------------------------------------------------------------------------------------------------------

-- The offers this ride can take (with when each would happen and its price with tax), and the add-ons it has.
create function public.addons_for_ride(p_ride uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  r public.rides;
  v_open boolean;
begin
  select * into r from public.rides where id = p_ride;
  if r.id is null or r.customer_id is distinct from me then
    raise exception 'This ride was not found.' using errcode = 'P0001';
  end if;
  v_open := r.status in ('searching', 'offered', 'accepted');
  return jsonb_build_object(
    'can_add', v_open,
    'offers', case when not v_open then '[]'::jsonb else (
      select coalesce(jsonb_agg(public.offer_json(o) - 'active' - 'hidden_by_desk' - 'hidden_note' || jsonb_build_object(
          'provider_name', public.service_partner_name(o.provider_id),
          'starts_at', lower(public.addon_window(r, o)), 'ends_at', upper(public.addon_window(r, o)),
          'tax_minor', public.addon_tax(o.price_minor), 'total_minor', o.price_minor + public.addon_tax(o.price_minor))
          order by (select sort from public.service_categories where category = o.category), o.price_minor, o.id), '[]')
      from public.service_offers o
      where o.active and not o.hidden_by_desk and o.provider_id <> me
        and public.is_service_partner(o.provider_id)
        and cardinality(public.service_missing(o.provider_id, o.category)) = 0
        and public.addon_window(r, o) is not null
        and lower(public.addon_window(r, o)) >= now() + make_interval(hours => o.min_notice_hours)
        and not public.service_partner_busy(o.provider_id, public.addon_window(r, o), null)
        and not exists (select 1 from public.ride_addons a where a.ride_id = r.id and a.offer_id = o.id
                        and a.status in ('requested', 'accepted'))) end,
    'addons', (select coalesce(jsonb_agg(public.addon_json(a, 'customer') order by a.starts_at, a.created_at, a.id), '[]')
               from public.ride_addons a where a.ride_id = r.id));
end $$;

-- Asks the partner. p_expected_total_minor is the total (with tax) the customer saw. The same key sent again
-- returns the first answer.
create function public.request_addon(p_ride uuid, p_offer uuid, p_note text, p_idempotency_key text,
    p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  s public.app_settings;
  r public.rides;
  o public.service_offers;
  a public.ride_addons;
  w tstzrange;
  v_tax bigint;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
  v_id uuid;
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  select * into s from public.app_settings;
  select * into r from public.rides where id = p_ride and customer_id = me for update;
  if r.id is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  if p_idempotency_key is null or char_length(p_idempotency_key) not between 8 and 80 then
    raise exception 'Something went wrong. Try again.' using errcode = 'P0001';
  end if;
  select * into a from public.ride_addons where customer_id = me and idempotency_key = p_idempotency_key;
  if a.id is not null then
    if a.ride_id <> r.id or a.offer_id is distinct from p_offer then
      raise exception 'Something went wrong. Try again.' using errcode = 'P0001';
    end if;
    return jsonb_build_object('id', a.id, 'status', a.status, 'already', true);
  end if;
  if r.status not in ('searching', 'offered', 'accepted') then
    raise exception 'Add-ons can only be added before the ride begins.' using errcode = 'P0001';
  end if;
  if v_note is not null and char_length(v_note) > 300 then
    raise exception 'Keep the note to 300 characters.' using errcode = 'P0001';
  end if;
  select * into o from public.service_offers where id = p_offer;
  if o.id is null or not o.active or o.hidden_by_desk or o.provider_id = me
     or not public.is_service_partner(o.provider_id)
     or cardinality(public.service_missing(o.provider_id, o.category)) > 0 then
    raise exception 'This offer is not available any more.' using errcode = 'P0001';
  end if;
  w := public.addon_window(r, o);
  if w is null then
    raise exception 'This happens at the drop-off, and this ride has none.' using errcode = 'P0001';
  end if;
  if lower(w) < now() + make_interval(hours => o.min_notice_hours) then
    raise exception 'This needs at least % hours'' notice before it starts.', o.min_notice_hours using errcode = 'P0001';
  end if;
  if exists (select 1 from public.ride_addons where ride_id = r.id and offer_id = o.id and status in ('requested', 'accepted')) then
    raise exception 'You have already asked for this on this ride.' using errcode = 'P0001';
  end if;
  if (select count(*) from public.ride_addons where ride_id = r.id and status in ('requested', 'accepted'))
     >= s.addon_max_per_ride then
    raise exception 'A ride can have up to % add-ons.', s.addon_max_per_ride using errcode = 'P0001';
  end if;
  if public.service_partner_busy(o.provider_id, w, null) then
    raise exception 'This partner is booked at that time. Choose another.' using errcode = 'P0001';
  end if;
  v_tax := public.addon_tax(o.price_minor);
  if o.price_minor + v_tax <> coalesce(p_expected_total_minor, -1) then
    raise exception 'The price is now %. Check it and try again.', public.cad(o.price_minor + v_tax) using errcode = 'P0001';
  end if;
  insert into public.ride_addons (ride_id, customer_id, offer_id, provider_id, idempotency_key, category, title, place,
    address, starts_at, ends_at, price_minor, tax_minor, total_minor, note, respond_by)
  values (r.id, me, o.id, o.provider_id, p_idempotency_key, o.category, o.title, o.place,
    case when o.place = 'pickup' then r.pickup else r.dropoff end, lower(w), upper(w), o.price_minor, v_tax,
    o.price_minor + v_tax, v_note,
    least(now() + make_interval(hours => s.addon_respond_hours), lower(w) - interval '1 hour'))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'status', 'requested', 'already', false);
end $$;

-- The customer cancels (free while it is waiting, and until the set hours before it starts once accepted); the
-- partner withdraws with a reason before it starts; the desk cancels any open one with a reason.
create function public.cancel_addon(p_addon uuid, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  s public.app_settings;
  a public.ride_addons;
  v_side text;
  v_reason text := left(nullif(trim(coalesce(p_reason, '')), ''), 300);
begin
  select * into s from public.app_settings;
  select * into a from public.ride_addons where id = p_addon for update;
  v_side := case when a.id is null then null when public.is_admin() then 'admin' when a.customer_id = me then 'customer'
                 when a.provider_id = me then 'provider' end;
  if v_side is null then raise exception 'This add-on was not found.' using errcode = 'P0001'; end if;
  if a.status = 'cancelled' then return jsonb_build_object('status', 'cancelled', 'already', true); end if;
  if a.status not in ('requested', 'accepted') then
    raise exception 'This add-on is no longer open.' using errcode = 'P0001';
  end if;
  if v_side = 'customer' and a.status = 'accepted'
     and now() >= a.starts_at - make_interval(hours => s.addon_free_cancel_hours) then
    raise exception 'Less than % hours to go: ask the desk to cancel it.', s.addon_free_cancel_hours using errcode = 'P0001';
  end if;
  if v_side in ('provider', 'admin') and char_length(coalesce(v_reason, '')) < 3 then
    raise exception 'Say why, so the customer knows.' using errcode = 'P0001';
  end if;
  if v_side = 'provider' and now() >= a.starts_at then
    raise exception 'It has started: mark it done instead.' using errcode = 'P0001';
  end if;
  update public.ride_addons set status = 'cancelled', cancelled_at = now(), cancelled_by = v_side,
    cancel_reason = v_reason where id = a.id;
  if v_side = 'admin' then
    perform public.audit('addon.cancel', a.id::text, jsonb_build_object('ride', a.ride_id, 'reason', v_reason));
  end if;
  return jsonb_build_object('status', 'cancelled', 'already', false);
end $$;

-- A ride that is cancelled, or finds no chauffeur, takes its open add-ons with it.
create function public.addons_after_ride() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.status in ('cancelled', 'no_driver') and old.status is distinct from new.status then
    update public.ride_addons set status = 'cancelled', cancelled_at = now(), cancelled_by = 'system',
      cancel_reason = case when new.status = 'cancelled' then 'The ride was cancelled.'
                           else 'No chauffeur was found for the ride.' end
    where ride_id = new.id and status in ('requested', 'accepted');
  end if;
  return new;
end $$;
create trigger rides_addons after update of status on public.rides
  for each row execute function public.addons_after_ride();

-- Run every few minutes (with dispatch_tick): a request nobody answered in time expires.
create function public.addons_tick() returns int
language sql security definer set search_path = public, pg_temp as $$
  with x as (update public.ride_addons set status = 'expired' where status = 'requested' and respond_by < now()
             returning 1)
  select count(*)::int from x
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- The desk
-- ---------------------------------------------------------------------------------------------------------------

create function public.admin_offers() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(public.offer_json(o) || jsonb_build_object(
      'provider_id', o.provider_id, 'provider_name', public.service_partner_name(o.provider_id),
      'provider_email', (select email from auth.users where id = o.provider_id),
      'missing', to_jsonb(public.service_missing(o.provider_id, o.category)),
      'open_requests', (select count(*) from public.ride_addons a where a.offer_id = o.id
                        and a.status in ('requested', 'accepted')))
      order by o.hidden_by_desk, o.created_at desc), '[]')
    from (select * from public.service_offers order by created_at desc limit 500) o);
end $$;

-- Hides an offer from customers (with a note the partner sees), or shows it again. Requests already made stand.
create function public.admin_hide_offer(p_offer uuid, p_hidden boolean, p_note text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  o public.service_offers;
begin
  perform public.require_admin();
  select * into o from public.service_offers where id = p_offer for update;
  if o.id is null then raise exception 'That offer was not found.' using errcode = 'P0001'; end if;
  if p_hidden and char_length(trim(coalesce(p_note, ''))) < 3 then
    raise exception 'Say why, so the partner knows.' using errcode = 'P0001';
  end if;
  update public.service_offers set hidden_by_desk = p_hidden,
    hidden_note = case when p_hidden then left(trim(p_note), 500) end
  where id = o.id;
  perform public.audit(case when p_hidden then 'offer.hide' else 'offer.show' end, o.id::text,
    jsonb_build_object('provider', o.provider_id, 'note', p_note));
end $$;

-- Add-on requests: the open ones (waiting or accepted), or all, soonest first.
create function public.admin_addons(p_open_only boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(public.addon_json(a, 'admin') order by a.starts_at, a.id), '[]')
    from (select * from public.ride_addons where not p_open_only or status in ('requested', 'accepted')
          order by starts_at limit 500) a);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What the apps may call. New functions start closed; then the API ones are opened.
-- ---------------------------------------------------------------------------------------------------------------

revoke execute on function public.is_service_partner(uuid), public.service_partner_name(uuid),
  public.service_missing(uuid, text), public.addon_window(public.rides, public.service_offers),
  public.addon_tax(bigint), public.service_partner_busy(uuid, tstzrange, uuid),
  public.offer_json(public.service_offers), public.addon_json(public.ride_addons, text),
  public.addons_after_ride(), public.addons_tick(),
  public.save_offer(jsonb), public.my_service_desk(), public.respond_addon(uuid, boolean, text),
  public.complete_addon(uuid), public.addons_for_ride(uuid), public.request_addon(uuid, uuid, text, text, bigint),
  public.cancel_addon(uuid, text), public.admin_offers(), public.admin_hide_offer(uuid, boolean, text),
  public.admin_addons(boolean)
  from public, anon, authenticated;

grant execute on function
  public.save_offer(jsonb), public.my_service_desk(), public.respond_addon(uuid, boolean, text),
  public.complete_addon(uuid), public.addons_for_ride(uuid), public.request_addon(uuid, uuid, text, text, bigint),
  public.cancel_addon(uuid, text), public.admin_offers(), public.admin_hide_offer(uuid, boolean, text),
  public.admin_addons(boolean)
  to authenticated;
grant execute on function public.addons_tick() to service_role;
