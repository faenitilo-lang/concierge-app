/// A pretend CONCIERGE server for widget tests: it answers like the database (same sentences, same shapes) and
/// records every call. Not for use in an app.
library;

import 'dart:async';

import 'package:concierge_core/concierge_core.dart';

import 'src/api.dart';

class FakeApi implements ConciergeApi {
  FakeApi({String? userId, this.role = 'customer'}) : _userId = userId;
  String? _userId;
  String role;
  final calls = <String>[];
  final _users = StreamController<String?>.broadcast();

  /// Next answers. A thrown [ApiException] here is what the call throws.
  Quote Function(BookingDraft d) onQuote = (d) => fakeQuote();
  Object? bookError;
  int bookCount = 0;
  final rides = <RideSummary>[];
  final details = <String, RideDetail>{};
  CancelTerms terms = const CancelTerms(true, 0, 'Cancelling now is free.');
  ChauffeurMe? chauffeur;
  final offers = <OfferView>[];
  final drives = <RideSummary>[];
  final rateList = <Rate>[];
  final chauffeurList = <ChauffeurAdmin>[];
  Object? nextError;

  void _maybeThrow() {
    final e = nextError;
    if (e != null) {
      nextError = null;
      throw e;
    }
  }

  @override
  String? get userId => _userId;
  @override
  Stream<String?> get userChanges => _users.stream;
  @override
  Future<void> signIn(String email, String password) async {
    calls.add('signIn $email');
    _maybeThrow();
    _userId = 'u-signed-in';
    _users.add(_userId);
  }

  @override
  Future<void> signUp(String email, String password, String fullName) async {
    calls.add('signUp $email $fullName');
    _maybeThrow();
    _userId = 'u-new';
    _users.add(_userId);
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    _userId = null;
    _users.add(null);
  }

  @override
  Future<String?> myRole() async => role;

  @override
  Future<Quote> quote(BookingDraft draft) async {
    calls.add('quote ${draft.category.db} ${draft.kind.name} ${draft.mode.name}');
    _maybeThrow();
    return onQuote(draft);
  }

  @override
  Future<({String rideId, bool already})> book(BookingDraft draft, String key, Minor expectedTotal) async {
    calls.add(
      'book $key $expectedTotal${draft.businessAccountId == null ? '' : ' on ${draft.businessAccountId}'}'
      '${draft.creditMinor > 0 ? ' credit=${draft.creditMinor}' : ''}',
    );
    final e = bookError;
    if (e != null) {
      bookError = null;
      throw e;
    }
    bookCount++;
    return (rideId: 'ride-$bookCount', already: false);
  }

  @override
  Future<List<RideSummary>> myRides() async {
    calls.add('myRides');
    _maybeThrow();
    return List.of(rides);
  }

  @override
  Future<RideDetail> rideDetail(String rideId) async {
    calls.add('rideDetail $rideId');
    _maybeThrow();
    final d = details[rideId];
    if (d == null) throw const ApiException('This ride was not found.');
    return d;
  }

  @override
  Future<CancelTerms> cancelTerms(String rideId) async {
    calls.add('cancelTerms $rideId');
    _maybeThrow();
    return terms;
  }

  @override
  Future<Minor> cancel(String rideId, Minor expectedFee, {String? reason}) async {
    calls.add('cancel $rideId $expectedFee');
    _maybeThrow();
    if (expectedFee != terms.fee) {
      throw ApiException('The cancellation fee is now ${formatCad(terms.fee)}. Check it and try again.');
    }
    return expectedFee;
  }

  @override
  Future<ChauffeurMe?> chauffeurMe() async {
    calls.add('chauffeurMe');
    _maybeThrow();
    return chauffeur;
  }

  @override
  Future<void> setOnline(bool online, {double? lat, double? lng}) async {
    calls.add('setOnline $online');
    _maybeThrow();
    final c = chauffeur!;
    if (online && !c.approved) throw const ApiException('Your account is waiting for approval.');
    chauffeur = ChauffeurMe(c.id, c.displayName, c.approved, online);
  }

  @override
  Future<List<OfferView>> myOffers() async {
    calls.add('myOffers');
    _maybeThrow();
    return List.of(offers);
  }

  ({String status, String? message}) respondAnswer = (status: 'accepted', message: null);
  @override
  Future<({String status, String? message})> respondOffer(String offerId, bool accept) async {
    calls.add('respondOffer $offerId $accept');
    _maybeThrow();
    offers.removeWhere((o) => o.offer.id == offerId);
    return accept ? respondAnswer : (status: 'declined', message: null);
  }

  @override
  Future<List<RideSummary>> myDrives() async {
    calls.add('myDrives');
    _maybeThrow();
    return List.of(drives);
  }

  @override
  Future<void> advance(String rideId, RideStatus to) async {
    calls.add('advance $rideId ${to.db}');
    _maybeThrow();
  }

  @override
  Future<void> withdraw(String rideId, String reason) async {
    calls.add('withdraw $rideId $reason');
    _maybeThrow();
  }

  @override
  Future<List<Rate>> rates() async {
    calls.add('rates');
    _maybeThrow();
    return List.of(rateList);
  }

  @override
  Future<void> setRate(Category category, Map<String, Object> changes) async {
    calls.add('setRate ${category.db} ${changes.entries.map((e) => '${e.key}=${e.value}').join(',')}');
    _maybeThrow();
  }

  @override
  Future<List<ChauffeurAdmin>> chauffeurs() async {
    calls.add('chauffeurs');
    _maybeThrow();
    return List.of(chauffeurList);
  }

  @override
  Future<List<RideSummary>> allRides({int limit = 200}) async {
    calls.add('allRides');
    _maybeThrow();
    return List.of(rides);
  }

  Person? person;
  @override
  Future<Person?> findPerson(String email) async {
    calls.add('findPerson $email');
    _maybeThrow();
    return person;
  }

