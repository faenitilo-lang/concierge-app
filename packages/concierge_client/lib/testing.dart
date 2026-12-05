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
    calls.add('book $key $expectedTotal${draft.businessAccountId == null ? '' : ' on ${draft.businessAccountId}'}');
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
}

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
        String? chauffeurName = 'Robin'}) =>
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
