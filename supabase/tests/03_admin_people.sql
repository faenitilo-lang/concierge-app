begin;
do $$
declare
  cust uuid := '00000000-0000-0000-0000-00000000000c';
  d1 uuid := '00000000-0000-0000-0000-0000000000d1';
  adm uuid := '00000000-0000-0000-0000-0000000000aa';
  v uuid;
  res jsonb;
begin
  perform t.as_user(cust);
  perform t.fails($q$select public.admin_find_person('driver1@example.test')$q$, 'This is for admins.');
  perform t.fails($q$select public.admin_chauffeurs()$q$, 'This is for admins.');
  perform t.as_user(adm);
  res := public.admin_find_person('  Driver1@Example.test ');
  perform t.eq((res ->> 'id')::uuid, d1, 'found by email, any case');
  perform t.eq(res ->> 'role', 'customer', 'still a customer');
  perform t.eq(public.admin_find_person('nobody@example.test'), null::jsonb, 'nobody');
  perform public.admin_make_chauffeur(d1, 'Sam');
  perform t.give_documents(d1);
  v := public.admin_save_vehicle(jsonb_build_object('chauffeur_id', d1, 'category', 'prestige', 'make', 'Rolls-Royce',
    'model', 'Phantom', 'colour', 'Black', 'plate', 'abc1', 'seats', 3, 'bags', 3));
  res := public.admin_chauffeurs();
  perform t.eq(res -> 0 ->> 'display_name', 'Sam', 'listed');
  perform t.eq(res -> 0 -> 'vehicle' ->> 'plate', 'ABC1', 'plate in capitals');
  perform t.eq((res -> 0 -> 'vehicle' ->> 'approved')::boolean, false, 'car not approved yet');
end $$;
rollback;