  @override
  Future<void> makeChauffeur(String userId, String displayName) async {
    calls.add('makeChauffeur $userId $displayName');
    _maybeThrow();
  }

  @override
  Future<void> approveChauffeur(String chauffeurId, bool approved) async {
    calls.add('approveChauffeur $chauffeurId $approved');
    _maybeThrow();
  }

  @override
  Future<String> saveVehicle(Map<String, Object?> vehicle) async {
    calls.add('saveVehicle ${vehicle['plate']}');
    _maybeThrow();
    return 'v-new';
  }

  @override
  Future<void> approveVehicle(String vehicleId, bool approved) async {
    calls.add('approveVehicle $vehicleId $approved');
    _maybeThrow();
  }

  @override
  Future<RideStatus?> dispatch(String rideId) async {
    calls.add('dispatch $rideId');
    _maybeThrow();
    return RideStatus.offered;
  }

  // Partners. [partner] is what partner_status answers; calls change it the way the database would where a screen
  // shows the difference.
  PartnerStatus partner = const PartnerStatus(role: 'customer');
  int uploads = 0;
  Object? uploadError;

  @override
  Future<PartnerStatus> partnerStatus() async {
    calls.add('partnerStatus');
    _maybeThrow();
    return partner;
  }

  @override
  Future<void> apply(PartnerKind kind, String displayName, String phone, String? companyName) async {
    calls.add('apply ${kind.db} $displayName $phone${companyName == null ? '' : ' $companyName'}');
    _maybeThrow();
    final problem = applicationProblem(kind, displayName, phone, companyName ?? '');
    if (problem != null) throw ApiException(problem);
    partner = PartnerStatus(
      role: partner.role,
      application: PartnerApplication(id: 'app-1', kind: kind, status: ApplicationStatus.submitted,
          displayName: displayName.trim(), phone: phone.trim(), companyName: companyName),
      approvedKinds: partner.approvedKinds,
      documents: partner.documents,
      vehicles: partner.vehicles,
      invitations: partner.invitations,
      availability: partner.availability,
    );
  }

  @override
  Future<String> uploadDocumentFile(List<int> bytes, String extension) async {
    calls.add('upload ${bytes.length} $extension');
    final e = uploadError;
    if (e != null) {
      uploadError = null;
      throw e;
    }
    uploads++;
    return '${_userId ?? 'anon'}/file-$uploads.$extension';
  }

  @override
  Future<void> addDocument(String docType, String filePath, DateTime expiresOn, {String? vehicleId}) async {
    calls.add('addDocument $docType $filePath ${isoDate(expiresOn)}${vehicleId == null ? '' : ' $vehicleId'}');
    _maybeThrow();
    partner = _withDocuments([
      for (final d in partner.documents)
        if (d.docType == docType && d.vehicleId == vehicleId)
          d.state == DocState.approved
              ? DocumentStatus(docType: d.docType, label: d.label, state: d.state, vehicleId: d.vehicleId,
                  expiresOn: d.expiresOn, renewalPending: true)
              : DocumentStatus(docType: d.docType, label: d.label, state: DocState.pending, vehicleId: d.vehicleId,
                  expiresOn: expiresOn)
        else
          d,
    ]);
  }

  PartnerStatus _withDocuments(List<DocumentStatus> docs) => PartnerStatus(role: partner.role,
      application: partner.application, approvedKinds: partner.approvedKinds, documents: docs,
      vehicles: partner.vehicles, invitations: partner.invitations, availability: partner.availability);

  @override
  Future<String> partnerSaveVehicle(Map<String, Object?> car) async {
    calls.add('partnerSaveVehicle ${car['plate']} ${car['year']}');
    _maybeThrow();
    return car['id'] as String? ?? 'car-new';
  }

  @override
  Future<void> inviteDriver(String vehicleId, String email) async {
    calls.add('inviteDriver $vehicleId $email');
    _maybeThrow();
  }

  @override
  Future<String> answerPairing(String pairingId, bool accept) async {
    calls.add('answerPairing $pairingId $accept');
    _maybeThrow();
    return accept ? 'accepted' : 'declined';
  }

  @override
  Future<void> endPairing(String vehicleId) async {
    calls.add('endPairing $vehicleId');
    _maybeThrow();
  }

  @override
  Future<void> setAvailability(List<AvailabilityWindow> windows) async {
    calls.add('setAvailability ${windows.map((w) => '${w.weekday}:${w.start}-${w.end}').join(',')}');
    _maybeThrow();
    final problem = availabilityProblem(windows);
    if (problem != null) throw ApiException(problem);
  }

  final applicationList = <ReviewApplication>[];
  final documentList = <ReviewDocument>[];

  @override
  Future<List<ReviewApplication>> applications({bool openOnly = true}) async {
    calls.add('applications $openOnly');
    _maybeThrow();
    return List.of(applicationList);
  }

  @override
  Future<List<ReviewDocument>> pendingDocuments() async {
    calls.add('pendingDocuments');
    _maybeThrow();
    return List.of(documentList);
  }

  @override
  Future<void> reviewDocument(String documentId, bool approve, {String? note}) async {
    calls.add('reviewDocument $documentId $approve${note == null ? '' : ' $note'}');
    _maybeThrow();
    if (!approve && (note ?? '').trim().length < 3) throw const ApiException('Say what is wrong, so they can fix it.');
    documentList.removeWhere((d) => d.id == documentId);
  }

  @override
  Future<void> reviewApplication(String applicationId, String decision, {String? note}) async {
    calls.add('reviewApplication $applicationId $decision${note == null ? '' : ' $note'}');
    _maybeThrow();
    applicationList.removeWhere((a) => a.id == applicationId);
  }

  @override
  Future<String> documentUrl(String filePath) async {
    calls.add('documentUrl $filePath');
    _maybeThrow();
    return 'https://files.example.test/$filePath?token=short';
  }

