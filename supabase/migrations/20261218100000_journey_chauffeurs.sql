-- Phase 13: the chauffeurs of a bespoke journey. The desk gives a booked journey to chauffeurs (one per car the
-- quote is for), each accepts or declines in the Partner app, and the customer sees who is driving once they accept.
-- A chauffeur on a journey is busy for rides at that time, and the reverse.

create table public.journey_drivers (
  id uuid primary key default gen_random_uuid(),
  journey_id uuid not null references public.journey_requests (id) on delete cascade,
  chauffeur_id uuid not null references public.chauffeurs (id) on delete restrict,
  vehicle_id uuid not null references public.vehicles (id) on delete restrict,
  status text not null default 'offered' check (status in ('offered', 'accepted', 'declined', 'withdrawn')),
  offered_by uuid references auth.users (id) on delete set null,
  offered_at timestamptz not null default now(),
  answered_at timestamptz,
  decline_reason text check (char_length(decline_reason) <= 300),
  withdrawn_reason text check (char_length(withdrawn_reason) <= 300)
);
create unique index journey_drivers_one_open on public.journey_drivers (journey_id, chauffeur_id)
  where status in ('offered', 'accepted');
create index journey_drivers_chauffeur_idx on public.journey_drivers (chauffeur_id, status);
alter table public.journey_drivers enable row level security;
-- No policies: everything goes through the functions below.

-- When a journey runs: from its start to its end, or four hours when no end was given.
create function public.journey_window(j public.journey_requests) returns tstzrange
language sql immutable as $$
  select tstzrange(j.starts_at, coalesce(j.ends_at, j.starts_at + interval '4 hours'))
$$;

-- Accepted journeys that overlap this time (with the usual buffer), other than p_except.
create function public.journey_busy(p_chauffeur uuid, p_range tstzrange, p_except uuid default null) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.journey_drivers d
    join public.journey_requests j on j.id = d.journey_id, public.app_settings s
    where d.chauffeur_id = p_chauffeur and d.status = 'accepted' and j.status = 'booked'
      and j.id is distinct from p_except
      and tstzrange(lower(public.journey_window(j)) - make_interval(mins => s.busy_buffer_minutes),
                    upper(public.journey_window(j)) + make_interval(mins => s.busy_buffer_minutes)) && p_range
  )
$$;

-- A ride is not offered to someone driving a journey at that time.
create or replace function public.chauffeur_busy(p_chauffeur uuid, p_ride public.rides) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from public.rides o, public.app_settings s
    where o.chauffeur_id = p_chauffeur and o.id <> p_ride.id
      and o.status in ('accepted', 'en_route', 'arrived', 'in_progress')
      and tstzrange(o.pickup_at - make_interval(mins => s.busy_buffer_minutes),
                    o.pickup_at + public.ride_duration(o) + make_interval(mins => s.busy_buffer_minutes))
          && tstzrange(p_ride.pickup_at, p_ride.pickup_at + public.ride_duration(p_ride))
  ) or public.journey_busy(p_chauffeur, tstzrange(p_ride.pickup_at, p_ride.pickup_at + public.ride_duration(p_ride)))
$$;

-- The car class a booked journey was quoted for.
create function public.journey_category(j public.journey_requests) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select category from public.journey_quotes where id = j.accepted_quote_id
$$;

-- The car this chauffeur would drive on this journey, or null when they cannot take it: approved, an approved active
-- car of the quoted class, documents valid, not the customer, free at that time (rides and other journeys).
create function public.journey_fit(j public.journey_requests, p_chauffeur uuid) returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select v.id
  from public.chauffeurs c
  join public.vehicles v on v.chauffeur_id = c.id and v.active and v.approved
  where c.id = p_chauffeur and c.approved
    and v.category = public.journey_category(j)
    and c.id <> j.customer_id
    and public.chauffeur_documents_ok(c.id)
    and public.vehicle_documents_ok(v.id)
    and not public.journey_busy(c.id, public.journey_window(j), j.id)
    and not exists (
      select 1 from public.rides o, public.app_settings s
      where o.chauffeur_id = c.id and o.status in ('accepted', 'en_route', 'arrived', 'in_progress')
        and tstzrange(o.pickup_at - make_interval(mins => s.busy_buffer_minutes),
                      o.pickup_at + public.ride_duration(o) + make_interval(mins => s.busy_buffer_minutes))
            && public.journey_window(j))
  order by v.id
  limit 1
$$;

