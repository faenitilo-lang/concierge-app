# Licensing, insurance and tax (Toronto and Ontario)

**Every line here is to confirm** with a Toronto lawyer who knows vehicle-for-hire work, an accountant, the City of
Toronto's Municipal Licensing & Standards (ML&S) and the Travel Industry Council of Ontario (TICO). Rules, fees and
by-law chapters change; this is the list of questions to take to them, not legal advice. Nothing here was checked with
an authority.

## 1. The company

- [ ] Incorporate (Ontario or federal) and register the business name "CONCIERGE" (and check the trademark in the
      Canadian Trademarks Database; a common word may be hard to register for this class of service).
- [ ] A business bank account; a Stripe account in the company's name when payments are added (phase 1+).

## 2. Rides: vehicle-for-hire in Toronto

Toronto licenses vehicles-for-hire under its Municipal Code (Chapter 546, Licensing of Vehicles-for-Hire, at the time of
writing). Ask ML&S which licences fit how CONCIERGE works: customers book in an app, the database offers each ride to
an approved chauffeur, and the chauffeur drives a car they own or that a partner owns.

- [ ] **The company's licence:** whether CONCIERGE needs a Private Transportation Company (PTC) licence, a limousine
      company / brokerage licence, or both, given that it books by app *and* by quote (bespoke journeys).
- [ ] **Each chauffeur:** the vehicle-for-hire driver licence the City requires, and any training it asks for. The
      Partner app asks for a "Toronto vehicle-for-hire licence"; rename the document if ML&S calls it something else.
- [ ] **Each car:** vehicle requirements (age, inspection, any plate or marking), and whether limousines are licensed
      per vehicle. The Partner app asks for registration, commercial insurance and a safety inspection for each car.
- [ ] **What the City requires the company to keep and report** (trip records, driver records, data sharing), and
      whether the records the database already keeps are enough. Do not change retention until this is known.
- [ ] **Pricing rules:** whether limousine minimum fares or hourly minimums apply, and whether surge-style pricing is
      restricted. The rates in the admin app are samples.
- [ ] **Toronto Pearson:** picking up at the airport needs the Greater Toronto Airports Authority's permission
      (Pearson is in Mississauga and has its own ground transportation rules). Ask the GTAA before offering airport
      meet and greet. Billy Bishop has its own rules too.
- [ ] **Outside Toronto** (Mississauga, York Region, Niagara tours): each municipality licenses its own vehicles-for-
      hire; a trip that starts outside Toronto may need that city's licence.

## 3. Insurance

- [ ] **Commercial auto insurance** for every car on every ride (personal policies do not cover paid passengers).
      Decide whether CONCIERGE holds a fleet or platform policy, or requires each owner to hold their own and checks it
      (the Partner app collects proof and its expiry; the desk approves it).
- [ ] **Commercial general liability** and **errors and omissions** for the company.
- [ ] **Cyber insurance** (the database holds names, addresses and documents).
- [ ] **Service partners and hosts:** confirm the professional liability and host liability amounts to require; the
      Partner app asks for them but does not check amounts.
- [ ] **Yachts:** passenger-carrying vessels have Transport Canada rules (vessel certificates, a qualified operator);
      ask before listing any charter.

## 4. Stays, hotels and flights: TICO

Ontario's Travel Industry Act, 2002 requires anyone who sells travel services to Ontario consumers to be registered
with TICO (as a travel agent or wholesaler), with a trust account and contributions to the Travel Industry
Compensation Fund.

- [ ] **Hotels and flights** (the desk finds and books them): register with TICO **before** the desk books one for a
      customer. Until then, hide or turn off travel requests.
- [ ] **Villas, private residences and yacht charters** listed by hosts: ask TICO whether arranging these is "travel
      services" under the Act when CONCIERGE only connects the guest and the host.
- [ ] **Short-term rentals in Toronto:** hosts must register with the City (Municipal Code Chapter 547 at the time of
      writing; principal residence rules apply). Ask whether CONCIERGE, as a platform, must also register as a
      short-term rental company and check each host's registration number, and add a field for it.
- [ ] **Municipal Accommodation Tax** applies to short stays in Toronto; confirm the current rate and who collects it.
      The database does not add it yet.

## 5. Tax

- [ ] **GST/HST registration from the first dollar:** commercial ride-sharing and taxi-type services must register for
      GST/HST whatever their revenue; ask whether each chauffeur must also register, or whether CONCIERGE collects on
      their behalf.
- [ ] **HST on each kind of sale** (rides, journeys, add-ons, stays, plan months, cancellation fees). The database
      adds one 13% HST line; cancellation fees are invoiced without HST. Confirm both.
- [ ] **Short-term accommodation through a platform:** GST/HST rules for platform operators (CONCIERGE may have to
      collect on stays where the host is not registered).
- [ ] **Reporting rules for digital platform operators:** Canada requires platforms to report information about sellers
      of personal services (including transport) and rentals of property to the CRA each year. Ask whether CONCIERGE is
      a reporting platform operator and what partner details it must collect.
- [ ] **Chauffeurs: employees or independent contractors?** Ask a lawyer; it decides payroll, CPP/EI and the
      Employment Standards Act (Ontario's Working for Workers Act, 2022 gives digital platform workers rights too).
- [ ] **Record keeping:** how long to keep invoices and ride records (CRA generally six years). Closing an account keeps
      them already ([DATA_COLLECTED.md](DATA_COLLECTED.md)).

## 6. Privacy, consumers and accessibility

- [ ] **PIPEDA** (federal private-sector privacy law): a privacy officer, a published policy, consent, access and
      correction on request, and reporting breaches of security safeguards to the Privacy Commissioner. Customers in
      Québec bring Law 25 (a person in charge of personal information, privacy impact assessments).
- [ ] **AI:** the concierge is an AI and says so; the privacy policy names Anthropic as a service provider that receives
      the conversation. Ask whether a privacy impact assessment is expected.
- [ ] **Ontario consumer protection** (internet agreements): show the total price and the cancellation terms before
      the customer books, and give them a copy of what they agreed to. The apps show the price and the terms first;
      decide how the copy is sent (email when an email service is connected).
- [ ] **CASL** (anti-spam): no marketing email or SMS without consent; booking messages are allowed.
- [ ] **AODA** (Accessibility for Ontarians with Disabilities Act): customer service standard, and WCAG 2.0 AA for the
      website and apps if the company has 50 or more employees. Ask about wheelchair-accessible vehicles in the
      vehicle-for-hire licence (the City may require a share of accessible service).
- [ ] **Age:** decide whether accounts are for people 18 and over, and say it in the terms.