  // Bespoke journeys. [journeys] is what my_journeys and admin_journeys answer.
  final journeys = <Journey>[];
  final journeyKeys = <String>[];
  CancelTerms journeyTerms = const CancelTerms(true, 0, 'Nothing is booked yet, so cancelling is free.');

  @override
  Future<String> requestJourney(JourneyDraft draft, String key) async {
    calls.add(
      'requestJourney $key ${draft.occasion?.db} ${draft.vehicles}${draft.businessAccountId == null ? '' : ' ${draft.businessAccountId}'}',
    );
    _maybeThrow();
    if (!journeyKeys.contains(key)) journeyKeys.add(key);
    return 'journey-${journeyKeys.indexOf(key) + 1}';
  }

  @override
  Future<List<Journey>> myJourneys() async {
    calls.add('myJourneys');
    _maybeThrow();
    return List.of(journeys);
  }

  @override
  Future<void> acceptJourneyQuote(String quoteId, Minor expectedTotal) async {
    calls.add('acceptJourneyQuote $quoteId $expectedTotal');
    _maybeThrow();
  }

  @override
  Future<CancelTerms> journeyCancelTerms(String journeyId) async {
    calls.add('journeyCancelTerms $journeyId');
    _maybeThrow();
    return journeyTerms;
  }

  @override
  Future<Minor> cancelJourney(String journeyId, Minor expectedFee, {String? reason}) async {
    calls.add('cancelJourney $journeyId $expectedFee');
    _maybeThrow();
    if (expectedFee != journeyTerms.fee) {
      throw ApiException('The cancellation fee is now ${formatCad(journeyTerms.fee)}. Check it and try again.');
    }
    return expectedFee;
  }

  // Business accounts.
  final accounts = <BusinessAccountSummary>[];
  final overviews = <String, BusinessOverview>{};

  @override
  Future<void> applyBusiness(String name, String billingEmail, String taxNumber) async {
    calls.add('applyBusiness $name $billingEmail${taxNumber.isEmpty ? '' : ' $taxNumber'}');
    _maybeThrow();
    final problem = businessApplicationProblem(name, billingEmail, taxNumber);
    if (problem != null) throw ApiException(problem);
    accounts.add(BusinessAccountSummary('acct-new', name.trim(), AccountStatus.pending, true));
  }

  @override
  Future<List<BusinessAccountSummary>> myBusinessAccounts() async {
    calls.add('myBusinessAccounts');
    _maybeThrow();
    return List.of(accounts);
  }

  @override
  Future<BusinessOverview> businessOverview(String accountId) async {
    calls.add('businessOverview $accountId');
    _maybeThrow();
    final o = overviews[accountId];
    if (o == null) throw const ApiException('This account was not found.');
    return o;
  }

  @override
  Future<String> addBusinessMember(String accountId, String email, bool admin) async {
    calls.add('addBusinessMember $accountId $email ${admin ? 'admin' : 'booker'}');
    _maybeThrow();
    return 'added';
  }

  @override
  Future<void> removeBusinessMember(String accountId, String userId) async {
    calls.add('removeBusinessMember $accountId $userId');
    _maybeThrow();
  }

  // The desk.
  final deskAccounts = <DeskAccount>[];
  int invoiceCount = 0;

  @override
  Future<List<Journey>> adminJourneys({bool openOnly = true}) async {
    calls.add('adminJourneys $openOnly');
    _maybeThrow();
    return List.of(journeys);
  }

  @override
  Future<void> adminQuoteJourney(String journeyId, Map<String, Object?> quote) async {
    final lines = (quote['lines'] as List).map((l) => '${(l as Map)['label']}=${l['amount_minor']}').join(',');
    calls.add(
      'adminQuoteJourney $journeyId ${quote['category']} $lines ${quote['valid_days']}d '
      'fee=${quote['cancel_fee_minor']} free=${quote['free_cancel_hours']}h${quote['note'] == null ? '' : ' ${quote['note']}'}',
    );
    _maybeThrow();
  }

  @override
  Future<void> adminWithdrawQuote(String quoteId) async {
    calls.add('adminWithdrawQuote $quoteId');
    _maybeThrow();
  }

  @override
  Future<void> adminCloseJourney(String journeyId, String note) async {
    calls.add('adminCloseJourney $journeyId $note');
    _maybeThrow();
    if (note.trim().length < 3) throw const ApiException('Say why, so the customer knows.');
  }

  @override
  Future<void> adminCompleteJourney(String journeyId) async {
    calls.add('adminCompleteJourney $journeyId');
    _maybeThrow();
  }

  @override
  Future<List<DeskAccount>> adminBusinessAccounts() async {
    calls.add('adminBusinessAccounts');
    _maybeThrow();
    return List.of(deskAccounts);
  }

  @override
  Future<void> adminSetBusinessStatus(String accountId, String status, {String? note, int? termsDays}) async {
    calls.add(
      'adminSetBusinessStatus $accountId $status${note == null ? '' : ' $note'}${termsDays == null ? '' : ' ${termsDays}d'}',
    );
    _maybeThrow();
    if (status != 'active' && (note ?? '').trim().length < 3) throw const ApiException('Say why, so they know.');
  }

  @override
  Future<String> adminIssueInvoice(String accountId, DateTime periodEnd) async {
    calls.add('adminIssueInvoice $accountId ${isoDate(periodEnd)}');
    _maybeThrow();
    invoiceCount++;
    return 'CNC-2026-${invoiceCount.toString().padLeft(4, '0')}';
  }

  @override
  Future<void> adminMarkInvoicePaid(String invoiceId, String reference) async {
    calls.add('adminMarkInvoicePaid $invoiceId $reference');
    _maybeThrow();
  }

  @override
  Future<void> adminVoidInvoice(String invoiceId, String reason) async {
    calls.add('adminVoidInvoice $invoiceId $reason');
    _maybeThrow();
  }

