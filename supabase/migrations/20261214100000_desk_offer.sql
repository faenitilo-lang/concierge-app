-- Phase 9: a chauffeur's position is kept only while it is needed, and the desk can offer a ride to a chauffeur it
-- chooses (after a phone call, or when the usual order found nobody).

-- Is this chauffeur on the way to, or on, a ride now? (The customer follows them then.)
create function public.chauffeur_driving(p_chauffeur uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.rides where chauffeur_id = p_chauffeur
                 and status in ('en_route', 'arrived', 'in_progress'))
$$;

-- Going online is unchanged. Going offline forgets where the chauffeur was, unless they are on a ride.
create or replace function public.set_online(p_online boolean, p_lat double precision default null,
    p_lng double precision default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
  v public.vehicles;
  missing text[];
  v_valid boolean := p_lat between -90 and 90 and p_lng between -180 and 180;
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
    update public.chauffeurs set online = true,
      last_lat = case when v_valid then p_lat else last_lat end,
      last_lng = case when v_valid then p_lng else last_lng end,
      last_seen_at = now()
    where id = c.id;
    perform public.dispatch_tick();
  elsif public.chauffeur_driving(c.id) then
    update public.chauffeurs set online = false,
      last_lat = case when v_valid then p_lat else last_lat end,
      last_lng = case when v_valid then p_lng else last_lng end,
      last_seen_at = now()
    where id = c.id;
  else
    update public.chauffeurs set online = false, last_lat = null, last_lng = null, last_seen_at = now() where id = c.id;
  end if;
  return jsonb_build_object('online', p_online);
end $$;

-- A position sent while offline and off a ride is not kept.
create or replace function public.update_location(p_lat double precision, p_lng double precision) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
begin
  if p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'That location is not valid.' using errcode = 'P0001';
  end if;
  if not c.online and not public.chauffeur_driving(c.id) then return; end if;
  update public.chauffeurs set last_lat = p_lat, last_lng = p_lng, last_seen_at = now() where id = c.id;
end $$;

-- A chauffeur who went offline during a ride is forgotten once the ride is no longer theirs to drive (over, or
-- given to someone else).
create function public.forget_position_after_ride() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if old.chauffeur_id is not null then
    update public.chauffeurs set last_lat = null, last_lng = null
    where id = old.chauffeur_id and not online and last_lat is not null
      and not public.chauffeur_driving(old.chauffeur_id);
  end if;
  return null;
end $$;

create trigger rides_forget_position after update of status, chauffeur_id on public.rides
for each row when (old.status is distinct from new.status or old.chauffeur_id is distinct from new.chauffeur_id)
execute function public.forget_position_after_ride();
revoke all on function public.forget_position_after_ride() from public, anon, authenticated;

-- Positions already kept for chauffeurs who are offline and off a ride are forgotten now.
update public.chauffeurs c set last_lat = null, last_lng = null
where not c.online and c.last_lat is not null and not public.chauffeur_driving(c.id);

-- The car this chauffeur would drive on this ride, if they may take it: the same rules as the usual order
-- (offer_next), except that the desk may choose someone already asked, or, for a reservation, someone who has not
-- said they work at that hour (the desk has spoken to them).
create function public.desk_fit(p_ride public.rides, p_chauffeur uuid) returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select v.id
  from public.chauffeurs c
  join public.vehicles v on v.chauffeur_id = c.id and v.active and v.approved
  where c.id = p_chauffeur and c.approved
    and (c.online or p_ride.mode = 'reserve')
    and v.category = p_ride.category and v.seats >= p_ride.passengers and v.bags >= p_ride.bags
    and not public.chauffeur_busy(c.id, p_ride)
    and c.id <> p_ride.customer_id
    and public.chauffeur_documents_ok(c.id)
    and public.vehicle_documents_ok(v.id)
  limit 1
$$;

-- Who the desk may offer this ride to, nearest first (those with no position last).
create function public.admin_ride_candidates(p_ride uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
begin
  perform public.require_admin();
  select * into r from public.rides where id = p_ride;
  if r.id is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  if r.status not in ('searching', 'offered', 'no_driver') then
    raise exception 'This ride already has a chauffeur or is over.' using errcode = 'P0001';
  end if;
  return (
    select coalesce(jsonb_agg(x.j order by x.km, x.name, x.id), '[]')
    from (
      select c.id, c.display_name as name,
        case when c.last_lat is not null then public.km_between(c.last_lat, c.last_lng,
          (r.pickup ->> 'lat')::float8, (r.pickup ->> 'lng')::float8) end as km,
        jsonb_build_object(
          'chauffeur_id', c.id, 'display_name', c.display_name, 'online', c.online,
          'available', r.mode = 'reserve' and public.available_at(c.id, r.pickup_at),
          'km', case when c.last_lat is not null then round(public.km_between(c.last_lat, c.last_lng,
            (r.pickup ->> 'lat')::float8, (r.pickup ->> 'lng')::float8)::numeric, 1) end,
          'vehicle', (select jsonb_build_object('make', v.make, 'model', v.model, 'colour', v.colour, 'plate', v.plate,
                       'seats', v.seats) from public.vehicles v where v.id = public.desk_fit(r, c.id)),
          'pending', exists (select 1 from public.offers o where o.ride_id = r.id and o.chauffeur_id = c.id
                             and o.status = 'pending'),
          'declined', exists (select 1 from public.offers o where o.ride_id = r.id and o.chauffeur_id = c.id
                              and o.status = 'declined')) as j
      from public.chauffeurs c
      where public.desk_fit(r, c.id) is not null
    ) x
  );
end $$;

-- Offers the ride to one chauffeur the desk chose. An offer still waiting for someone else is withdrawn. If they do
-- not answer in time, or decline, the ride goes back to the usual order.
create function public.admin_offer_ride(p_ride uuid, p_chauffeur uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
  s public.app_settings;
  v_vehicle uuid;
  v_offer uuid;
  v_name text;
begin
  perform public.require_admin();
  select * into r from public.rides where id = p_ride for update;
  if r.id is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  if r.status not in ('searching', 'offered', 'no_driver') then
    raise exception 'This ride already has a chauffeur or is over.' using errcode = 'P0001';
  end if;
  perform 1 from public.chauffeurs where id = p_chauffeur for update;
  if exists (select 1 from public.offers where ride_id = r.id and chauffeur_id = p_chauffeur and status = 'pending') then
    return jsonb_build_object('offer_id', (select id from public.offers where ride_id = r.id
      and chauffeur_id = p_chauffeur and status = 'pending'), 'already', true);
  end if;
  v_vehicle := public.desk_fit(r, p_chauffeur);
  if v_vehicle is null then
    raise exception 'That chauffeur cannot take this ride now.' using errcode = 'P0001';
  end if;
  select * into s from public.app_settings;
  select display_name into v_name from public.chauffeurs where id = p_chauffeur;

  update public.offers set status = 'withdrawn', answered_at = now() where ride_id = r.id and status = 'pending';
  insert into public.offers (ride_id, chauffeur_id, vehicle_id, expires_at)
  values (r.id, p_chauffeur, v_vehicle, now() + make_interval(secs =>
    case when r.mode = 'now' then s.offer_seconds_now else s.offer_seconds_reserve end))
  returning id into v_offer;
  update public.rides set status = 'offered' where id = r.id;
  perform public.log_ride(r.id, 'admin', r.status, 'offered', 'Offered by the desk to ' || v_name || '.');
  perform public.audit('ride.offer', r.id::text, jsonb_build_object('chauffeur', p_chauffeur));
  return jsonb_build_object('offer_id', v_offer, 'already', false);
end $$;

revoke all on function public.chauffeur_driving(uuid), public.desk_fit(public.rides, uuid),
  public.admin_ride_candidates(uuid), public.admin_offer_ride(uuid, uuid) from public, anon, authenticated;
grant execute on function public.admin_ride_candidates(uuid), public.admin_offer_ride(uuid, uuid) to authenticated;
