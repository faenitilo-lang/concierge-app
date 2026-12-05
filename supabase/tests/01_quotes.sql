-- Quotes: the price before booking, worked out only by the database.
begin;
select t.as_user(null); -- quotes are shown before signing in

do $$
declare
  yorkville jsonb := '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}';
  pearson jsonb := '{"label": "Toronto Pearson, Terminal 3", "address": "6301 Silver Dart Dr, Mississauga", "lat": 43.6813, "lng": -79.6127}';
  nearby jsonb := '{"label": "Bay and Bloor", "address": "2 Bloor St W, Toronto", "lat": 43.6699, "lng": -79.3876}';
  q jsonb;
  km numeric;
  mins int;
begin
  -- A trip: base + km + minutes, never below the minimum; 13% HST; the lines add up to the total.
  q := public.quote_ride(jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', pearson));
  perform t.eq(q -> 'errors', '[]'::jsonb, 'airport trip has no errors');
  km := (q ->> 'km')::numeric;
  mins := (q ->> 'minutes')::int;
  if km not between 22 and 24 then raise exception 'FAIL airport km %', km; end if;
  perform t.eq(mins, round(km / 0.6 + 4)::int, 'minutes from km');
  perform t.eq((q ->> 'subtotal_minor')::bigint, 2500 + round(km * 285)::bigint + mins * 75, 'trip fare formula');
  perform t.eq((q ->> 'tax_minor')::bigint, ((q ->> 'subtotal_minor')::bigint * 1300 + 5000) / 10000, 'tax');
  perform t.eq((q ->> 'total_minor')::bigint, (q ->> 'subtotal_minor')::bigint + (q ->> 'tax_minor')::bigint, 'total');
  perform t.eq((select sum((l ->> 'amount_minor')::bigint) from jsonb_array_elements(q -> 'lines') l),
    (q ->> 'total_minor')::numeric, 'lines add up');
  perform t.eq(q ->> 'distance_source', 'estimate', 'distance is labelled an estimate');
  perform t.eq((q -> 'lines' -> 0 ->> 'label') like '%(estimated)', true, 'fare line says estimated');
  perform t.eq((q ->> 'cancel_fee_minor')::bigint, 2500, 'cancel fee from rates');
  perform t.eq((q ->> 'free_cancel_minutes')::int, 60, 'free cancel window');
  if (q ->> 'pickup_at')::timestamptz not between now() + interval '9 minutes' and now() + interval '11 minutes' then
    raise exception 'FAIL ride now is about 10 minutes out';
  end if;

  -- A short trip pays the minimum fare: 95.00 + 12.35 tax.
  q := public.quote_ride(jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', nearby));
  perform t.eq((q ->> 'subtotal_minor')::bigint, 9500, 'minimum fare');
  perform t.eq((q ->> 'total_minor')::bigint, 10735, 'minimum fare with tax');

  -- By the hour: hours x hourly rate. Prestige 3 h = 885.00 + 115.05.
  q := public.quote_ride(jsonb_build_object('category', 'prestige', 'kind', 'hourly', 'hours', 3, 'pickup', yorkville));
  perform t.eq(q -> 'errors', '[]'::jsonb, 'hourly no errors');
  perform t.eq((q ->> 'total_minor')::bigint, 100005, 'prestige 3 hours');
  perform t.eq(q -> 'lines' -> 0 ->> 'label', 'Prestige by the hour · 3 h, includes 75 km', 'hourly line');
  perform t.eq(q -> 'dropoff', 'null'::jsonb, 'hourly has no destination');

  -- The same sentences as the app's own checks.
  q := public.quote_ride('{"category": "black_suv"}');
  perform t.eq(q -> 'errors', '["Choose a pickup.", "Choose a destination."]'::jsonb, 'missing places');
  q := public.quote_ride(jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', yorkville));
  perform t.eq(q -> 'errors', '["Pickup and destination are the same place."]'::jsonb, 'same place');
  q := public.quote_ride(jsonb_build_object('category', 'executive', 'pickup', yorkville, 'dropoff', pearson, 'passengers', 4));
  perform t.eq(q -> 'errors', '["Executive seats up to 3. Choose Group for more passengers."]'::jsonb, 'seats');
  q := public.quote_ride(jsonb_build_object('category', 'prestige', 'kind', 'hourly', 'hours', 2, 'pickup', yorkville));
  perform t.eq(q -> 'errors', '["Prestige by the hour has a 3-hour minimum."]'::jsonb, 'hourly minimum');
  q := public.quote_ride(jsonb_build_object('category', 'black_suv', 'mode', 'reserve', 'pickup', yorkville, 'dropoff', pearson));
  perform t.eq(q -> 'errors', '["Choose a date and time."]'::jsonb, 'reserve needs a time');
  q := public.quote_ride(jsonb_build_object('category', 'black_suv', 'mode', 'reserve', 'pickup', yorkville, 'dropoff', pearson,
    'pickup_at', now() + interval '30 minutes'));
  perform t.eq(q -> 'errors', '["Reservations need at least 60 minutes. Choose Ride now for sooner."]'::jsonb, 'notice');
  q := public.quote_ride(jsonb_build_object('category', 'black_suv', 'mode', 'reserve', 'pickup', yorkville, 'dropoff', pearson,
    'pickup_at', 'not a time'));
  perform t.eq(q -> 'errors', '["Choose a date and time."]'::jsonb, 'garbage time');
  q := public.quote_ride(jsonb_build_object('category', 'hovercraft', 'pickup', yorkville, 'dropoff', pearson));
  perform t.eq(q -> 'errors', '["Choose a car."]'::jsonb, 'unknown class');
  -- A place without coordinates is not a place; fractional passengers are not a number of people.
  q := public.quote_ride(jsonb_build_object('category', 'black_suv', 'pickup', '{"address": "somewhere"}'::jsonb, 'dropoff', pearson));
  perform t.eq(q -> 'errors', '["Choose a pickup."]'::jsonb, 'place needs coordinates');
  q := public.quote_ride(jsonb_build_object('category', 'black_suv', 'pickup', yorkville, 'dropoff', pearson, 'passengers', 1.5));
  perform t.eq((q ->> 'passengers')::int, 1, 'fractional passengers ignored');
end $$;

-- Anyone may read the rates; nobody but the database may change them directly.
select t.eq((select count(*) from public.rates)::int, 4, 'anon reads rates');
select t.fails($$update public.rates set base_minor = 1$$, 'permission denied for table rates');
select t.fails($$select * from public.rides$$, 'permission denied for table rides');
select t.fails($$select public.book_ride('{}', 'abcdefgh', 0)$$, 'permission denied for function book_ride');
rollback;