  // Wallet. [wallet] is what my_wallet answers; redeeming and plans change it the way the database would.
  Wallet wallet = fakeWallet();
  final redeemKeys = <String>{};

  @override
  Future<Wallet> myWallet() async {
    calls.add('myWallet');
    _maybeThrow();
    return wallet;
  }

  @override
  Future<({bool already, Minor value})> redeemPoints(int points, String key) async {
    calls.add('redeemPoints $points $key');
    _maybeThrow();
    if (redeemKeys.contains(key)) return (already: true, value: 0);
    final problem = redeemProblem(points, wallet);
    if (problem != null) throw ApiException(problem);
    redeemKeys.add(key);
    final value = wallet.valueOf(points);
    wallet = _withWallet(points: wallet.points - points, credit: wallet.credit + value, lots: [
      ...wallet.credits,
      CreditLot(id: 'lot-${redeemKeys.length}', source: 'points', amount: value, remaining: value,
          createdAt: DateTime.now().toUtc()),
    ]);
    return (already: false, value: value);
  }

  @override
  Future<bool> subscribePlan(String planId, Minor expectedTotal) async {
    calls.add('subscribePlan $planId $expectedTotal');
    _maybeThrow();
    if (wallet.plan?.active ?? false) {
      if (wallet.plan!.plan.id == planId) return true;
      throw const ApiException('You already have a plan. End it before choosing another.');
    }
    final plan = wallet.plans.where((p) => p.id == planId).firstOrNull;
    if (plan == null) throw const ApiException('This plan is not offered any more.');
    if (plan.total != expectedTotal) {
      throw ApiException('The plan is now ${formatCad(plan.total)} a month. Check it and try again.');
    }
    final today = TorontoTime.today();
    wallet = _withWallet(plan: Subscription(id: 'sub-1', active: true, startedOn: today, plan: plan, periods: [
      PlanPeriod(id: 'month-1', start: today, end: DateTime(today.year, today.month + 1, today.day - 1),
          price: plan.price, tax: plan.tax, total: plan.total, credit: plan.credit, status: PeriodStatus.due),
    ]));
    return false;
  }

  @override
  Future<int> cancelPlan() async {
    calls.add('cancelPlan');
    _maybeThrow();
    final sub = wallet.plan;
    if (sub == null || !sub.active) return 0;
    final due = sub.periods.where((p) => p.status == PeriodStatus.due).length;
    wallet = _withWallet(plan: Subscription(id: sub.id, active: false, startedOn: sub.startedOn, plan: sub.plan,
        periods: sub.periods, cancelledReason: 'customer'));
    return due;
  }

  Wallet _withWallet({int? points, Minor? credit, List<CreditLot>? lots, Subscription? plan}) => Wallet(
    points: points ?? wallet.points,
    pointsPerDollar: wallet.pointsPerDollar,
    pointsMultiplier: wallet.pointsMultiplier,
    redeemBlock: wallet.redeemBlock,
    redeemValue: wallet.redeemValue,
    credit: credit ?? wallet.credit,
    credits: lots ?? wallet.credits,
    activity: wallet.activity,
    plans: wallet.plans,
    plan: plan ?? wallet.plan,
  );

  // Weekly schedules. [schedules] is what my_schedules answers.
  final schedules = <Schedule>[];
  final scheduleKeys = <String>[];
  int scheduleBooks = 5;
  Minor repriceTotal = 0;

  @override
  Future<({String id, bool already, int booked})> saveSchedule(ScheduleDraft draft, String key, Minor expectedTotal) async {
    final j = draft.toJson();
    calls.add(
      'saveSchedule $key $expectedTotal ${j['weekdays']} ${j['time']} ${j['starts_on']}'
      '${j['ends_on'] == null ? '' : '-${j['ends_on']}'}${j['use_credit'] == true ? ' credit' : ''}'
      '${j['business_account'] == null ? '' : ' on ${j['business_account']}'}',
    );
    _maybeThrow();
    if (scheduleKeys.contains(key)) return (id: 'sched-${scheduleKeys.indexOf(key) + 1}', already: true, booked: 0);
    scheduleKeys.add(key);
    return (id: 'sched-${scheduleKeys.length}', already: false, booked: scheduleBooks);
  }

  @override
  Future<List<Schedule>> mySchedules() async {
    calls.add('mySchedules');
    _maybeThrow();
    return List.of(schedules);
  }

  @override
  Future<({int booked, int ridesAhead})> setScheduleStatus(String scheduleId, ScheduleStatus status) async {
    calls.add('setScheduleStatus $scheduleId ${status.db}');
    _maybeThrow();
    final i = schedules.indexWhere((s) => s.id == scheduleId);
    if (i < 0) throw const ApiException('This schedule was not found.');
    final old = schedules[i];
    if (old.status == ScheduleStatus.ended && status != ScheduleStatus.ended) {
      throw const ApiException('This schedule has ended. Set up a new one.');
    }
    schedules[i] = Schedule.fromJson(fakeScheduleRow(id: old.id, status: status.db))!;
    final ahead = old.occurrences.where((o) => o.booked).length;
    return (booked: status == ScheduleStatus.active && old.status != status ? 2 : 0, ridesAhead: ahead);
  }

  @override
  Future<int> repriceSchedule(String scheduleId, Minor expectedTotal) async {
    calls.add('repriceSchedule $scheduleId $expectedTotal');
    _maybeThrow();
    if (repriceTotal != expectedTotal) {
      throw ApiException('The price has changed to ${formatCad(repriceTotal)}. Check it and try again.');
    }
    return 1;
  }

  // The desk: plans, months, credit.
  final deskPlans = <PlanOffer>[];
  final deskPeriods = <PlanPeriod>[];
  final wallets = <String, Wallet>{};

