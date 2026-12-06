-- Phase 5: add-ons (service partners, offers, requests on rides).
begin;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000e1', 'studio@example.test', '{"full_name": "Jordan Pike"}'),
  ('00000000-0000-0000-0000-0000000000e2', 'chef@example.test', '{"full_name": "Casey Moreau"}');

-- Approved, valid documents of these types (as if uploaded and reviewed).
create function t.docs(p uuid, p_types text[]) returns void language sql security definer as $$
  insert into public.partner_documents (owner_id, doc_type, file_path, expires_on, status)
  select p, d, p::text || '/' || gen_random_uuid()::text || '.pdf', current_date + 365, 'approved' from unnest(p_types) d
$$;
grant execute on function t.docs(uuid, text[]) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  studio uuid := '00000000-0000-0000-0000-0000000000e1';
  chef uuid := '00000000-0000-0000-0000-0000000000e2';
  yorkville jsonb := '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}';
  pearson jsonb := '{"label": "Pearson T3", "address": "6301 Silver Dart Dr", "lat": 43.6813, "lng": -79.6127}';
  trip jsonb;
  hourly jsonb;
  app uuid;
  photo uuid;
  makeup uuid;
  dinner uuid;
  slow uuid;
  ride uuid;
  ride2 uuid;
  ride3 uuid;
  hride uuid;
  pickup timestamptz;
  mins int;
  res jsonb;
  j jsonb;
  a1 uuid;
  a2 uuid;
  a3 uuid;
  offer jsonb;
  i int;
