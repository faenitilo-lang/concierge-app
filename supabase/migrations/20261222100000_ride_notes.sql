-- Phase 17: a note for the chauffeur. The customer adds it when booking (a flight number, the name for the sign, a
-- child seat) and may change it until the ride starts; the chauffeur offered the ride, the one driving it and the
-- desk read it. Closing the account clears it (it may say who someone is). The database decides; the apps only ask.

alter table public.rides add column chauffeur_note text check (char_length(chauffeur_note) between 1 and 300);

-- The note as the database keeps it: trimmed, null when blank. Refuses one that is too long.
create function public.clean_ride_note(p_note text) returns text
language plpgsql immutable set search_path = public, pg_temp as $$
declare
  v text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if char_length(v) > 300 then raise exception 'The note can be up to 300 characters.' using errcode = 'P0001'; end if;
  return v;
end $$;

-- p as before, plus note: for the chauffeur (optional). It is checked before anything is booked; a booking sent
-- again with the same key returns the ride already booked and leaves its note as it is.
alter function public.book_ride(jsonb, text, bigint) rename to book_ride_before_notes;
create function public.book_ride(p jsonb, p_idempotency_key text, p_expected_total_minor bigint) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_note text;
  res jsonb;
begin
  if p ? 'note' and jsonb_typeof(p -> 'note') not in ('string', 'null') then
    raise exception 'This booking could not be sent. Try again.' using errcode = 'P0001';
  end if;
  v_note := public.clean_ride_note(p ->> 'note');
  res := public.book_ride_before_notes(p, p_idempotency_key, p_expected_total_minor);
  if v_note is not null and not (res ->> 'already')::boolean then
    update public.rides set chauffeur_note = v_note where id = (res ->> 'ride_id')::uuid;
  end if;
  return res;
end $$;

-- The customer changes the note until the ride starts. Blank removes it; the same note twice is harmless.
create function public.set_ride_note(p_ride uuid, p_note text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r public.rides;
  v_note text := public.clean_ride_note(p_note);
begin
  select * into r from public.rides where id = p_ride and customer_id = auth.uid() for update;
  if r.id is null then raise exception 'This ride was not found.' using errcode = 'P0001'; end if;
  if r.status in ('in_progress', 'completed', 'cancelled', 'no_driver') then
    raise exception 'The note can be changed until the ride starts.' using errcode = 'P0001';
  end if;
  if r.chauffeur_note is not distinct from v_note then
    return jsonb_build_object('note', v_note, 'already', true);
  end if;
  update public.rides set chauffeur_note = v_note where id = r.id;
  perform public.log_ride(r.id, 'customer', r.status, r.status,
    case when v_note is null then 'Note for the chauffeur removed.' else 'Note for the chauffeur changed.' end);
  return jsonb_build_object('note', v_note, 'already', false);
end $$;

-- A ride's page carries the note for everyone who may see the ride.
alter function public.ride_detail(uuid) rename to ride_detail_before_notes;
create function public.ride_detail(p_ride uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  d jsonb := public.ride_detail_before_notes(p_ride);
begin
  return d || jsonb_build_object('chauffeur_note', (select chauffeur_note from public.rides where id = p_ride));
end $$;

-- A closed account's notes go: they may hold a name or a flight.
create function public.ride_notes_on_close() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.rides set chauffeur_note = null where customer_id = new.id and chauffeur_note is not null;
  return new;
end $$;
create trigger ride_notes_on_close after update of closed_at on public.profiles
  for each row when (old.closed_at is null and new.closed_at is not null)
  execute function public.ride_notes_on_close();

revoke all on function public.clean_ride_note(text), public.book_ride(jsonb, text, bigint),
  public.book_ride_before_notes(jsonb, text, bigint), public.set_ride_note(uuid, text), public.ride_detail(uuid),
  public.ride_detail_before_notes(uuid), public.ride_notes_on_close()
  from public, anon, authenticated;
grant execute on function public.book_ride(jsonb, text, bigint), public.set_ride_note(uuid, text),
  public.ride_detail(uuid) to authenticated;