  @override
  Future<List<PlanOffer>> adminPlans() async {
    calls.add('adminPlans');
    _maybeThrow();
    return List.of(deskPlans);
  }

  @override
  Future<String> adminSavePlan(Map<String, Object?> plan) async {
    calls.add('adminSavePlan ${[for (final e in plan.entries) '${e.key}=${e.value}'].join(' ')}');
    _maybeThrow();
    final name = '${plan['name'] ?? ''}'.trim();
    if (name.length < 2 || name.length > 60) throw const ApiException('Name the plan (2 to 60 characters).');
    if (deskPlans.any((p) => p.name.toLowerCase() == name.toLowerCase() && p.id != plan['id'])) {
      throw const ApiException('Another plan has that name.');
    }
    return (plan['id'] as String?) ?? 'plan-new';
  }

  @override
  Future<List<PlanPeriod>> adminPlanPeriods({bool dueOnly = true}) async {
    calls.add('adminPlanPeriods $dueOnly');
    _maybeThrow();
    return [for (final p in deskPeriods) if (!dueOnly || p.status == PeriodStatus.due) p];
  }

  @override
  Future<void> adminMarkPeriodPaid(String periodId, String reference) async {
    calls.add('adminMarkPeriodPaid $periodId $reference');
    _maybeThrow();
    if (reference.trim().length < 2) {
      throw const ApiException('Enter the payment reference (transfer, cheque or receipt number).');
    }
  }

  @override
  Future<void> adminVoidPeriod(String periodId, String reason) async {
    calls.add('adminVoidPeriod $periodId $reason');
    _maybeThrow();
    if (reason.trim().length < 3) throw const ApiException('Say why it is void.');
  }

  @override
  Future<void> adminGrantCredit(String userId, Minor amount, String note, {int validDays = 365}) async {
    calls.add('adminGrantCredit $userId $amount ${validDays}d $note');
    _maybeThrow();
    if (amount < 100 || amount > 10000000) throw const ApiException('Credit must be between \$1 and \$100,000.');
    if (note.trim().length < 3) throw const ApiException('Say what the credit is for (the customer sees this).');
  }

  @override
  Future<Wallet> adminWallet(String userId) async {
    calls.add('adminWallet $userId');
    _maybeThrow();
    final w = wallets[userId];
    if (w == null) throw const ApiException('That person was not found.');
    return w;
  }

  // Add-ons. The partner's desk and each ride's add-ons are kept as rows and change the way the database's would.
  bool serviceApproved = true;
  List<String> serviceMissing = [];
  final offerRows = <Map<String, Object?>>[];
  final requestRows = <Map<String, Object?>>[];
  final rideAddonRows = <String, Map<String, Object?>>{};
  final addonKeys = <String>[];

  @override
  Future<ServiceDesk> myServiceDesk() async {
    calls.add('myServiceDesk');
    _maybeThrow();
    return ServiceDesk.fromJson({
      'approved': serviceApproved,
      'missing': serviceMissing,
      'offers': offerRows,
      'requests': requestRows,
    })!;
  }

  @override
  Future<String> saveOffer(OfferDraft draft) async {
    final j = draft.toJson();
    calls.add('saveOffer ${[for (final e in j.entries) '${e.key}=${e.value}'].join(' ')}');
    _maybeThrow();
    if (!serviceApproved) throw const ApiException('Offers are added once your application for services is approved.');
    final problem = offerProblem(draft);
    if (problem != null) throw ApiException(problem);
    final id = draft.id ?? 'offer-${offerRows.length + 1}';
    offerRows.removeWhere((o) => o['id'] == id);
    offerRows.add({...j, 'id': id, 'hidden_by_desk': false, 'missing': <String>[]});
    return id;
  }

  Map<String, Object?> _request(String id) => requestRows.firstWhere((r) => r['id'] == id,
      orElse: () => throw const ApiException('This request was not found.'));

  @override
  Future<String> respondAddon(String addonId, bool accept, {String? reason}) async {
    calls.add('respondAddon $addonId $accept${reason == null ? '' : ' $reason'}');
    _maybeThrow();
    final r = _request(addonId);
    if (r['status'] == 'accepted' && accept) return 'accepted';
    if (r['status'] == 'declined' && !accept) return 'declined';
    if (r['status'] != 'requested') throw const ApiException('This request is no longer open.');
    r['status'] = accept ? 'accepted' : 'declined';
    if (!accept) r['decline_reason'] = reason == null || reason.trim().isEmpty ? null : reason.trim();
    return r['status'] as String;
  }

  @override
  Future<void> completeAddon(String addonId) async {
    calls.add('completeAddon $addonId');
    _maybeThrow();
    final r = _request(addonId);
    if (r['status'] == 'completed') return;
    if (r['status'] != 'accepted') throw const ApiException('Only an accepted add-on can be marked done.');
    if (r['can_complete'] != true) throw const ApiException('You can mark it done once it has started.');
    r['status'] = 'completed';
  }

  @override
  Future<bool> cancelAddon(String addonId, {String? reason}) async {
    calls.add('cancelAddon $addonId${reason == null ? '' : ' $reason'}');
    _maybeThrow();
    final mine = [for (final x in rideAddonRows.values) ...(x['addons'] as List).cast<Map<String, Object?>>()];
    final r = mine.where((a) => a['id'] == addonId).firstOrNull ??
        requestRows.where((a) => a['id'] == addonId).firstOrNull ??
        (role == 'admin' ? deskAddonRows.where((a) => a['id'] == addonId).firstOrNull : null);
    if (r == null) throw const ApiException('This add-on was not found.');
    if (r['status'] == 'cancelled') return true;
    if (r['status'] != 'requested' && r['status'] != 'accepted') {
      throw const ApiException('This add-on is no longer open.');
    }
    final customer = mine.contains(r);
    if (customer && r['can_cancel'] != true) throw ApiException('${r['cancel_message']}');
    if ((!customer || role == 'admin') && (reason ?? '').trim().length < 3) {
      throw const ApiException('Say why, so the customer knows.');
    }
    r['status'] = 'cancelled';
    r['cancelled_by'] = role == 'admin' ? 'admin' : customer ? 'customer' : 'provider';
    r['cancel_reason'] = reason?.trim();
    r['can_cancel'] = false;
    r['cancel_message'] = null;
    return false;
  }

