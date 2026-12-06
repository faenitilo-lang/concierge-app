-- CONCIERGE phase 7: the concierge chat, and BottlesUp events linked to rides.
--
-- A customer has one conversation. The AI concierge answers it (the `concierge-chat` edge function, which calls the
-- Claude API) until the customer asks for a person, or the concierge hands over, or the desk replies; then a person
-- at the desk answers until the desk hands it back. The concierge PREPARES bookings: a reply can carry one
-- suggestion (a ride, a ride to an event, a bespoke journey, places to stay, a hotel or a flight), which the app opens
-- as a filled-in screen; the customer checks it and books there, through the same functions as always. Nothing in
-- this file lets the concierge book, cancel or pay for anything, or read anyone else's conversation.
--
-- Events: BottlesUp events the desk types in here (title, venue, address, times, a link). A customer links one of
-- their rides to an event; when the desk changes the event's time or address, or takes it down, the linked rides
-- that are still to come are flagged for the customer to review. A ride is never changed by an event.
--
-- Stand-ins, clearly labelled:
--   * nothing reads BottlesUp's own systems: events are copied in by the desk;
--   * the AI concierge needs the edge function deployed with an Anthropic API key (a secret of the function, never
--     in an app); without it, customers can still ask for a person and the desk answers.

-- ---------------------------------------------------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------------------------------------------------

alter table public.app_settings
  add column chat_customer_per_hour int not null default 30 check (chat_customer_per_hour between 1 and 500),
  add column chat_ai_per_day int not null default 60 check (chat_ai_per_day between 0 and 1000);

-- ---------------------------------------------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------------------------------------------

create table public.events (
  id uuid primary key default gen_random_uuid(),
  source text not null default 'bottlesup' check (source = 'bottlesup'),
  title text not null check (char_length(title) between 3 and 120),
  venue text not null check (char_length(venue) between 2 and 120),
  place jsonb not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  url text check (url ~ '^https://[^[:space:]]{3,}$' and length(url) <= 308),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at > starts_at)
);

-- A ride for an event. What the event was when the customer linked it (or last reviewed it) is kept, so a change
-- can be shown as a change.
create table public.event_rides (
  ride_id uuid primary key references public.rides (id) on delete cascade,
  event_id uuid not null references public.events (id) on delete restrict,
  customer_id uuid not null references public.profiles (id) on delete cascade,
  seen_starts_at timestamptz not null,
  seen_address text not null,
  needs_review boolean not null default false,
  linked_at timestamptz not null default now()
);
create index event_rides_event on public.event_rides (event_id);

-- ---------------------------------------------------------------------------------------------------------------
-- The conversation
-- ---------------------------------------------------------------------------------------------------------------

create table public.chat_threads (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null unique references public.profiles (id) on delete cascade,
  -- A person at the desk answers, not the concierge.
  with_desk boolean not null default false,
  -- Since when the customer has been waiting for the desk (null: nobody is waiting).
  waiting_since timestamptz,
  last_message_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table public.chat_messages (
  id uuid primary key default gen_random_uuid(),
  seq bigint generated always as identity unique,
  thread_id uuid not null references public.chat_threads (id) on delete cascade,
  sender text not null check (sender in ('customer', 'concierge', 'desk', 'system')),
  author_id uuid references public.profiles (id) on delete set null,
  body text not null check (char_length(body) between 1 and 4000),
  suggestion jsonb,
  client_key text check (char_length(client_key) between 8 and 80),
  reply_to uuid references public.chat_messages (id) on delete set null,
  created_at timestamptz not null default now(),
  unique (thread_id, client_key),
  unique (reply_to),
  check (suggestion is null or sender = 'concierge'),
  check (sender <> 'customer' or client_key is not null),
  check (reply_to is null or sender = 'concierge')
);
create index chat_messages_thread on public.chat_messages (thread_id, seq);

alter table public.events enable row level security;
alter table public.event_rides enable row level security;
alter table public.chat_threads enable row level security;
alter table public.chat_messages enable row level security;
create policy events_read on public.events for select using (active or public.is_admin());
create policy event_rides_own on public.event_rides for select using (customer_id = auth.uid() or public.is_admin());
create policy chat_threads_own on public.chat_threads for select using (customer_id = auth.uid() or public.is_admin());
create policy chat_messages_own on public.chat_messages for select using (public.is_admin() or exists (
  select 1 from public.chat_threads t where t.id = thread_id and t.customer_id = auth.uid()));

-- ---------------------------------------------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------------------------------------------

create function public.event_json(e public.events, p_admin boolean default false) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', e.id, 'source', e.source, 'title', e.title, 'venue', e.venue, 'place', e.place,
    'starts_at', e.starts_at, 'ends_at', e.ends_at, 'url', e.url, 'active', e.active)
    || case when p_admin then jsonb_build_object('linked_rides',
         (select count(*) from public.event_rides x join public.rides r on r.id = x.ride_id
           where x.event_id = e.id and r.status not in ('completed', 'cancelled', 'no_driver'))) else '{}' end
