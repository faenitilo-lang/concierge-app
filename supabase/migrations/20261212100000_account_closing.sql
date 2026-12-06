-- Phase 8: closing an account (the stores require that a person can delete their account from the app).
--
-- The records a business must keep (rides, journeys, stays, invoices, payments, the audit log) stay, so the profile row
-- stays too; what identifies the person is removed from it, everything still open is closed, and the edge function
-- `delete-account` then removes the sign-in itself (a soft delete in Supabase Auth: the row stays for those records,
-- the person can no longer sign in). Nothing still to come is dropped silently: the person is told what to finish first.

alter table public.profiles add column closed_at timestamptz;

-- What stops this person closing their account, in the words shown to them. Empty: nothing.
create function public.closure_blockers(p_user uuid) returns text[]
language sql stable security definer set search_path = public, pg_temp as $$
  select array_remove(array[
    case when (select role from public.profiles where id = p_user) = 'admin'
      then 'A desk account is closed by another admin.' end,
    case when exists (select 1 from public.rides where customer_id = p_user and public.ride_still_to_come(status))
      then 'You have a ride still to come. Cancel it, or close your account once it is over.' end,
    case when exists (select 1 from public.rides where chauffeur_id = p_user and public.ride_still_to_come(status))
      then 'You are driving a ride still to come. Ask the desk to give it to another chauffeur first.' end,
    case when exists (select 1 from public.rides r join public.vehicles v on v.id = r.vehicle_id
                      where v.owner_id = p_user and r.chauffeur_id is distinct from p_user
                        and public.ride_still_to_come(r.status))
      then 'Your car is booked for a ride still to come. Close your account once it is over.' end,
    case when exists (select 1 from public.journey_requests where customer_id = p_user and status = 'booked'
                        and coalesce(ends_at, starts_at) > now())
      then 'You have a bespoke journey still to come. Cancel it, or close your account once it is over.' end,
    case when exists (select 1 from public.stay_bookings where customer_id = p_user and status = 'accepted' and ends_at > now())
      then 'You have a stay or charter still to come. Cancel it, or close your account once it is over.' end,
    case when exists (select 1 from public.stay_bookings where host_id = p_user and status = 'accepted' and ends_at > now())
      then 'A guest has a stay or charter booked at one of your places. Cancel it with a reason, or close your account once it is over.' end,
    case when exists (select 1 from public.ride_addons where provider_id = p_user and status = 'accepted' and ends_at > now())
      then 'You have accepted an add-on that is still to come. Ask the desk to cancel it first.' end,
    case when exists (select 1 from public.travel_requests where customer_id = p_user and status = 'accepted')
      then 'The desk is booking a hotel or flight you accepted. Ask the desk first.' end,
    case when exists (
        select 1 from public.business_members m join public.business_accounts a on a.id = m.account_id
        where m.user_id = p_user and m.role = 'admin' and a.status = 'active'
          and not exists (select 1 from public.business_members o
                          where o.account_id = m.account_id and o.role = 'admin' and o.user_id <> p_user))
      then 'You are the only admin of a business account. Add another admin, or ask the desk to close it.' end
  ], null)
$$;

-- The signed-in person's own blockers, so the app can say what to finish before asking to confirm.
create function public.my_closure_blockers() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return to_jsonb(public.closure_blockers(me));
end $$;

