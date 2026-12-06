# Support

How the CONCIERGE desk helps people, with the tools that exist today. Adjust the hours and names to the real team.

## Where people reach the desk

- **Customers:** the Concierge tab. The AI concierge answers first; "Talk to a person" (or the concierge itself, when
  it cannot help or has failed) hands the conversation to the desk. It appears in the admin app's **Chat** page under
  Waiting; Health counts those waiting more than 15 minutes.
- **Partners:** the support email address (Partner app > account menu > Privacy and help), if one is configured.
- **Everyone:** the support email address, shown in both apps only when the build has `SUPPORT_EMAIL`. Decide who reads
  it and how fast; there is no ticketing system.
- **Emergencies:** both apps say "In an emergency, call 911." The desk is not an emergency service.

## Each shift

1. Open **Health**. A scheduled job above zero comes first ([MONITORING.md](MONITORING.md)).
2. **Rides without a chauffeur** after their pickup time: call the customer. In Rides, send the ride out again to the
   chauffeurs online, offer it to a chauffeur you choose (Choose a chauffeur: who may take it, nearest first, with
   their car; for a reservation also someone offline you have spoken to), or cancel it (the desk's cancel shows the
   same fee terms the customer would see; no fee is due when the customer was let down, so agree it with them).
3. **Chat > Waiting:** answer, then hand back to the concierge when done. Never promise a price in chat: the app's
   own quote is the price.
4. **Partners:** review waiting documents; look at documents expiring in 30 days and remind the partner.
5. **Journeys** and **Travel:** quote or close requests older than a day. For each booked journey starting within a
   week, check every car has a chauffeur who accepted; ask someone else where one declined or has not answered.
6. **Business:** follow up overdue invoices; record payments with their reference.
7. **Ratings > To follow up:** for each rating of 3 stars or fewer, call or write to the customer, speak to the
   chauffeur if needed, then Follow up with what was done. A chauffeur whose average falls is a conversation, not an
   automatic rule: what average or number of low ratings ends a partnership is to confirm.
8. **Lost property > Open:** for a report the chauffeur has not answered, call them. For something found, agree a
   return with both people (the page shows their phone numbers; neither sees the other's), then Mark returned with
   what happened. Close the rest with a note the customer reads. Who pays for a courier, and how long the desk keeps
   something nobody collects, are to confirm.

## Common requests

| Request | What to do |
|---|---|
| "Cancel my ride" | The customer can cancel in the app and sees the fee first. The desk can cancel from Rides; it shows the fee the terms give and records it (nothing is charged in the app yet). |
| "I was charged a cancellation fee unfairly" | Nothing is charged in the app yet; amounts are recorded. Agree what is owed and add goodwill credit in Wallets if needed. |
| "Close my account" | The person does it in the app (Account > Close my account). If it says something is still to come, help them finish or cancel that first. If they cannot use the app, check it is really them (from the account's own email address), then close it on the desk's **Accounts** page with the reason (kept in the audit log). The same things stop it as in the app; a desk account is never closed there. |
| "What do you keep about me?" | They can get it themselves: Privacy and help > Get a copy of my data, in either app. If they cannot use the app, check it is really them (from the account's own email address), then in the SQL editor run `select public.person_data('<their user id>');` and send them the result within 30 days (PIPEDA). It leaves out other people's details and the document files themselves (send copies of those separately if asked). |
| "Change my email" | They do it themselves: Your details (customer app: Account > Your details; Partner app: account menu > Your details). A confirmation link goes to the new address and one to the current address; the email changes once both are opened, and until then they sign in with the old one. If they no longer have the old mailbox, check it is really them, then change it in Supabase Authentication > Users. |
| "Change my name or phone" | Your details, in either app. A partner's name that customers see is the one on their approved partner application: change `chauffeurs.display_name` at the desk if they ask. |
| A chauffeur cannot take a journey after all | Take it back from them on the journey (Journeys > Take back, with why; they see it), then Choose a chauffeur for that car. The customer then sees the new name once they accept. |
| "I want to change my rating" | A rating cannot be changed once sent (so a chauffeur's average cannot be pushed around). Note what they say in the follow-up; if the rating was clearly a mistake, it can be removed in the SQL editor (`delete from public.ride_ratings where ride_id = '<ride id>';`), noting why in the audit log. |
| "I left something in the car" | They report it on the ride's page (Left something in the car?) for 30 days after the ride; older than that, ask the chauffeur yourself. The chauffeur who drove answers in the Partner app; agree the return with both, then close the report in Lost property. |
| "The chauffeur did not see my note" / "Change my note" | They change it on the ride's page (Note for the chauffeur) until the ride starts; after that, call the chauffeur through the desk. The note shows on the offer, on the chauffeur's ride page and on the desk's rides list; check it is there. |
| "I was not told" / "Can I get notifications?" | The bell (customer app: Book and Trips; Partner app: top bar) shows what happened while the app is open; there are no push notifications yet. Notices are kept 90 days. The ride's own page and history are always up to date. |
| "My saved Home is wrong" | They change it themselves: Account > Saved places, Save a place, and name it Home again (that moves Home). The desk cannot see saved places. |
| A chauffeur found something with no report | Ask them which ride; tell the customer (the desk sees how to reach them). If the customer then reports it, it shows on Lost property as usual. |
| A chauffeur asks who gave them a low rating | The desk does not say. They see only their average and its spread, once they have 5 ratings; talk them through what customers raised without naming anyone. |
| A partner's document was rejected | The rejection note is shown in the Partner app; they upload a new one. |
| A chauffeur cannot go online | Their account, car or a document is not approved or has expired: Partners and Chauffeurs show which. |
| A customer says the concierge said something wrong | The concierge cannot book or state prices; check the ride in Rides. Read the conversation in Chat > All. |

## Something is wrong for everyone

- Apps show "could not load" everywhere: check the Supabase project status page and the dashboard (paused project,
  database CPU, an expired plan).
- The concierge hands every conversation to the desk: the `ANTHROPIC_API_KEY` or `CONCIERGE_MODEL` secret is missing
  or wrong, or Anthropic is down; look at the function's logs ([MONITORING.md](MONITORING.md)). The desk answers in the
  meantime: nothing else depends on it.
- A suspected data breach: stop and tell the privacy officer at once. Under PIPEDA a breach with a real risk of
  significant harm is reported to the Privacy Commissioner and the people affected, and every breach is recorded.