$$;

-- A ride that has not finished one way or another.
create function public.ride_still_to_come(s public.ride_status) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select s not in ('completed', 'cancelled', 'no_driver')
$$;

create function public.chat_message_json(m public.chat_messages) returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object('id', m.id, 'seq', m.seq, 'sender', m.sender, 'body', m.body,
    'suggestion', m.suggestion, 'created_at', m.created_at,
    'author', case when m.sender = 'desk' then
      (select split_part(coalesce(full_name, ''), ' ', 1) from public.profiles where id = m.author_id) end)
$$;

-- The caller's thread, made on first use.
create function public.my_thread() returns public.chat_threads
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  t public.chat_threads;
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  insert into public.chat_threads (customer_id) values (me) on conflict (customer_id) do nothing;
  select * into t from public.chat_threads where customer_id = me;
  return t;
end $$;

-- Hands a conversation to the desk with a line saying why. Nothing happens if the desk already has it.
create function public.chat_to_desk(p_thread uuid, p_why text) returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  t public.chat_threads;
begin
  select * into t from public.chat_threads where id = p_thread for update;
  if t.id is null or t.with_desk then return false; end if;
  update public.chat_threads set with_desk = true, waiting_since = coalesce(waiting_since, now()),
    last_message_at = now() where id = t.id;
  insert into public.chat_messages (thread_id, sender, body) values (t.id, 'system', case p_why
    when 'customer' then 'You asked for a person. Someone at the desk answers here.'
    when 'limit' then 'The concierge has answered a lot today, so a person at the desk answers here.'
    when 'error' then 'The concierge could not answer just now, so a person at the desk answers here.'
    else 'A person at the desk answers here.' end);
  return true;
end $$;