  @override
  Future<RideAddons> addonsForRide(String rideId) async {
    calls.add('addonsForRide $rideId');
    _maybeThrow();
    // A ride with nothing set up here can take nothing (as a finished ride would answer).
    return RideAddons.fromJson(rideAddonRows[rideId] ?? const {'can_add': false})!;
  }

  @override
  Future<({String id, bool already})> requestAddon(String rideId, String offerId, String note, String key,
      Minor expectedTotal) async {
    calls.add('requestAddon $rideId $offerId $key $expectedTotal${note.isEmpty ? '' : ' $note'}');
    _maybeThrow();
    final i = addonKeys.indexOf(key);
    if (i >= 0) return (id: 'addon-${i + 1}', already: true);
    final ride = rideAddonRows[rideId];
    if (ride == null) throw const ApiException('This ride was not found.');
    final offers = (ride['offers'] as List).cast<Map<String, Object?>>();
    final o = offers.where((x) => x['id'] == offerId).firstOrNull;
    if (o == null) throw const ApiException('This offer is not available any more.');
    if (addonNoteProblem(note) case final p?) throw ApiException(p);
    if (o['total_minor'] != expectedTotal) {
      throw ApiException('The price is now ${formatCad(o['total_minor'] as int)}. Check it and try again.');
    }
    addonKeys.add(key);
    final id = 'addon-${addonKeys.length}';
    offers.remove(o);
    (ride['addons'] as List).add(fakeAddonRow(id: id, rideId: rideId, offerId: offerId, title: o['title'] as String,
        note: note.trim().isEmpty ? null : note.trim()));
    return (id: id, already: false);
  }

  final deskOfferRows = <Map<String, Object?>>[];
  final deskAddonRows = <Map<String, Object?>>[];

  @override
  Future<List<ServiceOffer>> adminOffers() async {
    calls.add('adminOffers');
    _maybeThrow();
    return [for (final o in deskOfferRows) ?ServiceOffer.fromJson(o)];
  }

  @override
  Future<void> adminHideOffer(String offerId, bool hidden, {String? note}) async {
    calls.add('adminHideOffer $offerId $hidden${note == null ? '' : ' $note'}');
    _maybeThrow();
    if (hidden && (note ?? '').trim().length < 3) throw const ApiException('Say why, so the partner knows.');
    final o = deskOfferRows.where((x) => x['id'] == offerId).firstOrNull;
    if (o == null) throw const ApiException('That offer was not found.');
    o['hidden_by_desk'] = hidden;
    o['hidden_note'] = hidden ? note!.trim() : null;
  }

  @override
  Future<List<RideAddon>> adminAddons({bool openOnly = true}) async {
    calls.add('adminAddons $openOnly');
    _maybeThrow();
    return [
      for (final a in deskAddonRows)
        if (!openOnly || a['status'] == 'requested' || a['status'] == 'accepted') ?RideAddon.fromJson(a),
    ];
  }
}

/// An offer shaped like `offer_json` (with what it still needs, and the desk's fields).
Map<String, Object?> fakeOfferRow({
  String id = 'offer-1',
  String category = 'photo_video',
  String title = 'Arrival portraits',
  int price = 30000,
  int duration = 60,
  int notice = 24,
  String place = 'dropoff',
  bool active = true,
  bool hidden = false,
  String? hiddenNote,
  List<String> missing = const [],
  String? provider,
  int openRequests = 0,
}) => {
  'id': id,
  'category': category,
  'title': title,
  'description': 'Twenty edited photos.',
  'price_minor': price,
  'duration_minutes': duration,
  'min_notice_hours': notice,
  'place': place,
  'active': active,
  'hidden_by_desk': hidden,
  'hidden_note': hiddenNote,
  'missing': missing,
  'provider_name': provider,
  'provider_email': provider == null ? null : 'studio@example.com',
  'open_requests': openRequests,
};

/// An offer as `addons_for_ride` lists it for one ride.
Map<String, Object?> fakeOptionRow({
  String id = 'offer-1',
  String category = 'photo_video',
  String title = 'Arrival portraits',
  String provider = 'Pike Studio',
  String place = 'dropoff',
  int price = 30000,
  int? total,
}) => {
  'id': id,
  'category': category,
  'title': title,
  'description': 'Twenty edited photos.',
  'provider_name': provider,
  'place': place,
  'starts_at': '2026-12-08T00:40:00Z',
  'ends_at': '2026-12-08T01:40:00Z',
  'duration_minutes': 60,
  'price_minor': price,
  'tax_minor': taxOn(price, 1300),
  'total_minor': total ?? price + taxOn(price, 1300),
};

