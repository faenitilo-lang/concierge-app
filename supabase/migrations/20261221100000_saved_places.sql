-- Phase 16: saved places. A customer names up to 10 places (Home, Work, a hotel) and picks them when booking; the
-- places they went recently are offered too. Only the customer sees their own. Closing the account removes them
-- (a home address says who someone is). The database decides; the apps only ask.

create table public.saved_places (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 40),
  place jsonb not null check (jsonb_typeof(place) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index saved_places_name on public.saved_places (customer_id, lower(name));
alter table public.saved_places enable row level security;
revoke all on table public.saved_places from public, anon, authenticated;

-- How many places one person may save.
create function public.saved_places_max() returns int language sql immutable as $$ select 10 $$;

-- Saves a place under a name. The same name again replaces its place (Home moves); the same name and place twice is
-- harmless.
create function public.save_place(p_name text, p_place jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  v_name text := btrim(coalesce(p_name, ''));
  v_place jsonb := public.clean_place(p_place);
  x public.saved_places;
begin
  if me is null or not exists (select 1 from public.profiles where id = me) then
    raise exception 'Sign in to save a place.' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.profiles where id = me and closed_at is not null) then
    raise exception 'This account is closed.' using errcode = 'P0001';
  end if;
  if v_name = '' then raise exception 'Give the place a name.' using errcode = 'P0001'; end if;
  if char_length(v_name) > 40 then raise exception 'A name can be up to 40 characters.' using errcode = 'P0001'; end if;
  if v_place is null then raise exception 'Choose a place to save.' using errcode = 'P0001'; end if;
  -- One at a time per person, so two saves cannot both pass the limit.
  perform 1 from public.profiles where id = me for update;
  select * into x from public.saved_places where customer_id = me and lower(name) = lower(v_name);
  if x.id is not null then
    if x.name = v_name and x.place = v_place then return jsonb_build_object('id', x.id, 'already', true); end if;
    update public.saved_places set name = v_name, place = v_place, updated_at = now() where id = x.id;
    return jsonb_build_object('id', x.id, 'already', false);
  end if;
  if (select count(*) from public.saved_places where customer_id = me) >= public.saved_places_max() then
    raise exception 'You can save up to 10 places. Remove one first.' using errcode = 'P0001';
  end if;
  insert into public.saved_places (customer_id, name, place) values (me, v_name, v_place) returning * into x;
  return jsonb_build_object('id', x.id, 'already', false);
end $$;

-- Removes a saved place. Removing it twice is harmless.
create function public.remove_place(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  delete from public.saved_places where id = p_id and customer_id = auth.uid();
  return jsonb_build_object('already', not found);
end $$;

-- The signed-in customer's saved places (by name), and up to 5 places they went in the last 180 days that are not
-- saved, newest first (a ride's pickup before its drop-off).
create function public.my_places() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  with mine as (
    select r.pickup as p, r.pickup_at as at, 0 as k from public.rides r
    where r.customer_id = auth.uid() and r.pickup_at > now() - interval '180 days'
    union all
    select r.dropoff, r.pickup_at, 1 from public.rides r
    where r.customer_id = auth.uid() and r.dropoff is not null and r.pickup_at > now() - interval '180 days'
  ), latest as (
    select distinct on (p ->> 'address') public.clean_place(p) as place, at, k
    from mine
    where public.clean_place(p) is not null
      and not exists (select 1 from public.saved_places s
                      where s.customer_id = auth.uid() and s.place ->> 'address' = mine.p ->> 'address')
    order by p ->> 'address', at desc, k
  )
  select jsonb_build_object(
    'saved', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'place', s.place)
                order by lower(s.name), s.id), '[]')
              from public.saved_places s where s.customer_id = auth.uid()),
    'recent', (select coalesce(jsonb_agg(l.place order by l.at desc, l.k), '[]')
               from (select * from latest order by at desc, k limit 5) l))
$$;

-- A closed account's saved places go: a home address says who someone is.
create function public.saved_places_on_close() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  delete from public.saved_places where customer_id = new.id;
  return new;
end $$;
create trigger saved_places_on_close after update of closed_at on public.profiles
  for each row when (old.closed_at is null and new.closed_at is not null)
  execute function public.saved_places_on_close();

-- A copy of my data: the places a customer saved.
alter function public.person_data(uuid) rename to person_data_before_places;
create function public.person_data(p_user uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select d || jsonb_build_object('saved_places', (
    select coalesce(jsonb_agg(jsonb_build_object('name', s.name, 'place', s.place, 'saved_at', s.created_at)
        order by s.created_at, s.id), '[]')
    from public.saved_places s where s.customer_id = p_user))
  from public.person_data_before_places(p_user) d
$$;

revoke all on function public.saved_places_max(), public.save_place(text, jsonb), public.remove_place(uuid),
  public.my_places(), public.saved_places_on_close(), public.person_data(uuid), public.person_data_before_places(uuid)
  from public, anon, authenticated;
grant execute on function public.save_place(text, jsonb), public.remove_place(uuid), public.my_places() to authenticated;