-- What a concierge suggestion may carry, cleaned; null when it is not something the app can open.
--   ride:     {kind, pickup?, dropoff?, pickup_at?, category?, passengers?, event_id?}
--   journey:  {kind}                       (the bespoke quote form)
--   stays:    {kind, listing_kind?}        (places to stay)
--   travel:   {kind, travel_kind}          (a hotel or a flight request)
create function public.clean_suggestion(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  s public.app_settings;
  v jsonb;
  v_at timestamptz;
  v_n int;
  e public.events;
begin
  if p is null or jsonb_typeof(p) <> 'object' then return null; end if;
  select * into s from public.app_settings;
  case p ->> 'kind'
    when 'ride' then
      v := jsonb_build_object('kind', 'ride');
      if p ? 'pickup' then
        if public.clean_place(p -> 'pickup') is null then return null; end if;
        v := v || jsonb_build_object('pickup', public.clean_place(p -> 'pickup'));
      end if;
      if p ? 'dropoff' then
        if public.clean_place(p -> 'dropoff') is null then return null; end if;
        v := v || jsonb_build_object('dropoff', public.clean_place(p -> 'dropoff'));
      end if;
      if p ? 'pickup_at' then
        begin
          v_at := (p ->> 'pickup_at')::timestamptz;
        exception when others then return null;
        end;
        if v_at is null or v_at <= now() or v_at > now() + make_interval(days => s.reserve_max_days) then
          return null;
        end if;
        v := v || jsonb_build_object('pickup_at', v_at);
      end if;
      if p ? 'category' then
        if not exists (select 1 from public.rates where category = p ->> 'category') then return null; end if;
        v := v || jsonb_build_object('category', p ->> 'category');
      end if;
      if p ? 'passengers' then
        v_n := public.int_or_null(p -> 'passengers');
        if v_n is null or v_n not between 1 and 60 then return null; end if;
        v := v || jsonb_build_object('passengers', v_n);
      end if;
      if p ? 'event_id' then
        begin
          select * into e from public.events where id = (p ->> 'event_id')::uuid;
        exception when others then return null;
        end;
        if e.id is null or not e.active or e.ends_at <= now() then return null; end if;
        v := v || jsonb_build_object('event_id', e.id);
      end if;
      return v;
    when 'journey' then return jsonb_build_object('kind', 'journey');
    when 'stays' then
      if p ? 'listing_kind' then
        if p ->> 'listing_kind' not in ('villa', 'residence', 'yacht') then return null; end if;
        return jsonb_build_object('kind', 'stays', 'listing_kind', p ->> 'listing_kind');
      end if;
      return jsonb_build_object('kind', 'stays');
    when 'travel' then
      if p ->> 'travel_kind' not in ('hotel', 'flight') then return null; end if;
      return jsonb_build_object('kind', 'travel', 'travel_kind', p ->> 'travel_kind');
    else return null;
  end case;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Events: customers
-- ---------------------------------------------------------------------------------------------------------------

-- Events still to come (or on now), up to 90 days ahead, soonest first.
create function public.upcoming_events() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(public.event_json(e) order by e.starts_at, e.id), '[]')
  from (select * from public.events where active and ends_at > now() and starts_at < now() + interval '90 days'
        order by starts_at limit 100) e
$$;

