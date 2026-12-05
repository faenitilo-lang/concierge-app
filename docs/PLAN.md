# CONCIERGE: the real app, phase by phase

The prototype (`concierge-web`, the single-page demo) shows what CONCIERGE does. This project builds it for real:
**Flutter** apps for iPhone and Android, a **Flutter web** admin, and **Supabase** (Postgres with row level security,
Auth, Storage, Edge Functions) as the backend. It is a separate project with its own Supabase project; nothing here
reads or writes BottlesUp's code or database.

Each phase ends with something that works end to end and is tested before the next starts.

## Principles

- **The server decides.** Prices, who may see or change what, and every ride state change are decided in the database
  (SQL functions and row level security). The apps only display the answer and ask.
- **Money is whole cents** (`bigint`), CAD, tax in basis points. Never floating point.
- **Times are instants** (`timestamptz`); they are shown in Toronto time (`America/Toronto`).
- **Nothing is real until it is.** Payment, maps, messages and partner bookings sit behind interfaces with a clearly
  labelled stand-in until the real provider is connected.

## Phases

| Phase | What works at the end | Status |
|---|---|---|
| 0. Foundation | This repo, plan, shared rules package (`packages/concierge_core`), database test harness | done |
| 1. Rides | Customer app: sign in, book a ride now or later, see the price first, follow it, cancel with the fee shown, trips. Chauffeur app: go online, receive an offer, accept, en route, arrived, start, complete. Admin web: rides, chauffeurs, vehicles, rates. Database: rates, quotes, bookings, offers, ride states, cancellation fees, audit. | built and tested; not yet run against a real Supabase project or on a phone |
| 1+. Payments and maps | Stripe: card saved, amount authorised at booking, captured at completion, cancellation fee charged, refunds. Google Maps/Routes: real addresses, distance and time, live chauffeur location. Push notifications. | needs accounts (below) |
| 2. Supply | Chauffeurs, owner-drivers, car owners and fleets apply in the Partner app (`apps/chauffeur`), upload documents (driver's licence, Toronto vehicle-for-hire licence, police check; for cars: registration, commercial insurance, safety inspection; each with an expiry) into a private bucket; the desk views them through five-minute links and approves or rejects with a note, then approves the application. Nobody goes online and no car is approved without valid documents; an expired document takes a chauffeur off dispatch until the renewal is approved. Owners add cars and invite an approved chauffeur by email; the chauffeur accepts in their app; either side can end it (not while a ride is booked). Chauffeurs set weekly hours; reservations are offered inside them. | built and tested; not run against a real Supabase project or on a phone. The document list is a starting point: confirm Toronto's current vehicle-for-hire requirements before launch |
| 3. Bespoke journeys and business | Customers ask for a quote (airport meet and greet, weddings, corporate, groups, tours) at least 24 hours ahead; the desk writes the lines, the database adds HST and sends it with its own cancellation terms (a fee after a free window) and an expiry; the customer accepts the exact total they saw, or cancels with the fee shown first. Companies apply for a business account; once the desk approves it (with payment terms), its admins add bookers and admins by email, rides and journeys can be billed to it, a booker sees only their own rides, and the desk issues numbered invoices (`CNC-YYYY-NNNN`) for everything completed up to a date, marks them paid with a reference, or voids them so what they held can be invoiced again. | built and tested; not run against a real Supabase project or on a phone. Accepting a quote books it without a charge (payment is phase 1+). The desk arranges a journey's chauffeurs itself: journeys are not dispatched to the Partner app yet. Cancellation fees go on invoices without HST: confirm with an accountant |
| 4. Wallet | Points on every completed personal ride and journey (per dollar of the fare before tax, less credit used; faster on a paid plan), turned into credit in blocks. Credit in lots (from points, plan months, or the desk as goodwill), each with its own expiry, spent earliest-expiring first when the customer chooses to use it on a ride, and given back when a ride is cancelled, less the cancellation fee. Monthly plans set by the desk (price, credit, how long it lasts, points multiplier); each month is due when it begins, its credit arrives once the desk records the payment, and a month left unpaid ends the plan. Weekly schedules: the same trip on chosen days at a set time, booked a week ahead at the agreed price, skipped with the reason when the price rises or a business account can no longer be used; pause, resume, end, accept a new price. | built and tested; not run against a real Supabase project or on a phone. Plan months are paid outside the app and recorded by the desk; the hourly `wallet_tick` must be scheduled |
| 5. Add-ons | Service partners apply as "Services" and upload their documents (professional liability insurance, background check; a food handler certificate for chef offers). Once approved they publish up to 20 offers (kind, title, price, how long, notice needed, at the pickup or the drop-off). A customer sees the offers that fit their ride's time and asks for one with a note; the price and HST are copied onto the request. The partner accepts or declines within a day (less when the ride is soon), cannot be booked twice at once, and marks it done; requests nobody answers expire. Free cancelling while waiting and until a day before; the add-ons go when the ride is cancelled. The desk sees every request and offer, cancels with a reason, and hides an offer. | built and tested; not run against a real Supabase project or on a phone. Nothing is charged; the five-minute `addons_tick` must be scheduled; the documents required are to confirm |
| 6. Travel | Stays, villas, yachts, hotels and flights through supplier agreements or APIs; hosts accept requests. | |
| 7. Concierge chat | Chat in the app and on the website: an AI concierge (Claude API) that prepares bookings, and a human desk. BottlesUp events linked to rides. | |
| 8. Launch | Store listings, privacy and terms, licensing in Toronto (and TICO if selling travel), monitoring, support. | |

## What only you can provide

- A **new Supabase project** for CONCIERGE (not the BottlesUp one), and its URL and anon key.
- A **Stripe** account (test mode first), a **Google Maps Platform** key, **Apple** and **Google Play** developer accounts.
- Rates, cancellation rules and the city's licensing requirements (the sample rates from the prototype are placeholders).
- The legal text (terms, privacy).
