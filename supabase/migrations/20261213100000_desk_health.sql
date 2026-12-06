-- Phase 8: what the desk watches. One call that says whether the scheduled jobs are running (work they should
-- have done is left undone) and what is waiting for a person. Read only.
--
-- kind: 'job'     a scheduled job seems stopped (anything above zero is wrong: check Database > Cron)
--       'waiting' people are waiting for the desk
--       'soon'    something to act on before it is due

create function public.admin_health() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  today date := public.toronto_today();
begin
  perform public.require_admin();
  return jsonb_build_array(
    jsonb_build_object('key', 'offers_stuck', 'kind', 'job', 'label',
      'Ride offers past their time and still open (dispatch_tick, every minute)',
      'count', (select count(*) from public.offers where status = 'pending' and expires_at < now() - interval '3 minutes')),
    jsonb_build_object('key', 'addons_stuck', 'kind', 'job', 'label',
      'Add-on requests past their answer time and still open (addons_tick, every five minutes)',
      'count', (select count(*) from public.ride_addons where status = 'requested'
                 and respond_by < now() - interval '15 minutes')),
    jsonb_build_object('key', 'stays_stuck', 'kind', 'job', 'label',
      'Stay requests past their answer time and still open (travel_tick, every five minutes)',
      'count', (select count(*) from public.stay_bookings where status = 'requested'
                 and respond_by < now() - interval '15 minutes')),
    jsonb_build_object('key', 'plans_stuck', 'kind', 'job', 'label',
      'Monthly plans with no month for today (wallet_tick, every hour)',
      'count', (select count(*) from public.subscriptions s where s.status = 'active' and s.started_on < today
                 and not exists (select 1 from public.plan_periods p where p.subscription_id = s.id
                                 and today between p.period_start and p.period_end))),
    jsonb_build_object('key', 'rides_unserved', 'kind', 'waiting', 'label',
      'Rides still without a chauffeur after their pickup time',
      'count', (select count(*) from public.rides where status in ('searching', 'offered')
                 and pickup_at < now() - interval '5 minutes')),
    jsonb_build_object('key', 'chats_waiting', 'kind', 'waiting', 'label',
      'Conversations waiting more than 15 minutes for a person',
      'count', (select count(*) from public.chat_threads where with_desk and waiting_since < now() - interval '15 minutes')),
    jsonb_build_object('key', 'journeys_waiting', 'kind', 'waiting', 'label',
      'Bespoke journey requests with no quote after a day',
      'count', (select count(*) from public.journey_requests where status = 'requested'
                 and created_at < now() - interval '1 day')),
    jsonb_build_object('key', 'travel_waiting', 'kind', 'waiting', 'label',
      'Hotel and flight requests with no option after a day',
      'count', (select count(*) from public.travel_requests where status = 'requested'
                 and created_at < now() - interval '1 day')),
    jsonb_build_object('key', 'documents_waiting', 'kind', 'waiting', 'label',
      'Partner documents waiting for review',
      'count', (select count(*) from public.partner_documents where status = 'pending')),
    jsonb_build_object('key', 'documents_expiring', 'kind', 'soon', 'label',
      'Approved partner documents that expire within 30 days',
      'count', (select count(*) from public.partner_documents where status = 'approved'
                 and expires_on between today and today + 30)),
    jsonb_build_object('key', 'invoices_overdue', 'kind', 'soon', 'label',
      'Business invoices past their due date and not paid',
      'count', (select count(*) from public.invoices where status = 'issued' and due_on < today))
  );
end $$;

revoke all on function public.admin_health() from public, anon, authenticated;
grant execute on function public.admin_health() to authenticated;
