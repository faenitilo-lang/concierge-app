-- Phase 10: a copy of what CONCIERGE keeps about a person (PIPEDA lets anyone ask). `my_data()` is the signed-in
-- person's own, from the apps; `person_data(user)` is for the desk to answer a request by email, from the SQL editor
-- (no app role may call it). Other people's details are left out: what a chauffeur, host or service partner did for a
-- customer is listed without the customer's addresses or notes. Partner document files are not included, only what
-- is recorded about them. Internal keys (idempotency keys) are left out.

create function public.person_data(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  p public.profiles;
  internal text[] := array['idempotency_key', 'client_key'];
begin
  select * into p from public.profiles where id = p_user;
  if p.id is null then raise exception 'That account was not found.' using errcode = 'P0001'; end if;
  return jsonb_build_object(
    'generated_at', now(),
    'account', jsonb_build_object(
      'id', p.id, 'email', (select email from auth.users where id = p_user), 'name', p.full_name, 'phone', p.phone,
      'role', p.role, 'created_at', p.created_at, 'closed_at', p.closed_at),

    -- As a customer.
    'rides', (select coalesce(jsonb_agg(to_jsonb(r) - internal - 'chauffeur_id' - 'vehicle_id' order by r.created_at), '[]')
              from public.rides r where r.customer_id = p_user),
    'event_links', (select coalesce(jsonb_agg(jsonb_build_object('ride_id', l.ride_id, 'event', e.title,
                      'linked_at', l.linked_at) order by l.linked_at), '[]')
                    from public.event_rides l join public.events e on e.id = l.event_id where l.customer_id = p_user),
    'journeys', (select coalesce(jsonb_agg((to_jsonb(j) - internal) || jsonb_build_object('quotes',
                   (select coalesce(jsonb_agg(to_jsonb(q) - 'created_by' order by q.created_at), '[]')
                    from public.journey_quotes q where q.request_id = j.id)) order by j.created_at), '[]')
                 from public.journey_requests j where j.customer_id = p_user),
    'travel_requests', (select coalesce(jsonb_agg((to_jsonb(x) - internal) || jsonb_build_object('options',
                          (select coalesce(jsonb_agg(to_jsonb(q) - 'created_by' order by q.created_at), '[]')
                           from public.travel_quotes q where q.request_id = x.id)) order by x.created_at), '[]')
                        from public.travel_requests x where x.customer_id = p_user),
    'stays', (select coalesce(jsonb_agg(to_jsonb(s) - internal - 'host_id' order by s.created_at), '[]')
              from public.stay_bookings s where s.customer_id = p_user),
    'add_ons', (select coalesce(jsonb_agg(to_jsonb(a) - internal - 'provider_id' - 'offer_id' order by a.created_at), '[]')
                from public.ride_addons a where a.customer_id = p_user),
    'weekly_schedules', (select coalesce(jsonb_agg(to_jsonb(s) - internal order by s.created_at), '[]')
                         from public.ride_schedules s where s.customer_id = p_user),

    -- Wallet.
    'points', (select coalesce(jsonb_agg(to_jsonb(l) - internal - 'user_id' order by l.created_at), '[]')
               from public.points_ledger l where l.user_id = p_user),
    'credit', (select coalesce(jsonb_agg((to_jsonb(c) - 'user_id' - 'created_by') || jsonb_build_object('spent',
                 (select coalesce(jsonb_agg(to_jsonb(w) - 'credit_id' order by w.created_at), '[]')
                  from public.wallet_spends w where w.credit_id = c.id)) order by c.created_at), '[]')
               from public.wallet_credits c where c.user_id = p_user),
    'plans', (select coalesce(jsonb_agg((to_jsonb(s) - 'user_id') || jsonb_build_object('plan', pl.name, 'months',
                (select coalesce(jsonb_agg(to_jsonb(m) - 'subscription_id' order by m.period_start), '[]')
                 from public.plan_periods m where m.subscription_id = s.id)) order by s.created_at), '[]')
              from public.subscriptions s join public.plans pl on pl.id = s.plan_id where s.user_id = p_user),
    'business_accounts', (select coalesce(jsonb_agg(jsonb_build_object('account', a.name, 'role', m.role,
                            'added_at', m.added_at) order by m.added_at), '[]')
                          from public.business_members m join public.business_accounts a on a.id = m.account_id
                          where m.user_id = p_user),

    'conversation', (select coalesce(jsonb_agg(jsonb_build_object('from', m.sender, 'text', m.body,
                       'suggestion', m.suggestion, 'at', m.created_at) order by m.seq), '[]')
                     from public.chat_messages m join public.chat_threads t on t.id = m.thread_id
                     where t.customer_id = p_user),

    -- As a partner.
    'partner', jsonb_build_object(
      'applications', (select coalesce(jsonb_agg(to_jsonb(a) - 'applicant_id' - 'reviewed_by' order by a.submitted_at), '[]')
                       from public.partner_applications a where a.applicant_id = p_user),
      'chauffeur', (select to_jsonb(c) - 'id' from public.chauffeurs c where c.id = p_user),
      'documents', (select coalesce(jsonb_agg(to_jsonb(d) - 'owner_id' - 'reviewed_by' order by d.uploaded_at), '[]')
                    from public.partner_documents d where d.owner_id = p_user),
      'cars', (select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at), '[]')
               from public.vehicles v where v.owner_id = p_user or v.chauffeur_id = p_user),
      'pairings', (select coalesce(jsonb_agg(to_jsonb(x) - 'ended_by' order by x.invited_at), '[]')
                   from public.vehicle_pairings x
                   where x.chauffeur_id = p_user
                      or x.vehicle_id in (select id from public.vehicles where owner_id = p_user)),
      'hours', (select coalesce(jsonb_agg(jsonb_build_object('weekday', a.weekday, 'from_minute', a.start_minute,
                  'to_minute', a.end_minute) order by a.weekday, a.start_minute), '[]')
                from public.availability a where a.chauffeur_id = p_user),
      'rides_driven', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'category', r.category, 'kind', r.kind,
                         'pickup', r.pickup ->> 'label', 'dropoff', r.dropoff ->> 'label', 'pickup_at', r.pickup_at,
                         'status', r.status, 'fare_minor', r.final_total_minor, 'accepted_at', r.accepted_at,
                         'completed_at', r.completed_at) order by r.pickup_at), '[]')
                       from public.rides r where r.chauffeur_id = p_user),
      'offers', (select coalesce(jsonb_agg(jsonb_build_object('ride_id', o.ride_id, 'status', o.status,
                   'sent_at', o.sent_at, 'answered_at', o.answered_at) order by o.sent_at), '[]')
                 from public.offers o where o.chauffeur_id = p_user),
      'service_offers', (select coalesce(jsonb_agg(to_jsonb(s) - 'provider_id' order by s.created_at), '[]')
                         from public.service_offers s where s.provider_id = p_user),
      'add_ons_provided', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title,
                             'starts_at', a.starts_at, 'ends_at', a.ends_at, 'status', a.status,
                             'total_minor', a.total_minor, 'decline_reason', a.decline_reason) order by a.starts_at), '[]')
                           from public.ride_addons a where a.provider_id = p_user),
      'places', (select coalesce(jsonb_agg(to_jsonb(l) - 'host_id' order by l.created_at), '[]')
                 from public.listings l where l.host_id = p_user),
      'stays_hosted', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'place', s.title,
                         'check_in', s.check_in, 'check_out', s.check_out, 'guests', s.guests, 'status', s.status,
                         'total_minor', s.total_minor, 'decline_reason', s.decline_reason,
                         'cancel_reason', s.cancel_reason) order by s.check_in), '[]')
                       from public.stay_bookings s where s.host_id = p_user)
    )
  );
end $$;

create function public.my_data() returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Sign in first.' using errcode = 'P0001'; end if;
  return public.person_data(auth.uid());
end $$;

revoke all on function public.person_data(uuid), public.my_data() from public, anon, authenticated;
grant execute on function public.my_data() to authenticated;
