# Launch

What is left between this repository and real customers, in the order it has to happen. Every legal, tax and
licensing point here is **to confirm** with a Toronto lawyer, an accountant, the City and TICO: these notes say what to
ask, not what the answer is.

| File | What it is |
|---|---|
| [LICENSING.md](LICENSING.md) | Licences, registrations, insurance and tax to sort out before taking a first paid booking |
| [STORE_LISTINGS.md](STORE_LISTINGS.md) | App Store and Google Play texts, categories, review notes, privacy labels and data safety |
| [DATA_COLLECTED.md](DATA_COLLECTED.md) | What the apps keep and why (the same list the apps show; a test keeps them equal) |
| [PRIVACY_POLICY_DRAFT.md](PRIVACY_POLICY_DRAFT.md) | A plain-language draft for a lawyer to finish |
| [TERMS_DRAFT.md](TERMS_DRAFT.md) | The terms the database already enforces, written down for a lawyer to finish |
| [MONITORING.md](MONITORING.md) | What to watch: scheduled jobs, the desk's Health page, edge function logs |
| [SUPPORT.md](SUPPORT.md) | How the desk answers people, and what to do when something goes wrong |

## Order

1. **Decide what launches first.** Nothing is charged in the apps yet (payments are phase 1+), positions are chosen
   from a list (maps are phase 1+) and there are no push notifications. Until those exist, a release is a closed test
   (TestFlight and Google Play internal testing) with partners and customers the desk knows, not a public listing.
2. **Licences and insurance** ([LICENSING.md](LICENSING.md)): the company, the City's vehicle-for-hire licences,
   commercial insurance, HST. Hotels, flights and stays wait for TICO.
3. **A Supabase project in Canada** (Central Canada region), with the migrations, the scheduled jobs and both edge
   functions (README, Run it, steps 1 to 6). Turn on daily backups (point-in-time recovery if the plan has it).
4. **Publish the privacy policy and terms** on the website, finished by a lawyer, and a support email address the desk
   reads. Build the store apps with `SUPPORT_EMAIL`, `PRIVACY_URL` and `TERMS_URL` (README, step 8).
5. **An account deletion page on the website** (Google Play requires a web link where people can ask for their account
   to be deleted without the app; see [STORE_LISTINGS.md](STORE_LISTINGS.md)).
6. **Store listings** and review accounts; submit.
7. **Watch** the desk's Health page every shift ([MONITORING.md](MONITORING.md)).

## What the repository already does for the stores

- Both apps let a person close their account themselves (Account > Close my account; the Partner app's account menu).
- Both apps give a person a copy of everything kept about their account (Privacy and help > Get a copy of my data).
- Both apps show what is kept and why, the terms and privacy links when configured, a support address when configured,
  and "In an emergency, call 911."
- Android: `INTERNET` is declared in each app's main manifest (Flutter adds it only to debug builds; without it a store
  build cannot reach the server). The names on the phone are "CONCIERGE" and "CONCIERGE Partner".
- iOS: each app has `PrivacyInfo.xcprivacy` (no tracking; the data in [STORE_LISTINGS.md](STORE_LISTINGS.md)), added to
  the Runner target. Every plugin the apps use ships its own manifest (checked: app_links, url_launcher, file_picker,
  path_provider, shared_preferences). The Partner app explains why it may open the photo library.
- **Not done:** app icons and launch screens are Flutter's defaults; the bundle IDs (`com.concierge.*`) are placeholders
  and must be changed to a domain the company owns before the first upload (they cannot be changed afterwards);
  signing keys; screenshots. None of the builds has been run on a phone.