create function public.journey_car_json(p_vehicle uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('make', v.make, 'model', v.model, 'colour', v.colour, 'plate', v.plate, 'seats', v.seats)
  from public.vehicles v where v.id = p_vehicle
$$;

-- Who is driving: the desk sees every offer and answer; the customer only those who accepted.
create function public.journey_drivers_json(p_journey uuid, p_desk boolean) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(
      case when p_desk then jsonb_build_object('id', d.id, 'chauffeur_id', d.chauffeur_id, 'name', c.display_name,
             'status', d.status, 'decline_reason', d.decline_reason, 'car', public.journey_car_json(d.vehicle_id))
           else jsonb_build_object('name', c.display_name, 'status', d.status, 'car', public.journey_car_json(d.vehicle_id))
      end order by d.offered_at, c.display_name, d.id), '[]')
  from public.journey_drivers d join public.chauffeurs c on c.id = d.chauffeur_id
  where d.journey_id = p_journey and (p_desk or d.status = 'accepted')
$$;

create or replace function public.journey_json(r public.journey_requests, p_with_customer boolean) returns jsonb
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
                 and (p_with_customer or q.status in ('open', 'accepted'))),
    'chauffeurs', public.journey_drivers_json(r.id, p_with_customer))
$$;

-- Who the desk may give this journey to, by name.
create function public.admin_journey_candidates(p_journey uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  j public.journey_requests;
begin
  perform public.require_admin();
  select * into j from public.journey_requests where id = p_journey;
  if j.id is null then raise exception 'This journey was not found.' using errcode = 'P0001'; end if;
  if j.status <> 'booked' then
    raise exception 'Only a booked journey is given to chauffeurs.' using errcode = 'P0001';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
        'chauffeur_id', c.id, 'display_name', c.display_name,
        'vehicle', public.journey_car_json(public.journey_fit(j, c.id)),
        'available', public.available_at(c.id, j.starts_at),
        'pending', exists (select 1 from public.journey_drivers d where d.journey_id = j.id and d.chauffeur_id = c.id
                           and d.status in ('offered', 'accepted')),
        'declined', exists (select 1 from public.journey_drivers d where d.journey_id = j.id and d.chauffeur_id = c.id
                            and d.status = 'declined'))
      order by c.display_name, c.id), '[]')
    from public.chauffeurs c
    where public.journey_fit(j, c.id) is not null
  );
end $$;

-- The desk gives a booked journey to a chauffeur. Asking twice is harmless.
create function public.admin_offer_journey(p_journey uuid, p_chauffeur uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  j public.journey_requests;
  v_car uuid;
  v_id uuid;
begin
  perform public.require_admin();
  select * into j from public.journey_requests where id = p_journey for update;
  if j.id is null then raise exception 'This journey was not found.' using errcode = 'P0001'; end if;
  if j.status <> 'booked' then
    raise exception 'Only a booked journey is given to chauffeurs.' using errcode = 'P0001';
  end if;
  if j.starts_at <= now() then raise exception 'This journey has already started.' using errcode = 'P0001'; end if;
  select id into v_id from public.journey_drivers
  where journey_id = j.id and chauffeur_id = p_chauffeur and status in ('offered', 'accepted');
  if v_id is not null then return jsonb_build_object('id', v_id, 'already', true); end if;
  if (select count(*) from public.journey_drivers where journey_id = j.id and status in ('offered', 'accepted'))
     >= j.vehicles then
    raise exception 'Every car of this journey already has a chauffeur. Withdraw one first.' using errcode = 'P0001';
  end if;
  v_car := public.journey_fit(j, p_chauffeur);
  if v_car is null then raise exception 'That chauffeur cannot take this journey.' using errcode = 'P0001'; end if;
  insert into public.journey_drivers (journey_id, chauffeur_id, vehicle_id, offered_by)
  values (j.id, p_chauffeur, v_car, auth.uid()) returning id into v_id;
  insert into public.audit_log (actor, action, target, detail)
  values (auth.uid(), 'journey.offer', j.id::text, jsonb_build_object('chauffeur', p_chauffeur));
  return jsonb_build_object('id', v_id, 'already', false);
end $$;

-- The desk takes a journey back from a chauffeur (offered or accepted), with a reason the chauffeur sees.
create function public.admin_withdraw_journey_driver(p_id uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  d public.journey_drivers;
  v_reason text := btrim(regexp_replace(coalesce(p_reason, ''), '\s+', ' ', 'g'));
begin
  perform public.require_admin();
  select * into d from public.journey_drivers where id = p_id for update;
  if d.id is null then raise exception 'This journey offer was not found.' using errcode = 'P0001'; end if;
  if d.status in ('declined', 'withdrawn') then return jsonb_build_object('already', true); end if;
  if v_reason = '' then raise exception 'Say why, for the chauffeur.' using errcode = 'P0001'; end if;
  if length(v_reason) > 300 then raise exception 'The reason can be up to 300 characters.' using errcode = 'P0001'; end if;
  update public.journey_drivers set status = 'withdrawn', answered_at = now(), withdrawn_reason = v_reason
  where id = d.id;
  insert into public.audit_log (actor, action, target, detail)
  values (auth.uid(), 'journey.withdraw', d.journey_id::text,
          jsonb_build_object('chauffeur', d.chauffeur_id, 'reason', v_reason));
  return jsonb_build_object('already', false);
end $$;

-- The signed-in chauffeur's journeys: offers to answer, and those accepted until a day after they end. Also the last
-- week's withdrawn ones, with why, so nothing disappears unexplained.
create function public.my_journey_offers() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
        'id', d.id, 'status', d.status, 'withdrawn_reason', d.withdrawn_reason,
        'occasion', j.occasion, 'category', public.journey_category(j),
        'pickup', j.pickup, 'dropoff', j.dropoff, 'starts_at', j.starts_at, 'ends_at', j.ends_at,
        'passengers', j.passengers, 'bags', j.bags, 'vehicles', j.vehicles, 'notes', j.notes,
        'customer_first_name', (select nullif(split_part(coalesce(full_name, ''), ' ', 1), '')
                                from public.profiles where id = j.customer_id),
        'car', public.journey_car_json(d.vehicle_id),
        'crew', (select coalesce(jsonb_agg(c.display_name order by c.display_name), '[]')
                 from public.journey_drivers o join public.chauffeurs c on c.id = o.chauffeur_id
                 where o.journey_id = j.id and o.status = 'accepted' and o.chauffeur_id <> me))
      order by j.starts_at, d.id), '[]')
    from public.journey_drivers d join public.journey_requests j on j.id = d.journey_id
    where d.chauffeur_id = me
      and ((d.status = 'offered' and j.status = 'booked' and j.starts_at > now())
        or (d.status = 'accepted' and j.status in ('booked', 'completed')
            and upper(public.journey_window(j)) > now() - interval '1 day')
        or (d.status = 'withdrawn' and d.answered_at > now() - interval '7 days'
            and upper(public.journey_window(j)) > now()))
  );
