-- Phase 16: saved places, and the places a customer went recently.
begin;

create function t.trip(p_key text, p_from text, p_to text, p_in interval) returns uuid language sql as $$
  select (public.book_ride(d, p_key, (public.quote_ride(d) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid
  from (select jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve',
    'pickup', jsonb_build_object('label', p_from, 'address', p_from || ', Toronto', 'lat', 43.6708, 'lng', -79.3935),
    'dropoff', jsonb_build_object('label', p_to, 'address', p_to || ', Toronto', 'lat', 43.6453, 'lng', -79.3806),
    'pickup_at', now() + p_in, 'passengers', 2, 'bags', 0) d) x
$$;
grant execute on function t.trip(text, text, text, interval) to authenticated;

create function t.place(p_label text) returns jsonb language sql immutable as $$
  select jsonb_build_object('label', p_label, 'address', p_label || ', Toronto', 'lat', 43.65, 'lng', -79.38)
$$;
grant execute on function t.place(text) to authenticated;

create function t.names(p jsonb) returns text language sql immutable as $$
  select string_agg(x ->> 'name', ',' order by o) from jsonb_array_elements(p -> 'saved') with ordinality e(x, o)
$$;
grant execute on function t.names(jsonb) to authenticated;

create function t.recent(p jsonb) returns text language sql immutable as $$
  select string_agg(x ->> 'label', ',' order by o) from jsonb_array_elements(p -> 'recent') with ordinality e(x, o)
$$;
grant execute on function t.recent(jsonb) to authenticated;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  home uuid; work uuid;
  res jsonb;
  i int;
  old_ride uuid;
begin
  perform t.as_user(null);
  perform t.fails(format('select public.save_place(%L, %L)', 'Home', t.place('Home')), 'permission denied for function save_place');
  perform t.as_user(gen_random_uuid());
  perform t.fails(format('select public.save_place(%L, %L)', 'Home', t.place('Home')), 'Sign in to save a place.');
  perform t.as_user(cust);

  -- Saving: a name, a usable place, and the database's own cleaned copy.
  perform t.eq(public.my_places(), '{"saved": [], "recent": []}'::jsonb, 'nothing yet');
  perform t.fails(format('select public.save_place(%L, %L)', '  ', t.place('Home')), 'Give the place a name.');
  perform t.fails(format('select public.save_place(null, %L)', t.place('Home')), 'Give the place a name.');
  perform t.fails(format('select public.save_place(%L, %L)', repeat('x', 41), t.place('Home')),
    'A name can be up to 40 characters.');
  perform t.fails(format('select public.save_place(%L, %L)', 'Home', '{"label": "Home", "address": "x"}'),
    'Choose a place to save.');
  perform t.fails('select public.save_place(''Home'', null)', 'Choose a place to save.');
  res := public.save_place('  Home  ', t.place('12 Elm St') || '{"extra": "dropped", "label": "  12 Elm St  "}');
  home := (res ->> 'id')::uuid;
  perform t.eq(res ->> 'already', 'false', 'saved');
  res := public.my_places();
  perform t.eq(res #> '{saved,0}', jsonb_build_object('id', home, 'name', 'Home', 'place',
    jsonb_build_object('label', '12 Elm St', 'address', '12 Elm St, Toronto', 'lat', 43.65, 'lng', -79.38)), 'cleaned');
  perform t.eq(public.save_place('Home', t.place('12 Elm St')), jsonb_build_object('id', home, 'already', true), 'twice');

  -- The same name (any case) moves the place; a new name is a new place.
  res := public.save_place('HOME', t.place('40 Bay St'));
  perform t.eq(res, jsonb_build_object('id', home, 'already', false), 'Home moved');
  res := public.my_places();
  perform t.eq((res #>> '{saved,0,name}', res #>> '{saved,0,place,label}'), ('HOME'::text, '40 Bay St'::text), 'renamed and moved');
  perform t.eq(public.save_place('HOME', t.place('41 Bay St')) ->> 'already', 'false', 'only the place changed');
  perform t.eq(public.save_place('Home', t.place('41 Bay St')) ->> 'already', 'false', 'only the name changed');
  perform t.eq(public.my_places() #>> '{saved,0,name}', 'Home', 'renamed');
  perform t.eq(public.save_place('HOME', t.place('41 Bay St')) ->> 'already', 'false', 'and back');
  work := (public.save_place('work', t.place('100 King St W')) ->> 'id')::uuid;
  perform public.save_place('airport hotel', t.place('Fairmont'));
  perform public.save_place('Bar', t.place('Bar'));
  perform t.eq(t.names(public.my_places()), 'airport hotel,Bar,HOME,work', 'by name, any case');
  perform public.remove_place((public.save_place('Bar', t.place('Bar')) ->> 'id')::uuid);

  -- At most ten; moving an existing one is still allowed at ten.
  for i in 4..10 loop perform public.save_place('Place ' || i, t.place('Place ' || i)); end loop;
  perform t.fails(format('select public.save_place(%L, %L)', 'Eleventh', t.place('Eleventh')),
    'You can save up to 10 places. Remove one first.');
  perform t.eq(public.save_place('Home', t.place('42 Bay St')) ->> 'already', 'false', 'moving one at the limit');

  -- Removing: only my own; twice is harmless.
  perform t.as_user(other);
  perform t.eq(public.my_places(), '{"saved": [], "recent": []}'::jsonb, 'only my own');
  perform t.eq(public.remove_place(work), '{"already": true}'::jsonb, 'not theirs to remove');
  perform t.as_user(cust);
  perform t.eq(public.remove_place(work), '{"already": false}'::jsonb, 'removed');
  perform t.eq(public.remove_place(work), '{"already": true}'::jsonb, 'removed twice');
  perform t.eq(jsonb_array_length(public.my_places() -> 'saved'), 9, 'nine left');
  perform t.eq(public.save_place('Eleventh', t.place('Eleventh')) ->> 'already', 'false', 'room again');

  -- Recent: places of my rides in the last 180 days, newest first, at most 5, not ones I saved, each once.
  perform t.trip('saved-trip-1', 'Casa Loma', 'Union Station', interval '2 hours');
  perform t.trip('saved-trip-2', 'Union Station', 'Distillery District', interval '3 hours');
  perform t.trip('saved-trip-3', 'Eleventh', 'Harbourfront', interval '4 hours');
  perform t.trip('saved-trip-4', 'Rogers Centre', 'High Park', interval '5 hours');
  perform t.trip('saved-trip-5', 'Kensington Market', 'The Annex', interval '6 hours');
  old_ride := t.trip('saved-trip-6', 'Old Place', 'Older Place', interval '7 hours');
  perform t.as_super();
  update public.rides set pickup_at = now() - interval '181 days' where id = old_ride;
  perform t.as_user(cust);
  perform t.eq(t.recent(public.my_places()), 'Kensington Market,The Annex,Rogers Centre,High Park,Harbourfront',
    'newest first, five, saved ones left out');
  perform t.eq((public.my_places() #> '{recent,0}') ? 'address', true, 'whole places');
  perform t.as_user(other);
  perform t.eq(public.my_places() -> 'recent', '[]'::jsonb, 'only my rides');

  -- Rides older than 180 days are left out, both ends; a ride's pickup comes before its drop-off.
  old_ride := t.trip('other-trip-old', 'Old Place', 'Older Place', interval '2 hours');
  perform t.as_super();
  update public.rides set pickup_at = now() - interval '181 days' where id = old_ride;
  perform t.as_user(other);
  perform t.eq(public.my_places() -> 'recent', '[]'::jsonb, 'too old');
  perform t.trip('other-trip-1', 'Spot A', 'Spot B', interval '2 hours');
  perform t.trip('other-trip-2', 'Spot C', 'Spot D', interval '3 hours');
  perform t.trip('other-trip-3', 'Spot E', 'Spot F', interval '4 hours');
  perform t.eq(t.recent(public.my_places()), 'Spot E,Spot F,Spot C,Spot D,Spot A', 'the fifth is a pickup');

  -- Nobody reads the table directly.
  perform t.as_user(cust);
  perform t.fails('select * from public.saved_places', 'permission denied for table saved_places');

  -- A copy of my data, then closing the account removes them.
  perform t.as_super();
  res := public.person_data(cust);
  perform t.eq(jsonb_array_length(res -> 'saved_places'), 10, 'ten saved');
  perform t.eq((select count(*)::int from jsonb_array_elements(res -> 'saved_places') x where x ? 'saved_at' and x ? 'place'), 10,
    'with the place and when');
  perform t.eq(public.person_data(other) -> 'saved_places', '[]'::jsonb, 'someone else saved none');
  update public.profiles set closed_at = now() where id = cust;
  perform t.eq((select count(*)::int from public.saved_places where customer_id = cust), 0, 'removed on closing');
  perform t.as_user(cust);
  perform t.fails(format('select public.save_place(%L, %L)', 'Home', t.place('Home')), 'This account is closed.');
end $$;

rollback;
