# What the apps keep, and why

The apps show this same list (Account > Privacy and help). `packages/concierge_client/test/launch_test.dart` fails if the
two differ, so change both together, and the store forms ([STORE_LISTINGS.md](STORE_LISTINGS.md)) and the iOS privacy
manifests with them.

| What | Why |
|---|---|
| Name, email address and phone number | to sign you in and so the chauffeur, partner or desk can reach you |
| Pickup and drop-off places and times | to price, book and carry out your rides and bookings |
| A chauffeur's position while online | to offer nearby rides and show a customer where their chauffeur is; only the latest is kept, and it is removed once the chauffeur is offline and off a ride |
| Bookings, prices, invoices and payments recorded | to provide the service and keep the records the law requires |
| Documents a partner uploads (licences, insurance, checks) | to check a partner may work; seen only by the desk |
| Your conversation with the concierge and the desk | to answer you; the AI concierge reads it to reply |
| Ratings of finished rides, and their comments | to keep the service good; the desk reads them, a chauffeur sees only their average once they have five, and a closed account's comments are removed |
| A note for your chauffeur on a ride (a flight number, the name for the sign) | to carry out the ride; the chauffeur offered it, the one driving it and the desk read it, and closing your account clears it |
| Notices we show you in the app (what happened to your rides and reports) | to tell you; kept 90 days, removed when you close your account |
| Places you save (a name and the place) | to offer them first when you book; only you see them, and closing your account removes them |
| What you say you left in a car, and the chauffeur's and desk's answers | to find it and give it back; the chauffeur who drove sees what was left and your first name only, the desk sees how to reach you both |

Nothing is sold or used for advertising. There is no analytics or advertising SDK in the apps and no tracking.

## Where it is kept

- **Supabase** (database, sign-in, the private document bucket, edge functions). Choose the Central Canada region.
  Partner documents are in a private bucket and opened by the desk through links that last five minutes.
- **Anthropic** (the AI concierge): when a customer writes in the Concierge tab, the `concierge-chat` edge function
  sends the conversation, the customer's first name, their rides still to come (car class, the names of the pickup
  and drop-off places, times) and the listed events to the Claude API to write the answer. No email address, phone
  number or payment detail is sent. Check Anthropic's commercial terms for how long API inputs are kept, and name Anthropic in the
  privacy policy as a service provider.
- Nothing else: no payment provider, maps provider, push service or email service is connected yet. Each one added
  later must be added here, to the privacy policy and to the store forms.

## When an account is closed

The database's `close_account` and the `delete-account` edge function: the name, phone number and the conversation
with the concierge are removed; the sign-in is removed (Supabase keeps a soft-deleted row so the records below still
point somewhere, and the email address stays on that row); rides, bookings, invoices, payments and the audit log are
kept, no longer with a name, because a business must keep its records (confirm for how long with an accountant: CRA
generally asks for six years). Partner documents are kept with the partner's records; decide with a lawyer whether to
delete them after a set time.
