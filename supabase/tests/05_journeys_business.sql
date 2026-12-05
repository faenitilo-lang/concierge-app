-- Phase 3: bespoke journeys and business accounts with invoices.
begin;
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000b1', 'finance@example.test', '{"full_name": "Morgan Reid"}'),
  ('00000000-0000-0000-0000-0000000000b2', 'assistant@example.test', '{"full_name": "Jamie Cole"}');

-- A finished ride on a chauffeur and car made directly (dispatch is tested in 02).
create function t.finish_ride(p_ride uuid, p_status text default 'completed', p_fee bigint default null)
returns void language plpgsql security definer as $$
declare
  ch uuid := '00000000-0000-0000-0000-0000000000d1';
  v uuid;
begin
  insert into public.chauffeurs (id, display_name, approved) values (ch, 'Sam', true) on conflict do nothing;
  select id into v from public.vehicles where chauffeur_id = ch;
  if v is null then
    insert into public.vehicles (chauffeur_id, category, make, model, colour, plate, seats, bags, approved)
    values (ch, 'black_suv', 'GMC', 'Yukon', 'Black', 'TEST1', 6, 6, true) returning id into v;
  end if;
  if p_status = 'completed' then
    update public.rides set status = 'completed', chauffeur_id = ch, vehicle_id = v, completed_at = now(),
      final_total_minor = total_minor where id = p_ride;
  else
    update public.rides set status = 'cancelled', cancelled_at = now(), cancelled_by = 'customer',
      cancellation_charged_minor = p_fee where id = p_ride;
  end if;
end $$;
grant execute on function t.finish_ride(uuid, text, bigint) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  fin uuid := '00000000-0000-0000-0000-0000000000b1';
  asst uuid := '00000000-0000-0000-0000-0000000000b2';
  yorkville jsonb := '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}';
  pearson jsonb := '{"label": "Pearson T3", "address": "6301 Silver Dart Dr", "lat": 43.6813, "lng": -79.6127}';
  req jsonb;
  j uuid;
  j2 uuid;
  q1 uuid;
  q2 uuid;
  res jsonb;
  acct uuid;
  ride uuid;
  ride2 uuid;
  ride3 uuid;
  first_total bigint;
  inv jsonb;
  quote jsonb;
  draft jsonb;
  today date := public.toronto_today();