end $$;

-- The chauffeur accepts or declines. Answering the same way twice is harmless.
create function public.answer_journey(p_id uuid, p_accept boolean, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  d public.journey_drivers;
  j public.journey_requests;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_car uuid;
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  select * into d from public.journey_drivers where id = p_id and chauffeur_id = me for update;
  if d.id is null then raise exception 'This journey offer was not found.' using errcode = 'P0001'; end if;
  if d.status = 'accepted' and p_accept or d.status = 'declined' and not p_accept then
    return jsonb_build_object('status', d.status, 'already', true);
  end if;
  if d.status <> 'offered' then raise exception 'This offer is no longer open.' using errcode = 'P0001'; end if;
  select * into j from public.journey_requests where id = d.journey_id for update;
  if j.status <> 'booked' or j.starts_at <= now() then
    raise exception 'This offer is no longer open.' using errcode = 'P0001';
  end if;
  if p_accept then
    v_car := public.journey_fit(j, me);
    if v_car is null then
      raise exception 'You cannot take this journey now: you are busy at that time, or a document or your car is no longer valid. Tell the desk.'
        using errcode = 'P0001';
    end if;
    update public.journey_drivers set status = 'accepted', answered_at = now(), vehicle_id = v_car where id = d.id;
  else
    if char_length(v_reason) > 300 then
      raise exception 'The reason can be up to 300 characters.' using errcode = 'P0001';
    end if;
    update public.journey_drivers set status = 'declined', answered_at = now(), decline_reason = v_reason where id = d.id;
  end if;
  return jsonb_build_object('status', case when p_accept then 'accepted' else 'declined' end, 'already', false);
end $$;

-- A journey that is cancelled or closed no longer needs anyone; one completed leaves no offer open.
create function public.journey_drivers_follow() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.status in ('cancelled', 'closed') then
    update public.journey_drivers set status = 'withdrawn', answered_at = now(),
      withdrawn_reason = 'The journey was cancelled.'
    where journey_id = new.id and status in ('offered', 'accepted');
  elsif new.status = 'completed' then
    update public.journey_drivers set status = 'withdrawn', answered_at = now(),
      withdrawn_reason = 'The journey is over.'
    where journey_id = new.id and status = 'offered';
  end if;
  return null;
end $$;
create trigger journey_drivers_follow after update of status on public.journey_requests
  for each row when (old.status is distinct from new.status) execute function public.journey_drivers_follow();

-- An account closed no longer has offers waiting.
create function public.journey_drivers_on_close() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.journey_drivers set status = 'withdrawn', answered_at = now(),
    withdrawn_reason = 'The chauffeur closed their account.'
  where chauffeur_id = new.id and status = 'offered';
  return null;
end $$;
create trigger journey_drivers_on_close after update of closed_at on public.profiles
  for each row when (old.closed_at is null and new.closed_at is not null)
  execute function public.journey_drivers_on_close();

-- Closing an account: a chauffeur with an accepted journey still to come is told first.
create or replace function public.closure_blockers(p_user uuid) returns text[]
language sql stable security definer set search_path = public, pg_temp as $$
  select array_remove(array[
    case when (select role from public.profiles where id = p_user) = 'admin'
      then 'A desk account is closed by another admin.' end,
    case when exists (select 1 from public.rides where customer_id = p_user and public.ride_still_to_come(status))
      then 'You have a ride still to come. Cancel it, or close your account once it is over.' end,
    case when exists (select 1 from public.rides where chauffeur_id = p_user and public.ride_still_to_come(status))
      then 'You are driving a ride still to come. Ask the desk to give it to another chauffeur first.' end,
    case when exists (select 1 from public.journey_drivers d join public.journey_requests j on j.id = d.journey_id
                      where d.chauffeur_id = p_user and d.status = 'accepted' and j.status = 'booked'
                        and upper(public.journey_window(j)) > now())
      then 'You are driving a bespoke journey still to come. Ask the desk to give it to another chauffeur first.' end,
    case when exists (select 1 from public.rides r join public.vehicles v on v.id = r.vehicle_id
                      where v.owner_id = p_user and r.chauffeur_id is distinct from p_user
                        and public.ride_still_to_come(r.status))
      then 'Your car is booked for a ride still to come. Close your account once it is over.' end,
    case when exists (select 1 from public.journey_requests where customer_id = p_user and status = 'booked'
                        and coalesce(ends_at, starts_at) > now())
      then 'You have a bespoke journey still to come. Cancel it, or close your account once it is over.' end,
    case when exists (select 1 from public.stay_bookings where customer_id = p_user and status = 'accepted' and ends_at > now())
      then 'You have a stay or charter still to come. Cancel it, or close your account once it is over.' end,
    case when exists (select 1 from public.stay_bookings where host_id = p_user and status = 'accepted' and ends_at > now())
      then 'A guest has a stay or charter booked at one of your places. Cancel it with a reason, or close your account once it is over.' end,
    case when exists (select 1 from public.ride_addons where provider_id = p_user and status = 'accepted' and ends_at > now())
      then 'You have accepted an add-on that is still to come. Ask the desk to cancel it first.' end,
    case when exists (select 1 from public.travel_requests where customer_id = p_user and status = 'accepted')
      then 'The desk is booking a hotel or flight you accepted. Ask the desk first.' end,
    case when exists (
        select 1 from public.business_members m join public.business_accounts a on a.id = m.account_id
        where m.user_id = p_user and m.role = 'admin' and a.status = 'active'
          and not exists (select 1 from public.business_members o
                          where o.account_id = m.account_id and o.role = 'admin' and o.user_id <> p_user))
      then 'You are the only admin of a business account. Add another admin, or ask the desk to close it.' end
  ], null)
$$;

-- A copy of my data includes the journeys a partner was asked to drive.
alter function public.person_data(uuid) rename to person_data_before_journeys;
create function public.person_data(p_user uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_set(d, '{partner,journeys}', (
    select coalesce(jsonb_agg(jsonb_build_object(
        'status', x.status, 'offered_at', x.offered_at, 'answered_at', x.answered_at,
        'decline_reason', x.decline_reason, 'withdrawn_reason', x.withdrawn_reason,
        'occasion', j.occasion, 'starts_at', j.starts_at, 'ends_at', j.ends_at,
        'pickup', j.pickup ->> 'label', 'dropoff', j.dropoff ->> 'label')
      order by x.offered_at, x.id), '[]')
    from public.journey_drivers x join public.journey_requests j on j.id = x.journey_id
    where x.chauffeur_id = p_user), true)
  from public.person_data_before_journeys(p_user) d
$$;

revoke all on table public.journey_drivers from public, anon, authenticated;
revoke all on function public.journey_window(public.journey_requests), public.journey_busy(uuid, tstzrange, uuid),
  public.journey_category(public.journey_requests), public.journey_fit(public.journey_requests, uuid),
  public.journey_car_json(uuid), public.journey_drivers_json(uuid, boolean),
  public.admin_journey_candidates(uuid), public.admin_offer_journey(uuid, uuid),
  public.admin_withdraw_journey_driver(uuid, text), public.my_journey_offers(), public.answer_journey(uuid, boolean, text),
  public.journey_drivers_follow(), public.journey_drivers_on_close(), public.person_data(uuid),
  public.person_data_before_journeys(uuid)
  from public, anon, authenticated;
grant execute on function public.admin_journey_candidates(uuid), public.admin_offer_journey(uuid, uuid),
  public.admin_withdraw_journey_driver(uuid, text), public.my_journey_offers(), public.answer_journey(uuid, boolean, text)
  to authenticated;
