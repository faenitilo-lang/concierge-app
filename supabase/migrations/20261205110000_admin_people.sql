-- The desk: find a signed-up person by email (to make them a chauffeur) and list chauffeurs with their car.

create function public.admin_find_person(p_email text) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v jsonb;
begin
  perform public.require_admin();
  select jsonb_build_object('id', p.id, 'full_name', p.full_name, 'role', p.role) into v
  from auth.users u join public.profiles p on p.id = u.id
  where lower(u.email) = lower(trim(p_email));
  return v; -- null: nobody with that email has signed up
end $$;

create function public.admin_chauffeurs() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'display_name', c.display_name, 'approved', c.approved, 'online', c.online,
      'vehicle', case when v.id is not null then jsonb_build_object('id', v.id, 'category', v.category,
        'make', v.make, 'model', v.model, 'colour', v.colour, 'plate', v.plate, 'approved', v.approved) end)
      order by c.display_name), '[]')
    from public.chauffeurs c
    left join public.vehicles v on v.chauffeur_id = c.id and v.active);
end $$;

revoke execute on function public.admin_find_person(text), public.admin_chauffeurs() from public, anon, authenticated;
grant execute on function public.admin_find_person(text), public.admin_chauffeurs() to authenticated;
