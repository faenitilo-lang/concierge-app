-- Phase 2: applying, documents, the desk's review, partners' cars, pairing, availability.
begin;
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000e1', 'owner@example.test', '{"full_name": "Jordan Price"}'),
  ('00000000-0000-0000-0000-0000000000e2', 'ownerdriver@example.test', '{"full_name": "Casey Morgan"}');

-- Files a person has uploaded (storage does this on Supabase).
create function t.upload(p uuid) returns text language sql security definer as $$
  insert into storage.objects (bucket_id, name, owner)
  values ('partner-documents', p::text || '/' || gen_random_uuid()::text || '.pdf', p) returning name
$$;
grant execute on function t.upload(uuid) to authenticated;
-- Documents use Toronto dates.
create function t.today() returns date language sql security definer as $$ select public.toronto_today() $$;
grant execute on function t.today() to authenticated;

do $$
declare
  d1 uuid := '00000000-0000-0000-0000-0000000000d1';
  d2 uuid := '00000000-0000-0000-0000-0000000000d2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  own uuid := '00000000-0000-0000-0000-0000000000e1';
  od uuid := '00000000-0000-0000-0000-0000000000e2';
  app uuid;
  res jsonb;
  f text;
  doc uuid;
  docs uuid[] := '{}';
  car uuid;
  pairing uuid;
