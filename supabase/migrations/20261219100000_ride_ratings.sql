-- Phase 14: a customer rates a finished ride (1 to 5 stars, a comment if they like) within 7 days. The desk reads
-- every rating and follows up the low ones; a chauffeur sees only how they are rated overall, once there are enough
-- ratings that no single customer can be picked out. The database decides; the apps only ask.

create table public.ride_ratings (
  ride_id uuid primary key references public.rides (id) on delete cascade,
  customer_id uuid not null references public.profiles (id) on delete restrict,
  chauffeur_id uuid references public.chauffeurs (id) on delete set null,
  stars smallint not null check (stars between 1 and 5),
  comment text check (char_length(comment) between 1 and 500),
  created_at timestamptz not null default now(),
  followed_up_at timestamptz,
  followed_up_by uuid references public.profiles (id) on delete set null,
  follow_up_note text check (char_length(follow_up_note) between 3 and 500),
  check ((followed_up_at is null) = (follow_up_note is null))
);
create index ride_ratings_chauffeur on public.ride_ratings (chauffeur_id, created_at);
create index ride_ratings_waiting on public.ride_ratings (created_at) where stars <= 3 and followed_up_at is null;
alter table public.ride_ratings enable row level security;
revoke all on table public.ride_ratings from public, anon, authenticated;

-- How many ratings a chauffeur needs before they see their average: fewer, and one customer could be recognised.
create function public.rating_floor() returns int language sql immutable as $$ select 5 $$;

