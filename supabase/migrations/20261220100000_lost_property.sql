-- Phase 15: lost property. A customer says what they left in the car after a finished ride (within 30 days); the
-- chauffeur who drove it answers found or not found; the desk arranges the return and closes the report. Nobody sees
-- the other's phone or email: the desk puts them in touch. The database decides; the apps only ask.

create table public.lost_items (
  id uuid primary key default gen_random_uuid(),
  ride_id uuid not null references public.rides (id) on delete cascade,
  customer_id uuid not null references public.profiles (id) on delete restrict,
  chauffeur_id uuid references public.chauffeurs (id) on delete set null,
  description text not null check (char_length(description) between 3 and 300),
  status text not null default 'reported' check (status in ('reported', 'found', 'not_found', 'returned', 'closed')),
  chauffeur_note text check (char_length(chauffeur_note) <= 300),
  desk_note text check (char_length(desk_note) <= 300),
  reported_at timestamptz not null default now(),
  answered_at timestamptz,
  closed_at timestamptz,
  check ((status in ('returned', 'closed')) = (closed_at is not null)),
  check ((status = 'reported') = (answered_at is null) or status in ('returned', 'closed'))
);
create index lost_items_ride on public.lost_items (ride_id);
create index lost_items_chauffeur on public.lost_items (chauffeur_id, reported_at);
create index lost_items_open on public.lost_items (reported_at) where closed_at is null;
alter table public.lost_items enable row level security;
revoke all on table public.lost_items from public, anon, authenticated;

-- What each side sees of a report.
create function public.lost_item_json(x public.lost_items, p_side text) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'id', x.id, 'ride_id', x.ride_id, 'description', x.description, 'status', x.status,
    'chauffeur_note', x.chauffeur_note, 'desk_note', x.desk_note,
    'reported_at', x.reported_at, 'answered_at', x.answered_at, 'closed_at', x.closed_at,
    'pickup_at', r.pickup_at, 'pickup', r.pickup ->> 'label', 'dropoff', r.dropoff ->> 'label')
  || case p_side
       when 'customer' then jsonb_build_object('chauffeur_name', c.display_name)
       when 'chauffeur' then jsonb_build_object('customer_first_name', nullif(split_part(coalesce(p.full_name, ''), ' ', 1), ''))
       else jsonb_build_object('chauffeur_name', c.display_name, 'customer_name', p.full_name,
              'customer_email', (select email from auth.users where id = x.customer_id),
              'customer_phone', p.phone, 'chauffeur_phone', (select phone from public.profiles where id = x.chauffeur_id))
     end
  from public.rides r
  join public.profiles p on p.id = x.customer_id
  left join public.chauffeurs c on c.id = x.chauffeur_id
  where r.id = x.ride_id
$$;

-- The customer reports something left in the car. The same description on the same ride while it is open is one
-- report; at most three open reports a ride.
create function public.report_lost_item(p_ride uuid, p_description text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  r public.rides;
  v_text text := btrim(coalesce(p_description, ''));
  x public.lost_items;
begin
  select * into r from public.rides where id = p_ride and customer_id = me for update;
  if r.id is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  if exists (select 1 from public.profiles where id = me and closed_at is not null) then
    raise exception 'This account is closed.' using errcode = 'P0001';
  end if;
  if r.status <> 'completed' then
    raise exception 'Something left in the car is reported once the ride has ended.' using errcode = 'P0001';
  end if;
  if char_length(v_text) < 3 then raise exception 'Say what you left, and where if you know.' using errcode = 'P0001'; end if;
  if char_length(v_text) > 300 then raise exception 'The description can be up to 300 characters.' using errcode = 'P0001'; end if;
  select * into x from public.lost_items
  where ride_id = r.id and closed_at is null and lower(description) = lower(v_text);
  if x.id is not null then return jsonb_build_object('id', x.id, 'already', true); end if;
  if coalesce(r.completed_at, r.pickup_at) < now() - interval '30 days' then
    raise exception 'Something left in the car can be reported for 30 days after the ride. Write to the desk.'
      using errcode = 'P0001';
  end if;
  if (select count(*) from public.lost_items where ride_id = r.id and closed_at is null) >= 3 then
    raise exception 'This ride already has three open reports. Add to one of them by writing to the desk.'
      using errcode = 'P0001';
  end if;
  insert into public.lost_items (ride_id, customer_id, chauffeur_id, description)
  values (r.id, me, r.chauffeur_id, v_text) returning * into x;
  return jsonb_build_object('id', x.id, 'already', false);
end $$;

-- The customer's reports, newest first (closed ones for 90 days).
create function public.my_lost_items() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(public.lost_item_json(x, 'customer') order by x.reported_at desc, x.id), '[]')
  from public.lost_items x
  where x.customer_id = auth.uid() and (x.closed_at is null or x.closed_at > now() - interval '90 days')