begin
  -- Applying: what is wrong is said; nothing else may be sent.
  perform t.as_user(d1);
  perform t.fails($q$select public.apply_as_partner('{"kind": "pilot"}')$q$, 'Choose how you want to work with CONCIERGE.');
  perform t.fails($q$select public.apply_as_partner('{"kind": "chauffeur", "display_name": "Sam"}')$q$,
    'Enter a phone number the desk can reach you on.');
  perform t.fails($q$select public.apply_as_partner('{"kind": "fleet", "display_name": "Sam", "phone": "416 555 0101"}')$q$,
    'Enter your company''s name.');
  perform t.fails($q$select public.apply_as_partner('{"kind": "chauffeur", "display_name": "Sam", "phone": "416 555 0101", "status": "approved"}')$q$,
    'The field status cannot be sent here.');
  res := public.apply_as_partner('{"kind": "chauffeur", "display_name": "Sam", "phone": "416 555 0101"}');
  app := (res ->> 'id')::uuid;
  perform t.eq((public.apply_as_partner('{"kind": "chauffeur", "display_name": "Sam", "phone": "416 555 0101"}') ->> 'already')::boolean,
    true, 'the same application twice is one');
  res := public.partner_status();
  perform t.eq(res -> 'application' ->> 'status', 'submitted', 'submitted');
  perform t.eq((select jsonb_agg(x ->> 'state') from jsonb_array_elements(res -> 'documents') x),
    '["missing", "missing", "missing"]'::jsonb, 'three documents missing');

  -- Documents: the file must be in the person's own folder of the bucket.
  perform t.fails(format('select public.add_document(%L, %L, %L)', 'drivers_licence', d1::text || '/00000000-0000-0000-0000-000000000000.pdf',
    t.today() + 100), 'The file was not uploaded. Try again.');
  perform t.fails(format('insert into storage.objects (bucket_id, name) values (%L, %L)', 'partner-documents',
    d2::text || '/x.pdf'), 'new row violates row-level security policy for table "objects"');
  f := t.upload(d1);
  perform t.fails(format('select public.add_document(%L, %L, %L)', 'drivers_licence', f, t.today() - 1),
    'This document has expired. Upload a current one.');
  perform t.fails(format('select public.add_document(%L, %L, %L)', 'vehicle_insurance', f, t.today() + 100),
    'Choose the car this document is for.');
  doc := public.add_document('drivers_licence', f, t.today() + 100);
  perform t.eq(public.add_document('drivers_licence', f, t.today() + 100), doc, 'same upload twice is one document');
  docs := docs || doc;
  -- Another person's file cannot be claimed as yours.
  perform t.fails(format('select public.add_document(%L, %L, %L)', 'vfh_licence', t.upload(other), t.today() + 100),
    'The file was not uploaded. Try again.');
  docs := docs || public.add_document('vfh_licence', t.upload(d1), t.today() + 200);
  docs := docs || public.add_document('background_check', t.upload(d1), t.today() + 300);
  -- Someone else cannot see these files or rows.
  perform t.as_user(other);
  perform t.eq((select count(*) from storage.objects where name not like other::text || '/%')::int, 0, 'others see no one else''s files');
  perform t.eq((select count(*) from public.partner_documents)::int, 0, 'others see no documents');
  perform t.fails(format('select public.admin_review_document(%L, true)', doc), 'This is for admins.');

  -- The desk: cannot approve the application before the documents; a rejection needs a reason.
  perform t.as_user(adm);
  perform t.eq((select count(*) from storage.objects where bucket_id = 'partner-documents' and name like d1::text || '/%')::int, 3,
    'the desk sees the files');
  perform t.eq(jsonb_array_length(public.admin_applications()), 1, 'one application waiting');
  perform t.fails(format('select public.admin_review_application(%L, %L)', app, 'approve'),
    'Not approved yet: Driver''s licence (Ontario G), Toronto vehicle-for-hire driver licence, Police background check.');
  perform t.fails(format('select public.admin_review_document(%L, false)', docs[3]), 'Say what is wrong, so they can fix it.');
  perform public.admin_review_document(docs[1], true);
  perform public.admin_review_document(docs[2], true);
  perform public.admin_review_document(docs[3], false, 'The check is older than 6 months.');
  perform t.fails(format('select public.admin_review_application(%L, %L)', app, 'changes'), 'Say why, so they know what to do.');
  perform public.admin_review_application(app, 'changes', 'Please upload a recent police check.');

  perform t.as_user(d1);
  res := public.partner_status();
  perform t.eq(res -> 'application' ->> 'status', 'changes_requested', 'changes requested');
  perform t.eq(res -> 'documents' -> 2 ->> 'state', 'rejected', 'rejected shown');
  perform t.eq(res -> 'documents' -> 2 ->> 'note', 'The check is older than 6 months.', 'with the reason');
  docs := docs || public.add_document('background_check', t.upload(d1), t.today() + 300);
  perform public.apply_as_partner('{"kind": "chauffeur", "display_name": "Sam O.", "phone": "416 555 0101"}');

  perform t.as_user(adm);
  perform public.admin_review_document(docs[4], true);
  perform public.admin_review_application(app, 'approve');
  perform t.fails(format('select public.admin_review_application(%L, %L)', app, 'approve'), 'This application has already been decided.');
  perform t.eq((select role from public.profiles where id = d1), 'chauffeur', 'now a chauffeur');
  perform t.eq((select display_name from public.chauffeurs where id = d1), 'Sam O.', 'with the name sent');
  perform t.eq((select count(*) from public.audit_log where action like 'document.%' or action like 'application.%')::int, 6, 'audited');

  -- Approved, but no car yet.
  perform t.as_user(d1);
  perform t.fails('select public.set_online(true)', 'You have no car to drive yet.');

  -- A car owner applies (no personal documents needed), adds a car; the desk approves it only with its documents.
  perform t.as_user(own);
  app := (public.apply_as_partner('{"kind": "vehicle_owner", "display_name": "Price Cars", "phone": "+1 647 555 0199"}') ->> 'id')::uuid;
  perform t.fails($q$select public.partner_save_vehicle('{"category": "black_suv"}')$q$,
    'Cars are added once your application as an owner is approved.');
  perform t.as_user(adm);
  perform public.admin_review_application(app, 'approve');
  perform t.eq((select role from public.profiles where id = own), 'provider', 'a provider');
  perform t.as_user(own);
  perform t.fails($q$select public.partner_save_vehicle('{"category": "black_suv", "make": "Cadillac", "model": "Escalade", "colour": "Black", "plate": "CNCG 01", "year": 1975}')$q$,
    'Enter the car''s model year.');
  car := public.partner_save_vehicle('{"category": "black_suv", "make": "Cadillac", "model": "Escalade", "colour": "Black", "plate": "cncg 01", "year": 2025}');
  perform t.eq((select plate from public.vehicles where id = car), 'CNCG01', 'plate cleaned');
  perform t.eq((select seats from public.vehicles where id = car), 6, 'seats from the class');
  perform public.add_document('vehicle_registration', t.upload(own), t.today() + 300, car);
  perform t.as_user(other);
  perform t.fails(format('select public.add_document(%L, %L, %L, %L)', 'vehicle_insurance', t.upload(other), t.today() + 300, car),
    'That car was not found.');
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_approve_vehicle(%L, true)', car),
    'Not approved yet: Vehicle registration (ownership), Commercial vehicle insurance, Safety inspection certificate.');
  perform t.as_user(own);
  perform public.add_document('vehicle_insurance', t.upload(own), t.today() + 300, car);
  perform public.add_document('vehicle_inspection', t.upload(own), t.today() + 300, car);
  perform t.as_user(adm);
  for doc in select id from public.partner_documents where vehicle_id = car loop
    perform public.admin_review_document(doc, true);
  end loop;
  perform public.admin_approve_vehicle(car, true);
  perform t.as_user(own);
  perform t.fails(format('select public.partner_save_vehicle(%L)', jsonb_build_object('id', car, 'category', 'black_suv',
    'make', 'Cadillac', 'model', 'Escalade', 'colour', 'White', 'plate', 'CNCG01', 'year', 2025)),
    'This car is approved. Ask the desk to change it.');

  -- Pairing: only an approved chauffeur can be invited; the invitation is answered by them.
  perform t.fails(format('select public.invite_driver(%L, %L)', car, 'other@example.test'),
    'Nobody with that email drives with CONCIERGE yet.');
  pairing := public.invite_driver(car, 'DRIVER1@example.test');
  perform t.fails(format('select public.invite_driver(%L, %L)', car, 'driver1@example.test'),
    'An invitation for this car is already waiting. Cancel it first.');
  perform t.eq(public.partner_status() -> 'vehicles' -> 0 ->> 'invited_name', 'Sam O.', 'owner sees who is invited');
  perform t.as_user(d1);
  perform t.eq(public.partner_status() -> 'invitations' -> 0 ->> 'owner_name', 'Price Cars', 'driver sees the owner');
  perform t.eq(public.answer_pairing(pairing, true), 'accepted', 'accepted');
  perform t.eq(public.answer_pairing(pairing, true), 'accepted', 'accepting twice is a no-op');
  res := public.set_online(true, 43.67, -79.39);
  perform t.eq((res ->> 'online')::boolean, true, 'Sam drives the owner''s car');

  -- A document that has expired stops the chauffeur going online (and being offered rides).
  perform t.as_super();
  update public.partner_documents set expires_on = t.today() - 1 where owner_id = d1 and doc_type = 'vfh_licence';
  perform t.as_user(d1);
  perform public.set_online(false);
  perform t.fails('select public.set_online(true)',
    'Not ready to drive: Toronto vehicle-for-hire driver licence. Upload it in Documents, or wait for the desk to approve it.');
  perform t.eq((select x ->> 'state' from jsonb_array_elements(public.partner_status() -> 'documents') x
    where x ->> 'doc_type' = 'vfh_licence'), 'expired', 'shown as expired');
  -- Renewing: the new one counts once approved.
  doc := public.add_document('vfh_licence', t.upload(d1), t.today() + 700);
  perform t.as_user(adm);
  perform public.admin_review_document(doc, true);
  perform t.as_user(d1);
  perform public.set_online(true);

  -- The owner cannot take the car back while it has a ride booked.
  perform t.as_super();
  insert into public.rides (customer_id, idempotency_key, category, kind, mode, pickup, dropoff, pickup_at, passengers,
    bags, km, minutes, lines, subtotal_minor, tax_minor, total_minor, cancel_fee_minor, free_cancel_minutes, status,
    chauffeur_id, vehicle_id)
  values (other, 'key-sup-01', 'black_suv', 'trip', 'reserve', '{"label":"A","address":"a","lat":43.6,"lng":-79.4}',
    '{"label":"B","address":"b","lat":43.7,"lng":-79.5}', now() + interval '1 day', 1, 0, 10, 20, '[]', 100, 13, 113, 0, 60,
    'accepted', d1, car);
  perform t.as_user(own);
  perform t.fails(format('select public.end_pairing(%L)', car), 'This car has a ride booked. Finish it or give it back first.');
  perform t.as_super();
  update public.rides set status = 'completed' where idempotency_key = 'key-sup-01';
  perform t.as_user(own);
  perform public.end_pairing(car);
  perform t.as_super();
  perform t.eq((select chauffeur_id from public.vehicles where id = car), null::uuid, 'car has no driver');
  perform t.eq((select online from public.chauffeurs where id = d1), false, 'the driver is offline without a car');

  -- An owner-driver drives their own car from the start.
  perform t.as_user(od);
  app := (public.apply_as_partner('{"kind": "owner_driver", "display_name": "Casey", "phone": "4165550123"}') ->> 'id')::uuid;
  perform t.give_documents(od);
  perform t.as_user(adm);
  perform public.admin_review_application(app, 'approve');
  perform t.as_user(od);
  car := public.partner_save_vehicle('{"category": "executive", "make": "Mercedes-Benz", "model": "S 580", "colour": "Black", "plate": "EXEC1", "year": 2026}');
  perform t.eq(public.partner_status() -> 'vehicles' -> 0 ->> 'driver_is_me', 'true', 'owner-driver drives it');
