-- Phase 6: travel (hosts and their places, stays and charters, hotels and flights through the desk).
begin;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000f1', 'host@example.test', '{"full_name": "Morgan Vale"}');

create function t.docs(p uuid, p_types text[]) returns void language sql security definer as $$
  insert into public.partner_documents (owner_id, doc_type, file_path, expires_on, status)
  select p, d, p::text || '/' || gen_random_uuid()::text || '.pdf', current_date + 365, 'approved' from unnest(p_types) d
$$;
grant execute on function t.docs(uuid, text[]) to authenticated;

-- The element of a list with this id (lists made in one transaction share a creation time).
create function t.pick(p jsonb, p_id uuid) returns jsonb language sql as $$
  select x from jsonb_array_elements(p) x where (x ->> 'id')::uuid = p_id
$$;
grant execute on function t.pick(jsonb, uuid) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  host uuid := '00000000-0000-0000-0000-0000000000f1';
  today date := (now() at time zone 'America/Toronto')::date;
  app uuid;
  villa uuid;
  yacht uuid;
  place jsonb;
  boat jsonb;
  stay jsonb;
  charter jsonb;
  q jsonb;
  j jsonb;
  b1 uuid;
  b2 uuid;
  b3 uuid;
  b4 uuid;
  c1 uuid;
  c2 uuid;
  c3 uuid;
  blk uuid;
  flight uuid;
  hotel uuid;
  q1 uuid;
  q2 uuid;
  q3 uuid;
  q4 uuid;
  trip jsonb;
  quote jsonb;
  i int;