-- Links one of the caller's rides to an event (replacing any other event it was linked to).
create function public.link_ride_event(p_ride uuid, p_event uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  r public.rides;
  e public.events;
begin
  select * into r from public.rides where id = p_ride and customer_id = me;
  if r.id is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  if not public.ride_still_to_come(r.status) then
    raise exception 'This ride has ended.' using errcode = 'P0001';
  end if;
  select * into e from public.events where id = p_event;
  if e.id is null or not e.active or e.ends_at <= now() then
    raise exception 'This event is not available any more.' using errcode = 'P0001';
  end if;
  if r.pickup_at not between e.starts_at - interval '12 hours' and e.ends_at + interval '12 hours' then
    raise exception 'This ride is not around the time of the event.' using errcode = 'P0001';
  end if;
  insert into public.event_rides (ride_id, event_id, customer_id, seen_starts_at, seen_address)
  values (r.id, e.id, me, e.starts_at, e.place ->> 'address')
  on conflict (ride_id) do update set event_id = excluded.event_id, seen_starts_at = excluded.seen_starts_at,
    seen_address = excluded.seen_address, needs_review = false, linked_at = now();
end $$;

create function public.unlink_ride_event(p_ride uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not exists (select 1 from public.rides where id = p_ride and customer_id = auth.uid()) then
    raise exception 'This ride was not found.' using errcode = 'P0001';
  end if;
  delete from public.event_rides where ride_id = p_ride;
end $$;

-- The event a ride is for (null when none), and what changed since the customer last looked.
create function public.ride_event(p_ride uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  x public.event_rides;
  e public.events;
begin
  if not exists (select 1 from public.rides where id = p_ride and (customer_id = auth.uid() or public.is_admin())) then
    raise exception 'This ride was not found.' using errcode = 'P0001';
  end if;
  select * into x from public.event_rides where ride_id = p_ride;
  if x.ride_id is null then return null; end if;
  select * into e from public.events where id = x.event_id;
  return jsonb_build_object('event', public.event_json(e), 'needs_review', x.needs_review,
    'was_starts_at', case when x.seen_starts_at <> e.starts_at then x.seen_starts_at end,
    'was_address', case when x.seen_address <> e.place ->> 'address' then x.seen_address end,
    'taken_down', not e.active);
end $$;

-- The customer has seen the change and keeps the ride as it is.
create function public.keep_ride_for_event(p_ride uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  x public.event_rides;
  e public.events;
begin
  select * into x from public.event_rides where ride_id = p_ride and customer_id = auth.uid() for update;
  if x.ride_id is null then raise exception 'This ride is not linked to an event.' using errcode = 'P0001'; end if;
  select * into e from public.events where id = x.event_id;
  update public.event_rides set needs_review = false, seen_starts_at = e.starts_at,
    seen_address = e.place ->> 'address' where ride_id = x.ride_id;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Events: the desk
-- ---------------------------------------------------------------------------------------------------------------

create function public.admin_events() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(public.event_json(e, true) order by e.starts_at desc, e.id), '[]')
    from (select * from public.events order by starts_at desc limit 300) e);
end $$;

-- Adds or changes an event: {id?, title, venue, place, starts_at, ends_at, url?, active?}. A change of time or
-- address, or taking it down, flags the linked rides still to come for their customers to review. Returns how many
-- of them need a review.
create function public.admin_save_event(p jsonb) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  k text;
  e public.events;
  v_id uuid;
  v_title text := trim(coalesce(p ->> 'title', ''));
  v_venue text := trim(coalesce(p ->> 'venue', ''));
  v_place jsonb := public.clean_place(p -> 'place');
  v_start timestamptz;
  v_end timestamptz;
  v_url text := nullif(trim(coalesce(p ->> 'url', '')), '');
  v_active boolean := coalesce((p ->> 'active')::boolean, true);
  v_flagged int := 0;
begin
  perform public.require_admin();
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Fill in the event.' using errcode = 'P0001'; end if;
  for k in select jsonb_object_keys(p) loop
    if k not in ('id', 'title', 'venue', 'place', 'starts_at', 'ends_at', 'url', 'active') then
      raise exception 'Unknown field: %.', k using errcode = 'P0001';
    end if;
  end loop;
  if char_length(v_title) not between 3 and 120 then
    raise exception 'Give the event a title (3 to 120 characters).' using errcode = 'P0001';
  end if;
  if char_length(v_venue) not between 2 and 120 then
    raise exception 'Name the venue (2 to 120 characters).' using errcode = 'P0001';
  end if;
  if v_place is null then raise exception 'Choose where the event is.' using errcode = 'P0001'; end if;
  begin
    v_start := (p ->> 'starts_at')::timestamptz;
    v_end := (p ->> 'ends_at')::timestamptz;
  exception when others then
    raise exception 'Set when it starts and ends.' using errcode = 'P0001';
  end;
  if v_start is null or v_end is null then raise exception 'Set when it starts and ends.' using errcode = 'P0001'; end if;
  if v_end <= v_start or v_end > v_start + interval '3 days' then
    raise exception 'It ends after it starts, within 3 days.' using errcode = 'P0001';
  end if;
  if v_url is not null and (v_url !~ '^https://[^[:space:]]{3,}$' or length(v_url) > 308) then
    raise exception 'The link starts with https:// (or leave it empty).' using errcode = 'P0001';
  end if;

  if p ? 'id' then
    v_id := (p ->> 'id')::uuid;
    select * into e from public.events where id = v_id for update;
    if e.id is null then raise exception 'That event was not found.' using errcode = 'P0001'; end if;
    update public.events set title = v_title, venue = v_venue, place = v_place, starts_at = v_start,
      ends_at = v_end, url = v_url, active = v_active, updated_at = now() where id = e.id;
    -- Each linked ride still to come needs a review exactly when the event is no longer what its customer saw (so
    -- moving an event back clears the flag). Rides that have ended are left alone.
    with u as (
      update public.event_rides x
      set needs_review = (x.seen_starts_at <> v_start or x.seen_address <> v_place ->> 'address' or not v_active)
      from public.rides r
      where x.event_id = e.id and r.id = x.ride_id and public.ride_still_to_come(r.status)
      returning x.needs_review)
    select count(*) filter (where needs_review) into v_flagged from u;
    perform public.audit('event.change', e.id::text, jsonb_build_object('flagged', v_flagged));
  else
    if v_end <= now() then raise exception 'This event has already ended.' using errcode = 'P0001'; end if;
    insert into public.events (title, venue, place, starts_at, ends_at, url, active)
    values (v_title, v_venue, v_place, v_start, v_end, v_url, v_active) returning id into v_id;
    perform public.audit('event.add', v_id::text, '{}');
  end if;
  return jsonb_build_object('id', v_id, 'flagged', v_flagged);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- The conversation: customers
-- ---------------------------------------------------------------------------------------------------------------

-- The caller's conversation: the newest 50 messages (or the 50 before p_before), oldest first.
create function public.my_chat(p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  t public.chat_threads := public.my_thread();
  v jsonb;
begin
  select coalesce(jsonb_agg(public.chat_message_json(m) order by m.seq), '[]') into v
  from (select * from public.chat_messages where thread_id = t.id and (p_before is null or seq < p_before)
        order by seq desc limit 50) m;
  return jsonb_build_object('with_desk', t.with_desk, 'messages', v,
    'more', exists (select 1 from public.chat_messages where thread_id = t.id
                    and seq < coalesce((select min((x ->> 'seq')::bigint) from jsonb_array_elements(v) x), 0)));
end $$;

-- Sends a message. The key is kept across retries: the same key twice is one message.
create function public.send_chat(p_body text, p_key text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  t public.chat_threads := public.my_thread();
  s public.app_settings;
  v_body text := trim(coalesce(p_body, ''));
  m public.chat_messages;
begin
  if char_length(coalesce(p_key, '')) not between 8 and 80 then
    raise exception 'Something went wrong. Try again.' using errcode = 'P0001';
  end if;
  select * into m from public.chat_messages where thread_id = t.id and client_key = p_key;
  if m.id is not null then
    return jsonb_build_object('message', public.chat_message_json(m), 'with_desk', t.with_desk, 'already', true);
  end if;
  if char_length(v_body) not between 1 and 2000 then
    raise exception 'Write a message (up to 2,000 characters).' using errcode = 'P0001';
  end if;
  select * into s from public.app_settings;
  if (select count(*) from public.chat_messages where thread_id = t.id and sender = 'customer'
        and created_at > now() - interval '1 hour') >= s.chat_customer_per_hour then
    raise exception 'You have sent a lot of messages. Wait a few minutes, or call the desk.' using errcode = 'P0001';
  end if;
  insert into public.chat_messages (thread_id, sender, author_id, body, client_key)
  values (t.id, 'customer', t.customer_id, v_body, p_key) returning * into m;
  update public.chat_threads set last_message_at = now(),
    waiting_since = case when with_desk then coalesce(waiting_since, now()) end where id = t.id;
  return jsonb_build_object('message', public.chat_message_json(m), 'with_desk', t.with_desk, 'already', false);
end $$;

-- Asks for a person at the desk. Asking again changes nothing.
create function public.ask_for_person() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  t public.chat_threads := public.my_thread();
begin
  perform public.chat_to_desk(t.id, 'customer');
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- The conversation: the AI concierge (the edge function, with the service role only)
-- ---------------------------------------------------------------------------------------------------------------

-- What the concierge may know to answer this customer: their conversation (the newest 30 messages), the message to
-- answer (the newest line, if it is the customer's), their first name, their rides still to come
-- (the next 10) and the events. `can_answer` is false when the desk has it or today's limit is reached.
create function public.chat_context(p_customer uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  t public.chat_threads;
  s public.app_settings;
  v_last public.chat_messages;
  v_used int;
begin
  select * into t from public.chat_threads where customer_id = p_customer;
  if t.id is null then return jsonb_build_object('thread_id', null, 'can_answer', false); end if;
  select * into s from public.app_settings;
  -- A system line (the desk handing back) closes what came before it: those messages were for the desk.
  select * into v_last from public.chat_messages where thread_id = t.id order by seq desc limit 1;
  select count(*) into v_used from public.chat_messages
    where thread_id = t.id and sender = 'concierge'
      and (created_at at time zone 'America/Toronto')::date = public.toronto_today();
  return jsonb_build_object(
    'thread_id', t.id,
    'with_desk', t.with_desk,
    'answered_today', v_used,
    'limit_reached', v_used >= s.chat_ai_per_day,
    'can_answer', not t.with_desk and v_used < s.chat_ai_per_day and coalesce(v_last.sender = 'customer', false),
    'reply_to', case when v_last.sender = 'customer' then v_last.id end,
    'first_name', (select nullif(split_part(coalesce(full_name, ''), ' ', 1), '') from public.profiles
                   where id = p_customer),
    'messages', (select coalesce(jsonb_agg(jsonb_build_object('sender', m.sender, 'body', m.body,
                   'created_at', m.created_at) order by m.seq), '[]')
                 from (select * from public.chat_messages where thread_id = t.id order by seq desc limit 30) m),
    'rides', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'status', r.status, 'category', r.category,
                'kind', r.kind, 'pickup', r.pickup ->> 'label', 'dropoff', r.dropoff ->> 'label',
                'pickup_at', r.pickup_at, 'hours', r.hours) order by r.pickup_at), '[]')
              from (select * from public.rides where customer_id = p_customer
                      and public.ride_still_to_come(status) order by pickup_at limit 10) r),
    'events', public.upcoming_events());
end $$;

-- The concierge's answer to one customer message. Answering the same message twice keeps the first answer. A
-- suggestion that cannot be opened is dropped (the answer stays).
create function public.chat_ai_reply(p_reply_to uuid, p_body text, p_suggestion jsonb default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  q public.chat_messages;
  t public.chat_threads;
  s public.app_settings;
  m public.chat_messages;
  v_body text := trim(coalesce(p_body, ''));
begin
  select * into q from public.chat_messages where id = p_reply_to;
  if q.id is null or q.sender <> 'customer' then
    raise exception 'That message was not found.' using errcode = 'P0001';
  end if;
  select * into m from public.chat_messages where reply_to = q.id;
  if m.id is not null then return jsonb_build_object('id', m.id, 'already', true); end if;
  select * into t from public.chat_threads where id = q.thread_id for update;
  if t.with_desk then raise exception 'The desk is answering this conversation.' using errcode = 'P0001'; end if;
  select * into s from public.app_settings;
  if (select count(*) from public.chat_messages where thread_id = t.id and sender = 'concierge'
        and (created_at at time zone 'America/Toronto')::date = public.toronto_today()) >= s.chat_ai_per_day then
    raise exception 'The concierge has answered enough today.' using errcode = 'P0001';
  end if;
  if char_length(v_body) not between 1 and 4000 then
    raise exception 'The answer is empty or too long.' using errcode = 'P0001';
  end if;
  insert into public.chat_messages (thread_id, sender, body, suggestion, reply_to)
  values (t.id, 'concierge', v_body, public.clean_suggestion(p_suggestion), q.id) returning * into m;
  update public.chat_threads set last_message_at = now() where id = t.id;
  return jsonb_build_object('id', m.id, 'already', false, 'suggestion', m.suggestion);
end $$;

-- The concierge hands the conversation to the desk: 'limit', 'error' or 'person'.
create function public.chat_ai_handover(p_customer uuid, p_why text) returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  t public.chat_threads;
begin
  if p_why not in ('limit', 'error', 'person') then
    raise exception 'Unknown reason.' using errcode = 'P0001';
  end if;
  select * into t from public.chat_threads where customer_id = p_customer;
  if t.id is null then return false; end if;
  return public.chat_to_desk(t.id, p_why);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- The conversation: the desk
-- ---------------------------------------------------------------------------------------------------------------

-- Conversations: those waiting for a person (longest wait first), or the latest 200.
create function public.admin_chats(p_waiting_only boolean default true) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'id', t.id, 'with_desk', t.with_desk, 'waiting_since', t.waiting_since, 'last_message_at', t.last_message_at,
      'customer_name', (select full_name from public.profiles where id = t.customer_id),
      'customer_email', (select email from auth.users where id = t.customer_id),
      'last', (select public.chat_message_json(m) from public.chat_messages m where m.thread_id = t.id
               order by m.seq desc limit 1))
      order by case when p_waiting_only then t.waiting_since end, t.last_message_at desc), '[]')
    from (select * from public.chat_threads
          where not p_waiting_only or (with_desk and waiting_since is not null)
          order by case when p_waiting_only then waiting_since end, last_message_at desc limit 200) t);
