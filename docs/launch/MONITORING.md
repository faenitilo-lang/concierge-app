# Monitoring

What to watch once the Supabase project is live. Nothing here pages anyone yet: the desk looks at the Health page at
the start of every shift and after any report of something not working.

## The desk's Health page (admin app, last item on the rail)

One call to the database (`admin_health()`, admins only, read only) that counts:

| Group | Check | What a number above zero means |
|---|---|---|
| Scheduled jobs | Ride offers past their time and still open | `dispatch_tick` (every minute) is not running: rides are not offered to the next chauffeur |
| Scheduled jobs | Add-on requests past their answer time | `addons_tick` (every five minutes) is not running |
| Scheduled jobs | Stay requests past their answer time | `travel_tick` (every five minutes) is not running |
| Scheduled jobs | Monthly plans with no month for today | `wallet_tick` (every hour) is not running: plan months do not start, weekly schedules do not book |
| Waiting for the desk | Rides still without a chauffeur 5 minutes after pickup | call the customer; find a chauffeur or cancel without a fee |
| Waiting for the desk | Conversations waiting more than 15 minutes for a person | answer them in Chat |
| Waiting for the desk | Bespoke journey requests with no quote after a day | quote or close them in Journeys |
| Waiting for the desk | Hotel and flight requests with no option after a day | send options or close them in Travel |
| Waiting for the desk | Partner documents waiting for review | review them in Partners |
| Waiting for the desk | Ratings of 3 stars or fewer that nobody has followed up | follow them up in Ratings |
| Waiting for the desk | Lost property reports the chauffeur has not answered after a day | call the chauffeur; close the report if they cannot look, in Lost property |
| Waiting for the desk | Lost property found but not returned after three days | arrange the return with both people, then mark it returned in Lost property |
| Coming due | Approved documents that expire within 30 days | remind the partner to upload the renewal (an expired document takes them off work) |
| Coming due | Business invoices past their due date | follow up the payment; mark it paid in Business |
| Coming due | Booked journeys in the next 7 days with a car that has no chauffeur yet | choose a chauffeur for each car in Journeys |

Each check with work waiting has a button to the page that handles it. The scheduled job checks allow a few minutes'
grace, so a number above zero there is never "just a little late": a job has stopped.

**When a job has stopped:** Supabase dashboard > Database > Cron (Integrations > Cron on newer dashboards). Check the job
exists with the schedule in the README (Run it, step 4), look at its last runs for an error, and run it once by hand
from the SQL editor (`select public.dispatch_tick();` and so on). Each tick is safe to run again.

## Edge function logs

Supabase dashboard > Edge Functions > the function > Logs. Each line the functions write is JSON with an `event`.

| Function | `event` | Meaning | What to do |
|---|---|---|---|
| concierge-chat | `context_failed` | could not read the conversation | **act**: the message is saved but nobody answers it and it is not handed over; check the database is up and look in Chat > All |
| concierge-chat | `anthropic_error` | the Claude API refused or failed (with its status) | 401: the `ANTHROPIC_API_KEY` secret is wrong or revoked; 404/400: the `CONCIERGE_MODEL` secret names a model that is not available; 429/529: limits or overload, it passes |
| concierge-chat | `model_failed` | no answer from the model (timeout, refusal, error) | the conversation went to the desk; look for `anthropic_error` just before |
| concierge-chat | `answer_unreadable` | the model's answer was not in the expected form | handed to the desk; if frequent, the model in `CONCIERGE_MODEL` may need changing |
| concierge-chat | `reply_refused` | the desk took the conversation, or the day's limit was reached, while the model was answering | nothing; frequent ones with another error mean a bug |
| concierge-chat | `handover_failed` | could not hand the conversation to the desk | **act**: the customer may be waiting with nobody told; open Chat > All |
| delete-account | `close_failed` | the database could not close the account (not a refusal the person was shown) | check the error; the person was told to try again |
| delete-account | `delete_user_failed` | the account was closed but the sign-in was not removed | **act**: ask the person to try again (it is safe: the closing is already done and only the sign-in is removed), or delete the user in Authentication > Users |

Also watch Supabase's own reports: Database > Reports (CPU, connections), Auth > Logs (failed sign-ins), Storage usage
(partner documents), and the Advisors (security and performance) after each migration.

## Costs

- **Anthropic:** each customer gets at most 60 AI answers a day (`chat_ai_per_day` in `app_settings`) and may send 30
  messages an hour (`chat_customer_per_hour`). Set a monthly spend limit in the Anthropic Console as well.
- **Supabase:** database size, storage and edge function calls on the plan's usage page.

## Not built yet

- Alerts: nothing sends an email or a message when a check goes above zero. A scheduled edge function that calls
  `admin_health()` and emails the desk is the next step once an email provider is chosen.
- Crash reports from the apps (for example Sentry, crashes only, with no personal data); it would be added to the
  privacy policy and store forms.
- Uptime checks of the website and the Supabase URL from outside.