/// An add-on shaped like `addon_json` (the customer's side unless [customer] is given).
Map<String, Object?> fakeAddonRow({
  String id = 'addon-1',
  String rideId = 'ride-1',
  String offerId = 'offer-1',
  String title = 'Arrival portraits',
  String status = 'requested',
  String? note,
  bool canCancel = true,
  String? cancelMessage = 'Cancelling is free.',
  String? customer,
  bool canComplete = false,
  String? declineReason,
  String? cancelReason,
  String? cancelledBy,
}) => {
  'id': id,
  'ride_id': rideId,
  'offer_id': offerId,
  'category': 'photo_video',
  'title': title,
  'provider_name': 'Pike Studio',
  'place': 'dropoff',
  'address': {'label': 'Pearson T3', 'address': '6301 Silver Dart Dr'},
  'starts_at': '2026-12-08T00:40:00Z',
  'ends_at': '2026-12-08T01:40:00Z',
  'price_minor': 30000,
  'tax_minor': 3900,
  'total_minor': 33900,
  'note': note,
  'status': status,
  'respond_by': '2026-12-06T20:00:00Z',
  'decline_reason': declineReason,
  'cancelled_by': cancelledBy,
  'cancel_reason': cancelReason,
  'can_cancel': (status == 'requested' || status == 'accepted') && canCancel,
  'cancel_message': status == 'requested' || status == 'accepted' ? cancelMessage : null,
  'customer_first_name': customer,
  'ride_status': customer == null ? null : 'accepted',
  'can_complete': canComplete,
  'customer_name': customer == null ? null : '$customer Lane',
  'customer_email': customer == null ? null : 'avery@example.com',
  'provider_email': customer == null ? null : 'studio@example.com',
};

/// A `plan_json` answer (the desk's has subscribers).
Map<String, Object?> fakePlanRow({
  String id = 'plan-1',
  String name = 'Signature',
  Minor price = 50000,
  Minor credit = 60000,
  int days = 60,
  int multiplier = 2,
  bool active = true,
  int? subscribers,
}) => {
  'id': id,
  'name': name,
  'description': 'Rides every month, for less.',
  'price_minor': price,
  'tax_minor': taxOn(price, 1300),
  'total_minor': price + taxOn(price, 1300),
  'credit_minor': credit,
  'credit_valid_days': days,
  'points_multiplier': multiplier,
  'active': active,
  'subscribers': ?subscribers,
};

/// A `period_json` answer, with what the desk also reads.
Map<String, Object?> fakePeriodRow({String id = 'month-1', String status = 'due', String? customer = 'Avery Lane'}) => {
  'id': id,
  'period_start': '2026-12-05',
  'period_end': '2027-01-04',
  'price_minor': 50000,
  'tax_minor': 6500,
  'total_minor': 56500,
  'credit_minor': 60000,
  'status': status,
  'paid_reference': status == 'paid' ? 'E-TRANSFER 4411' : null,
  'void_reason': status == 'void' ? 'Not paid before the next month began.' : null,
  'plan_name': 'Signature',
  'customer_name': customer,
  'customer_email': 'avery@example.com',
  'subscription_status': 'active',
};

/// A `my_wallet` answer: 1,250 points and CA$75.00 of credit in two lots, one plan offered.
Wallet fakeWallet({int points = 1250, Object? plan, List<Map<String, Object?>>? plans}) => Wallet.fromJson({
  'points': points,
  'points_per_dollar': 1,
  'points_multiplier': 1,
  'redeem_block': 500,
  'redeem_value_minor': 2500,
  'credit_minor': 7500,
  'credits': [
    {
      'id': 'lot-a',
      'source': 'points',
      'amount_minor': 5000,
      'remaining_minor': 5000,
      'expires_at': '2027-12-06T05:00:00Z',
      'note': null,
      'created_at': '2026-12-05T20:00:00Z',
    },
    {
      'id': 'lot-b',
      'source': 'desk',
      'amount_minor': 3000,
      'remaining_minor': 2500,
      'expires_at': null,
      'note': 'Sorry about the wait on Friday.',
      'created_at': '2026-12-01T20:00:00Z',
    },
  ],
  'activity': [
    {'at': '2026-12-05T20:00:00Z', 'kind': 'credit', 'amount': 5000, 'label': 'From points'},
    {'at': '2026-12-04T19:00:00Z', 'kind': 'credit', 'amount': -500, 'label': 'Ride on Dec 4'},
    {'at': '2026-12-03T19:00:00Z', 'kind': 'points', 'amount': 120, 'label': 'Ride completed'},
  ],
  'plan': plan,
  'plans': plans ?? [fakePlanRow()],
})!;

/// A `my_schedules` row: weekdays at 8:30 AM, Yorkville to Pearson, one ride booked and one skipped for price.
Map<String, Object?> fakeScheduleRow({String id = 'sched-1', String status = 'active', bool priceWentUp = true}) => {
  'id': id,
  'status': status,
  'request': {
    'category': 'black_suv',
    'kind': 'trip',
    'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave, Toronto, ON', 'lat': 43.6708, 'lng': -79.3935},
    'dropoff': {'label': 'Toronto Pearson, Terminal 3', 'address': '6301 Silver Dart Dr', 'lat': 43.6813, 'lng': -79.6127},
    'passengers': 1,
    'bags': 1,
  },
  'weekdays': [1, 2, 3, 4, 5],
  'time': '08:30',
  'starts_on': '2026-12-07',
  'ends_on': null,
  'use_credit': true,
  'agreed_total_minor': 11300,
  'business_account': null,
  'occurrences': [
    {
      'pickup_at': DateTime.now().toUtc().add(const Duration(days: 1)).toIso8601String(),
      'status': 'booked',
      'note': null,
      'ride_id': 'ride-7',
      'ride_status': 'searching',
    },
    if (priceWentUp)
      {
        'pickup_at': DateTime.now().toUtc().add(const Duration(days: 2)).toIso8601String(),
        'status': 'skipped',
        'note': 'The price went up to CA\$120.00. Open the schedule to accept it.',
        'ride_id': null,
        'ride_status': null,
      },
  ],
};

/// A quote shaped like `quote_ride`'s answer.
Quote fakeQuote({Minor fare = 10000, List<String> errors = const []}) => Quote.fromJson({
      'lines': [
        {'label': 'Black SUV fare · 23.0 km, about 42 min (estimated)', 'amount_minor': fare, 'kind': 'service'},
        {'label': 'HST 13%', 'amount_minor': taxOn(fare, 1300), 'kind': 'tax'},
      ],
      'subtotal_minor': fare,
      'tax_minor': taxOn(fare, 1300),
      'total_minor': fare + taxOn(fare, 1300),
      'km': 23.0,
      'minutes': 42,
      'cancel_fee_minor': 2500,
      'free_cancel_minutes': 60,
      'pickup_at': DateTime.now().toUtc().add(const Duration(minutes: 10)).toIso8601String(),
      'errors': errors,
    })!;

