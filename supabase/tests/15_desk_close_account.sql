-- Phase 12: the desk closes an account for someone who cannot use the app.
begin;

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000f1', 'leaving@example.test', '{"full_name": "Morgan Hale"}'),
  ('00000000-0000-0000-0000-0000000000f2', 'desk2@example.test', '{"full_name": "Drew Quinn"}'),
  ('00000000-0000-0000-0000-0000000000f3', 'former@example.test', '{"full_name": "Kit Vale"}');

-- Fails with exactly this message when run as the service role (the edge function).
create function t.service_fails(p_sql text, p_msg text) returns void language plpgsql as $$
declare
  m text;
begin
  execute 'set local role service_role';
  begin
    execute p_sql;
  exception when others then
    m := sqlerrm;
  end;
  execute 'reset role';
  if m is null then raise exception 'expected "%", but it worked: %', p_msg, p_sql; end if;
  if m <> p_msg then raise exception 'expected "%", got "%": %', p_msg, m, p_sql; end if;
end $$;

do $$
declare
  x uuid := '00000000-0000-0000-0000-0000000000f1';
  adm2 uuid := '00000000-0000-0000-0000-0000000000f2';
  gone uuid := '00000000-0000-0000-0000-0000000000f3';
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  trip jsonb := jsonb_build_object('category', 'black_suv', 'kind', 'trip', 'mode', 'reserve',
    'pickup', '{"label": "Yorkville Avenue", "address": "100 Yorkville Ave, Toronto", "lat": 43.6708, "lng": -79.3935}'::jsonb,
    'dropoff', '{"label": "Union Station", "address": "65 Front St W, Toronto", "lat": 43.6453, "lng": -79.3806}'::jsonb,
    'pickup_at', now() + interval '5 hours', 'passengers', 2, 'bags', 0);
  r uuid;
  j jsonb; j2 jsonb; j3 jsonb;
begin
  perform t.as_super();
  update public.profiles set phone = '+1 416 555 0100' where id = x;
  update public.profiles set role = 'admin' where id = adm2;
  update public.profiles set role = 'admin', closed_at = now() where id = gone;

  -- Reading where an account stands: admins only.
  perform t.as_user(cust);
  perform t.fails(format('select public.admin_account(%L)', x), 'This is for admins.');
  perform t.as_user(x);
  r := (public.book_ride(trip, 'desk-close-1', (public.quote_ride(trip) ->> 'total_minor')::bigint) ->> 'ride_id')::uuid;
  perform t.as_user(adm);
  j := public.admin_account(x);
  perform t.eq(j ->> 'name', 'Morgan Hale', 'the name');
  perform t.eq(j ->> 'role', 'customer', 'the role');
  perform t.eq(j -> 'closed_at', 'null'::jsonb, 'open');
  perform t.eq(j -> 'blockers',
    '["You have a ride still to come. Cancel it, or close your account once it is over."]'::jsonb, 'what stops it');
  perform t.fails(format('select public.admin_account(%L)', gen_random_uuid()), 'That account was not found.');

  -- Only the edge function (the service role) closes, and only for an admin.
  perform t.fails(format('select public.desk_close_account(%L, %L, %L)', adm, x, 'Asked by email.'),
    'permission denied for function desk_close_account');
  perform t.as_super();
  perform t.service_fails(format('select public.desk_close_account(%L, %L, %L)', cust, x, 'Asked by email.'), 'This is for admins.');
  perform t.service_fails(format('select public.desk_close_account(%L, %L, %L)', gone, x, 'Asked by email.'), 'This is for admins.');
  perform t.service_fails(format('select public.desk_close_account(%L, %L, %L)', adm, adm, 'Asked by email.'),
    'Another admin closes a desk account.');
  perform t.service_fails(format('select public.desk_close_account(%L, %L, %L)', adm, adm2, 'Asked by email.'),
    'This is a desk account: take the admin role away first.');
  perform t.service_fails(format('select public.desk_close_account(%L, %L, %L)', adm, gen_random_uuid(), 'Asked by email.'),
    'That account was not found.');
  perform t.service_fails(format('select public.desk_close_account(%L, %L, %L)', adm, x, '  a  '), 'Say why the account is closed.');
  perform t.service_fails(format('select public.desk_close_account(%L, %L, null)', adm, x), 'Say why the account is closed.');
  perform t.service_fails(format('select public.desk_close_account(%L, %L, %L)', adm, x, repeat('x', 501)),
    'The reason can be up to 500 characters.');
  -- The same rules as in the app: nothing still to come.
  perform t.service_fails(format('select public.desk_close_account(%L, %L, %L)', adm, x, 'Asked by email.'),
    'You have a ride still to come. Cancel it, or close your account once it is over.');
  update public.rides set status = 'cancelled' where id = r;

  execute 'set local role service_role';
  j := public.desk_close_account(adm, x, E'  Asked by email\n on 6 Dec;   identity checked. ');
  j2 := public.desk_close_account(adm2, x, 'Asked again.');
  j3 := public.desk_close_account(adm, x, repeat('x', 500));
  execute 'reset role';
  perform t.eq(j, '{"closed": true, "already": false}'::jsonb, 'closed');
  perform t.eq(j2, '{"closed": true, "already": true}'::jsonb, 'twice is harmless');
  perform t.eq(j3, '{"closed": true, "already": true}'::jsonb, 'up to 500 characters');
  perform t.eq((select row(full_name, phone, closed_at is not null)::text from public.profiles where id = x),
    row(null::text, null::text, true)::text, 'the name and phone are gone');
  perform t.eq((select count(*) from public.audit_log where action = 'desk.close_account' and target = x::text), 1::bigint,
    'one desk entry, not one per try');
  perform t.eq((select row(actor, detail ->> 'reason')::text from public.audit_log
                where action = 'desk.close_account' and target = x::text),
    row(adm, 'Asked by email on 6 Dec; identity checked.')::text, 'who closed it and why, tidied');
  perform t.eq((select count(*) from public.audit_log where action = 'close_account' and target = x::text), 1::bigint,
    'and the closing itself');

  perform t.as_user(adm);
  j := public.admin_account(x);
  perform t.eq(j ->> 'closed_at' is not null, true, 'reads as closed');
  perform t.eq(j -> 'blockers', '[]'::jsonb, 'nothing to finish once closed');
  perform t.eq(j -> 'name', 'null'::jsonb, 'no name kept');
end $$;

rollback;
