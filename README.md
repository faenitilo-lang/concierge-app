# CONCIERGE

The real CONCIERGE apps: luxury chauffeur rides first, then the rest of the marketplace phase by phase
(see [docs/PLAN.md](docs/PLAN.md)). Separate from BottlesUp: its own code and its own Supabase project.

```
packages/concierge_core   pure Dart rules shared by every app (money, car classes, ride states, quotes, Toronto time)
apps/customer             Flutter: the customer app (iPhone, Android): rides, journeys, wallet, add-ons, travel
apps/chauffeur            Flutter: CONCIERGE Partner (chauffeurs, owner-drivers, car owners, fleets, service partners,
                          hosts of villas, residences and yachts)
apps/admin                Flutter web: the desk (rides, chauffeurs, cars, rates, partner applications and documents,
                          bespoke journey quotes, business accounts and invoices, wallets, add-ons, travel)
supabase/migrations       the database: tables, row level security, and every function the apps call
supabase/tests            SQL tests of those functions, run on a plain Postgres by tool/test_db.sh
```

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
5. Make the first admin in the SQL editor: `update public.profiles set role = 'admin' where id = '<user id>';`
6. Run an app with `--dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<anon key>`.
   Only the anon key ever goes in an app.

## Stand-ins until the real providers are connected

- **Distance and time** are the straight line between the two points times 1.3, labelled "estimated" on every quote.
  Google Routes replaces it (phase 1+).
- **Payment**: amounts are recorded (fare, cancellation fee), nothing is charged. Stripe replaces it (phase 1+).
- **Rates** are the prototype's sample rates; change them in the admin app.
- **Partner documents** are checked by a person at the desk. Nothing verifies a licence with the issuer, and the list of
  required documents is a starting point to confirm against Toronto's vehicle-for-hire rules before launch.
- **Where the chauffeur is** is picked from sample places until maps are connected (phase 1+).
- **Bespoke journeys**: accepting a quote books it at that price and charges nothing (payment is phase 1+). The desk
  arranges the chauffeurs for a journey itself; journeys are not offered in the Partner app yet.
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