/// A ride row shaped like the `rides` table.
RideSummary fakeRide({String id = 'ride-1', RideStatus status = RideStatus.accepted, DateTime? at, Minor total = 11300,
        Minor? cancellationCharged}) =>
    RideSummary.fromRow({
      'id': id,
      'status': status.db,
      'category': 'black_suv',
      'kind': 'trip',
      'mode': 'now',
      'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave, Toronto, ON', 'lat': 43.6708, 'lng': -79.3935},
      'dropoff': {'label': 'Toronto Pearson, Terminal 3', 'address': '6301 Silver Dart Dr', 'lat': 43.6813, 'lng': -79.6127},
      'pickup_at': (at ?? DateTime.now().toUtc().add(const Duration(hours: 2))).toIso8601String(),
      'total_minor': total,
      'cancellation_charged_minor': cancellationCharged,
    })!;

/// A `ride_detail` answer.
RideDetail fakeDetail({String id = 'ride-1', RideStatus status = RideStatus.accepted, String side = 'customer',
        String? chauffeurName = 'Robin', Minor creditUsed = 0}) =>
    RideDetail.fromJson({
      'id': id,
      'side': side,
      'status': status.db,
      'category': 'black_suv',
      'kind': 'trip',
      'mode': 'now',
      'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave, Toronto, ON', 'lat': 43.6708, 'lng': -79.3935},
      'dropoff': {'label': 'Toronto Pearson, Terminal 3', 'address': '6301 Silver Dart Dr', 'lat': 43.6813, 'lng': -79.6127},
      'pickup_at': DateTime.now().toUtc().add(const Duration(hours: 2)).toIso8601String(),
      'total_minor': 11300,
      'lines': [
        {'label': 'Black SUV fare', 'amount_minor': 10000, 'kind': 'service'},
        {'label': 'HST 13%', 'amount_minor': 1300, 'kind': 'tax'},
      ],
      'cancel_fee_minor': 2500,
      'free_cancel_minutes': 60,
      'credit_used_minor': creditUsed,
      'chauffeur': chauffeurName == null ? null : {'name': chauffeurName},
      'vehicle': chauffeurName == null ? null : {'make': 'GMC', 'model': 'Yukon Denali', 'colour': 'Black', 'plate': 'WXYZ987'},
      'customer_first_name': side == 'customer' ? null : 'Avery',
      'events': [
        {'at': DateTime.now().toUtc().toIso8601String(), 'status': 'searching', 'note': 'Booked.'},
      ],
    })!;
/// A `my_journeys` row.
Journey fakeJourney({
  String id = 'j1',
  JourneyStatus status = JourneyStatus.quoted,
  List<Map<String, Object?>>? quotes,
  String? acceptedQuoteId,
  String? closedNote,
  String? account,
}) => Journey.fromJson({
  'id': id,
  'occasion': 'wedding',
  'status': status.db,
  'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave, Toronto, ON', 'lat': 43.6708, 'lng': -79.3935},
  'dropoff': {'label': 'Casa Loma', 'address': '1 Austin Terrace, Toronto, ON', 'lat': 43.678, 'lng': -79.4094},
  'starts_at': DateTime.now().toUtc().add(const Duration(days: 10)).toIso8601String(),
  'passengers': 8,
  'bags': 2,
  'vehicles': 2,
  'notes': 'Two black SUVs for the bridal party.',
  'closed_note': closedNote,
  'accepted_quote_id': acceptedQuoteId,
  'business_account': account == null ? null : {'id': 'acct-1', 'name': account},
  'booked_by': 'Avery Lane',
  'quotes': quotes ?? [fakeJourneyQuote()],
})!;

/// A quote shaped like `quote_json`.
Map<String, Object?> fakeJourneyQuote({
  String id = 'q1',
  String status = 'open',
  Minor subtotal = 170000,
  Minor fee = 50000,
  String? note = 'Includes gratuity.',
}) => {
  'id': id,
  'category': 'black_suv',
  'lines': [
    {'label': 'Two Black SUVs, 6 hours', 'amount_minor': subtotal, 'kind': 'service'},
    {'label': 'HST 13%', 'amount_minor': taxOn(subtotal, 1300), 'kind': 'tax'},
  ],
  'subtotal_minor': subtotal,
  'tax_minor': taxOn(subtotal, 1300),
  'total_minor': subtotal + taxOn(subtotal, 1300),
  'cancel_fee_minor': fee,
  'free_cancel_hours': 72,
  'valid_until': DateTime.now().toUtc().add(const Duration(days: 7)).toIso8601String(),
  'status': status,
  'note': note,
};

/// An invoice shaped like the database's.
Invoice fakeInvoice({String id = 'inv-1', String status = 'issued'}) => Invoice.fromJson({
  'id': id,
  'number': 'CNC-2026-0001',
  'period_start': '2026-11-03',
  'period_end': '2026-11-30',
  'lines': [
    {'label': 'Nov 03 · Yorkville Avenue → Pearson T3 · Avery Lane', 'amount_minor': 10000, 'tax_minor': 1300},
    {
      'label': 'Nov 12 · Yorkville Avenue → Union Station · Jamie Cole · cancellation fee',
      'amount_minor': 2500,
      'tax_minor': 0,
    },
  ],
  'subtotal_minor': 12500,
  'tax_minor': 1300,
  'total_minor': 13800,
  'status': status,
  'due_on': '2026-12-30',
  'paid_reference': status == 'paid' ? 'EFT 1001' : null,
  'void_reason': status == 'void' ? 'Wrong period' : null,
})!;
