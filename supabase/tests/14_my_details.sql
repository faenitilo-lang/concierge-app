-- Phase 11: a person changes their own name and phone number.
begin;

do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  other uuid := '00000000-0000-0000-0000-0000000000c2';
  d jsonb;
begin
  perform t.as_user(null);
  perform t.fails('select public.my_details()', 'permission denied for function my_details');
  perform t.fails($q$select public.update_my_details('A', null)$q$, 'permission denied for function update_my_details');
  perform t.as_super();
  execute 'set local role authenticated';
  perform t.fails('select public.my_details()', 'Sign in first.');
  perform t.fails($q$select public.update_my_details('A', null)$q$, 'Sign in first.');

  perform t.as_user(cust);
  d := public.my_details();
  perform t.eq(d, '{"name": "Avery Lane", "phone": null, "email": "customer@example.test"}'::jsonb, 'as signed up');

  -- Spaces are tidied; an empty phone is none.
  d := public.update_my_details('  Avery   J.  Lane ', ' +1 (416) 555-0100 ');
  perform t.eq(d ->> 'name', 'Avery J. Lane', 'name tidied');
  perform t.eq(d ->> 'phone', '+1 (416) 555-0100', 'phone kept as typed, trimmed');
  d := public.update_my_details('Avery Lane', '   ');
  perform t.eq(d -> 'phone', 'null'::jsonb, 'phone removed');
  d := public.update_my_details('Avery Lane', null);
  perform t.eq(d -> 'phone', 'null'::jsonb, 'no phone');

  perform t.fails($q$select public.update_my_details('   ', null)$q$, 'Type your name.');
  perform t.fails($q$select public.update_my_details(null, null)$q$, 'Type your name.');
  perform t.fails(format('select public.update_my_details(%L, null)', repeat('a', 81)), 'Your name can be up to 80 characters.');
  perform public.update_my_details(repeat('a', 80), null);
  perform t.fails($q$select public.update_my_details('Avery', '555')$q$,
    'Type a phone number like +1 416 555 0100, or leave it empty.');
  perform t.fails($q$select public.update_my_details('Avery', 'call me')$q$,
    'Type a phone number like +1 416 555 0100, or leave it empty.');
  perform t.fails($q$select public.update_my_details('Avery', '+1 416 555 0100 ext 2')$q$,
    'Type a phone number like +1 416 555 0100, or leave it empty.');
  perform public.update_my_details('Avery', '4165550100');
  perform t.eq((select phone from public.profiles where id = cust), '4165550100', 'saved');

  -- Only their own row changes.
  perform t.as_user(other);
  perform public.update_my_details('Jordan', null);
  perform t.as_super();
  perform t.eq((select full_name from public.profiles where id = cust), 'Avery', 'the other person is untouched');
  perform t.eq((select full_name from public.profiles where id = other), 'Jordan', 'their own');

  -- A closed account changes nothing.
  update public.profiles set closed_at = now() where id = other;
  perform t.as_user(other);
  perform t.fails($q$select public.update_my_details('Back', null)$q$, 'This account is closed.');
end $$;

rollback;