$$;

-- Reports on rides the signed-in chauffeur drove: open ones, and those closed in the last 30 days.
create function public.lost_items_for_me() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
begin
  return (select coalesce(jsonb_agg(public.lost_item_json(x, 'chauffeur') order by x.reported_at desc, x.id), '[]')
          from public.lost_items x
          where x.chauffeur_id = c.id and (x.closed_at is null or x.closed_at > now() - interval '30 days'));
end $$;

-- The chauffeur looked: found (say where it is now) or not found. They may change their answer until the desk
-- closes the report; the same answer twice is harmless.
create function public.answer_lost_item(p_id uuid, p_found boolean, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
  x public.lost_items;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_status text := case when p_found then 'found' else 'not_found' end;
begin
  select * into x from public.lost_items where id = p_id and chauffeur_id = c.id for update;
  if x.id is null then raise exception 'This report was not found.' using errcode = 'P0001'; end if;
  if x.closed_at is not null then raise exception 'The desk has closed this report.' using errcode = 'P0001'; end if;
  if p_found is null then raise exception 'Say whether you found it.' using errcode = 'P0001'; end if;
  if p_found and v_note is null then
    raise exception 'Say where it is now, so the desk can arrange the return.' using errcode = 'P0001';
  end if;
  if char_length(v_note) > 300 then raise exception 'The note can be up to 300 characters.' using errcode = 'P0001'; end if;
  if x.status = v_status and x.chauffeur_note is not distinct from v_note then
    return jsonb_build_object('status', x.status, 'already', true);
  end if;
  update public.lost_items set status = v_status, chauffeur_note = v_note, answered_at = now() where id = x.id;
  return jsonb_build_object('status', v_status, 'already', false);
end $$;

-- The desk's list: open reports first (oldest first), or every report of the last 90 days, newest first.
create function public.admin_lost_items(p_open_only boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  if p_open_only then
    return (select coalesce(jsonb_agg(public.lost_item_json(x, 'admin') order by x.reported_at, x.id), '[]')
            from public.lost_items x where x.closed_at is null);
  end if;
  return (select coalesce(jsonb_agg(public.lost_item_json(x, 'admin') order by x.reported_at desc, x.id), '[]')
          from (select * from public.lost_items where reported_at > now() - interval '90 days'
                order by reported_at desc, id limit 300) x);
end $$;

-- The desk closes a report: returned to the customer, or closed (not found, or given up), with a note the customer
-- sees. Closing twice is harmless.
create function public.admin_close_lost_item(p_id uuid, p_returned boolean, p_note text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  x public.lost_items;
  v_note text := btrim(coalesce(p_note, ''));
begin
  perform public.require_admin();
  select * into x from public.lost_items where id = p_id for update;
  if x.id is null then raise exception 'This report was not found.' using errcode = 'P0001'; end if;
  if x.closed_at is not null then return jsonb_build_object('status', x.status, 'already', true); end if;
  if p_returned is null then raise exception 'Say whether it was returned.' using errcode = 'P0001'; end if;
  if p_returned and x.status <> 'found' then
    raise exception 'Only something the chauffeur found can be marked returned.' using errcode = 'P0001';
  end if;
  if char_length(v_note) < 3 then raise exception 'Say what happened, for the customer.' using errcode = 'P0001'; end if;
  if char_length(v_note) > 300 then raise exception 'The note can be up to 300 characters.' using errcode = 'P0001'; end if;
  update public.lost_items
  set status = case when p_returned then 'returned' else 'closed' end, desk_note = v_note, closed_at = now()
  where id = x.id;
  perform public.audit('lost_item.close', x.id::text,
    jsonb_build_object('returned', p_returned, 'note', v_note, 'ride_id', x.ride_id));
  return jsonb_build_object('status', case when p_returned then 'returned' else 'closed' end, 'already', false);
end $$;

-- A ride's page tells the customer until when they may report something left in the car.
alter function public.ride_detail(uuid) rename to ride_detail_before_lost;
create function public.ride_detail(p_ride uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  d jsonb := public.ride_detail_before_lost(p_ride);
  r public.rides;
begin
  if d ->> 'side' <> 'customer' then return d; end if;
  select * into r from public.rides where id = p_ride;
  return d || jsonb_build_object('lost_until', case when r.status = 'completed'
    and coalesce(r.completed_at, r.pickup_at) >= now() - interval '30 days'
    then coalesce(r.completed_at, r.pickup_at) + interval '30 days' end);
end $$;

-- Health: reports the chauffeur has not answered after a day, and found items not returned after three days.
alter function public.admin_health() rename to admin_health_before_lost;
create function public.admin_health() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  h jsonb;
begin
  h := public.admin_health_before_lost() || jsonb_build_array(
    jsonb_build_object('key', 'lost_unanswered', 'kind', 'waiting', 'label',
      'Lost property reports the chauffeur has not answered after a day',
      'count', (select count(*) from public.lost_items where status = 'reported' and reported_at < now() - interval '1 day')),
    jsonb_build_object('key', 'lost_found', 'kind', 'waiting', 'label',
      'Lost property found but not returned after three days',
      'count', (select count(*) from public.lost_items where status = 'found' and answered_at < now() - interval '3 days')));
  return (select jsonb_agg(x order by case x ->> 'kind' when 'job' then 0 when 'waiting' then 1 else 2 end, n)
          from jsonb_array_elements(h) with ordinality e(x, n));
end $$;

-- A copy of my data: what a customer reported, and a chauffeur's answers (without the customer's details).
alter function public.person_data(uuid) rename to person_data_before_lost;
create function public.person_data(p_user uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_set(
    d || jsonb_build_object('lost_items', (
      select coalesce(jsonb_agg(jsonb_build_object('ride_id', x.ride_id, 'description', x.description,
          'status', x.status, 'chauffeur_note', x.chauffeur_note, 'desk_note', x.desk_note,
          'reported_at', x.reported_at, 'closed_at', x.closed_at) order by x.reported_at, x.id), '[]')
      from public.lost_items x where x.customer_id = p_user)),
    '{partner,lost_items_answered}', (
      select coalesce(jsonb_agg(jsonb_build_object('ride_id', x.ride_id, 'status', x.status,
          'chauffeur_note', x.chauffeur_note, 'answered_at', x.answered_at) order by x.reported_at, x.id), '[]')
      from public.lost_items x where x.chauffeur_id = p_user and x.answered_at is not null), true)
  from public.person_data_before_lost(p_user) d
$$;

revoke all on function public.lost_item_json(public.lost_items, text), public.report_lost_item(uuid, text),
  public.my_lost_items(), public.lost_items_for_me(), public.answer_lost_item(uuid, boolean, text),
  public.admin_lost_items(boolean), public.admin_close_lost_item(uuid, boolean, text), public.admin_health(),
  public.admin_health_before_lost(), public.person_data(uuid), public.person_data_before_lost(uuid),
  public.ride_detail(uuid), public.ride_detail_before_lost(uuid)
  from public, anon, authenticated;
grant execute on function public.report_lost_item(uuid, text), public.my_lost_items(), public.lost_items_for_me(),
  public.answer_lost_item(uuid, boolean, text), public.admin_lost_items(boolean),
  public.admin_close_lost_item(uuid, boolean, text), public.admin_health(), public.ride_detail(uuid)
  to authenticated;
