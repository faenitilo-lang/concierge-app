# CONCIERGE

The real CONCIERGE apps: luxury chauffeur rides first, then the rest of the marketplace phase by phase
(see [docs/PLAN.md](docs/PLAN.md)). Separate from BottlesUp: its own code and its own Supabase project.

```
packages/concierge_core   pure Dart rules shared by every app (money, car classes, ride states, quotes, Toronto time)
apps/customer             Flutter: the customer app (iPhone, Android): rides, journeys, wallet, add-ons, travel,
                          the concierge chat, ratings, lost property, saved places,
                          notes for the chauffeur, notices
apps/chauffeur            Flutter: CONCIERGE Partner (chauffeurs, owner-drivers, car owners, fleets, service partners,
                          hosts of villas, residences and yachts)
apps/admin                Flutter web: the desk (rides, chauffeurs, cars, rates, partner applications and documents,
                          bespoke journey quotes and chauffeurs, ride ratings, lost property, business accounts and invoices, wallets, add-ons, travel,
                          chat, BottlesUp events, health, closing an account for someone)
supabase/migrations       the database: tables, row level security, and every function the apps call
supabase/functions        edge functions: concierge-chat (the AI concierge, Claude API), delete-account
supabase/tests            SQL tests of those functions, run on a plain Postgres by tool/test_db.sh
docs/launch               store listings, licensing, privacy and terms drafts, monitoring, support
```

Going live: start with [docs/launch/README.md](docs/launch/README.md).

## The rule everything follows

The database decides. Prices (`quote_ride`), bookings (`book_ride`), offers to chauffeurs, every ride state change,
cancellation fees and admin changes are SQL functions that check who is asking. The apps read and call them; they never
work out a price or decide who may do what. Money is whole cents; times are instants shown in Toronto time.

## Running the checks

```bash
cd packages/concierge_core && dart pub get && dart test
```

```bash
tool/test_db.sh
```

```bash
for d in packages/concierge_client apps/customer apps/chauffeur apps/admin; do (cd $d && flutter test); done
```

```bash
node --experimental-strip-types --test supabase/functions/*/*.test.ts
```

The edge functions' tests need Node 22.6+ and no network: the model and the database are replaced by fakes.

`tool/test_db.sh` needs a local Postgres 15+ (it creates a scratch database `concierge_test`, adds the few parts of
Supabase the migrations rely on from `tool/supabase_shim.sql`, applies every migration and runs every test).

## Connecting a real Supabase project

1. Create a new Supabase project for CONCIERGE (never the BottlesUp one).
2. Apply `supabase/migrations/*.sql` in order (`supabase db push`, or paste into the SQL editor).
3. The migrations create the private storage bucket `partner-documents` (JPG, PNG, PDF up to 10 MB) and its policies;
   check it exists under Storage after applying them.
4. Schedule `select public.dispatch_tick();` every minute (Database > Cron) so unanswered offers move on, and
   `select public.wallet_tick();` every hour so plan months start and weekly schedules book the week ahead.
   Also schedule `select public.addons_tick();` every five minutes so add-on requests nobody answered in time expire,
   and `select public.travel_tick();` every five minutes so stay requests a host did not answer expire and ended stays
   are marked completed.
5. Deploy the AI concierge (optional: without it every question goes to a person at the desk):
   `supabase functions deploy concierge-chat`, then
   `supabase secrets set ANTHROPIC_API_KEY=<key> CONCIERGE_MODEL=<model id>`. The Anthropic key is a secret of the
   edge function only; it never goes in an app. The function reads the model from `CONCIERGE_MODEL`, so it can be
   changed without a new release. If either secret is missing, the function hands every conversation to the desk.
6. Deploy account closing: `supabase functions deploy delete-account` (the stores require that people can delete
   their account from the app). It closes the account in the database, then removes the sign-in with a soft delete,
   so the records that point at the person stay valid. The desk's Accounts page uses the same function to close an
   account for someone who cannot use the app (the database checks the caller is an admin). Check once on the real project what a soft-deleted user keeps
   in `auth.users` (the email in particular) and say so in the privacy policy.
7. Make the first admin in the SQL editor: `update public.profiles set role = 'admin' where id = '<user id>';`
8. Run an app with `--dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<anon key>`.
   Only the anon key ever goes in an app. For a store build also give `--dart-define=SUPPORT_EMAIL=...`,
   `--dart-define=PRIVACY_URL=https://...` and `--dart-define=TERMS_URL=https://...`; what is not given is not shown.
9. Keep **Secure email change** on (Authentication > Providers > Email; it is on by default) and set the Site URL
   and the email templates to CONCIERGE's own. The apps' Your details page says a confirmation link goes to both the
   current and the new address, which is what that setting does.
10. Open the admin app's **Health** page: every scheduled job should read zero. What each line means and what to do is
   in [docs/launch/MONITORING.md](docs/launch/MONITORING.md).

## Stand-ins until the real providers are connected

- **Distance and time** are the straight line between the two points times 1.3, labelled "estimated" on every quote.
  Google Routes replaces it (phase 1+).