begin
  -- Applying for services: the new kind is accepted; the company name is optional.
  perform t.as_user(studio);
  perform t.fails($q$select public.apply_as_partner('{"kind": "spa", "display_name": "Pike Studio", "phone": "4165550101"}')$q$,
    'Choose how you want to work with CONCIERGE.');
  app := (public.apply_as_partner('{"kind": "services", "display_name": "Jordan Pike", "phone": "4165550101",
    "company_name": "Pike Studio"}') ->> 'id')::uuid;
  j := public.partner_status();
  perform t.eq(j -> 'application' ->> 'kind', 'services', 'applied for services');
  perform t.eq((select string_agg(d ->> 'doc_type', ',') from jsonb_array_elements(j -> 'documents') d),
    'background_check,liability_insurance,food_handler', 'their documents, the chef''s certificate too');
  perform t.fails($q$select public.save_offer('{"category": "photo_video", "title": "Portraits", "price_minor": 30000,
    "duration_minutes": 60, "min_notice_hours": 24, "place": "dropoff"}')$q$,
    'Offers are added once your application for services is approved.');

  -- The desk approves only with the documents services need; it makes them a provider.
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_review_application(%L, %L)', app, 'approve'),
    'Not approved yet: Police background check, Professional liability insurance.');
  perform t.as_super();
  perform t.docs(studio, array['background_check', 'liability_insurance']);
  perform t.as_user(adm);
  perform public.admin_review_application(app, 'approve');
  perform t.eq((select role from public.profiles where id = studio), 'provider', 'a provider now');

  -- Offers: each field checked in plain words.
  perform t.as_user(studio);
  offer := '{"category": "photo_video", "title": "Arrival portraits", "description": "Twenty edited photos.",
    "price_minor": 30000, "duration_minutes": 60, "min_notice_hours": 24, "place": "dropoff"}';
  perform t.fails(format('select public.save_offer(%L)', offer || '{"provider_id": "x"}'),
    'The field provider_id cannot be sent here.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"category": "tattoo"}'), 'Choose what kind of service this is.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"title": " ab "}'),
    'Give the offer a title (3 to 80 characters).');
  perform t.fails(format('select public.save_offer(%L)', offer || jsonb_build_object('description', repeat('x', 501))),
    'Keep the description to 500 characters.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"price_minor": 999}'), 'Set a price between $10 and $10,000.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"price_minor": 1000001}'), 'Set a price between $10 and $10,000.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"price_minor": 1500.5}'), 'Set a price between $10 and $10,000.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"price_minor": "30000"}'), 'Set a price between $10 and $10,000.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"duration_minutes": 50}'),
    'Set how long it takes: 15 minutes to 12 hours, in steps of 15 minutes.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"duration_minutes": 735}'),
    'Set how long it takes: 15 minutes to 12 hours, in steps of 15 minutes.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"min_notice_hours": 1}'),
    'Set the notice you need: 2 hours to 7 days.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"min_notice_hours": 169}'),
    'Set the notice you need: 2 hours to 7 days.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"place": "car"}'),
    'Choose where it happens: at the pickup or at the drop-off.');
  perform t.fails(format('select public.save_offer(%L)', offer || '{"active": "yes"}'),
    'Say whether the offer is shown to customers.');
  -- A chef offer needs the food handler certificate, unless it is saved switched off.
  perform t.fails(format('select public.save_offer(%L)', offer || '{"category": "chef"}'),
    'This needs your Food handler certificate (Ontario; for chef offers) approved first. Upload it in Documents.');
  dinner := public.save_offer(offer || '{"category": "chef", "title": "Dinner at home", "active": false}');
  photo := public.save_offer(offer);
  makeup := public.save_offer(offer || '{"category": "beauty", "title": "Makeup before you leave", "price_minor": 15000,
    "duration_minutes": 90, "place": "pickup"}');
  slow := public.save_offer(offer || '{"title": "Full-day shoot", "min_notice_hours": 168}');
  perform t.fails(format('select public.save_offer(%L)', offer || jsonb_build_object('id', gen_random_uuid())),
    'That offer was not found.');
  perform t.eq((select count(*) from public.service_offers)::int, 4, 'four offers');
  j := public.my_service_desk();
  perform t.eq((j ->> 'approved')::boolean, true, 'approved');
  perform t.eq(jsonb_array_length(j -> 'offers'), 4, 'their offers');
  perform t.eq(j -> 'offers' -> 0 -> 'missing' ->> 0, 'Food handler certificate (Ontario; for chef offers)',
    'the chef offer says what it needs');
  perform t.eq(jsonb_array_length(j -> 'offers' -> 1 -> 'missing'), 0, 'the others need nothing');

  -- Nobody else sees or changes them.
  perform t.as_user(other);
  perform t.eq((select count(*) from public.service_offers)::int, 0, 'others see no offers');
  perform t.fails(format('select public.save_offer(%L)', offer || jsonb_build_object('id', photo)),
    'Offers are added once your application for services is approved.');

  -- A customer's ride, two days ahead: what can be added and when it would happen.
  perform t.as_user(cust);
  pickup := date_trunc('minute', now()) + interval '2 days';
  trip := jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve', 'pickup', yorkville,
    'dropoff', pearson, 'pickup_at', pickup, 'passengers', 2, 'bags', 1);
  ride := (public.book_ride(trip, 'addon-ride-1', (public.quote_ride(trip) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  mins := (public.ride_detail(ride) ->> 'minutes')::int;
  j := public.addons_for_ride(ride);
  perform t.eq((j ->> 'can_add')::boolean, true, 'a booked ride can take add-ons');
  perform t.eq((select string_agg(o ->> 'title', ',') from jsonb_array_elements(j -> 'offers') o),
    'Arrival portraits,Makeup before you leave', 'listed by category; switched off and too-short-notice ones are not');
  perform t.eq(j -> 'offers' -> 0 ->> 'provider_name', 'Pike Studio', 'the company name');
  perform t.eq((j -> 'offers' -> 0 ->> 'starts_at')::timestamptz, pickup + make_interval(mins => mins), 'starts on arrival');
  perform t.eq((j -> 'offers' -> 0 ->> 'ends_at')::timestamptz, pickup + make_interval(mins => mins + 60), 'for an hour');
  perform t.eq((j -> 'offers' -> 1 ->> 'starts_at')::timestamptz, pickup - interval '90 minutes', 'makeup finishes at pickup');
  perform t.eq((j -> 'offers' -> 0 ->> 'tax_minor')::bigint, 3900::bigint, 'HST 13%');
  perform t.eq((j -> 'offers' -> 0 ->> 'total_minor')::bigint, 33900::bigint, 'with tax');
  perform t.eq(j -> 'offers' -> 0 ? 'hidden_note', false, 'desk notes are not shown to customers');
  perform t.eq(jsonb_array_length(j -> 'addons'), 0, 'none yet');
  perform t.as_user(other);
  perform t.fails(format('select public.addons_for_ride(%L)', ride), 'This ride was not found.');

  -- Asking: the price the customer saw, the notice, one of each, the same key twice.
  perform t.as_user(cust);
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 30000)', ride, photo, 'addon-key-01'),
    'The price is now CA$339.00. Check it and try again.');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 33900)', ride, slow, 'addon-key-01'),
    'This needs at least 168 hours'' notice before it starts.');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 33900)', ride, dinner, 'addon-key-01'),
    'This offer is not available any more.');
  perform t.fails(format('select public.request_addon(%L, %L, %L, %L, 33900)', ride, photo, repeat('x', 301), 'addon-key-01'),
    'Keep the note to 300 characters.');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 33900)', ride, photo, 'short'),
    'Something went wrong. Try again.');
  res := public.request_addon(ride, photo, ' Two of us, and the dog. ', 'addon-key-01', 33900);
  a1 := (res ->> 'id')::uuid;
  perform t.eq(res ->> 'status', 'requested', 'asked');
  perform t.eq((public.request_addon(ride, photo, null, 'addon-key-01', 33900) ->> 'already')::boolean, true,
    'the same key is the same request');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 16950)', ride, makeup, 'addon-key-01'),
    'Something went wrong. Try again.');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 33900)', ride, photo, 'addon-key-02'),
    'You have already asked for this on this ride.');
  -- A request still waiting does not keep the partner from others at that time.
  perform t.as_user(other);
  ride2 := (public.book_ride(trip, 'addon-ride-2', (public.quote_ride(trip) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.eq((select count(*) from jsonb_array_elements(public.addons_for_ride(ride2) -> 'offers') o
                where o ->> 'title' = 'Arrival portraits')::int, 1, 'a waiting request books nobody');
  perform t.as_user(cust);
  perform t.eq((select note from public.ride_addons where id = a1), 'Two of us, and the dog.', 'the note, trimmed');
  perform t.eq((select address ->> 'label' from public.ride_addons where id = a1), 'Pearson T3', 'at the drop-off');
  perform t.eq((select respond_by from public.ride_addons where id = a1), now() + interval '24 hours',
    'the partner has a day to answer');
  j := public.addons_for_ride(ride);
  perform t.eq((select string_agg(o ->> 'title', ',') from jsonb_array_elements(j -> 'offers') o),
    'Makeup before you leave', 'what was asked for is not offered again');
  perform t.eq(j -> 'addons' -> 0 ->> 'status', 'requested', 'listed on the ride');
  perform t.eq(j -> 'addons' -> 0 ->> 'cancel_message', 'Cancelling is free.', 'free to cancel');
  perform t.eq(j -> 'addons' -> 0 ? 'customer_email', false, 'no emails');

  -- Up to three per ride (set to one here to see it).
  perform t.as_super();
  update public.app_settings set addon_max_per_ride = 1;
  perform t.as_user(cust);
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 16950)', ride, makeup, 'addon-key-03'),
    'A ride can have up to 1 add-ons.');
  perform t.as_super();
  update public.app_settings set addon_max_per_ride = 3;
  perform t.as_user(cust);
  a2 := (public.request_addon(ride, makeup, null, 'addon-key-03', 16950) ->> 'id')::uuid;

  -- The partner sees the requests (first name, place, note), never the customer's email.
  perform t.as_user(studio);
  j := public.my_service_desk();
  perform t.eq(jsonb_array_length(j -> 'requests'), 2, 'two requests');
  perform t.eq(j -> 'requests' -> 0 ->> 'customer_first_name', 'Avery', 'first name');
  perform t.eq(j -> 'requests' -> 0 ->> 'ride_status', 'searching', 'and how the ride stands');
  perform t.eq(j -> 'requests' -> 0 ? 'customer_email', false, 'no email');
  perform t.as_user(other);
  perform t.fails(format('select public.respond_addon(%L, true)', a1), 'This request was not found.');
  perform t.eq((select count(*) from public.ride_addons)::int, 0, 'others see none');

  -- Decline (the reason is passed on), accept; the same answer twice is fine, a change of mind is not.
  perform t.as_user(studio);
  perform t.eq(public.respond_addon(a2, false, ' Booked at a wedding. '), 'declined', 'declined');
  perform t.eq(public.respond_addon(a2, false), 'declined', 'again');
  perform t.fails(format('select public.respond_addon(%L, true)', a2), 'This request is no longer open.');
  perform t.eq(public.respond_addon(a1, true), 'accepted', 'accepted');
  perform t.eq(public.respond_addon(a1, true), 'accepted', 'accepted twice');
  perform t.as_user(cust);
  j := public.addons_for_ride(ride);
  perform t.eq((select x ->> 'decline_reason' from jsonb_array_elements(j -> 'addons') x where x ->> 'status' = 'declined'), 'Booked at a wedding.', 'the customer sees why');

  -- Another customer at the same time: the partner is booked, so it is not offered and cannot be asked for.
  perform t.as_user(other);
  perform t.eq((select count(*) from jsonb_array_elements(public.addons_for_ride(ride2) -> 'offers') o
                where o ->> 'title' = 'Arrival portraits')::int, 0, 'a booked partner is not offered');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 33900)', ride2, photo, 'addon-key-04'),
    'This partner is booked at that time. Choose another.');
  -- Two waiting requests at the same time: accepting the second is refused once the first is booked.
  a3 := (public.request_addon(ride2, makeup, null, 'addon-key-05', 16950) ->> 'id')::uuid;
  perform t.as_super();
  update public.ride_addons set starts_at = (select starts_at from public.ride_addons where id = a1),
    ends_at = (select ends_at from public.ride_addons where id = a1) where id = a3;
  perform t.as_user(studio);
  perform t.fails(format('select public.respond_addon(%L, true)', a3), 'You already have an add-on booked at that time.');

  -- Cancelling: the customer, free until 24 hours before; the partner with a reason; the desk with a reason.
  perform t.as_user(other);
  perform t.eq(public.cancel_addon(a3) ->> 'status', 'cancelled', 'a waiting request is cancelled for free');
  perform t.eq((public.cancel_addon(a3) ->> 'already')::boolean, true, 'twice is fine');
  perform t.fails(format('select public.cancel_addon(%L)', a1), 'This add-on was not found.');
  perform t.as_super();
  update public.ride_addons set starts_at = now() + interval '23 hours', ends_at = now() + interval '24 hours' where id = a1;
  perform t.as_user(cust);
  perform t.eq((public.addons_for_ride(ride) -> 'addons' -> 0 ->> 'can_cancel')::boolean, false, 'too late to cancel here');
  perform t.eq(public.addons_for_ride(ride) -> 'addons' -> 0 ->> 'cancel_message',
    'Less than 24 hours to go: ask the desk to cancel it.', 'and why');
  perform t.fails(format('select public.cancel_addon(%L)', a1), 'Less than 24 hours to go: ask the desk to cancel it.');
  perform t.as_user(studio);
  perform t.fails(format('select public.cancel_addon(%L, %L)', a1, ' x '), 'Say why, so the customer knows.');
  perform t.fails(format('select public.complete_addon(%L)', a1), 'You can mark it done once it has started.');
  perform t.as_user(adm);
  perform t.fails(format('select public.cancel_addon(%L)', a1), 'Say why, so the customer knows.');
  j := public.admin_addons(true);
  perform t.eq(jsonb_array_length(j), 1, 'the desk sees the open one');
  perform t.eq(j -> 0 ->> 'customer_email', 'customer@example.test', 'with the customer''s email');
  perform t.eq(jsonb_array_length(public.admin_addons(false)), 3, 'and all');

  -- Done once it has started; only accepted ones.
  perform t.as_super();
  update public.ride_addons set starts_at = now() - interval '1 hour', ends_at = now() where id = a1;
  perform t.as_user(studio);
  perform t.fails(format('select public.cancel_addon(%L, %L)', a1, 'Ill today.'), 'It has started: mark it done instead.');
  perform t.fails(format('select public.complete_addon(%L)', a2), 'Only an accepted add-on can be marked done.');
  perform t.eq(public.complete_addon(a1), 'completed', 'done');
  perform t.eq(public.complete_addon(a1), 'completed', 'done twice');
  perform t.as_user(adm);
  perform t.fails(format('select public.cancel_addon(%L, %L)', a1, 'Customer asked.'), 'This add-on is no longer open.');

  -- The partner withdraws an accepted one with a reason, before it starts.
  perform t.as_user(other);
  a3 := (public.request_addon(ride2, photo, null, 'addon-key-06', 33900) ->> 'id')::uuid;
  perform t.as_user(studio);
  perform public.respond_addon(a3, true);
  perform public.cancel_addon(a3, 'Camera broke.');
  perform t.eq((select cancelled_by || ': ' || cancel_reason from public.ride_addons where id = a3), 'provider: Camera broke.',
    'withdrawn by the partner');

  -- Cancelling the ride cancels its open add-ons.
  perform t.as_user(other);
  a3 := (public.request_addon(ride2, photo, null, 'addon-key-07', 33900) ->> 'id')::uuid;
  perform public.cancel_ride(ride2, 0);
  perform t.eq((select status || ' by ' || cancelled_by || ': ' || cancel_reason from public.ride_addons where id = a3),
    'cancelled by system: The ride was cancelled.', 'gone with the ride');
  perform t.eq((public.addons_for_ride(ride2) ->> 'can_add')::boolean, false, 'nothing more on a cancelled ride');
  perform t.eq(jsonb_array_length(public.addons_for_ride(ride2) -> 'offers'), 0, 'and nothing offered');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 33900)', ride2, photo, 'addon-key-08'),
    'Add-ons can only be added before the ride begins.');

  -- A request nobody answers expires.
  perform t.as_user(cust);
  ride3 := (public.book_ride(trip || jsonb_build_object('pickup_at', pickup + interval '1 day'), 'addon-ride-3',
    (public.quote_ride(trip || jsonb_build_object('pickup_at', pickup + interval '1 day')) ->> 'total_minor')::bigint)
    ->> 'ride_id')::uuid;
  a3 := (public.request_addon(ride3, photo, null, 'addon-key-09', 33900) ->> 'id')::uuid;
  perform t.as_super();
  perform t.eq(public.addons_tick(), 0, 'nothing is due');
  update public.ride_addons set respond_by = now() - interval '1 minute' where id = a3;
  perform t.as_user(studio);
  perform t.fails(format('select public.respond_addon(%L, true)', a3), 'This request has expired.');
  perform t.as_super();
  perform t.eq(public.addons_tick(), 1, 'one expired');
  perform t.eq((select status from public.ride_addons where id = a3), 'expired', 'expired');

  -- Drop-off offers do not fit an hourly ride.
  perform t.as_user(cust);
  hourly := jsonb_build_object('category', 'black_suv', 'kind', 'hourly', 'mode', 'reserve', 'pickup', yorkville,
    'pickup_at', pickup + interval '3 days', 'hours', 3, 'passengers', 2, 'bags', 1);
  hride := (public.book_ride(hourly, 'addon-ride-4', (public.quote_ride(hourly) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.eq((select string_agg(o ->> 'title', ',') from jsonb_array_elements(public.addons_for_ride(hride) -> 'offers') o),
    'Makeup before you leave', 'only what happens at the pickup');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 33900)', hride, photo, 'addon-key-10'),
    'This happens at the drop-off, and this ride has none.');

  -- An expired document takes the partner's offers away, and they cannot accept.
  a3 := (public.request_addon(hride, makeup, null, 'addon-key-11', 16950) ->> 'id')::uuid;
  perform t.as_super();
  update public.partner_documents set expires_on = public.toronto_today() - 1 where owner_id = studio and doc_type = 'background_check';
  perform t.as_user(cust);
  perform t.eq(jsonb_array_length(public.addons_for_ride(ride3) -> 'offers'), 0, 'not offered');
  perform t.as_user(studio);
  perform t.fails(format('select public.respond_addon(%L, true)', a3),
    'Not ready: Police background check. Upload it in Documents, or wait for the desk to approve it.');
  perform t.as_super();
  update public.partner_documents set expires_on = current_date + 365 where owner_id = studio and doc_type = 'background_check';

  -- The desk hides an offer (with a note the partner sees); it is no longer offered or asked for.
  perform t.as_user(studio);
  perform t.fails(format('select public.admin_hide_offer(%L, true, %L)', makeup, 'No.'), 'This is for admins.');
  perform t.fails('select public.admin_offers()', 'This is for admins.');
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_hide_offer(%L, true, %L)', makeup, ' '), 'Say why, so the partner knows.');
  perform public.admin_hide_offer(makeup, true, 'Add photos of your work first.');
  j := public.admin_offers();
  perform t.eq(jsonb_array_length(j), 4, 'the desk sees every offer');
  perform t.eq((select o ->> 'provider_email' from jsonb_array_elements(j) o where (o ->> 'id')::uuid = makeup),
    'studio@example.test', 'with who offers it');
  perform t.eq((select (o ->> 'open_requests')::int from jsonb_array_elements(j) o where (o ->> 'id')::uuid = makeup), 1,
    'and how many requests are open');
  perform t.eq((select action from public.audit_log order by id desc limit 1), 'offer.hide', 'audited');
  perform t.as_user(cust);
  perform t.eq((select string_agg(o ->> 'title', ',') from jsonb_array_elements(public.addons_for_ride(ride3) -> 'offers') o),
    'Arrival portraits', 'hidden from customers');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 16950)', ride3, makeup, 'addon-key-12'),
    'This offer is not available any more.');
  perform t.as_user(studio);
  perform t.eq((select o ->> 'hidden_note' from jsonb_array_elements(public.my_service_desk() -> 'offers') o
                where (o ->> 'id')::uuid = makeup), 'Add photos of your work first.', 'the partner sees the note');
  -- The partner switches one off: it is no longer offered.
  perform public.save_offer(offer || jsonb_build_object('id', photo, 'active', false));
  perform t.as_user(cust);
  perform t.eq(jsonb_array_length(public.addons_for_ride(ride3) -> 'offers'), 0, 'switched off');
  perform t.as_user(studio);
  perform public.save_offer(offer || jsonb_build_object('id', photo));
  perform t.as_user(adm);
  perform public.admin_hide_offer(makeup, false);
  perform t.eq((select hidden_note from public.service_offers where id = makeup), null::text, 'shown again, note cleared');

  -- A chef with the certificate can offer dinner; a partner cannot ask for their own offer.
  perform t.as_super();
  insert into public.partner_applications (applicant_id, kind, display_name, phone, status, reviewed_at)
  values (chef, 'services', 'Casey Moreau', '4165550102', 'approved', now());
  perform t.docs(chef, array['background_check', 'liability_insurance', 'food_handler']);
  perform t.as_user(chef);
  dinner := public.save_offer(offer || '{"category": "chef", "title": "Dinner for two"}');
  perform t.as_user(cust);
  perform t.eq((select o ->> 'provider_name' from jsonb_array_elements(public.addons_for_ride(ride3) -> 'offers') o
                where (o ->> 'id')::uuid = dinner), 'Casey Moreau', 'a chef is offered');
  perform t.as_user(studio);
  perform t.fails(format('select public.addons_for_ride(%L)', ride3), 'This ride was not found.');
  -- A partner booking a ride of their own is not offered their own work.
  ride := (public.book_ride(trip, 'addon-ride-5', (public.quote_ride(trip) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.eq((select string_agg(o ->> 'title', ',') from jsonb_array_elements(public.addons_for_ride(ride) -> 'offers') o),
    'Dinner for two', 'only others'' offers');
  perform t.fails(format('select public.request_addon(%L, %L, null, %L, 33900)', ride, photo, 'addon-key-13'),
    'This offer is not available any more.');
  -- Up to 20 offers each.
  perform t.as_user(chef);
  for i in 2..20 loop perform public.save_offer(offer || jsonb_build_object('title', 'Dinner ' || i, 'active', false)); end loop;
  perform t.fails(format('select public.save_offer(%L)', offer), 'You can have up to 20 offers. Change or switch off one you have.');

  -- Nothing here is callable by someone signed out.
  perform t.as_user(null);
  perform t.fails('select public.my_service_desk()', 'permission denied for function my_service_desk');
  perform t.fails('select public.addons_tick()', 'permission denied for function addons_tick');
  perform t.as_user(cust);
  perform t.fails('select public.addons_tick()', 'permission denied for function addons_tick');
  perform t.fails(format('select public.addon_tax(%s)', 100), 'permission denied for function addon_tax');
end $$;

rollback;