end $$;

-- One conversation: the newest 200 messages, oldest first.
create function public.admin_chat(p_thread uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  t public.chat_threads;
begin
  perform public.require_admin();
  select * into t from public.chat_threads where id = p_thread;
  if t.id is null then raise exception 'That conversation was not found.' using errcode = 'P0001'; end if;
  return jsonb_build_object('id', t.id, 'with_desk', t.with_desk, 'waiting_since', t.waiting_since,
    'customer_name', (select full_name from public.profiles where id = t.customer_id),
    'customer_email', (select email from auth.users where id = t.customer_id),
    'messages', (select coalesce(jsonb_agg(public.chat_message_json(m) order by m.seq), '[]')
                 from (select * from public.chat_messages where thread_id = t.id order by seq desc limit 200) m));
end $$;

-- The desk replies: it now has the conversation, and nobody is waiting. The key is kept across retries.
create function public.admin_chat_reply(p_thread uuid, p_body text, p_key text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  t public.chat_threads;
  m public.chat_messages;
  v_body text := trim(coalesce(p_body, ''));
begin
  perform public.require_admin();
  select * into t from public.chat_threads where id = p_thread for update;
  if t.id is null then raise exception 'That conversation was not found.' using errcode = 'P0001'; end if;
  if char_length(coalesce(p_key, '')) not between 8 and 80 then
    raise exception 'Something went wrong. Try again.' using errcode = 'P0001';
  end if;
  select * into m from public.chat_messages where thread_id = t.id and client_key = p_key;
  if m.id is not null then return jsonb_build_object('id', m.id, 'already', true); end if;
  if char_length(v_body) not between 1 and 4000 then
    raise exception 'Write a reply (up to 4,000 characters).' using errcode = 'P0001';
  end if;
  insert into public.chat_messages (thread_id, sender, author_id, body, client_key)
  values (t.id, 'desk', auth.uid(), v_body, p_key) returning * into m;
  update public.chat_threads set with_desk = true, waiting_since = null, last_message_at = now() where id = t.id;
  return jsonb_build_object('id', m.id, 'already', false);
end $$;

-- The desk hands the conversation back to the concierge.
create function public.admin_release_chat(p_thread uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  t public.chat_threads;
begin
  perform public.require_admin();
  select * into t from public.chat_threads where id = p_thread for update;
  if t.id is null then raise exception 'That conversation was not found.' using errcode = 'P0001'; end if;
  if not t.with_desk then return; end if;
  update public.chat_threads set with_desk = false, waiting_since = null, last_message_at = now() where id = t.id;
  insert into public.chat_messages (thread_id, sender, body)
  values (t.id, 'system', 'The concierge answers here again. Ask for a person any time.');
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- What the apps may call. New functions start closed; then the API ones are opened.
-- ---------------------------------------------------------------------------------------------------------------

revoke execute on function public.event_json(public.events, boolean), public.ride_still_to_come(public.ride_status),
  public.chat_message_json(public.chat_messages), public.my_thread(), public.chat_to_desk(uuid, text),
  public.clean_suggestion(jsonb), public.upcoming_events(), public.link_ride_event(uuid, uuid),
  public.unlink_ride_event(uuid), public.ride_event(uuid), public.keep_ride_for_event(uuid), public.admin_events(),
  public.admin_save_event(jsonb), public.my_chat(bigint), public.send_chat(text, text), public.ask_for_person(),
  public.chat_context(uuid), public.chat_ai_reply(uuid, text, jsonb), public.chat_ai_handover(uuid, text),
  public.admin_chats(boolean), public.admin_chat(uuid), public.admin_chat_reply(uuid, text, text),
  public.admin_release_chat(uuid)
  from public, anon, authenticated;

grant execute on function
  public.upcoming_events(), public.link_ride_event(uuid, uuid), public.unlink_ride_event(uuid), public.ride_event(uuid),
  public.keep_ride_for_event(uuid), public.admin_events(), public.admin_save_event(jsonb), public.my_chat(bigint),
  public.send_chat(text, text), public.ask_for_person(), public.admin_chats(boolean), public.admin_chat(uuid),
  public.admin_chat_reply(uuid, text, text), public.admin_release_chat(uuid)
  to authenticated;
grant execute on function public.chat_context(uuid), public.chat_ai_reply(uuid, text, jsonb),
  public.chat_ai_handover(uuid, text)
  to service_role;