- **Payment**: amounts are recorded (fare, cancellation fee), nothing is charged. Stripe replaces it (phase 1+).
- **Rates** are the prototype's sample rates; change them in the admin app.
- **Partner documents** are checked by a person at the desk. Nothing verifies a licence with the issuer, and the list of
  required documents is a starting point to confirm against Toronto's vehicle-for-hire rules before launch.
- **Where the chauffeur is** is picked from sample places until maps are connected (phase 1+). Only the latest
  position is kept, and it is removed once the chauffeur is offline and not on a ride.
- **Bespoke journeys**: accepting a quote books it at that price and charges nothing (payment is phase 1+). The desk
  gives each car of a booked journey to a chauffeur it chooses (Journeys > Choose a chauffeur: only those approved,
  with a car of the class, documents in order and free then); the chauffeur accepts or declines in the Partner app's
  Journeys tab, and the customer sees the name and car of each chauffeur who accepted. A chauffeur holding a journey
  is not offered rides that clash with it, and cannot close their account until the desk gives it to someone else.
- **The desk can offer a ride to a chauffeur it chooses** (Rides > Choose a chauffeur), among those the database
  says may take it (approved, a car of the class with room, documents valid, free at that time; for a ride now,
  online). An offer waiting with someone else is withdrawn; if the chosen chauffeur declines or does not answer, the
  ride goes back to the usual order.
- **Invoices** are records in the app (number, lines, HST, due date, paid reference). Nothing is emailed or collected:
  send them and record the payment at the desk. Cancellation fees are invoiced without HST; confirm that with an
  accountant before the first real invoice.
- **The HST shown while the desk writes a quote** is a preview at 13%; the database adds the real tax line from its
  settings when the quote is sent.
- **Monthly plans** are paid outside the app (transfer or cheque) and the desk marks each month paid with its reference;
  only then does the month's credit reach the wallet. A month still unpaid when the next one begins is voided and the
  plan ends. No card is charged (Stripe replaces this, phase 1+).
- **Wallet credit** pays part or all of a ride's recorded price; nothing is charged for the rest yet. Points are earned
  on completed personal rides and journeys (not on business-account ones), on the fare before tax less credit used.
  The earning and redemption rates (1 point per dollar; 500 points for CA$25) are sample settings in `app_settings`.
- **Weekly schedules** book each ride a week ahead through the hourly `wallet_tick`; a ride whose price went up is
  skipped, with the reason, until the customer accepts the new price.
- **Add-ons** (photo and video, makeup and hair, spa and massage, fitness, chef, butler) are booked with a ride and the
  partner accepts or declines in the Partner app. The price and HST are recorded with the ride; nothing is charged
  (Stripe replaces this, phase 1+). Cancelling is free while the partner decides and until a day before the add-on
  starts; after that the desk cancels it. The documents a service partner needs (professional liability insurance and a
  background check; a food handler certificate for chef offers) are a starting point to confirm before launch.
- **Stays and charters** (villas, private residences, yachts) are asked for in the app and the host accepts or declines
  within a day in the Partner app; the address is given once accepted. The total (nights or hours, the host's fee, one
  HST line at 13%) is recorded and nothing is charged; municipal accommodation tax is not added yet. Check-in is from
  3 PM and check-out by 11 AM, Toronto time, for every place. The host's own cancellation terms (free until so many days
  before, then a percentage) set the fee recorded when a guest cancels. The documents a host needs (liability insurance;
  vessel papers for a yacht) are a starting point to confirm before launch.
- **Hotels and flights** are not connected to any supplier or API: the customer sends a request, the desk finds options
  with hotels and airlines and sends them as quotes, and books the accepted one by hand, entering the supplier's
  reference. Nothing is charged in the app. Selling travel in Ontario needs registration with TICO first.
- **The concierge** is an AI (Claude, through the `concierge-chat` edge function) and says so on screen. It answers in
  the app's Concierge tab and can prepare a ride (to a listed event, with a time if the customer gave one), a bespoke
  journey request, places to stay, or a hotel or flight request; each opens as a screen the customer checks and books
  themselves. It never books, cancels, changes or pays for anything, never states a price (the app's own quote does),
  and only names events the desk has listed. It hands the conversation to a person when asked, when it cannot help,
  when the model fails, or after 60 AI answers a day per customer (`chat_ai_per_day`); a customer may send 30 messages
  an hour (`chat_customer_per_hour`). Desk replies and hand-backs are in the admin app's Chat page. There is no push
  notification yet: the app reads the conversation when it is opened and while it is on screen. The website's chat
  is still the prototype's; it is not connected to this database.
- **BottlesUp events** are typed in by the desk on the Events page (title, venue, address and position, Toronto time,
  an optional https link). Nothing reads BottlesUp's own systems or database. A customer links a ride whose pickup is
  within 12 hours of an event; when the desk changes the event's time or address, or takes it down, the linked rides
  still to come are flagged and the customer reviews them (the ride never changes by itself).
