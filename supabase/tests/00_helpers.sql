-- Test helpers (a schema the migrations never touch). Each test file runs in its own session on a fresh database.
create schema if not exists t;

-- Become a signed-in person (or nobody with null) for the rest of the transaction.
create or replace function t.as_user(p uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(p::text, ''), true);
  if p is null then execute 'set local role anon'; else execute 'set local role authenticated'; end if;
end $$;

create or replace function t.as_super() returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', '', true);
end $$;

create or replace function t.eq(got anycompatible, want anycompatible, what text) returns void language plpgsql as $$
begin
  if got is distinct from want then raise exception 'FAIL %: got %, want %', what, got, want; end if;
end $$;

-- Runs sql and checks it fails with exactly this message.
create or replace function t.fails(sql text, want text) returns void language plpgsql as $$
declare
  msg text;
begin
  begin
    execute sql;
  exception when others then
    get stacked diagnostics msg = message_text;
    if msg is distinct from want then raise exception 'FAIL %: error was "%", want "%"', sql, msg, want; end if;
    return;
  end;
  raise exception 'FAIL %: it worked, want error "%"', sql, want;
end $$;

grant usage on schema t to anon, authenticated;
grant execute on all functions in schema t to anon, authenticated;

-- People: a customer, two chauffeurs, an admin.
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000000c', 'customer@example.test', '{"full_name": "Avery Lane"}'),
  ('00000000-0000-0000-0000-0000000000d1', 'driver1@example.test', '{"full_name": "Sam Ortiz"}'),
  ('00000000-0000-0000-0000-0000000000d2', 'driver2@example.test', '{"full_name": "Robin Hale"}'),
  ('00000000-0000-0000-0000-0000000000aa', 'admin@example.test', '{}'),
  ('00000000-0000-0000-0000-0000000000c2', 'other@example.test', '{}');
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0000-0000000000aa';

-- Gives a person approved, valid driver documents (as if uploaded and reviewed), so they may drive.
create or replace function t.give_documents(p uuid) returns void language sql security definer as $$
  insert into public.partner_documents (owner_id, doc_type, file_path, expires_on, status)
  select p, d, p::text || '/' || gen_random_uuid()::text || '.pdf', current_date + 365, 'approved'
  from unnest(array['drivers_licence', 'vfh_licence', 'background_check']) d
$$;
grant execute on function t.give_documents(uuid) to anon, authenticated;
