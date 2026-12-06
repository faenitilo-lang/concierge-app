-- Phase 11: a person changes their own name and phone number, with the database's checks and words. (The email
-- address is changed through Supabase Auth, which sends a confirmation link.)

create function public.my_details() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return (select jsonb_build_object('name', p.full_name, 'phone', p.phone,
            'email', (select email from auth.users where id = me))
          from public.profiles p where p.id = me);
end $$;

-- A name of 1 to 80 characters; a phone number like +1 416 555 0100, or none.
create function public.update_my_details(p_name text, p_phone text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  v_name text := nullif(regexp_replace(trim(coalesce(p_name, '')), '\s+', ' ', 'g'), '');
  v_phone text := nullif(trim(coalesce(p_phone, '')), '');
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  if v_name is null then raise exception 'Type your name.' using errcode = 'P0001'; end if;
  if char_length(v_name) > 80 then raise exception 'Your name can be up to 80 characters.' using errcode = 'P0001'; end if;
  if v_phone is not null and v_phone !~ '^\+?[0-9 ()-]{7,20}$' then
    raise exception 'Type a phone number like +1 416 555 0100, or leave it empty.' using errcode = 'P0001';
  end if;
  update public.profiles set full_name = v_name, phone = v_phone where id = me and closed_at is null;
  if not found then raise exception 'This account is closed.' using errcode = 'P0001'; end if;
  return public.my_details();
end $$;

revoke all on function public.my_details(), public.update_my_details(text, text) from public, anon, authenticated;
grant execute on function public.my_details(), public.update_my_details(text, text) to authenticated;