begin
  -- Asking for a quote: what is wrong is said; only known fields may be sent.
  perform t.as_user(cust);
  req := jsonb_build_object('occasion', 'wedding', 'pickup', yorkville, 'dropoff', pearson,
    'starts_at', now() + interval '10 days', 'ends_at', now() + interval '10 days 6 hours',
    'passengers', 8, 'bags', 2, 'vehicles', 2, 'notes', 'Two black SUVs for the bridal party, ribbons please.');
  perform t.fails(format('select public.request_journey(%L, %L)', req || '{"status": "booked"}', 'jkey-0001'),
    'The field status cannot be sent here.');
  perform t.fails(format('select public.request_journey(%L, %L)', req || '{"occasion": "party"}', 'jkey-0001'),
    'Choose the occasion.');
  perform t.fails(format('select public.request_journey(%L, %L)', req || jsonb_build_object('starts_at', now() + interval '3 hours',
    'ends_at', null), 'jkey-0001'), 'Bespoke journeys are arranged at least 24 hours ahead. For sooner, book a ride.');
  perform t.fails(format('select public.request_journey(%L, %L)', req || jsonb_build_object('ends_at', now() + interval '9 days'),
    'jkey-0001'), 'The journey must end after it starts, within 14 days.');
  perform t.fails(format('select public.request_journey(%L, %L)', req || '{"notes": "SUV"}', 'jkey-0001'),
    'Tell us about the journey in a few words (up to 1,000 characters).');
  perform t.fails(format('select public.request_journey(%L, %L)', req || '{"pickup": {"lat": 1}}', 'jkey-0001'),
    'Choose where the journey starts.');
  perform t.fails(format('select public.request_journey(%L, %L)', req || '{"passengers": 0}', 'jkey-0001'),
    'Passengers: 1 to 60.');
  res := public.request_journey(req, 'jkey-0001');
  j := (res ->> 'id')::uuid;
  perform t.eq((public.request_journey(req, 'jkey-0001') ->> 'already')::boolean, true, 'the same request twice is one');
  perform t.eq(jsonb_array_length(public.my_journeys()), 1, 'one journey');
  perform t.eq(public.my_journeys() -> 0 ->> 'status', 'requested', 'requested');

  -- Someone else sees nothing and cannot act.
  perform t.as_user(other);
  perform t.eq(jsonb_array_length(public.my_journeys()), 0, 'not someone else''s');
  perform t.fails(format('select public.journey_cancel_terms(%L)', j), 'This journey was not found.');
  perform t.eq((select count(*) from public.journey_requests)::int, 0, 'row level security hides it');

  -- The desk quotes: lines in cents, tax added by the server, at most three open quotes.
  perform t.fails(format('select public.admin_quote_journey(%L, %L)', j, '{}'), 'This is for admins.');
  perform t.as_user(adm);
  quote := jsonb_build_object('category', 'black_suv',
    'lines', jsonb_build_array(jsonb_build_object('label', 'Two Black SUVs, 6 hours', 'amount_minor', 162000),
                               jsonb_build_object('label', 'Ribbons and water', 'amount_minor', 8000)),
    'valid_days', 7, 'cancel_fee_minor', 50000, 'free_cancel_hours', 72, 'note', 'Includes gratuity.');
  perform t.fails(format('select public.admin_quote_journey(%L, %L)', j, quote || '{"total_minor": 1}'),
    'The field total_minor cannot be sent here.');
  perform t.fails(format('select public.admin_quote_journey(%L, %L)', j, quote || '{"lines": [{"label": "", "amount_minor": 5}]}'),
    'Each line needs a description and an amount.');
  perform t.fails(format('select public.admin_quote_journey(%L, %L)', j, quote || '{"lines": [{"label": "Free", "amount_minor": 0}]}'),
    'The quote must be more than $0.');
  perform t.fails(format('select public.admin_quote_journey(%L, %L)', j, quote || '{"valid_days": 31}'),
    'A quote is valid for 1 to 30 days.');
  perform t.fails(format('select public.admin_quote_journey(%L, %L)', j, quote || '{"cancel_fee_minor": 999999}'),
    'The cancellation fee must be between $0 and the quote''s total.');
  q1 := public.admin_quote_journey(j, quote);
  perform t.eq((select total_minor from public.journey_quotes where id = q1), 192100::bigint, '170000 + 13% HST');
  perform t.eq((select lines -> 2 ->> 'label' from public.journey_quotes where id = q1), 'HST 13%', 'tax line added');
  q2 := public.admin_quote_journey(j, quote || '{"lines": [{"label": "Two Black SUVs, 6 hours", "amount_minor": 150000}]}');
  perform public.admin_quote_journey(j, quote);
  perform t.fails(format('select public.admin_quote_journey(%L, %L)', j, quote), 'Withdraw a quote before sending a fourth.');
  perform public.admin_withdraw_quote((select id from public.journey_quotes where request_id = j and id not in (q1, q2)));
  perform t.eq((select count(*) from public.audit_log where action = 'quote_journey')::int, 3, 'quotes audited');

  -- The customer sees open quotes, not withdrawn ones; accepting checks the total they saw.
  perform t.as_user(cust);
  res := public.my_journeys() -> 0;
  perform t.eq(res ->> 'status', 'quoted', 'quoted');
  perform t.eq(jsonb_array_length(res -> 'quotes'), 2, 'two open quotes shown');
  perform t.eq(res ->> 'customer_email', null, 'no email in the customer''s view');
  perform t.fails(format('select public.accept_journey_quote(%L, %s)', q1, 1), 'This quote is CA$1,921.00. Check it and accept again.');
  res := public.accept_journey_quote(q1, 192100);
  perform t.eq(res ->> 'status', 'booked', 'booked');
  perform t.eq((public.accept_journey_quote(q1, 192100) ->> 'already')::boolean, true, 'accepting twice is once');
  perform t.fails(format('select public.accept_journey_quote(%L, %s)', q2, 169500), 'This quote is no longer available.');
  perform t.as_super();
  perform t.eq((select status from public.journey_quotes where id = q2), 'superseded', 'the other quote is superseded');
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_quote_journey(%L, %L)', j, quote), 'This request is no longer waiting for a quote.');
  perform t.fails(format('select public.admin_complete_journey(%L)', j), 'This journey has not started yet.');

  -- Cancelling a booked journey: free until the quote's window, then its fee; the fee shown must match.
  perform t.as_user(cust);
  res := public.journey_cancel_terms(j);
  perform t.eq((res ->> 'fee_minor')::bigint, 0::bigint, 'free 10 days ahead');
  perform t.as_super();
  update public.journey_requests set starts_at = now() + interval '2 days' where id = j;
  perform t.as_user(cust);
  res := public.journey_cancel_terms(j);
  perform t.eq((res ->> 'fee_minor')::bigint, 50000::bigint, 'the fee inside 72 hours');
  perform t.fails(format('select public.cancel_journey(%L, %s)', j, 0), 'The cancellation fee is now CA$500.00. Check it and try again.');
  res := public.cancel_journey(j, 50000, 'Venue changed');
  perform t.eq((res ->> 'fee_minor')::bigint, 50000::bigint, 'cancelled with the fee');
  perform t.eq((public.cancel_journey(j, 0) ->> 'already')::boolean, true, 'cancelling twice is once');

  -- An expired quote cannot be accepted; the desk can close a request with a reason.
  j2 := (public.request_journey(req, 'jkey-0002') ->> 'id')::uuid;
  perform t.as_user(adm);
  q1 := public.admin_quote_journey(j2, quote);
  perform t.as_super();
  update public.journey_quotes set valid_until = now() - interval '1 minute' where id = q1;
  perform t.as_user(cust);
  perform t.eq(public.my_journeys() -> 0 -> 'quotes' -> 0 ->> 'status', 'expired', 'reads as expired');
  perform t.fails(format('select public.accept_journey_quote(%L, %s)', q1, 192100),
    'This quote has expired. Ask the desk for a new one.');
  perform t.as_user(adm);
  perform t.fails(format('select public.admin_close_journey(%L, %L)', j2, ''), 'Say why, so the customer knows.');
  perform public.admin_close_journey(j2, 'No cars free that weekend.');
  perform t.as_user(cust);
  perform t.eq((select x ->> 'closed_note' from jsonb_array_elements(public.my_journeys()) x where (x ->> 'id')::uuid = j2),
    'No cars free that weekend.', 'the customer sees why');

  -- Business accounts: apply, the desk approves, members.
  perform t.as_user(fin);
  perform t.fails($q$select public.apply_business_account('{"name": "A"}')$q$, 'Enter the company name (2 to 120 characters).');
  perform t.fails($q$select public.apply_business_account('{"name": "Northwind Capital", "billing_email": "nope"}')$q$,
    'Enter the email invoices go to.');
  perform t.fails($q$select public.apply_business_account('{"name": "Northwind Capital", "billing_email": "ap@northwind.test", "status": "active"}')$q$,
    'The field status cannot be sent here.');
  acct := public.apply_business_account('{"name": "Northwind Capital", "billing_email": "AP@northwind.test"}');
  perform t.eq(public.apply_business_account('{"name": "Northwind Capital Inc.", "billing_email": "ap@northwind.test"}'), acct,
    'sending again changes the same application');
  perform t.eq(public.my_business_accounts() -> 0 ->> 'status', 'pending', 'pending');
  perform t.fails(format('select public.business_add_member(%L, %L, %L)', acct, 'assistant@example.test', 'booker'),
    'Only an admin of an active account can add people.');
  draft := jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', pearson, 'business_account', acct);
  perform t.fails(format('select public.book_ride(%L, %L, %s)', draft, 'bkey-0001', 1),
    'This business account cannot be used. Choose another way to pay.');

  perform t.as_user(adm);
  perform t.fails(format('select public.admin_set_business_status(%L, %L)', acct, 'suspended'),
    'An account that is pending cannot become suspended.');
  perform public.admin_set_business_status(acct, 'active', null, 15);
  perform t.eq((select payment_terms_days from public.business_accounts where id = acct), 15, 'terms set');

  perform t.as_user(fin);
  perform t.fails(format('select public.business_add_member(%L, %L, %L)', acct, 'nobody@example.test', 'booker'),
    'Nobody with that email has a CONCIERGE account yet. Ask them to sign up first.');
  perform t.eq(public.business_add_member(acct, 'Assistant@example.test', 'booker'), 'added', 'added');
  perform t.eq(public.business_add_member(acct, 'assistant@example.test', 'booker'), 'unchanged', 'same role again');
  perform t.fails(format('select public.business_remove_member(%L, %L)', acct, fin), 'An account needs at least one admin.');
  perform t.fails(format('select public.business_add_member(%L, %L, %L)', acct, 'finance@example.test', 'booker'),
    'An account needs at least one admin.');

  -- A booker books on the account; they see only their own rides on it, and no members or invoices.
  perform t.as_user(asst);
  perform t.fails(format('select public.business_add_member(%L, %L, %L)', acct, 'other@example.test', 'booker'),
    'Only an admin of an active account can add people.');
  perform t.fails(format('select public.business_remove_member(%L, %L)', acct, fin), 'Only an admin can remove people.');
  draft := jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', pearson, 'business_account', acct);
  ride := (public.book_ride(draft, 'bkey-0001', (public.quote_ride(draft) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.eq((select business_account_id from public.rides where id = ride), acct, 'billed to the account');
  res := public.business_overview(acct);
  perform t.eq(res ->> 'role', 'booker', 'booker');
  perform t.eq(jsonb_array_length(res -> 'rides'), 1, 'their ride');
  perform t.eq(jsonb_array_length(res -> 'members'), 0, 'no member list for a booker');
  perform t.as_user(other);
  perform t.fails(format('select public.business_overview(%L)', acct), 'This account was not found.');
  draft := jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', pearson, 'business_account', 'not-a-uuid');
  perform t.fails(format('select public.book_ride(%L, %L, %s)', draft, 'bkey-0009', 1),
    'This business account cannot be used. Choose another way to pay.');

  -- A second ride cancelled with a fee, and a journey on the account that the account's admin sees.
  perform t.as_user(fin);
  draft := jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', pearson, 'business_account', acct);
  ride2 := (public.book_ride(draft, 'bkey-0002', (public.quote_ride(draft) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  ride3 := (public.book_ride(draft, 'bkey-0005', (public.quote_ride(draft) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.eq(jsonb_array_length(public.business_overview(acct) -> 'rides'), 3, 'the admin sees every ride on the account');
  perform t.as_user(asst);
  perform t.eq(jsonb_array_length(public.business_overview(acct) -> 'rides'), 1, 'a booker still sees only their own');
  j := (public.request_journey(req || jsonb_build_object('business_account', acct), 'jkey-0003') ->> 'id')::uuid;
  perform t.as_user(fin);
  perform t.eq((select count(*) from jsonb_array_elements(public.my_journeys()) x where (x ->> 'id')::uuid = j)::int, 1,
    'the account admin sees the booker''s journey');
  perform t.as_user(adm);
  q1 := public.admin_quote_journey(j, quote);
  perform t.as_user(fin);
  perform public.accept_journey_quote(q1, 192100);

  -- Invoicing: completed rides and journeys and fees, once each; numbered; void releases them.
  perform t.as_super();
  perform t.finish_ride(ride);
  perform t.finish_ride(ride2, 'cancelled', 2500);
  perform t.finish_ride(ride3, 'cancelled', 0); -- a free cancellation is not invoiced
  update public.journey_requests set starts_at = now() - interval '1 hour' where id = j;
  perform t.as_user(adm);
  perform public.admin_complete_journey(j);
  perform t.fails(format('select public.admin_issue_invoice(%L, %L)', acct, today + 1),
    'Choose an end date that is not in the future.');
  perform t.fails(format('select public.admin_issue_invoice(%L, %L)', acct, today - 1),
    'Nothing to invoice up to that date.');
  res := public.admin_business_accounts() -> 0;
  perform t.eq((res ->> 'uninvoiced_count')::int, 3, 'three things to invoice');
  inv := public.admin_issue_invoice(acct, today);
  first_total := (inv ->> 'total_minor')::bigint;
  perform t.eq(inv ->> 'number', format('CNC-%s-0001', extract(year from today)), 'first number');
  perform t.eq((inv ->> 'lines')::int, 3, 'three lines');
  perform t.eq((inv ->> 'total_minor')::bigint,
    (select total_minor from public.rides where id = ride) + 2500 + 192100, 'ride + fee + journey');
  perform t.fails(format('select public.admin_issue_invoice(%L, %L)', acct, today),
    'Nothing to invoice up to that date.');
  perform t.eq((select due_on from public.invoices where id = (inv ->> 'id')::uuid), today + 15, 'due in 15 days');

  perform t.as_user(fin);
  perform t.eq(jsonb_array_length(public.business_overview(acct) -> 'invoices'), 1, 'the account admin sees the invoice');
  perform t.as_user(asst);
  perform t.eq(jsonb_array_length(public.business_overview(acct) -> 'invoices'), 0, 'a booker does not');
  perform t.eq((select count(*) from public.invoices)::int, 0, 'nor through the table');

  perform t.as_user(adm);
  perform t.fails(format('select public.admin_void_invoice(%L, %L)', inv ->> 'id', ''), 'Say why it is void.');
  perform public.admin_void_invoice((inv ->> 'id')::uuid, 'Wrong period');
  perform t.fails(format('select public.admin_mark_invoice_paid(%L, %L)', inv ->> 'id', 'CHQ 1001'), 'This invoice is void.');
  inv := public.admin_issue_invoice(acct, today);
  perform t.eq(inv ->> 'number', format('CNC-%s-0002', extract(year from today)), 'numbers never reused');
  perform t.eq((inv ->> 'total_minor')::bigint, first_total, 'voiding released every line to be invoiced again');
  perform t.fails(format('select public.admin_mark_invoice_paid(%L, %L)', inv ->> 'id', ''),
    'Enter the payment reference (cheque, transfer or receipt number).');
  perform public.admin_mark_invoice_paid((inv ->> 'id')::uuid, 'EFT 2026-12-08');
  perform t.fails(format('select public.admin_void_invoice(%L, %L)', inv ->> 'id', 'oops'), 'A paid invoice cannot be voided.');

  -- Suspending an account stops new bookings on it; it needs a reason.
  perform t.fails(format('select public.admin_set_business_status(%L, %L)', acct, 'suspended'), 'Say why, so they know.');
  perform public.admin_set_business_status(acct, 'suspended', 'Unpaid invoices');
  perform t.as_user(asst);
  draft := jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', pearson, 'business_account', acct);
  perform t.fails(format('select public.book_ride(%L, %L, %s)', draft, 'bkey-0003', (public.quote_ride(draft) ->> 'total_minor')::bigint),
    'This business account cannot be used. Choose another way to pay.');

  -- A ride without an account books as before.
  draft := jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', pearson);
  ride := (public.book_ride(draft, 'bkey-0004', (public.quote_ride(draft) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.as_super();
  perform t.eq((select business_account_id from public.rides where id = ride), null::uuid, 'personal ride');

  -- Internal helpers cannot be called by the apps.
  perform t.eq(has_function_privilege('authenticated', 'public.journey_json(public.journey_requests, boolean)', 'execute'),
    false, 'journey_json closed');
  perform t.eq(has_function_privilege('authenticated', 'public.uninvoiced_lines(uuid, date)', 'execute'), false, 'uninvoiced closed');
  perform t.eq(has_function_privilege('anon', 'public.request_journey(jsonb, text)', 'execute'), false, 'anon cannot request');
  perform t.eq(has_function_privilege('authenticated', 'public.request_journey(jsonb, text)', 'execute'), true, 'request open');
end $$;
rollback;