end $$;
rollback;

-- Availability: a reservation goes to a chauffeur who takes reservations at that hour, even offline; not to one
-- who does not.
begin;
do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  d1 uuid := '00000000-0000-0000-0000-0000000000d1';
  d2 uuid := '00000000-0000-0000-0000-0000000000d2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  v uuid;
  -- Next Saturday 20:00 Toronto.
  at timestamptz := ((date_trunc('week', now() at time zone 'America/Toronto') + interval '5 days 20 hours')
                     at time zone 'America/Toronto') + case when now() > ((date_trunc('week', now() at time zone 'America/Toronto')
                     + interval '5 days 18 hours') at time zone 'America/Toronto') then interval '7 days' else interval '0' end;
  draft jsonb;
  ride uuid;
begin
  perform t.as_user(adm);
  perform public.admin_make_chauffeur(d1, 'Sam');
  perform public.admin_make_chauffeur(d2, 'Robin');
  perform t.give_documents(d1);
  perform t.give_documents(d2);
  perform public.admin_approve_chauffeur(d1, true);
  perform public.admin_approve_chauffeur(d2, true);
  v := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', d1, 'category', 'black_suv', 'make', 'Cadillac',
    'model', 'Escalade', 'colour', 'Black', 'plate', 'A1', 'seats', 6, 'bags', 6));
  perform public.admin_approve_vehicle(v, true);
  v := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', d2, 'category', 'black_suv', 'make', 'GMC',
    'model', 'Yukon', 'colour', 'Black', 'plate', 'B2', 'seats', 6, 'bags', 6));
  perform public.admin_approve_vehicle(v, true);

  -- Sam takes Saturday evenings; Robin only Monday mornings. Both offline.
  perform t.as_user(d1);
  perform t.fails($q$select public.set_availability('[{"weekday": 6, "start_minute": 1080, "end_minute": 1440}, {"weekday": 6, "start_minute": 1200, "end_minute": 1300}]')$q$,
    'Two of your windows overlap on the same day.');
  perform t.fails($q$select public.set_availability('[{"weekday": 6, "start_minute": 1200, "end_minute": 1100}]')$q$,
    'Each window must end after it starts, within the day.');
  perform t.eq(public.set_availability('[{"weekday": 6, "start_minute": 1080, "end_minute": 1440}]'), 1, 'Sam: Saturday 18:00 to midnight');
  perform t.as_user(d2);
  perform public.set_availability('[{"weekday": 1, "start_minute": 360, "end_minute": 720}]');

  perform t.as_user(cust);
  draft := jsonb_build_object('category', 'black_suv', 'mode', 'reserve', 'pickup_at', at,
    'pickup', '{"label": "A", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "B", "address": "6301 Silver Dart Dr, Mississauga", "lat": 43.6813, "lng": -79.6127}'::jsonb);
  ride := (public.book_ride(draft, 'key-av-01', (public.quote_ride(draft) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.as_super();
  perform t.eq((select chauffeur_id from public.offers where ride_id = ride and status = 'pending'), d1, 'offered to Sam, available then');
  -- Sam declines: Robin is not available then, so it keeps searching (a reservation never ends as no_driver here).
  perform t.as_user(d1);
  perform public.respond_offer((select id from public.offers where ride_id = ride and status = 'pending'), false);
  perform t.as_super();
  perform t.eq((select status::text from public.rides where id = ride), 'searching', 'still searching');
end $$;
rollback;
