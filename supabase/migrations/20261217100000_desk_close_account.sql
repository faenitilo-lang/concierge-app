-- Phase 12: the desk closes an account for someone who cannot use the app (they asked by email and the desk checked
-- it is really them). Same rules as closing it in the app: nothing still to come, then `close_account`; the desk's
-- reason is kept in the audit log. The sign-in is removed by the `delete-account` edge function, which an admin calls
-- with the person's id.

-- Where an account stands, for the desk to read before closing it.
create function public.admin_account(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  p public.profiles;
begin
  perform public.require_admin();
  select * into p from public.profiles where id = p_user;
  if p.id is null then raise exception 'That account was not found.' using errcode = 'P0001'; end if;
  return jsonb_build_object(
    'id', p.id,
    'name', p.full_name,
    'role', p.role,
    'closed_at', p.closed_at,
    'blockers', case when p.closed_at is null then to_jsonb(public.closure_blockers(p.id)) else '[]'::jsonb end);
end $$;

-- Closes p_user's account on p_admin's behalf. Only the `delete-account` edge function calls it (as the service role,
-- with the signed-in admin's id), so the sign-in can be removed afterwards. Doing it twice is harmless.
create function public.desk_close_account(p_admin uuid, p_user uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_reason text := btrim(regexp_replace(coalesce(p_reason, ''), '\s+', ' ', 'g'));
  v_role text;
  v_out jsonb;
begin
  if not exists (select 1 from public.profiles where id = p_admin and role = 'admin' and closed_at is null) then
    raise exception 'This is for admins.' using errcode = 'P0001';
  end if;
  if p_admin = p_user then
    raise exception 'Another admin closes a desk account.' using errcode = 'P0001';
  end if;
  select role into v_role from public.profiles where id = p_user;
  if v_role is null then raise exception 'That account was not found.' using errcode = 'P0001'; end if;
  if v_role = 'admin' then
    raise exception 'This is a desk account: take the admin role away first.' using errcode = 'P0001';
  end if;
  if length(v_reason) < 3 then raise exception 'Say why the account is closed.' using errcode = 'P0001'; end if;
  if length(v_reason) > 500 then
    raise exception 'The reason can be up to 500 characters.' using errcode = 'P0001';
  end if;

  v_out := public.close_account(p_user);
  if not (v_out ->> 'already')::boolean then
    insert into public.audit_log (actor, action, target, detail)
    values (p_admin, 'desk.close_account', p_user::text, jsonb_build_object('reason', v_reason));
  end if;
  return v_out;
end $$;

revoke all on function public.admin_account(uuid), public.desk_close_account(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.admin_account(uuid) to authenticated;
grant execute on function public.desk_close_account(uuid, uuid, text) to service_role;