-- Closes an account. Only the `delete-account` edge function calls it (as the service role, for the signed-in person);
-- the sign-in is removed afterwards. Doing it twice is harmless.
create function public.close_account(p_user uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  p public.profiles;
  v_blockers text[];
begin
  select * into p from public.profiles where id = p_user for update;
  if p.id is null then raise exception 'That account was not found.' using errcode = 'P0001'; end if;
  if p.closed_at is not null then return jsonb_build_object('closed', true, 'already', true); end if;
  v_blockers := public.closure_blockers(p_user);
  if cardinality(v_blockers) > 0 then raise exception '%', v_blockers[1] using errcode = 'P0001'; end if;

  -- What was still being asked for is closed, and the other side told why.
  update public.journey_quotes set status = 'withdrawn'
  where status = 'open' and request_id in (select id from public.journey_requests
                                           where customer_id = p_user and status in ('requested', 'quoted'));
  update public.journey_requests set status = 'closed', closed_note = 'The customer closed their account.'
  where customer_id = p_user and status in ('requested', 'quoted');
  update public.travel_quotes set status = 'withdrawn'
  where status = 'open' and request_id in (select id from public.travel_requests
                                           where customer_id = p_user and status in ('requested', 'quoted'));
  update public.travel_requests set status = 'closed', closed_note = 'The customer closed their account.'
  where customer_id = p_user and status in ('requested', 'quoted');
  update public.stay_bookings set status = 'cancelled', cancelled_at = now(), cancelled_by = 'customer',
    cancel_reason = 'The guest closed their account.', cancellation_charged_minor = 0
  where customer_id = p_user and status = 'requested';
  update public.stay_bookings set status = 'declined', responded_at = now(),
    decline_reason = 'The host closed their account.'
  where host_id = p_user and status = 'requested';
  update public.ride_addons set status = 'declined', responded_at = now(),
    decline_reason = 'The partner closed their account.'
  where provider_id = p_user and status = 'requested';

  -- Nothing of theirs is offered any more.
  update public.listings set active = false, updated_at = now() where host_id = p_user and active;
  update public.service_offers set active = false, updated_at = now() where provider_id = p_user and active;
  update public.offers set status = 'withdrawn', answered_at = now() where chauffeur_id = p_user and status = 'pending';
  -- Pairings with their cars, or of them with someone else's car, end; a chauffeur left without a car goes offline.
  update public.chauffeurs set online = false
  where id in (select pr.chauffeur_id from public.vehicle_pairings pr join public.vehicles v on v.id = pr.vehicle_id
               where v.owner_id = p_user and pr.status = 'accepted');
  update public.vehicle_pairings set status = case status when 'invited' then 'cancelled' else 'ended' end,
    ended_at = now(), ended_by = p_user
  where status in ('invited', 'accepted')
    and (chauffeur_id = p_user or vehicle_id in (select id from public.vehicles where owner_id = p_user));
  update public.vehicles set chauffeur_id = null
  where owner_id is not null and chauffeur_id is not null and (owner_id = p_user or chauffeur_id = p_user);
  update public.vehicles set active = false where (owner_id = p_user or (chauffeur_id = p_user and owner_id is null)) and active;
  update public.chauffeurs set online = false, approved = false, last_lat = null, last_lng = null where id = p_user;
  delete from public.availability where chauffeur_id = p_user;

  -- Nothing is booked or billed for them again.
  update public.ride_schedules set status = 'ended' where customer_id = p_user and status <> 'ended';
  update public.plan_periods set status = 'void', void_reason = 'The customer closed their account.'
  where status = 'due' and subscription_id in (select id from public.subscriptions where user_id = p_user);
  update public.subscriptions set status = 'cancelled', cancelled_at = now(), cancelled_reason = 'customer'
  where user_id = p_user and status = 'active';
  delete from public.business_members where user_id = p_user;

  -- What only identified them goes; the conversation with the concierge goes with it.
  delete from public.chat_threads where customer_id = p_user;
  update public.profiles set full_name = null, phone = null, closed_at = now() where id = p_user;
  insert into public.audit_log (actor, action, target, detail)
  values (p_user, 'close_account', p_user::text, '{}');
  return jsonb_build_object('closed', true, 'already', false);
end $$;

revoke all on function public.closure_blockers(uuid), public.my_closure_blockers(), public.close_account(uuid)
  from public, anon, authenticated;
grant execute on function public.my_closure_blockers() to authenticated;
grant execute on function public.close_account(uuid) to service_role;