-- The customer rates their own finished ride. The same rating twice is harmless; a different one is refused.
create function public.rate_ride(p_ride uuid, p_stars int, p_comment text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  r public.rides;
  old public.ride_ratings;
  v_comment text := nullif(btrim(coalesce(p_comment, '')), '');
begin
  select * into r from public.rides where id = p_ride and customer_id = me;
  if r.id is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  if exists (select 1 from public.profiles where id = me and closed_at is not null) then
    raise exception 'This account is closed.' using errcode = 'P0001';
  end if;
  if r.status <> 'completed' then raise exception 'Only a finished ride can be rated.' using errcode = 'P0001'; end if;
  if p_stars is null or p_stars not between 1 and 5 then
    raise exception 'Choose 1 to 5 stars.' using errcode = 'P0001';
  end if;
  if char_length(v_comment) > 500 then
    raise exception 'The comment can be up to 500 characters.' using errcode = 'P0001';
  end if;
  select * into old from public.ride_ratings where ride_id = r.id for update;
  if old.ride_id is not null then
    if old.stars = p_stars and old.comment is not distinct from v_comment then
      return jsonb_build_object('stars', old.stars, 'already', true);
    end if;
    raise exception 'You already rated this ride.' using errcode = 'P0001';
  end if;
  if coalesce(r.completed_at, r.pickup_at) < now() - interval '7 days' then
    raise exception 'A ride can be rated for 7 days after it ends.' using errcode = 'P0001';
  end if;
  insert into public.ride_ratings (ride_id, customer_id, chauffeur_id, stars, comment)
  values (r.id, me, r.chauffeur_id, p_stars, v_comment);
  return jsonb_build_object('stars', p_stars, 'already', false);
end $$;

-- What a ride's page shows about its rating: the customer sees their own and until when they may rate; the desk
-- sees it with the follow-up; the chauffeur sees nothing per ride.
alter function public.ride_detail(uuid) rename to ride_detail_before_ratings;
create function public.ride_detail(p_ride uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  d jsonb := public.ride_detail_before_ratings(p_ride);
  x public.ride_ratings;
  r public.rides;
begin
  if d ->> 'side' not in ('customer', 'admin') then return d; end if;
  select * into r from public.rides where id = p_ride;
  select * into x from public.ride_ratings where ride_id = p_ride;
  return d || jsonb_build_object(
    'rating', case when x.ride_id is not null then jsonb_build_object('stars', x.stars, 'comment', x.comment,
      'rated_at', x.created_at,
      'followed_up_at', case when d ->> 'side' = 'admin' then x.followed_up_at end,
      'follow_up_note', case when d ->> 'side' = 'admin' then x.follow_up_note end) end,
    'rate_until', case when r.status = 'completed' and x.ride_id is null
      and coalesce(r.completed_at, r.pickup_at) >= now() - interval '7 days'
      then coalesce(r.completed_at, r.pickup_at) + interval '7 days' end);
end $$;

-- A chauffeur's own standing: how many ratings, and the average and spread once there are enough. No comments and
-- nothing per ride, so no customer can be recognised.
create function public.my_rating_summary() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  c public.chauffeurs := public.me_chauffeur();
  n int;
begin
  select count(*) into n from public.ride_ratings where chauffeur_id = c.id;
  return jsonb_build_object(
    'count', n,
    'floor', public.rating_floor(),
    'average', case when n >= public.rating_floor() then
      (select round(avg(stars)::numeric, 1) from public.ride_ratings where chauffeur_id = c.id) end,
    'stars', case when n >= public.rating_floor() then
      (select jsonb_agg((select count(*) from public.ride_ratings where chauffeur_id = c.id and stars = s) order by s)
       from generate_series(1, 5) s) end,
    'last_90_days', case when n >= public.rating_floor() then
      (select count(*) from public.ride_ratings where chauffeur_id = c.id and created_at >= now() - interval '90 days') end);
end $$;

-- The desk's list: the low ratings nobody has followed up first, or every rating, newest first, with each
-- chauffeur's overall standing.
create function public.admin_ratings(p_waiting_only boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return jsonb_build_object(
    'ratings', (select coalesce(jsonb_agg(jsonb_build_object(
        'ride_id', x.ride_id, 'stars', x.stars, 'comment', x.comment, 'rated_at', x.created_at,
        'pickup_at', r.pickup_at, 'category', r.category,
        'pickup', r.pickup ->> 'label', 'dropoff', r.dropoff ->> 'label',
        'customer_name', p.full_name, 'chauffeur_name', c.display_name,
        'followed_up_at', x.followed_up_at, 'follow_up_note', x.follow_up_note)
      order by x.created_at desc, x.ride_id), '[]')
      from (select * from public.ride_ratings y
            where not p_waiting_only or (y.stars <= 3 and y.followed_up_at is null)
            order by y.created_at desc, y.ride_id limit 200) x
      join public.rides r on r.id = x.ride_id
      join public.profiles p on p.id = x.customer_id
      left join public.chauffeurs c on c.id = x.chauffeur_id),
    'chauffeurs', (select coalesce(jsonb_agg(jsonb_build_object('name', c.display_name, 'count', s.n,
        'average', round(s.a, 1), 'low', s.low) order by s.a, c.display_name), '[]')
      from (select chauffeur_id, count(*) n, avg(stars)::numeric a, count(*) filter (where stars <= 3) low
            from public.ride_ratings where chauffeur_id is not null group by chauffeur_id) s
      join public.chauffeurs c on c.id = s.chauffeur_id));
end $$;

-- The desk says what it did about a rating (called the customer, spoke to the chauffeur). Once per rating.
create function public.admin_follow_up_rating(p_ride uuid, p_note text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  x public.ride_ratings;
  v_note text := btrim(coalesce(p_note, ''));
begin
  perform public.require_admin();
  select * into x from public.ride_ratings where ride_id = p_ride for update;
  if x.ride_id is null then raise exception 'This rating was not found.' using errcode = 'P0001'; end if;
  if x.followed_up_at is not null then return jsonb_build_object('already', true); end if;
  if char_length(v_note) < 3 then raise exception 'Say what was done.' using errcode = 'P0001'; end if;
  if char_length(v_note) > 500 then raise exception 'The note can be up to 500 characters.' using errcode = 'P0001'; end if;
  update public.ride_ratings set followed_up_at = now(), followed_up_by = auth.uid(), follow_up_note = v_note
  where ride_id = p_ride;
  perform public.audit('rating.follow_up', p_ride::text, jsonb_build_object('stars', x.stars, 'note', v_note));
  return jsonb_build_object('already', false);
end $$;

-- A closed account's comments go: they are the customer's words and may say who they are. The stars stay, so a
-- chauffeur's standing does not change.
create function public.ride_ratings_on_close() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.ride_ratings set comment = null where customer_id = new.id and comment is not null;
  return new;
end $$;
create trigger ride_ratings_on_close after update of closed_at on public.profiles
  for each row when (old.closed_at is null and new.closed_at is not null)
  execute function public.ride_ratings_on_close();

-- A copy of my data: the ratings a customer gave, and a chauffeur's own standing (the same as in their app).
alter function public.person_data(uuid) rename to person_data_before_ratings;
create function public.person_data(p_user uuid) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_set(
    d || jsonb_build_object('ratings_given', (
      select coalesce(jsonb_agg(jsonb_build_object('ride_id', x.ride_id, 'stars', x.stars, 'comment', x.comment,
          'rated_at', x.created_at) order by x.created_at, x.ride_id), '[]')
      from public.ride_ratings x where x.customer_id = p_user)),
    '{partner,ratings}', (
      select jsonb_build_object('count', count(*),
        'average', case when count(*) >= public.rating_floor() then round(avg(stars)::numeric, 1) end)
      from public.ride_ratings where chauffeur_id = p_user), true)
  from public.person_data_before_ratings(p_user) d
$$;

-- The desk's Health page also counts the low ratings nobody followed up, and the booked journeys of the coming week
-- with a car that has no chauffeur who accepted.
alter function public.admin_health() rename to admin_health_before_ratings;
create function public.admin_health() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  h jsonb;
begin
  h := public.admin_health_before_ratings() || jsonb_build_array(
    jsonb_build_object('key', 'ratings_waiting', 'kind', 'waiting', 'label',
      'Ratings of 3 stars or fewer that nobody has followed up',
      'count', (select count(*) from public.ride_ratings where stars <= 3 and followed_up_at is null)),
    jsonb_build_object('key', 'journeys_crew', 'kind', 'soon', 'label',
      'Booked journeys in the next 7 days with a car that has no chauffeur yet',
      'count', (select count(*) from public.journey_requests j where j.status = 'booked'
                 and j.starts_at between now() and now() + interval '7 days'
                 and (select count(*) from public.journey_drivers d where d.journey_id = j.id and d.status = 'accepted')
                     < j.vehicles)));
  -- Jobs first, then what is waiting, then what is coming due, as before.
  return (select jsonb_agg(x order by case x ->> 'kind' when 'job' then 0 when 'waiting' then 1 else 2 end, n)
          from jsonb_array_elements(h) with ordinality e(x, n));
end $$;

revoke all on function public.rating_floor(), public.rate_ride(uuid, int, text), public.ride_detail(uuid),
  public.ride_detail_before_ratings(uuid), public.my_rating_summary(), public.admin_ratings(boolean),
  public.admin_follow_up_rating(uuid, text), public.ride_ratings_on_close(), public.person_data(uuid),
  public.person_data_before_ratings(uuid), public.admin_health(), public.admin_health_before_ratings()
  from public, anon, authenticated;
grant execute on function public.rate_ride(uuid, int, text), public.ride_detail(uuid), public.my_rating_summary(),
  public.admin_ratings(boolean), public.admin_follow_up_rating(uuid, text), public.admin_health()
  to authenticated;