begin
  -- Applying as a host: the new kind is accepted; the yacht papers show among their documents.
  perform t.as_user(host);
  app := (public.apply_as_partner('{"kind": "host", "display_name": "Morgan Vale", "phone": "4165550110",
    "company_name": "Vale Villas"}') ->> 'id')::uuid;
  j := public.partner_status();
  perform t.eq(j -> 'application' ->> 'kind', 'host', 'applied as a host');
  perform t.eq((select string_agg(d ->> 'doc_type', ',') from jsonb_array_elements(j -> 'documents') d),
    'host_insurance,vessel_papers', 'their insurance, and the yacht papers');
  place := jsonb_build_object('kind', 'villa', 'title', 'Lakeside villa', 'description', 'Four bedrooms on the water.',
    'area', 'Muskoka, Ontario', 'address', '12 Shore Road, Port Carling', 'max_guests', 8, 'bedrooms', 4,
    'price_minor', 80000, 'fee_minor', 25000, 'min_units', 2, 'notice_hours', 48, 'free_cancel_days', 7,
    'late_cancel_percent', 50);
  perform t.fails(format('select public.save_listing(%L)', place),
    'Places are listed once your application as a host is approved.');

  -- The desk approves only with the host's insurance.
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_review_application(%L, %L)', app, 'approve'),
    'Not approved yet: Liability insurance for the place or the boat.');
  perform t.as_super();
  perform t.docs(host, array['host_insurance']);
  perform t.as_user(adm);
  perform public.admin_review_application(app, 'approve');
  perform t.eq((select role from public.profiles where id = host), 'provider', 'a provider now');

  -- Listing a place: each field checked in plain words.
  perform t.as_user(host);
  perform t.fails(format('select public.save_listing(%L)', place || '{"host_id": "x"}'), 'The field host_id cannot be sent here.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"kind": "castle"}'), 'Choose what kind of place this is.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"title": "ab"}'), 'Give the place a title (3 to 80 characters).');
  perform t.fails(format('select public.save_listing(%L)', place || jsonb_build_object('description', repeat('x', 1001))),
    'Keep the description to 1,000 characters.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"area": "M"}'),
    'Say where it is, as guests will see it (a town or a neighbourhood).');
  perform t.fails(format('select public.save_listing(%L)', place || '{"address": "12"}'),
    'Enter the address (or the marina and berth) guests are given once you accept.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"max_guests": 0}'), 'Guests: 1 to 50.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"max_guests": 51}'), 'Guests: 1 to 50.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"bedrooms": 31}'), 'Bedrooms (or cabins): 0 to 30.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"price_minor": 4999}'),
    'Set a price per night between $50 and $100,000.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"price_minor": 10000001}'),
    'Set a price per night between $50 and $100,000.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"price_minor": "80000"}'),
    'Set a price per night between $50 and $100,000.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"fee_minor": -1}'),
    'Set the cleaning fee between $0 and $10,000.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"fee_minor": 1000001}'),
    'Set the cleaning fee between $0 and $10,000.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"min_units": 31}'), 'The shortest stay: 1 to 30 nights.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"min_units": 0}'), 'The shortest stay: 1 to 30 nights.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"notice_hours": 1}'),
    'Set the notice you need: 2 hours to 30 days.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"notice_hours": 721}'),
    'Set the notice you need: 2 hours to 30 days.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"free_cancel_days": 61}'),
    'Free cancellation: 0 to 60 days before it starts.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"late_cancel_percent": 101}'),
    'What is kept after that: 0 to 100 percent.');
  perform t.fails(format('select public.save_listing(%L)', place || '{"active": "yes"}'),
    'Say whether the place is shown to guests.');
  villa := public.save_listing(place);

  -- A yacht needs its papers approved before it is shown, and charters are counted in hours.
  boat := jsonb_build_object('kind', 'yacht', 'title', 'Harbour cruiser', 'area', 'Toronto Harbour',
    'address', 'Marina Quay West, berth 12', 'max_guests', 12, 'bedrooms', 2, 'price_minor', 60000,
    'fee_minor', 15000, 'min_units', 3, 'notice_hours', 24, 'free_cancel_days', 2, 'late_cancel_percent', 100);
  perform t.fails(format('select public.save_listing(%L)', boat || '{"min_units": 13}'), 'The shortest charter: 1 to 12 hours.');
  perform t.fails(format('select public.save_listing(%L)', boat || '{"price_minor": 1}'),
    'Set a price per hour between $50 and $100,000.');
  perform t.fails(format('select public.save_listing(%L)', boat || '{"fee_minor": 1.5}'),
    'Set the crew and fuel fee between $0 and $10,000.');
  perform t.fails(format('select public.save_listing(%L)', boat),
    'This needs your Vessel licence and operator''s proficiency (for yachts) approved first. Upload it in Documents.');
  yacht := public.save_listing(boat || '{"active": false}');
  j := public.my_host_desk();
  perform t.eq((j ->> 'approved')::boolean, true, 'approved');
  perform t.eq(jsonb_array_length(j -> 'listings'), 2, 'two places');
  perform t.eq(t.pick(j -> 'listings', yacht) -> 'missing' ->> 0, 'Vessel licence and operator''s proficiency (for yachts)',
    'the yacht says what it needs');
  perform t.eq(t.pick(j -> 'listings', villa) ->> 'address', '12 Shore Road, Port Carling', 'the host sees the address');
  perform t.as_super();
  perform t.docs(host, array['vessel_papers']);
  perform t.as_user(host);
  perform public.save_listing(boat || jsonb_build_object('id', yacht));
  perform t.fails(format('select public.save_listing(%L)', boat || jsonb_build_object('id', gen_random_uuid())),
    'That place was not found.');

  -- Nobody else sees or changes them.
  perform t.as_user(other);
  perform t.eq((select count(*) from public.listings)::int, 0, 'others see no listings directly');
  perform t.fails(format('select public.save_listing(%L)', place || jsonb_build_object('id', villa)),
    'Places are listed once your application as a host is approved.');

  -- Guests browse: villas before yachts, no address, the host's company name.
  perform t.as_user(cust);
  j := public.browse_stays();
  perform t.eq((select string_agg(x ->> 'title', ',') from jsonb_array_elements(j) x), 'Lakeside villa,Harbour cruiser',
    'by kind');
  perform t.eq(j -> 0 ? 'address', false, 'the address is not shown');
  perform t.eq(j -> 0 ? 'hidden_note', false, 'desk notes are not shown');
  perform t.eq(j -> 0 ->> 'host_name', 'Vale Villas', 'the company');
  perform t.eq(j -> 0 ->> 'cancel_terms', 'Free to cancel until 7 days before it starts; after that 50% of the total is kept.',
    'the terms in words');
  perform t.eq(jsonb_array_length(public.browse_stays('yacht')), 1, 'one kind');
  perform t.as_user(host);
  perform t.eq(jsonb_array_length(public.browse_stays()), 0, 'a host is not shown their own places');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa,
    jsonb_build_object('check_in', today + 10, 'check_out', today + 13, 'guests', 2)), 'You cannot book your own place.');

  -- A price for chosen nights.
  perform t.as_user(cust);
  stay := jsonb_build_object('check_in', today + 10, 'check_out', today + 13, 'guests', 2, 'note', 'Arriving late.');
  q := public.quote_stay(villa, stay);
  perform t.eq((q ->> 'units')::int, 3, 'three nights');
  perform t.eq(q -> 'lines' -> 0 ->> 'label', '3 nights × CA$800.00', 'the nights');
  perform t.eq((q -> 'lines' -> 0 ->> 'amount_minor')::bigint, 240000::bigint, 'nights cost');
  perform t.eq(q -> 'lines' -> 1 ->> 'label', 'Cleaning', 'the fee');
  perform t.eq(q -> 'lines' -> 2 ->> 'label', 'HST 13%', 'the tax');
  perform t.eq((q ->> 'tax_minor')::bigint, 34450::bigint, 'tax rounded');
  perform t.eq((q ->> 'total_minor')::bigint, 299450::bigint, 'the total');
  perform t.eq((q ->> 'starts_at')::timestamptz, ((today + 10) + time '15:00')::timestamp at time zone 'America/Toronto',
    'check-in at 3 PM Toronto time');
  perform t.eq((q ->> 'ends_at')::timestamptz, ((today + 13) + time '11:00')::timestamp at time zone 'America/Toronto',
    'check-out by 11 AM');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || jsonb_build_object('check_out', today + 11)),
    'This place needs at least 2 nights.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || jsonb_build_object('check_out', today + 39)),
    'Stays are up to 28 nights. Ask the desk for longer.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || jsonb_build_object('check_out', today + 10)),
    'You leave after the day you arrive.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa,
    stay || jsonb_build_object('check_in', today + 1, 'check_out', today + 3)),
    'This needs at least 48 hours'' notice before it starts.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa,
    stay || jsonb_build_object('check_in', today + 400, 'check_out', today + 402)), 'You can book up to 365 days ahead.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || '{"check_in": "next friday"}'),
    'Choose the day you arrive and the day you leave.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || '{"check_in": "2026-02-30"}'),
    'Choose the day you arrive and the day you leave.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || '{"guests": 9}'), 'This place takes 1 to 8 guests.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || '{"guests": 0}'), 'This place takes 1 to 8 guests.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || jsonb_build_object('note', repeat('x', 501))),
    'Keep the note to 500 characters.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || '{"price_minor": 1}'),
    'The field price_minor cannot be sent here.');
  perform t.fails(format('select public.quote_stay(%L, %L)', gen_random_uuid(), stay), 'This place is not available any more.');

  -- A charter: a start time and hours.
  charter := jsonb_build_object('starts_at', (today + 5)::timestamp at time zone 'America/Toronto' + interval '14 hours',
    'hours', 4, 'guests', 6);
  q := public.quote_stay(yacht, charter);
  perform t.eq(q -> 'lines' -> 0 ->> 'label', '4 hours × CA$600.00', 'the hours');
  perform t.eq(q -> 'lines' -> 1 ->> 'label', 'Crew and fuel', 'the fee');
  perform t.eq((q ->> 'total_minor')::bigint, 288150::bigint, 'the total');
  perform t.eq(q ->> 'check_in', null, 'no nights');
  perform t.fails(format('select public.quote_stay(%L, %L)', yacht, charter || '{"hours": 2}'), 'Charters are 3 to 12 hours.');
  perform t.fails(format('select public.quote_stay(%L, %L)', yacht, charter || '{"hours": 13}'), 'Charters are 3 to 12 hours.');
  perform t.fails(format('select public.quote_stay(%L, %L)', yacht,
    charter || jsonb_build_object('starts_at', (charter ->> 'starts_at')::timestamptz + interval '15 minutes')),
    'Start on the hour or the half hour.');
  perform t.fails(format('select public.quote_stay(%L, %L)', yacht, charter || '{"starts_at": "soon"}'),
    'Choose when the charter starts.');
  perform t.fails(format('select public.quote_stay(%L, %L)', yacht, charter || jsonb_build_object('check_in', today + 5)),
    'A charter has a start time and hours, not nights.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, charter),
    'Choose the day you arrive and the day you leave.');

  -- Asking: with the total seen; the same key returns the first answer; the same dates twice are refused.
  perform t.fails(format('select public.request_stay(%L, %L, %L, 1)', villa, stay, 'stay-key-1'),
    'The price is now CA$2,994.50. Check it and try again.');
  perform t.fails(format('select public.request_stay(%L, %L, %L, 299450)', villa, stay, 'short'),
    'Something went wrong. Try again.');
  b1 := (public.request_stay(villa, stay, 'stay-key-1', 299450) ->> 'id')::uuid;
  perform t.eq((public.request_stay(villa, stay, 'stay-key-1', 299450) ->> 'already')::boolean, true, 'the same key');
  perform t.fails(format('select public.request_stay(%L, %L, %L, 299450)', yacht, charter, 'stay-key-1'),
    'Something went wrong. Try again.');
  perform t.fails(format('select public.request_stay(%L, %L, %L, 299450)', villa, stay, 'stay-key-2'),
    'You have already asked for these dates.');
  j := public.my_stays();
  perform t.eq(j -> 0 ->> 'status', 'requested', 'waiting');
  perform t.eq(j -> 0 ->> 'address', null, 'no address yet');
  perform t.eq(j -> 0 ->> 'note', 'Arriving late.', 'the note');
  perform t.eq((j -> 0 ->> 'can_cancel')::boolean, true, 'can cancel');
  perform t.eq(j -> 0 ->> 'cancel_message', 'Nothing is booked yet, so cancelling is free.', 'free while waiting');
  perform t.eq((select respond_by from public.stay_bookings where id = b1), now() + interval '24 hours', 'a day to answer');

  -- Another guest asks for overlapping nights, and for later ones.
  perform t.as_user(other);
  b2 := (public.request_stay(villa, stay || jsonb_build_object('check_in', today + 11, 'check_out', today + 14),
    'stay-key-3', 299450) ->> 'id')::uuid;
  b3 := (public.request_stay(villa, stay || jsonb_build_object('check_in', today + 20, 'check_out', today + 22),
    'stay-key-4', (public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 20, 'check_out', today + 22))
                   ->> 'total_minor')::bigint) ->> 'id')::uuid;
  perform t.eq((select count(*) from public.stay_bookings)::int, 2, 'a guest sees only their own');
  perform t.fails(format('select public.respond_stay(%L, true)', b1), 'This request was not found.');
  perform t.fails(format('select public.cancel_stay(%L, 0)', b1), 'This booking was not found.');

  -- The host sees the requests with the guest's first name, and accepts one: the overlapping one is declined.
  perform t.as_user(host);
  j := public.my_host_desk();
  perform t.eq(jsonb_array_length(j -> 'bookings'), 3, 'three requests');
  perform t.eq(j -> 'bookings' -> 0 ->> 'guest_first_name', 'Avery', 'first name only');
  perform t.eq(j -> 'bookings' -> 0 ? 'guest_email', false, 'no email');
  perform t.eq(public.respond_stay(b1, true), 'accepted', 'accepted');
  perform t.eq(public.respond_stay(b1, true), 'accepted', 'accepting again changes nothing');
  perform t.eq((select status from public.stay_bookings where id = b2), 'declined', 'the overlapping one is declined');
  perform t.eq((select decline_reason from public.stay_bookings where id = b2),
    'Those dates were just booked by another guest.', 'and why');
  perform t.eq((select status from public.stay_bookings where id = b3), 'requested', 'later nights still wait');
  perform t.fails(format('select public.respond_stay(%L, true)', b2), 'This request is no longer open.');

  -- The guest now sees the address and the terms they booked under.
  perform t.as_user(cust);
  j := public.my_stays() -> 0;
  perform t.eq(j ->> 'status', 'accepted', 'accepted');
  perform t.eq(j ->> 'address', '12 Shore Road, Port Carling', 'the address');
  perform t.eq(j ->> 'cancel_message', 'Cancelling now is free (until 7 days before it starts).', 'free for now');
  perform t.eq((j ->> 'cancel_fee_minor')::bigint, 0::bigint, 'no fee');

  -- Those nights are taken now; checking out the day another guest arrives is fine.
  perform t.as_user(other);
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || jsonb_build_object('check_in', today + 12, 'check_out', today + 15)),
    'Those dates are not available. Choose others.');
  perform t.eq((public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 8, 'check_out', today + 10)) ->> 'units')::int,
    2, 'leaving the day the other guest arrives');
  perform t.eq((public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 13, 'check_out', today + 15)) ->> 'units')::int,
    2, 'arriving the day the other guest leaves');
  j := public.stay_listing(villa);
  perform t.eq(j -> 'taken_days', jsonb_build_array(jsonb_build_object('first_day', today + 10, 'last_day', today + 12)),
    'the nights taken, without who');
  perform t.eq(j ? 'address', false, 'no address');

  -- Blocking dates: never over a booking; a blocked night cannot be asked for.
  perform t.as_user(host);
  perform t.fails(format('select public.block_dates(%L, %L, %L)', villa, today + 12, today + 12),
    'You have a booking on those days. Cancel it first if you must.');
  perform t.fails(format('select public.block_dates(%L, %L, %L)', villa, today - 1, today + 2),
    'Choose days from today, up to a year ahead.');
  perform t.fails(format('select public.block_dates(%L, %L, %L)', villa, today + 5, today + 4),
    'Choose days from today, up to a year ahead.');
  perform t.fails(format('select public.block_dates(%L, %L, %L)', villa, today + 5, today + 400),
    'Choose days from today, up to a year ahead.');
  perform t.fails(format('select public.block_dates(%L, %L, %L, %L)', villa, today + 30, today + 31, repeat('x', 121)),
    'Keep the note to 120 characters.');
  blk := public.block_dates(villa, today + 30, today + 31, 'Family visit');
  perform t.eq(t.pick(public.my_host_desk() -> 'listings', villa) -> 'blocks' -> 0 ->> 'note', 'Family visit', 'the block is listed');
  perform t.as_user(other);
  perform t.fails(format('select public.block_dates(%L, %L, %L)', villa, today + 40, today + 41), 'That place was not found.');
  perform t.fails(format('select public.unblock_dates(%L)', blk), 'That block was not found.');
  perform t.fails(format('select public.quote_stay(%L, %L)', villa, stay || jsonb_build_object('check_in', today + 31, 'check_out', today + 33)),
    'Those dates are not available. Choose others.');
  perform t.eq((public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 28, 'check_out', today + 30)) ->> 'units')::int,
    2, 'leaving the morning a block starts');
  perform t.eq((public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 32, 'check_out', today + 34)) ->> 'units')::int,
    2, 'arriving the day after a block');
  perform t.eq(jsonb_array_length(public.stay_listing(villa) -> 'taken_days'), 2, 'blocks are taken days too');
  perform t.as_user(host);
  perform public.unblock_dates(blk);
  perform t.as_user(other);
  perform public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 31, 'check_out', today + 33));
  -- A block on a day stops a charter that day.
  perform t.as_user(host);
  blk := public.block_dates(yacht, today + 6, today + 6);
  perform t.as_user(other);
  perform t.fails(format('select public.quote_stay(%L, %L)', yacht,
    charter || jsonb_build_object('starts_at', (today + 6)::timestamp at time zone 'America/Toronto' + interval '10 hours')),
    'That time is not available. Choose another.');
  -- Late in the evening before: ends after midnight, so it touches the blocked day too.
  perform t.fails(format('select public.quote_stay(%L, %L)', yacht,
    charter || jsonb_build_object('starts_at', (today + 5)::timestamp at time zone 'America/Toronto' + interval '22 hours')),
    'That time is not available. Choose another.');

  -- A block made after a request stops the host accepting it.
  perform t.as_user(other);
  b4 := (public.request_stay(villa, stay || jsonb_build_object('check_in', today + 36, 'check_out', today + 38),
    'stay-key-11', (public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 36, 'check_out', today + 38))
                    ->> 'total_minor')::bigint) ->> 'id')::uuid;
  perform t.as_user(host);
  blk := public.block_dates(villa, today + 37, today + 37);
  perform t.fails(format('select public.respond_stay(%L, true)', b4), 'You already have a booking or a block then.');
  perform public.unblock_dates(blk);
  perform public.respond_stay(b4, false);

  -- Charters on the same day at different times both stand.
  perform t.as_user(cust);
  c1 := (public.request_stay(yacht, charter, 'stay-key-5', 288150) ->> 'id')::uuid;
  perform t.as_user(other);
  c2 := (public.request_stay(yacht, charter || jsonb_build_object('starts_at', (charter ->> 'starts_at')::timestamptz + interval '5 hours'),
    'stay-key-6', 288150) ->> 'id')::uuid;
  perform t.as_user(host);
  perform public.respond_stay(c1, true);
  perform public.respond_stay(c2, true);
  perform t.eq((select count(*) from public.stay_bookings where listing_id = yacht and status = 'accepted')::int, 2, 'both');
  perform t.as_user(other);
  perform t.eq(jsonb_array_length(public.stay_listing(yacht) -> 'taken_times'), 2, 'the times taken');
  perform t.fails(format('select public.quote_stay(%L, %L)', yacht,
    charter || jsonb_build_object('starts_at', (charter ->> 'starts_at')::timestamptz + interval '3 hours')),
    'That time is not available. Choose another.');

  -- Cancelling late costs what the place's terms say, and the guest must have seen that fee.
  perform t.as_user(cust);
  c3 := (public.request_stay(yacht, charter || jsonb_build_object('starts_at', date_trunc('hour', now()) + interval '30 hours'),
    'stay-key-7', 288150) ->> 'id')::uuid;
  perform t.as_user(host);
  perform public.respond_stay(c3, true);
  perform t.as_user(cust);
  j := (select x from jsonb_array_elements(public.my_stays()) x where (x ->> 'id')::uuid = c3);
  perform t.eq(j ->> 'cancel_message',
    'Cancelling now costs CA$2,881.50 (100% of the total): it is less than 2 days before it starts.', 'the fee said');
  perform t.fails(format('select public.cancel_stay(%L, 0)', c3),
    'The cancellation fee is now CA$2,881.50. Check it and try again.');
  perform t.eq((public.cancel_stay(c3, 288150) ->> 'fee_minor')::bigint, 288150::bigint, 'cancelled with the fee');
  perform t.eq((public.cancel_stay(c3, 288150) ->> 'already')::boolean, true, 'cancelling again changes nothing');
  perform t.eq((select cancellation_charged_minor from public.stay_bookings where id = c3), 288150::bigint, 'recorded');
  perform t.eq((select cancelled_by from public.stay_bookings where id = c3), 'customer', 'by the guest');

  -- The host cancels an accepted booking only with a reason; a request is declined instead.
  perform t.as_user(host);
  perform t.fails(format('select public.cancel_stay(%L, 0)', b1), 'Say why, so the guest knows.');
  perform t.fails(format('select public.cancel_stay(%L, 0, %L)', b3, 'Plans changed.'), 'Decline the request instead.');
  perform t.eq(public.respond_stay(b3, false, 'We are closed that week.'), 'declined', 'declined');
  perform t.eq(public.respond_stay(b3, false), 'declined', 'declining again changes nothing');
  perform t.eq((select decline_reason from public.stay_bookings where id = b3), 'We are closed that week.', 'with why');
  perform t.fails(format('select public.cancel_stay(%L, 0, %L)', b3, 'Plans changed.'), 'This booking is no longer open.');

  -- The desk cancels with a reason, at no fee.
  perform t.as_user(adm);
  perform t.fails(format('select public.cancel_stay(%L, 0)', b1), 'Say why, so the guest knows.');
  perform t.eq((public.cancel_stay(b1, 0, 'Flooding at the property.') ->> 'fee_minor')::bigint, 0::bigint, 'no fee');
  perform t.eq((select cancelled_by from public.stay_bookings where id = b1), 'admin', 'by the desk');
  perform t.eq((select count(*) from public.audit_log where action = 'stay.cancel')::int, 1, 'audited');

  -- A guest cannot cancel once it has started; a host cannot either.
  perform t.as_super();
  update public.stay_bookings set starts_at = now() - interval '1 hour', ends_at = now() + interval '3 hours' where id = c1;
  perform t.as_user(cust);
  j := (select x from jsonb_array_elements(public.my_stays()) x where (x ->> 'id')::uuid = c1);
  perform t.eq((j ->> 'can_cancel')::boolean, false, 'started');
  perform t.fails(format('select public.cancel_stay(%L, 0)', c1), 'It has started. Call the desk.');
  perform t.as_user(host);
  perform t.fails(format('select public.cancel_stay(%L, 0, %L)', c1, 'Engine trouble.'), 'It has started. Call the desk.');

  -- Requests nobody answers expire; stays that have ended are complete.
  perform t.as_user(other);
  b4 := (public.request_stay(villa, stay || jsonb_build_object('check_in', today + 40, 'check_out', today + 42),
    'stay-key-8', (public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 40, 'check_out', today + 42))
                   ->> 'total_minor')::bigint) ->> 'id')::uuid;
  perform t.as_super();
  update public.stay_bookings set respond_by = now() - interval '1 minute' where id = b4;
  update public.stay_bookings set starts_at = now() - interval '5 hours', ends_at = now() - interval '1 hour' where id = c1;
  perform t.as_user(host);
  perform t.fails(format('select public.respond_stay(%L, true)', b4), 'This request has expired.');
  perform t.as_user(cust);
  b2 := (public.request_stay(villa, stay || jsonb_build_object('check_in', today + 60, 'check_out', today + 62),
    'stay-key-12', (public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 60, 'check_out', today + 62))
                    ->> 'total_minor')::bigint) ->> 'id')::uuid;
  perform t.as_super();
  perform t.eq(public.travel_tick(), 2, 'one expired, one complete');
  perform t.eq((select status from public.stay_bookings where id = b2), 'requested', 'a request still in time waits');
  perform t.eq((select status from public.stay_bookings where id = b4), 'expired', 'expired');
  perform t.eq((select status from public.stay_bookings where id = c1), 'completed', 'completed');
  perform t.eq((select status from public.stay_bookings where id = c2), 'accepted', 'a later charter still stands');

  -- The desk hides a place: guests no longer see it and the host cannot accept for it.
  perform t.as_user(other);
  b4 := (public.request_stay(villa, stay || jsonb_build_object('check_in', today + 44, 'check_out', today + 46),
    'stay-key-9', (public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 44, 'check_out', today + 46))
                   ->> 'total_minor')::bigint) ->> 'id')::uuid;
  perform t.as_user(cust);
  perform t.fails(format('select public.admin_hide_listing(%L, true, %L)', villa, 'Photos needed.'), 'This is for admins.');
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_hide_listing(%L, true)', villa), 'Say why, so the host knows.');
  perform public.admin_hide_listing(villa, true, 'The description needs the real number of bedrooms.');
  j := (select x from jsonb_array_elements(public.admin_listings()) x where (x ->> 'id')::uuid = villa);
  perform t.eq((j ->> 'open_bookings')::int, 2, 'the bookings still open');
  perform t.eq(j ->> 'host_email', 'host@example.test', 'the desk sees the host');
  perform t.as_user(cust);
  perform t.eq(jsonb_array_length(public.browse_stays()), 1, 'hidden from guests');
  perform t.fails(format('select public.stay_listing(%L)', villa), 'This place is not available any more.');
  perform t.as_user(host);
  perform t.eq(t.pick(public.my_host_desk() -> 'listings', villa) ->> 'hidden_note', 'The description needs the real number of bedrooms.',
    'the host sees why');
  perform t.fails(format('select public.respond_stay(%L, true)', b4), 'The desk has hidden this place. Ask the desk.');
  perform t.as_user(adm);
  perform public.admin_hide_listing(villa, false);
  perform t.as_user(host);
  perform public.respond_stay(b4, true);

  -- A host whose insurance has run out is not shown, and cannot accept.
  perform t.as_user(other);
  b3 := (public.request_stay(villa, stay || jsonb_build_object('check_in', today + 50, 'check_out', today + 52),
    'stay-key-10', (public.quote_stay(villa, stay || jsonb_build_object('check_in', today + 50, 'check_out', today + 52))
                    ->> 'total_minor')::bigint) ->> 'id')::uuid;
  perform t.as_super();
  update public.partner_documents set expires_on = public.toronto_today() - 1 where owner_id = host and doc_type = 'host_insurance';
  perform t.as_user(cust);
  perform t.eq(jsonb_array_length(public.browse_stays()), 0, 'not shown');
  perform t.as_user(host);
  perform t.fails(format('select public.respond_stay(%L, true)', b3),
    'Not ready: Liability insurance for the place or the boat. Upload it in Documents, or wait for the desk to approve it.');
  perform t.as_super();
  update public.partner_documents set expires_on = current_date + 365 where owner_id = host and doc_type = 'host_insurance';
  -- A yacht whose papers have run out is not shown; the villa still is.
  update public.partner_documents set expires_on = public.toronto_today() - 1 where owner_id = host and doc_type = 'vessel_papers';
  perform t.as_user(cust);
  perform t.eq((select string_agg(x ->> 'title', ',') from jsonb_array_elements(public.browse_stays()) x), 'Lakeside villa',
    'only the villa');
  perform t.as_super();
  update public.partner_documents set expires_on = current_date + 365 where owner_id = host and doc_type = 'vessel_papers';
  -- Switched off by the host: not shown.
  perform t.as_user(host);
  perform public.save_listing(place || jsonb_build_object('id', villa, 'active', false));
  perform t.as_user(cust);
  perform t.eq((select string_agg(x ->> 'title', ',') from jsonb_array_elements(public.browse_stays()) x), 'Harbour cruiser',
    'only the yacht');
  perform t.as_user(host);
  perform public.save_listing(place || jsonb_build_object('id', villa));

  -- A host no longer approved is not shown.
  perform t.as_super();
  update public.partner_applications set status = 'rejected' where id = app;
  perform t.as_user(cust);
  perform t.eq(jsonb_array_length(public.browse_stays()), 0, 'not shown');
  perform t.as_super();
  update public.partner_applications set status = 'approved' where id = app;

  -- No fee line when there is no fee; tax is rounded to the nearest cent.
  perform t.as_user(host);
  perform public.save_listing(boat || jsonb_build_object('id', yacht, 'price_minor', 60001, 'fee_minor', 0));
  perform t.as_user(cust);
  q := public.quote_stay(yacht, charter || jsonb_build_object('starts_at', (today + 9)::timestamp at time zone 'America/Toronto' + interval '14 hours'));
  perform t.eq((select string_agg(x ->> 'label', ',') from jsonb_array_elements(q -> 'lines') x), '4 hours × CA$600.01,HST 13%',
    'no fee line');
  perform t.eq((q ->> 'tax_minor')::bigint, 31201::bigint, '312.0052 dollars rounds up to the cent');
  perform t.eq((q ->> 'total_minor')::bigint, 271205::bigint, 'the total');
  perform t.as_user(host);

  -- A booked place keeps its kind; up to 10 places each.
  perform t.fails(format('select public.save_listing(%L)', boat || jsonb_build_object('id', villa)),
    'A place that has been booked keeps its kind. List a new one instead.');
  for i in 3..10 loop perform public.save_listing(place || jsonb_build_object('title', 'Cottage ' || i, 'active', false)); end loop;
  perform t.fails(format('select public.save_listing(%L)', place), 'You can list up to 10 places. Change or switch off one you have.');

  -- Five waiting requests at most per guest.
  perform t.as_user(cust);
  -- (One is already waiting, from earlier.)
  for i in 0..3 loop
    stay := jsonb_build_object('check_in', today + 100 + i * 3, 'check_out', today + 102 + i * 3, 'guests', 2);
    perform public.request_stay(villa, stay, 'stay-many-' || i, (public.quote_stay(villa, stay) ->> 'total_minor')::bigint);
  end loop;
  stay := jsonb_build_object('check_in', today + 130, 'check_out', today + 132, 'guests', 2);
  perform t.fails(format('select public.request_stay(%L, %L, %L, %s)', villa, stay, 'stay-many-9',
    public.quote_stay(villa, stay) ->> 'total_minor'), 'You have 5 requests waiting. Wait for an answer or cancel one.');

  -- The desk's list of stays.
  perform t.as_user(adm);
  j := public.admin_stays();
  perform t.eq((select count(*) from jsonb_array_elements(j) x where x ->> 'status' not in ('requested', 'accepted'))::int, 0,
    'open only');
  perform t.eq(j -> 0 ->> 'guest_email' is not null, true, 'with the guest''s email');
  perform t.eq(jsonb_array_length(public.admin_stays(false)) > jsonb_array_length(j), true, 'all');

  -- ---------------------------------------------------------------------------------------------------------------
  -- Hotels and flights through the desk
  -- ---------------------------------------------------------------------------------------------------------------
  perform t.as_user(cust);
  trip := jsonb_build_object('kind', 'flight', 'destination', 'London Heathrow', 'origin', 'Toronto Pearson',
    'depart_on', today + 30, 'travellers', 2, 'cabin', 'business', 'notes', 'Aisle seats.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || '{"kind": "train"}', 'travel-key-0'),
    'Choose a hotel or a flight.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || '{"destination": "L"}', 'travel-key-0'),
    'Say where you are going (2 to 120 characters).');
  perform t.fails(format('select public.request_travel(%L, %L)', trip - 'origin', 'travel-key-0'),
    'Say where you fly from (2 to 120 characters).');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || jsonb_build_object('depart_on', today), 'travel-key-0'),
    'Choose a date from tomorrow, up to a year ahead.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || jsonb_build_object('depart_on', today + 366), 'travel-key-0'),
    'Choose a date from tomorrow, up to a year ahead.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || '{"depart_on": "30/12/2026"}', 'travel-key-0'),
    'Choose a date from tomorrow, up to a year ahead.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || jsonb_build_object('return_on', today + 29), 'travel-key-0'),
    'The return is on or after the day you leave, or leave it empty for one way.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || '{"travellers": 21}', 'travel-key-0'),
    'Travellers: 1 to 20.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || '{"cabin": "coach"}', 'travel-key-0'),
    'Choose the cabin.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || '{"budget_minor": 12.5}', 'travel-key-0'),
    'Set a budget up to $1,000,000, or leave it empty.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || jsonb_build_object('notes', repeat('x', 1001)), 'travel-key-0'),
    'Keep the notes to 1,000 characters.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || '{"status": "booked"}', 'travel-key-0'),
    'The field status cannot be sent here.');
  flight := (public.request_travel(trip || '{"rooms": 3}', 'travel-key-1') ->> 'id')::uuid;
  perform t.eq((public.request_travel(trip, 'travel-key-1') ->> 'already')::boolean, true, 'the same key');
  perform t.eq((select rooms from public.travel_requests where id = flight), null::int, 'rooms are for hotels');
  perform t.eq((select return_on from public.travel_requests where id = flight), null::date, 'one way');
  trip := jsonb_build_object('kind', 'hotel', 'destination', 'Paris', 'origin', 'Toronto', 'depart_on', today + 30,
    'return_on', today + 34, 'travellers', 2, 'rooms', 1, 'cabin', 'first', 'budget_minor', 500000);
  perform t.fails(format('select public.request_travel(%L, %L)', trip - 'return_on', 'travel-key-0'),
    'Choose the day you leave: after the day you arrive, within 60 nights.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || jsonb_build_object('return_on', today + 91), 'travel-key-0'),
    'Choose the day you leave: after the day you arrive, within 60 nights.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip || '{"rooms": 11}', 'travel-key-0'), 'Rooms: 1 to 10.');
  perform t.fails(format('select public.request_travel(%L, %L)', trip - 'rooms', 'travel-key-0'), 'Rooms: 1 to 10.');
  hotel := (public.request_travel(trip, 'travel-key-2') ->> 'id')::uuid;
  perform t.eq((select origin from public.travel_requests where id = hotel), null, 'no origin for a hotel');
  perform t.eq((select cabin from public.travel_requests where id = hotel), null, 'no cabin for a hotel');
  j := public.my_travel();
  perform t.eq(jsonb_array_length(j), 2, 'two requests');
  perform t.eq(j -> 0 ->> 'customer_email', null, 'no emails in the customer''s own list');

  perform t.as_user(other);
  perform t.eq(jsonb_array_length(public.my_travel()), 0, 'others see none');
  perform t.eq((select count(*) from public.travel_requests)::int, 0, 'nor directly');
  perform t.fails(format('select public.cancel_travel(%L)', flight), 'This request was not found.');
  perform t.fails('select public.admin_travel()', 'This is for admins.');

  -- The desk quotes: each field checked.
  perform t.as_user(adm);
  quote := jsonb_build_object('supplier', 'Example Air', 'lines', jsonb_build_array(
      jsonb_build_object('label', 'Two business class seats, taxes included', 'amount_minor', 840000),
      jsonb_build_object('label', 'CONCIERGE service', 'amount_minor', 25000)),
    'valid_days', 3, 'terms', 'Changes for a fee of $300 per person; no refunds.');
  perform t.fails(format('select public.admin_quote_travel(%L, %L)', flight, quote || '{"total_minor": 1}'),
    'The field total_minor cannot be sent here.');
  perform t.fails(format('select public.admin_quote_travel(%L, %L)', flight, quote || '{"supplier": "x"}'),
    'Name the supplier (the hotel or the airline).');
  perform t.fails(format('select public.admin_quote_travel(%L, %L)', flight, quote || '{"lines": []}'), 'Add 1 to 12 lines.');
  perform t.fails(format('select public.admin_quote_travel(%L, %L)', flight, quote || '{"lines": [{"label": "Seats"}]}'),
    'Each line needs a description and an amount.');
  perform t.fails(format('select public.admin_quote_travel(%L, %L)', flight,
    quote || '{"lines": [{"label": "Seats", "amount_minor": 0}]}'), 'The quote must be more than $0.');
  perform t.fails(format('select public.admin_quote_travel(%L, %L)', flight, quote || '{"valid_days": 15}'),
    'A quote is valid for 1 to 14 days.');
  perform t.fails(format('select public.admin_quote_travel(%L, %L)', flight, quote || '{"terms": " "}'),
    'Write the supplier''s terms: what can be changed or refunded.');
  q1 := public.admin_quote_travel(flight, quote);
  q2 := public.admin_quote_travel(flight, quote || jsonb_build_object('supplier', 'Example Airways', 'lines',
    jsonb_build_array(jsonb_build_object('label', 'Two seats', 'amount_minor', 910000))));
  perform public.admin_quote_travel(flight, quote);
  perform t.fails(format('select public.admin_quote_travel(%L, %L)', flight, quote), 'Withdraw a quote before sending a fourth.');
  perform t.eq((select total_minor from public.travel_quotes where id = q1), 865000::bigint, 'the lines added up');
  perform t.eq((select status from public.travel_requests where id = flight), 'quoted', 'quoted');
  perform t.eq((select valid_until from public.travel_quotes where id = q1), now() + interval '3 days', 'valid three days');

  -- The customer accepts the total they saw; the others are set aside.
  perform t.as_user(cust);
  j := public.my_travel();
  perform t.eq(jsonb_array_length((select x from jsonb_array_elements(j) x where (x ->> 'id')::uuid = flight) -> 'quotes'), 3,
    'three quotes');
  perform t.fails(format('select public.accept_travel_quote(%L, 1)', q1), 'This quote is CA$8,650.00. Check it and accept again.');
  perform t.eq(public.accept_travel_quote(q1, 865000) ->> 'status', 'accepted', 'accepted');
  perform t.eq((public.accept_travel_quote(q1, 865000) ->> 'already')::boolean, true, 'accepting again changes nothing');
  perform t.eq((select status from public.travel_quotes where id = q2), 'superseded', 'the others set aside');
  perform t.fails(format('select public.accept_travel_quote(%L, 910000)', q2), 'This quote is no longer available.');
  perform t.eq(jsonb_array_length((select x from jsonb_array_elements(public.my_travel()) x where (x ->> 'id')::uuid = flight)
    -> 'quotes'), 1, 'only the accepted one shown');
  perform t.fails(format('select public.cancel_travel(%L)', flight),
    'This is being booked with the supplier. Ask the desk to change or cancel it.');

  -- The desk records the supplier's reference.
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_quote_travel(%L, %L)', flight, quote), 'This request is no longer waiting for a quote.');
  perform t.fails(format('select public.admin_close_travel(%L, %L)', flight, 'No seats.'),
    'Only a request not yet accepted can be closed.');
  perform t.fails(format('select public.admin_mark_travel_booked(%L, %L)', flight, 'ab'), 'Enter the supplier''s booking reference.');
  perform t.fails(format('select public.admin_mark_travel_booked(%L, %L)', hotel, 'PAR-1'),
    'Only an accepted quote can be marked booked.');
  perform public.admin_mark_travel_booked(flight, ' EXA-7Q2LMX ');
  perform public.admin_mark_travel_booked(flight, 'EXA-7Q2LMX');
  perform t.as_user(cust);
  j := (select x from jsonb_array_elements(public.my_travel()) x where (x ->> 'id')::uuid = flight);
  perform t.eq(j ->> 'status', 'booked', 'booked');
  perform t.eq(j ->> 'booking_reference', 'EXA-7Q2LMX', 'the reference');
  perform t.as_user(adm);
  perform t.fails(format('select public.cancel_travel(%L)', flight), 'Say why, so the customer knows.');
  perform public.cancel_travel(flight, 'The airline cancelled the route.');
  perform t.eq((select cancelled_by from public.travel_requests where id = flight), 'admin', 'by the desk');

  -- A withdrawn quote sends the request back; an expired one cannot be accepted; the desk closes with why.
  q3 := public.admin_quote_travel(hotel, quote || '{"supplier": "Hotel Example"}');
  perform public.admin_withdraw_travel_quote(q3);
  perform public.admin_withdraw_travel_quote(q3);
  perform t.eq((select status from public.travel_requests where id = hotel), 'requested', 'waiting again');
  q4 := public.admin_quote_travel(hotel, quote || '{"supplier": "Hotel Example"}');
  perform t.as_super();
  update public.travel_quotes set valid_until = now() - interval '1 minute' where id = q4;
  perform t.as_user(cust);
  perform t.fails(format('select public.accept_travel_quote(%L, 865000)', q4), 'This quote has expired. Ask the desk for a new one.');
  perform t.eq((select x -> 'quotes' -> 0 ->> 'status' from jsonb_array_elements(public.my_travel()) x
                where (x ->> 'id')::uuid = hotel), 'expired', 'shown as expired');
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_withdraw_travel_quote(%L)', q1), 'Only an open quote can be withdrawn.');
  perform t.fails(format('select public.admin_close_travel(%L, %L)', hotel, ' '), 'Say why, so the customer knows.');
  perform public.admin_close_travel(hotel, 'Nothing in that budget for those dates.');
  perform t.eq((select closed_note from public.travel_requests where id = hotel), 'Nothing in that budget for those dates.',
    'the customer sees why');
  perform t.eq(jsonb_array_length(public.admin_travel()), 0, 'nothing open');
  perform t.eq(jsonb_array_length(public.admin_travel(false)), 2, 'all');

  -- The customer cancels while nothing is booked; ten open requests at most.
  perform t.as_user(cust);
  flight := (public.request_travel(trip, 'travel-key-3') ->> 'id')::uuid;
  perform t.eq(public.cancel_travel(flight) ->> 'status', 'cancelled', 'cancelled');
  perform t.eq((select cancelled_by from public.travel_requests where id = flight), 'customer', 'by the customer');
  perform t.fails(format('select public.cancel_travel(%L)', hotel), 'This request is no longer open.');
  for i in 1..10 loop perform public.request_travel(trip, 'travel-many-' || i); end loop;
  perform t.fails(format('select public.request_travel(%L, %L)', trip, 'travel-many-11'),
    'You have 10 requests open. Wait for an answer or cancel one.');

  -- Nothing here is callable by someone signed out, and the helpers by nobody.
  perform t.as_user(null);
  perform t.fails('select public.browse_stays()', 'permission denied for function browse_stays');
  perform t.fails('select public.my_travel()', 'permission denied for function my_travel');
  perform t.as_user(cust);
  perform t.fails('select public.travel_tick()', 'permission denied for function travel_tick');
  perform t.fails(format('select public.host_missing(%L, %L)', host, 'villa'), 'permission denied for function host_missing');
  perform t.fails('select public.cancel_terms_text(1, 1)', 'permission denied for function cancel_terms_text');
  perform t.fails('select public.admin_listings()', 'This is for admins.');
  perform t.fails('select public.admin_stays()', 'This is for admins.');
end $$;

rollback;
