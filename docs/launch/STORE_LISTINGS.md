# Store listings

Drafts for App Store Connect and the Google Play Console. Text in quotes is ready to paste; everything else is a
decision or a step. Do not describe anything the apps do not do yet: no card payments, no live maps, no notifications.

## CONCIERGE (customer app, `apps/customer`)

- **Name:** "CONCIERGE" (check the name is free in both stores and as a trademark in Canada before choosing it).
- **Subtitle (App Store, 30 characters):** "Chauffeurs, journeys and stays"
- **Short description (Google Play, 80 characters):** "Book a chauffeur in Toronto, plan a bespoke journey, and ask the desk for more."
- **Category:** Travel (secondary: Lifestyle).
- **Age rating:** answer the questionnaires honestly; nothing in the app is mature content. Decide whether accounts are
  for people 18 and over (recommended; say it in the terms).
- **Description:**

  "CONCIERGE is a chauffeur and lifestyle desk for Toronto.

  Book a chauffeur now or for later, by trip or by the hour, in the car class you want. You see the price, the
  estimated time and the cancellation terms before you book, and follow your ride as your chauffeur accepts it,
  sets off and arrives.

  Ask for a bespoke journey (airport meet and greet, weddings, corporate days, groups, tours) and receive a quote from
  the desk with its own terms. Add a service to a ride (photo and video, hair and makeup, a private chef). Ask for a
  villa, private residence or yacht, or ask the desk to find a hotel or flight.

  The concierge answers in the app: an AI assistant that can prepare a booking for you to check, and a person at the
  desk whenever you ask.

  Companies can open a business account, add their bookers, and receive one invoice."

  Remove the stays, hotels and flights paragraph until TICO registration is in place, and every sentence about a service
  that is not offered at launch.
- **Keywords (App Store, 100 characters):** "chauffeur,limousine,car service,Toronto,airport,black car,driver,concierge,travel"
- **Screenshots:** iPhone 6.9" and 6.5", iPad if the app is offered on iPad (or untick iPad), Google Play phone. Take
  them from a build with sample data that is clearly fictional (fictional names, no real person's details).

## CONCIERGE Partner (`apps/chauffeur`)

- **Name:** "CONCIERGE Partner"
- **Subtitle:** "For CONCIERGE chauffeurs and hosts"
- **Short description:** "Apply, upload your documents, and take CONCIERGE rides, requests and bookings."
- **Category:** Business.
- **Description:**

  "CONCIERGE Partner is for the chauffeurs, car owners, service partners and hosts who work with CONCIERGE in Toronto.

  Apply, upload your licences, insurance and checks for the desk to review, and add your cars. Once approved, go online
  to receive ride offers, accept them and move each ride from accepted to completed. Set the hours you are available.
  Car owners invite an approved chauffeur to drive their car.

  Service partners publish their offers and answer the requests customers add to their rides. Hosts list their places
  and answer stay requests.

  You need to be approved by CONCIERGE before you can take work."

## Review notes (both stores)

- **Review accounts.** Create them in the production project for the reviewers only, with fictional names: a customer
  account, and an approved chauffeur with an approved car (the Partner app shows nothing useful to an account the desk
  has not approved). Give the reviewers the email and password in the review notes, never in the listing.
- **Say what is not charged.** "Amounts are shown and recorded; payment is arranged with the desk and is not taken in
  the app in this version." Apple allows payment outside in-app purchase for services used outside the app (rides,
  journeys, stays: guideline 3.1.3(e)); when Stripe is added, cards are taken by Stripe, never in-app purchase.
- **Location:** "The app does not use the device's location in this version; the chauffeur chooses where they are."
  When GPS is added: `NSLocationWhenInUseUsageDescription` (iOS) and `ACCESS_FINE_LOCATION` (Android), the privacy
  labels below, and Google Play's location declaration if it is ever used in the background.
- **Account deletion:** in the app (Account > Close my account; Partner app: the account menu, Close my account).
  Apple guideline 5.1.1(v) is met in the app. **Google Play also asks for a web address** where a person can ask for
  their account and data to be deleted without installing the app: a page on the website that says what is deleted
  and what is kept ([DATA_COLLECTED.md](DATA_COLLECTED.md)) and how to ask (the support email address). It does not
  exist yet.
- **Sign in with Apple** is not required: the apps sign in with email and password only, with no other provider.
- **AI:** say that the concierge is an AI assistant, that it says so on screen, and that a person takes over on request.

## Apple privacy labels ("App Privacy") and the privacy manifests

Data linked to the person, not used for tracking, used for App Functionality only. The same list is in each app's
`ios/Runner/PrivacyInfo.xcprivacy`; change both together.

| Apple data type | Customer app | Partner app | Why |
|---|---|---|---|
| Name | yes | yes | account, shown to the chauffeur or desk |
| Email Address | yes | yes | sign-in |
| Phone Number | yes | yes | so the desk can reach a partner; a customer may add one in Your details (optional) |
| User ID | yes | yes | the account |
| Precise Location | yes | yes | pickup and drop-off places (customer); where the chauffeur is while online (Partner) |
| Purchase History | yes | yes | rides, bookings, invoices and payments recorded |
| Customer Support | yes | yes | the conversation with the desk |
| Other User Content | yes | yes | the conversation with the concierge, notes on requests, ratings of rides and their comments (a chauffeur sees only their average), what was left in a car |
| Photos or Videos | no | yes | documents a partner uploads |

Tracking: no. Third-party advertising, analytics, or data brokers: none.

## Google Play data safety

Collected, not shared (Supabase and Anthropic process data on CONCIERGE's behalf: service providers, not "sharing"),
encrypted in transit, people can ask for deletion (in the app and the web page above).

| Category: data type | Customer | Partner | Optional? | Purpose |
|---|---|---|---|---|
| Personal info: Name, Email address, User IDs | yes | yes | | Account management, App functionality |
| Personal info: Phone number | yes | yes | optional for customers | App functionality (the desk reaches the person) |
| Location: Precise location | yes | yes | required to book or go online | App functionality |
| Financial info: Purchase history | yes | yes | | App functionality |
| Messages: Other in-app messages | yes | yes | | App functionality, Customer support |
| App activity: Other user-generated content | yes | no | optional | App functionality (ratings of rides and their comments; what was left in a car) |
| Photos and videos: Photos; Files and docs | no | yes | required to be approved | App functionality, Fraud prevention and security |

Check each answer against the build being submitted (Play's "Data safety" also asks about every SDK in the app).
