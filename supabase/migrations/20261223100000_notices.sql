-- Phase 18: notices. What happens to a ride or a lost property report is written here for the person it concerns
-- (the customer, the chauffeur), and each app shows them in an inbox with what is unread. Real push notifications,
-- once connected, send from this same table. Notices are kept 90 days; closing the account removes them. The
-- database decides who is told what; the apps only show it.

create table public.notices (
  id bigint generated always as identity primary key,
  person_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null check (kind in ('ride', 'lost')),
  title text not null check (char_length(title) between 1 and 120),
  body text not null default '' check (char_length(body) <= 400),
  ride_id uuid references public.rides (id) on delete cascade,
  lost_id uuid references public.lost_items (id) on delete cascade,
  at timestamptz not null default now(),
  read_at timestamptz
);
create index notices_person on public.notices (person_id, id desc);
alter table public.notices enable row level security;
revoke all on table public.notices from public, anon, authenticated;

-- How long a notice is kept.
create function public.notices_days() returns int language sql immutable as $$ select 90 $$;

-- A ride in one line: where from and to, and when (Toronto time).
create function public.notice_ride_line(r public.rides) returns text
language sql stable set search_path = public, pg_temp as $$
  select coalesce(r.pickup ->> 'label', 'Pickup')
    || case when r.kind = 'hourly' then ', by the hour' else ' → ' || coalesce(r.dropoff ->> 'label', 'Destination') end
    || ' · ' || to_char(r.pickup_at at time zone 'America/Toronto', 'Dy Mon FMDD, FMHH12:MI AM')
$$;

-- Writes a notice for someone (nobody, or a closed account, is not told). Their notices older than 90 days go.
create function public.notify(p_person uuid, p_kind text, p_title text, p_body text, p_ride uuid, p_lost uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not exists (select 1 from public.profiles where id = p_person and closed_at is null) then
    return;
  end if;
  delete from public.notices where person_id = p_person and at < now() - make_interval(days => public.notices_days());
  insert into public.notices (person_id, kind, title, body, ride_id, lost_id)
  values (p_person, p_kind, left(p_title, 120), left(coalesce(p_body, ''), 400), p_ride, p_lost);
end $$;

-- A ride's step, told to whom it concerns. The customer: confirmed, on the way, arrived, finished, no chauffeur,
-- cancelled by someone else, the chauffeur gave it back. The chauffeur: the ride they have was cancelled by someone
-- else, or the guest changed the note.
create function public.notices_on_ride_event() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
  v_line text;
  v_name text;
begin
  select * into r from public.rides where id = new.ride_id;
  v_line := public.notice_ride_line(r);
  if new.from_status is distinct from new.to_status then
    case new.to_status
      when 'accepted' then
        select display_name into v_name from public.chauffeurs where id = r.chauffeur_id;
        perform public.notify(r.customer_id, 'ride', coalesce(v_name, 'Your chauffeur') || ' is confirmed', v_line, r.id, null);
      when 'en_route' then
        perform public.notify(r.customer_id, 'ride', 'Your chauffeur is on the way', v_line, r.id, null);
      when 'arrived' then
        perform public.notify(r.customer_id, 'ride', 'Your chauffeur has arrived', v_line, r.id, null);
      when 'completed' then
        perform public.notify(r.customer_id, 'ride', 'Thank you for riding with CONCIERGE',
          v_line || '. You can rate the ride on its page.', r.id, null);
      when 'no_driver' then
        perform public.notify(r.customer_id, 'ride', 'No chauffeur was free',
          'Nothing was charged. ' || v_line, r.id, null);
      when 'cancelled' then
        if new.actor_role <> 'customer' then
          perform public.notify(r.customer_id, 'ride', 'Your ride was cancelled', new.note || ' ' || v_line, r.id, null);
        end if;
        -- Only the customer or the desk cancels (a chauffeur gives a ride back instead).
        perform public.notify(r.chauffeur_id, 'ride', 'A ride of yours was cancelled', v_line, r.id, null);
      when 'searching' then
        if new.from_status in ('accepted', 'en_route', 'arrived') then
          perform public.notify(r.customer_id, 'ride', 'Your chauffeur can no longer make it',
            'We are finding you another chauffeur. ' || v_line, r.id, null);
        end if;
      else null;
    end case;
  elsif new.note in ('Note for the chauffeur changed.', 'Note for the chauffeur removed.') then
    perform public.notify(r.chauffeur_id, 'ride',
      case when r.chauffeur_note is null then 'The guest removed their note' else 'The guest changed their note' end,
      coalesce(r.chauffeur_note, v_line), r.id, null);
  end if;
  return new;
end $$;
create trigger notices_on_ride_event after insert on public.ride_events
  for each row execute function public.notices_on_ride_event();

-- Lost property: the chauffeur who drove is told of a report; the customer of the chauffeur's answer (again if they
-- change it) and of the desk closing it. Rewriting a row unchanged tells nobody.
create function public.notices_on_lost() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
begin
  select * into r from public.rides where id = new.ride_id;
  if tg_op = 'INSERT' then
    perform public.notify(new.chauffeur_id, 'lost', 'A guest left something in your car',
      new.description || ' · ' || public.notice_ride_line(r), new.ride_id, new.id);
    return new;
  end if;
  if new.status in ('found', 'not_found')
      and (old.status, old.chauffeur_note) is distinct from (new.status, new.chauffeur_note) then
    perform public.notify(new.customer_id, 'lost',
      case when new.status = 'found' then 'Your chauffeur found it' else 'Your chauffeur did not find it' end,
      coalesce(new.chauffeur_note, new.description), new.ride_id, new.id);
  end if;
  if old.closed_at is null and new.closed_at is not null then
    perform public.notify(new.customer_id, 'lost',
      case when new.status = 'returned' then 'Returned: ' else 'Report closed: ' end || new.description,
      coalesce(new.desk_note, ''), new.ride_id, new.id);
  end if;
  return new;
end $$;
create trigger notices_on_lost after insert or update of status, chauffeur_note, closed_at on public.lost_items
  for each row execute function public.notices_on_lost();

-- The signed-in person's notices of the last 90 days, newest first (up to 50), and how many are unread.
create function public.my_notices() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  v_since timestamptz := now() - make_interval(days => public.notices_days());
begin
  return jsonb_build_object(
    'unread', (select count(*) from public.notices where person_id = me and read_at is null and at >= v_since),
    'notices', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'title', n.title,
                  'body', n.body, 'ride_id', n.ride_id, 'lost_id', n.lost_id, 'at', n.at,
                  'read', n.read_at is not null) order by n.id desc), '[]')
                from (select * from public.notices where person_id = me and at >= v_since
                      order by id desc limit 50) n));
end $$;

-- Marks the signed-in person's notices read, up to the newest one they were shown (one arriving since stays unread).
create function public.read_notices(p_up_to bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  n int;
begin
  update public.notices set read_at = now()
  where person_id = auth.uid() and id <= p_up_to and read_at is null;
  get diagnostics n = row_count;
  return jsonb_build_object('marked', n);
end $$;

-- A closed account's notices go.
create function public.notices_on_close() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  delete from public.notices where person_id = new.id;
  return new;
end $$;
create trigger notices_on_close after update of closed_at on public.profiles
  for each row when (old.closed_at is null and new.closed_at is not null)
  execute function public.notices_on_close();

revoke all on function public.notices_days(), public.notice_ride_line(public.rides),
  public.notify(uuid, text, text, text, uuid, uuid), public.notices_on_ride_event(), public.notices_on_lost(),
  public.my_notices(), public.read_notices(bigint), public.notices_on_close()
  from public, anon, authenticated;
grant execute on function public.my_notices(), public.read_notices(bigint) to authenticated;
