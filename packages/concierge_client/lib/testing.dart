/// A pretend CONCIERGE server for widget tests: it answers like the database (same sentences, same shapes) and
/// records every call. Not for use in an app.
library;

import 'dart:async';
import 'dart:convert';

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
      '${draft.creditMinor > 0 ? ' credit=${draft.creditMinor}' : ''}'
      '${draft.note.trim().isEmpty ? '' : ' note=${draft.note.trim()}'}',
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

  /// What `admin_ride_candidates` answers, by ride.
  final candidateRows = <String, List<Map<String, Object?>>>{};

  @override
  Future<List<RideCandidate>> rideCandidates(String rideId) async {
    calls.add('rideCandidates $rideId');
    _maybeThrow();
    final rows = candidateRows[rideId];
    if (rows == null) throw const ApiException('This ride already has a chauffeur or is over.');
    return RideCandidate.listFrom(rows);
  }

  /// While set, [offerRide] waits for it (to test a second tap while the first is on its way).
  Completer<void>? offerGate;

  /// Like the database: the offer moves to the chosen chauffeur; asking again for the same one is "already".
  @override
  Future<bool> offerRide(String rideId, String chauffeurId) async {
    calls.add('offerRide $rideId $chauffeurId');
    await offerGate?.future;
    _maybeThrow();
    final rows = candidateRows[rideId];
    if (rows == null) throw const ApiException('This ride already has a chauffeur or is over.');
    final chosen = rows.where((r) => r['chauffeur_id'] == chauffeurId).firstOrNull;
    if (chosen == null) throw const ApiException('That chauffeur cannot take this ride now.');
    if (chosen['pending'] == true) return true;
    for (final r in rows) {
      r['pending'] = r == chosen;
    }
    return false;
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
  Future<List<JourneyCandidate>> journeyCandidates(String journeyId) async {
    calls.add('journeyCandidates $journeyId');
    _maybeThrow();
    return JourneyCandidate.listFrom(journeyCandidateRows);
  }

  /// What `admin_journey_candidates` answers, and the gate that holds the desk's and the chauffeur's answers.
  List<Map<String, Object?>> journeyCandidateRows = [];
  Completer<void>? journeyGate;

  @override
  Future<bool> offerJourney(String journeyId, String chauffeurId) async {
    calls.add('offerJourney $journeyId $chauffeurId');
    await journeyGate?.future;
    _maybeThrow();
    final row = [for (final r in journeyCandidateRows) if (r['chauffeur_id'] == chauffeurId) r].firstOrNull;
    if (row == null) throw const ApiException('That chauffeur cannot take this journey.');
    if (row['pending'] == true) return true;
    row['pending'] = true;
    return false;
  }

  @override
  Future<void> withdrawJourneyDriver(String driverId, String reason) async {
    calls.add('withdrawJourneyDriver $driverId|$reason');
    await journeyGate?.future;
    _maybeThrow();
    if (reason.trim().isEmpty) throw const ApiException('Say why, for the chauffeur.');
  }

  /// What `my_journey_offers` answers; answering changes the row's status like the database.
  List<Map<String, Object?>> journeyOfferRows = [];

  @override
  Future<List<JourneyOffer>> myJourneyOffers() async {
    calls.add('myJourneyOffers');
    _maybeThrow();
    return JourneyOffer.listFrom([
      for (final r in journeyOfferRows) if (r['status'] != 'declined') r,
    ]);
  }

  @override
  Future<void> answerJourney(String offerId, bool accept, {String? reason}) async {
    calls.add('answerJourney $offerId $accept${reason == null ? '' : '|$reason'}');
    await journeyGate?.future;
    _maybeThrow();
    final row = [for (final r in journeyOfferRows) if (r['id'] == offerId) r].firstOrNull;
    if (row == null) throw const ApiException('This journey offer was not found.');
    final want = accept ? 'accepted' : 'declined';
    if (row['status'] == want) return;
    if (row['status'] != 'offered') throw const ApiException('This offer is no longer open.');
    row['status'] = want;
  }

  /// Holds a rating or a follow-up until completed, to see what the screen does meanwhile.
  Completer<void>? ratingGate;

  @override
  Future<bool> rateRide(String rideId, int stars, {String? comment}) async {
    calls.add('rateRide $rideId $stars${comment == null ? '' : '|$comment'}');
    await ratingGate?.future;
    _maybeThrow();
    final d = details[rideId];
    if (d == null) throw const ApiException('This ride was not found.');
    final old = d.rating;
    if (old != null) {
      if (old.stars == stars && old.comment == comment) return true;
      throw const ApiException('You already rated this ride.');
    }
    details[rideId] = d.rated(RideRating(stars: stars, comment: comment, ratedAt: DateTime.utc(2026, 12, 5, 21)));
    return false;
  }

  /// What `my_rating_summary` answers.
  RatingSummary ratingSummary = const RatingSummary(count: 0, floor: 5);

  @override
  Future<RatingSummary> myRatingSummary() async {
    calls.add('myRatingSummary');
    _maybeThrow();
    return ratingSummary;
  }

  /// What `admin_ratings` answers (all of them; waiting only keeps the low ones nobody followed up).
  List<DeskRating> deskRatings = [];
  List<ChauffeurStanding> standings = [];

  @override
  Future<DeskRatings> adminRatings({bool waitingOnly = true}) async {
    calls.add('adminRatings $waitingOnly');
    _maybeThrow();
    return DeskRatings([for (final r in deskRatings) if (!waitingOnly || r.waiting) r], List.of(standings));
  }

  @override
  Future<bool> followUpRating(String rideId, String note) async {
    calls.add('followUpRating $rideId|$note');
    await ratingGate?.future;
    _maybeThrow();
    final i = deskRatings.indexWhere((r) => r.rideId == rideId);
    if (i < 0) throw const ApiException('This rating was not found.');
    final r = deskRatings[i];
    if (r.followedUpAt != null) return true;
    if (note.trim().length < 3) throw const ApiException('Say what was done.');
    deskRatings[i] = DeskRating(rideId: r.rideId, stars: r.stars, ratedAt: r.ratedAt, pickupAt: r.pickupAt,
        pickup: r.pickup, dropoff: r.dropoff, category: r.category, comment: r.comment, customerName: r.customerName,
        chauffeurName: r.chauffeurName, followedUpAt: DateTime.utc(2026, 12, 5, 22), followUpNote: note);
    return false;
  }

  /// Holds a note change until completed.
  Completer<void>? noteGate;

  @override
  Future<bool> setRideNote(String rideId, String? note) async {
    calls.add('setRideNote $rideId|${note ?? ''}');
    await noteGate?.future;
    _maybeThrow();
    final d = details[rideId];
    if (d == null) throw const ApiException('This ride was not found.');
    final problem = rideNoteProblem(note ?? '');
    if (problem != null) throw ApiException(problem);
    if (!noteChangeable(d.summary.status)) throw const ApiException('The note can be changed until the ride starts.');
    final n = (note ?? '').trim().isEmpty ? null : note!.trim();
    if (d.summary.note == n) return true;
    details[rideId] = d.withNote(n);
    return false;
  }

  /// Notices, newest first, as the database keeps them for the signed-in person; [readError] makes marking them read
  /// fail once.
  List<Notice> notices = [];
  ApiException? readError;

  @override
  Future<MyNotices> myNotices() async {
    calls.add('myNotices');
    _maybeThrow();
    final shown = (List.of(notices)..sort((a, b) => b.id.compareTo(a.id))).take(50).toList();
    return MyNotices(notices.where((n) => !n.read).length, shown);
  }

  @override
  Future<int> readNotices(int upTo) async {
    calls.add('readNotices $upTo');
    final e = readError;
    if (e != null) {
      readError = null;
      throw e;
    }
    var marked = 0;
    notices = [
      for (final n in notices)
        if (!n.read && n.id <= upTo)
          (() {
            marked++;
            return Notice(id: n.id, kind: n.kind, title: n.title, body: n.body, at: n.at, rideId: n.rideId,
                lostId: n.lostId, read: true);
          })()
        else
          n,
    ];
    return marked;
  }

  /// Saved places as the database keeps them (kept in order by name), the recent ones, and a gate that holds a
  /// save or a removal until completed.
  List<SavedPlace> savedPlaces = [];
  List<Place> recentPlaces = [];
  Completer<void>? placeGate;

  @override
  Future<MyPlaces> myPlaces() async {
    calls.add('myPlaces');
    _maybeThrow();
    final saved = List.of(savedPlaces)..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return MyPlaces(saved, [
      for (final p in recentPlaces)
        if (!savedPlaces.any((s) => s.place.address == p.address)) p,
    ]);
  }

  @override
  Future<bool> savePlace(String name, Place place) async {
    calls.add('savePlace $name|${place.label}');
    await placeGate?.future;
    _maybeThrow();
    final problem = placeNameProblem(name);
    if (problem != null) throw ApiException(problem);
    final n = name.trim();
    final i = savedPlaces.indexWhere((s) => s.name.toLowerCase() == n.toLowerCase());
    if (i >= 0) {
      final old = savedPlaces[i];
      if (old.name == n && old.place.address == place.address && old.place.label == place.label) return true;
      savedPlaces[i] = SavedPlace(old.id, n, place);
      return false;
    }
    if (savedPlaces.length >= savedPlacesMax) throw const ApiException('You can save up to 10 places. Remove one first.');
    savedPlaces.add(SavedPlace('place-${savedPlaces.length + 1}', n, place));
    return false;
  }

  @override
  Future<bool> removePlace(String id) async {
    calls.add('removePlace $id');
    await placeGate?.future;
    _maybeThrow();
    final before = savedPlaces.length;
    savedPlaces.removeWhere((s) => s.id == id);
    return savedPlaces.length == before;
  }

  /// Lost property: every report, as the desk sees it (the fake gives each side all of it). [lostGate] holds a
  /// report, an answer or a close until completed.
  List<LostItem> lostItems = [];
  Completer<void>? lostGate;

  @override
  Future<bool> reportLostItem(String rideId, String description) async {
    calls.add('reportLostItem $rideId|$description');
    await lostGate?.future;
    _maybeThrow();
    final d = details[rideId];
    if (d == null) throw const ApiException('This ride was not found.');
    final problem = lostReportProblem(description);
    if (problem != null) throw ApiException(problem);
    final text = description.trim();
    if (lostItems.any((x) => x.rideId == rideId && x.open && x.description.toLowerCase() == text.toLowerCase())) {
      return true;
    }
    if (lostItems.where((x) => x.rideId == rideId && x.open).length >= 3) {
      throw const ApiException('This ride already has three open reports. Add to one of them by writing to the desk.');
    }
    lostItems.add(LostItem(id: 'lost-${lostItems.length + 1}', rideId: rideId, description: text,
        status: LostStatus.reported, reportedAt: DateTime.utc(2026, 12, 5, 22), pickupAt: d.summary.pickupAt,
        pickup: d.summary.pickup.label, dropoff: d.summary.dropoff?.label, chauffeurName: d.chauffeurName));
    return false;
  }

  @override
  Future<List<LostItem>> myLostItems() async {
    calls.add('myLostItems');
    _maybeThrow();
    return List.of(lostItems);
  }

  @override
  Future<List<LostItem>> lostItemsForMe() async {
    calls.add('lostItemsForMe');
    _maybeThrow();
    return List.of(lostItems);
  }

  @override
  Future<bool> answerLostItem(String id, bool found, {String? note}) async {
    calls.add('answerLostItem $id $found${note == null ? '' : '|$note'}');
    await lostGate?.future;
    _maybeThrow();
    final i = lostItems.indexWhere((x) => x.id == id);
    if (i < 0) throw const ApiException('This report was not found.');
    final x = lostItems[i];
    if (!x.open) throw const ApiException('The desk has closed this report.');
    final problem = lostAnswerProblem(found, note ?? '');
    if (problem != null) throw ApiException(problem);
    final status = found ? LostStatus.found : LostStatus.notFound;
    final n = (note ?? '').trim().isEmpty ? null : note!.trim();
    if (x.status == status && x.chauffeurNote == n) return true;
    lostItems[i] = x.copyWith(status: status, chauffeurNote: n, clearChauffeurNote: n == null,
        answeredAt: DateTime.utc(2026, 12, 5, 23));
    return false;
  }

  @override
  Future<List<LostItem>> adminLostItems({bool openOnly = true}) async {
    calls.add('adminLostItems $openOnly');
    _maybeThrow();
    return [for (final x in lostItems) if (!openOnly || x.open) x];
  }

  @override
  Future<bool> closeLostItem(String id, bool returned, String note) async {
    calls.add('closeLostItem $id $returned|$note');
    await lostGate?.future;
    _maybeThrow();
    final i = lostItems.indexWhere((x) => x.id == id);
    if (i < 0) throw const ApiException('This report was not found.');
    final x = lostItems[i];
    if (!x.open) return true;
    final problem = lostCloseProblem(x, returned, note);
    if (problem != null) throw ApiException(problem);
    lostItems[i] = x.copyWith(status: returned ? LostStatus.returned : LostStatus.closed, deskNote: note.trim(),
        closedAt: DateTime.utc(2026, 12, 6, 9));
    return false;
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

  // Travel. Places, bookings and requests are kept as rows and change the way the database's would.
  bool hostApproved = true;
  List<String> hostMissing = [];
  final listingRows = <Map<String, Object?>>[];
  final hostBookingRows = <Map<String, Object?>>[];
  final browseRows = <Map<String, Object?>>[];
  final stayRows = <Map<String, Object?>>[];
  final stayKeys = <String>[];
  final travelRows = <Map<String, Object?>>[];
  final travelKeys = <String>[];
  final deskListingRows = <Map<String, Object?>>[];
  final deskStayRows = <Map<String, Object?>>[];
  final deskTravelRows = <Map<String, Object?>>[];

  @override
  Future<HostDesk> myHostDesk() async {
    calls.add('myHostDesk');
    _maybeThrow();
    return HostDesk.fromJson({
      'approved': hostApproved,
      'missing': hostMissing,
      'listings': listingRows,
      'bookings': hostBookingRows,
    })!;
  }

  @override
  Future<String> saveListing(ListingDraft draft) async {
    final j = draft.toJson();
    calls.add('saveListing ${[for (final e in j.entries) '${e.key}=${e.value}'].join(' ')}');
    _maybeThrow();
    if (!hostApproved) throw const ApiException('Places are listed once your application as a host is approved.');
    final problem = listingProblem(draft);
    if (problem != null) throw ApiException(problem);
    final id = draft.id ?? 'listing-${listingRows.length + 1}';
    final old = listingRows.where((l) => l['id'] == id).firstOrNull;
    listingRows.removeWhere((l) => l['id'] == id);
    listingRows.add({
      ...j,
      'id': id,
      'cancel_terms': cancelTermsText(draft.freeCancelDays, draft.lateCancelPercent),
      'hidden_by_desk': false,
      'missing': <String>[],
      'blocks': old?['blocks'] ?? <Object?>[],
    });
    return id;
  }

  Map<String, Object?> _myListing(String id) => listingRows.firstWhere((l) => l['id'] == id,
      orElse: () => throw const ApiException('That place was not found.'));

  @override
  Future<String> blockDates(String listingId, DateTime first, DateTime last, {String? note}) async {
    calls.add('blockDates $listingId ${dayIso(first)} ${dayIso(last)}${note == null ? '' : ' $note'}');
    _maybeThrow();
    final l = _myListing(listingId);
    if (last.isBefore(first)) throw const ApiException('Choose days from today, up to a year ahead.');
    final blocks = (l['blocks'] as List);
    final id = 'block-${blocks.length + 1}';
    blocks.add({'id': id, 'first_day': dayIso(first), 'last_day': dayIso(last), 'note': note});
    return id;
  }

  @override
  Future<void> unblockDates(String blockId) async {
    calls.add('unblockDates $blockId');
    _maybeThrow();
    for (final l in listingRows) {
      final blocks = l['blocks'] as List;
      final before = blocks.length;
      blocks.removeWhere((b) => b is Map && b['id'] == blockId);
      if (blocks.length < before) return;
    }
    throw const ApiException('That block was not found.');
  }

  @override
  Future<String> respondStay(String bookingId, bool accept, {String? reason}) async {
    calls.add('respondStay $bookingId $accept${reason == null ? '' : ' $reason'}');
    _maybeThrow();
    final b = hostBookingRows.firstWhere((r) => r['id'] == bookingId,
        orElse: () => throw const ApiException('This request was not found.'));
    if (b['status'] == 'accepted' && accept) return 'accepted';
    if (b['status'] == 'declined' && !accept) return 'declined';
    if (b['status'] != 'requested') throw const ApiException('This request is no longer open.');
    b['status'] = accept ? 'accepted' : 'declined';
    if (!accept) b['decline_reason'] = reason == null || reason.trim().isEmpty ? null : reason.trim();
    if (accept) b['can_cancel'] = true;
    return b['status'] as String;
  }

  @override
  Future<List<Listing>> browseStays({ListingKind? kind}) async {
    calls.add('browseStays ${kind?.db}');
    _maybeThrow();
    return Listing.listFrom([for (final l in browseRows) if (kind == null || l['kind'] == kind.db) l]);
  }

  Map<String, Object?> _open(String id) => browseRows.firstWhere((l) => l['id'] == id,
      orElse: () => throw const ApiException('This place is not available any more.'));

  @override
  Future<Listing> stayListing(String listingId) async {
    calls.add('stayListing $listingId');
    _maybeThrow();
    return Listing.fromJson(_open(listingId))!;
  }

  /// Prices a choice the way `stay_terms` does (nights or hours times the price, the fee, HST 13%).
  Map<String, Object?> _stayTerms(Map<String, Object?> l, Map<String, Object?> choice) {
    final kind = ListingKind.fromDb(l['kind'])!;
    final price = l['price_minor'] as int, fee = l['fee_minor'] as int, least = l['min_units'] as int;
    final guests = choice['guests'] as int? ?? 0;
    late int units;
    late DateTime start, end;
    if (kind.isCharter) {
      units = choice['hours'] as int? ?? 0;
      if (units < least || units > 12) throw ApiException('Charters are $least to 12 hours.');
      start = DateTime.parse(choice['starts_at'] as String);
      end = start.add(Duration(hours: units));
    } else {
      final ci = DateTime.parse('${choice['check_in']}T00:00:00Z'), co = DateTime.parse('${choice['check_out']}T00:00:00Z');
      if (!co.isAfter(ci)) throw const ApiException('You leave after the day you arrive.');
      units = nightsBetween(ci, co);
      if (units < least) throw ApiException('This place needs at least $least nights.');
      final taken = [for (final t in (l['taken_days'] as List? ?? const [])) ?DayRange.fromJson(t)];
      for (var d = ci; d.isBefore(co); d = d.add(const Duration(days: 1))) {
        if (taken.any((r) => r.contains(d))) throw const ApiException('Those dates are not available. Choose others.');
      }
      start = ci.add(const Duration(hours: 20));
      end = co.add(const Duration(hours: 16));
    }
    if (guests < 1 || guests > (l['max_guests'] as int)) {
      throw ApiException('This place takes 1 to ${l['max_guests']} guests.');
    }
    final sub = price * units + fee, tax = taxOn(sub, 1300);
    return {
      'check_in': choice['check_in'],
      'check_out': choice['check_out'],
      'starts_at': start.toUtc().toIso8601String(),
      'ends_at': end.toUtc().toIso8601String(),
      'units': units,
      'guests': guests,
      'lines': [
        {'label': '$units ${units == 1 ? kind.unit : '${kind.unit}s'} × ${formatCad(price)}', 'amount_minor': price * units,
          'kind': 'price'},
        if (fee > 0) {'label': kind.feeLabel, 'amount_minor': fee, 'kind': 'fee'},
        {'label': 'HST 13%', 'amount_minor': tax, 'kind': 'tax'},
      ],
      'subtotal_minor': sub,
      'tax_minor': tax,
      'total_minor': sub + tax,
      'cancel_terms': l['cancel_terms'],
    };
  }

  @override
  Future<StayQuote> quoteStay(String listingId, Map<String, Object?> choice) async {
    calls.add('quoteStay $listingId ${[for (final e in choice.entries) '${e.key}=${e.value}'].join(' ')}');
    _maybeThrow();
    return StayQuote.fromJson(_stayTerms(_open(listingId), choice))!;
  }

  @override
  Future<({String id, bool already})> requestStay(String listingId, Map<String, Object?> choice, String key,
      Minor expectedTotal) async {
    calls.add('requestStay $listingId $key $expectedTotal${choice['note'] == null ? '' : ' ${choice['note']}'}');
    _maybeThrow();
    final i = stayKeys.indexOf(key);
    if (i >= 0) return (id: 'stay-${i + 1}', already: true);
    final l = _open(listingId);
    final q = _stayTerms(l, choice);
    if (q['total_minor'] != expectedTotal) {
      throw ApiException('The price is now ${formatCad(q['total_minor'] as int)}. Check it and try again.');
    }
    stayKeys.add(key);
    final id = 'stay-${stayKeys.length}';
    stayRows.insert(0, {
      ...q,
      'id': id,
      'listing_id': listingId,
      'kind': l['kind'],
      'title': l['title'],
      'area': l['area'],
      'host_name': l['host_name'],
      'note': choice['note'],
      'status': 'requested',
      'respond_by': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
      'can_cancel': true,
      'cancel_fee_minor': 0,
      'cancel_message': 'Nothing is booked yet, so cancelling is free.',
    });
    return (id: id, already: false);
  }

  @override
  Future<List<StayBooking>> myStays() async {
    calls.add('myStays');
    _maybeThrow();
    return StayBooking.listFrom(stayRows);
  }

  @override
  Future<Minor> cancelStay(String bookingId, Minor expectedFee, {String? reason}) async {
    calls.add('cancelStay $bookingId $expectedFee${reason == null ? '' : ' $reason'}');
    _maybeThrow();
    final guest = stayRows.where((r) => r['id'] == bookingId).firstOrNull;
    final r = guest ??
        hostBookingRows.where((x) => x['id'] == bookingId).firstOrNull ??
        (role == 'admin' ? deskStayRows.where((x) => x['id'] == bookingId).firstOrNull : null);
    if (r == null) throw const ApiException('This booking was not found.');
    if (r['status'] == 'cancelled') return (r['cancellation_charged_minor'] as int?) ?? 0;
    if (r['status'] != 'requested' && r['status'] != 'accepted') {
      throw const ApiException('This booking is no longer open.');
    }
    var fee = 0;
    if (guest != null && role != 'admin') {
      if (r['can_cancel'] != true) throw ApiException('${r['cancel_message']}');
      fee = (r['cancel_fee_minor'] as int?) ?? 0;
      if (fee != expectedFee) throw ApiException('The cancellation fee is now ${formatCad(fee)}. Check it and try again.');
    } else {
      if ((reason ?? '').trim().length < 3) throw const ApiException('Say why, so the guest knows.');
      if (role != 'admin' && r['status'] == 'requested') throw const ApiException('Decline the request instead.');
    }
    r['status'] = 'cancelled';
    r['cancelled_by'] = role == 'admin' ? 'admin' : guest != null ? 'customer' : 'host';
    r['cancel_reason'] = reason?.trim();
    r['cancellation_charged_minor'] = fee;
    r['can_cancel'] = false;
    r['cancel_message'] = null;
    return fee;
  }

  @override
  Future<String> requestTravel(TravelDraft draft, String key) async {
    final j = draft.toJson();
    calls.add('requestTravel $key ${[for (final e in j.entries) '${e.key}=${e.value}'].join(' ')}');
    _maybeThrow();
    final i = travelKeys.indexOf(key);
    if (i >= 0) return 'travel-${i + 1}';
    final problem = travelProblem(draft, today: TorontoTime.today());
    if (problem != null) throw ApiException(problem);
    travelKeys.add(key);
    final id = 'travel-${travelKeys.length}';
    travelRows.insert(0, {...j, 'id': id, 'status': 'requested', 'quotes': <Object?>[]});
    return id;
  }

  @override
  Future<List<TravelRequest>> myTravel() async {
    calls.add('myTravel');
    _maybeThrow();
    return TravelRequest.listFrom(travelRows);
  }

  @override
  Future<void> acceptTravelQuote(String quoteId, Minor expectedTotal) async {
    calls.add('acceptTravelQuote $quoteId $expectedTotal');
    _maybeThrow();
    for (final r in travelRows) {
      final quotes = (r['quotes'] as List).cast<Map<String, Object?>>();
      final q = quotes.where((x) => x['id'] == quoteId).firstOrNull;
      if (q == null) continue;
      if (q['status'] == 'accepted') return;
      if (q['status'] == 'expired') throw const ApiException('This quote has expired. Ask the desk for a new one.');
      if (q['status'] != 'open' || r['status'] != 'quoted') throw const ApiException('This quote is no longer available.');
      if (q['total_minor'] != expectedTotal) {
        throw ApiException('This quote is ${formatCad(q['total_minor'] as int)}. Check it and accept again.');
      }
      q['status'] = 'accepted';
      quotes.removeWhere((x) => x['status'] == 'open');
      r['status'] = 'accepted';
      return;
    }
    throw const ApiException('This quote was not found.');
  }

  @override
  Future<void> cancelTravel(String requestId, {String? reason}) async {
    calls.add('cancelTravel $requestId${reason == null ? '' : ' $reason'}');
    _maybeThrow();
    final rows = role == 'admin' ? deskTravelRows : travelRows;
    final r = rows.where((x) => x['id'] == requestId).firstOrNull;
    if (r == null) throw const ApiException('This request was not found.');
    if (r['status'] == 'cancelled') return;
    if (!['requested', 'quoted', 'accepted', 'booked'].contains(r['status'])) {
      throw const ApiException('This request is no longer open.');
    }
    if (role != 'admin' && (r['status'] == 'accepted' || r['status'] == 'booked')) {
      throw const ApiException('This is being booked with the supplier. Ask the desk to change or cancel it.');
    }
    if (role == 'admin' && (reason ?? '').trim().length < 3) throw const ApiException('Say why, so the customer knows.');
    r['status'] = 'cancelled';
    r['cancelled_by'] = role == 'admin' ? 'admin' : 'customer';
    r['cancel_reason'] = reason?.trim();
  }

  @override
  Future<List<Listing>> adminListings() async {
    calls.add('adminListings');
    _maybeThrow();
    return Listing.listFrom(deskListingRows);
  }

  @override
  Future<void> adminHideListing(String listingId, bool hidden, {String? note}) async {
    calls.add('adminHideListing $listingId $hidden${note == null ? '' : ' $note'}');
    _maybeThrow();
    if (hidden && (note ?? '').trim().length < 3) throw const ApiException('Say why, so the host knows.');
    final l = deskListingRows.where((x) => x['id'] == listingId).firstOrNull;
    if (l == null) throw const ApiException('That place was not found.');
    l['hidden_by_desk'] = hidden;
    l['hidden_note'] = hidden ? note!.trim() : null;
  }

  @override
  Future<List<StayBooking>> adminStays({bool openOnly = true}) async {
    calls.add('adminStays $openOnly');
    _maybeThrow();
    return StayBooking.listFrom([
      for (final b in deskStayRows)
        if (!openOnly || b['status'] == 'requested' || b['status'] == 'accepted') b,
    ]);
  }

  @override
  Future<List<TravelRequest>> adminTravel({bool openOnly = true}) async {
    calls.add('adminTravel $openOnly');
    _maybeThrow();
    return TravelRequest.listFrom([
      for (final r in deskTravelRows)
        if (!openOnly || ['requested', 'quoted', 'accepted'].contains(r['status'])) r,
    ]);
  }

  Map<String, Object?> _deskTravel(String id) => deskTravelRows.firstWhere((r) => r['id'] == id,
      orElse: () => throw const ApiException('That request was not found.'));

  @override
  Future<String> adminQuoteTravel(String requestId, Map<String, Object?> quote) async {
    calls.add('adminQuoteTravel $requestId ${quote['supplier']} ${quote['valid_days']}');
    _maybeThrow();
    final r = _deskTravel(requestId);
    if (r['status'] != 'requested' && r['status'] != 'quoted') {
      throw const ApiException('This request is no longer waiting for a quote.');
    }
    final quotes = (r['quotes'] as List);
    final id = '$requestId-q${quotes.length + 1}';
    final lines = (quote['lines'] as List).cast<Map<String, Object?>>();
    quotes.add(fakeTravelQuoteRow(id: id, supplier: quote['supplier'] as String,
        lines: [for (final l in lines) {'label': l['label'], 'amount_minor': l['amount_minor']}],
        terms: quote['terms'] as String));
    r['status'] = 'quoted';
    return id;
  }

  @override
  Future<void> adminWithdrawTravelQuote(String quoteId) async {
    calls.add('adminWithdrawTravelQuote $quoteId');
    _maybeThrow();
    for (final r in deskTravelRows) {
      final quotes = (r['quotes'] as List).cast<Map<String, Object?>>();
      final q = quotes.where((x) => x['id'] == quoteId).firstOrNull;
      if (q == null) continue;
      if (q['status'] != 'open') throw const ApiException('Only an open quote can be withdrawn.');
      q['status'] = 'withdrawn';
      if (!quotes.any((x) => x['status'] == 'open')) r['status'] = 'requested';
      return;
    }
    throw const ApiException('That quote was not found.');
  }

  @override
  Future<void> adminCloseTravel(String requestId, String note) async {
    calls.add('adminCloseTravel $requestId $note');
    _maybeThrow();
    final r = _deskTravel(requestId);
    if (r['status'] != 'requested' && r['status'] != 'quoted') {
      throw const ApiException('Only a request not yet accepted can be closed.');
    }
    if (note.trim().length < 3) throw const ApiException('Say why, so the customer knows.');
    r['status'] = 'closed';
    r['closed_note'] = note.trim();
  }

  @override
  Future<void> adminMarkTravelBooked(String requestId, String reference) async {
    calls.add('adminMarkTravelBooked $requestId $reference');
    _maybeThrow();
    final r = _deskTravel(requestId);
    if (r['status'] != 'accepted') throw const ApiException('Only an accepted quote can be marked booked.');
    if (reference.trim().length < 3) throw const ApiException('Enter the supplier\'s booking reference.');
    r['status'] = 'booked';
    r['booking_reference'] = reference.trim();
  }

  // Concierge chat and BottlesUp events, kept as rows that change the way the database's would.
  final chatRows = <Map<String, Object?>>[];
  final _chatKeys = <String, Map<String, Object?>>{};
  bool chatWithDesk = false;
  int _seq = 0;

  /// What the concierge answers to the newest customer line: a reply and an optional suggestion (as the database
  /// keeps it). Null: the concierge is not set up, so the conversation goes to the desk.
  ({String reply, Map<String, Object?>? suggestion})? Function(String question)? conciergeAnswers;

  final eventRows = <Map<String, Object?>>[];

  /// False: the events functions are missing on this server (the migration is not applied).
  bool eventsSetUp = true;

  /// Thrown (once) by [rideEvent], as when the connection drops.
  Object? rideEventError;

  /// Thrown (once) by [askConcierge], as when the edge function cannot be reached.
  Object? askConciergeError;

  void _events() {
    if (!eventsSetUp) throw const ApiException('This is not set up on this server yet.', notSetUp: true);
  }
  final rideEventRows = <String, Map<String, Object?>>{};
  final deskEventRows = <Map<String, Object?>>[];
  int eventFlagged = 0;
  final deskThreadRows = <Map<String, Object?>>[];
  final deskChatRows = <String, Map<String, Object?>>{};
  final _deskKeys = <String>{};

  Map<String, Object?> _line(String sender, String body, {Object? suggestion, String? key, String? author}) {
    _seq++;
    return {
      'id': 'msg-$_seq',
      'seq': _seq,
      'sender': sender,
      'body': body,
      'suggestion': suggestion,
      'created_at': DateTime.utc(2026, 12, 6, 20).add(Duration(minutes: _seq)).toIso8601String(),
      'author': author,
      if (key != null) 'key': key,
    };
  }

  void _toDesk(String body) {
    if (chatWithDesk) return;
    chatWithDesk = true;
    chatRows.add(_line('system', body));
  }

  @override
  Future<ChatPage> myChat({int? before}) async {
    calls.add('myChat${before == null ? '' : ' $before'}');
    _maybeThrow();
    final older = [for (final r in chatRows) if (before == null || (r['seq'] as int) < before) r];
    final page = older.length > 50 ? older.sublist(older.length - 50) : older;
    return ChatPage.fromJson({'with_desk': chatWithDesk, 'messages': page, 'more': older.length > page.length})!;
  }

  @override
  Future<({ChatMessage message, bool withDesk, bool already})> sendChat(String body, String key) async {
    calls.add('sendChat $key $body');
    _maybeThrow();
    if (key.length < 8 || key.length > 80) throw const ApiException('Something went wrong. Try again.');
    final had = _chatKeys[key];
    if (had != null) return (message: ChatMessage.fromJson(had)!, withDesk: chatWithDesk, already: true);
    final b = body.trim();
    if (b.isEmpty || b.length > chatMaxLength) throw const ApiException('Write a message (up to 2,000 characters).');
    final row = _line('customer', b, key: key);
    chatRows.add(row);
    _chatKeys[key] = row;
    return (message: ChatMessage.fromJson(row)!, withDesk: chatWithDesk, already: false);
  }

  @override
  Future<String> askConcierge() async {
    calls.add('askConcierge');
    _maybeThrow();
    final e = askConciergeError;
    if (e != null) {
      askConciergeError = null;
      throw e;
    }
    if (chatWithDesk) return 'nothing';
    final last = chatRows.isEmpty ? null : chatRows.last;
    if (last == null || last['sender'] != 'customer') return 'nothing';
    final answer = conciergeAnswers?.call(last['body'] as String);
    if (answer == null) {
      _toDesk('The concierge could not answer just now, so a person at the desk answers here.');
      return 'handed_over';
    }
    chatRows.add(_line('concierge', answer.reply, suggestion: answer.suggestion));
    return 'answered';
  }

  @override
  Future<void> askForPerson() async {
    calls.add('askForPerson');
    _maybeThrow();
    _toDesk('You asked for a person. Someone at the desk answers here.');
  }

  @override
  Future<List<BottlesUpEvent>> upcomingEvents() async {
    calls.add('upcomingEvents');
    _maybeThrow();
    _events();
    return BottlesUpEvent.listFrom([for (final e in eventRows) if (e['active'] != false) e]);
  }

  DateTime? _ridePickup(String rideId) =>
      details[rideId]?.summary.pickupAt ?? [for (final r in rides) if (r.id == rideId) r.pickupAt].firstOrNull;

  @override
  Future<void> linkRideEvent(String rideId, String eventId) async {
    calls.add('linkRideEvent $rideId $eventId');
    _maybeThrow();
    final at = _ridePickup(rideId);
    if (at == null) throw const ApiException('This ride was not found.');
    final row = [for (final e in eventRows) if (e['id'] == eventId && e['active'] != false) e].firstOrNull;
    final e = BottlesUpEvent.fromJson(row);
    if (e == null) throw const ApiException('This event is not available any more.');
    if (!e.isAround(at)) throw const ApiException('This ride is not around the time of the event.');
    rideEventRows[rideId] = {'event': row, 'needs_review': false, 'was_starts_at': null, 'was_address': null,
        'taken_down': false};
  }

  @override
  Future<void> unlinkRideEvent(String rideId) async {
    calls.add('unlinkRideEvent $rideId');
    _maybeThrow();
    rideEventRows.remove(rideId);
  }

  @override
  Future<RideEventLink?> rideEvent(String rideId) async {
    calls.add('rideEvent $rideId');
    _maybeThrow();
    _events();
    final e = rideEventError;
    if (e != null) {
      rideEventError = null;
      throw e;
    }
    return RideEventLink.fromJson(rideEventRows[rideId]);
  }

  @override
  Future<void> keepRideForEvent(String rideId) async {
    calls.add('keepRideForEvent $rideId');
    _maybeThrow();
    final r = rideEventRows[rideId];
    if (r == null) throw const ApiException('This ride is not linked to an event.');
    r['needs_review'] = false;
    r['was_starts_at'] = null;
    r['was_address'] = null;
  }

  @override
  Future<List<BottlesUpEvent>> adminEvents() async {
    calls.add('adminEvents');
    _maybeThrow();
    return BottlesUpEvent.listFrom(deskEventRows);
  }

  @override
  Future<({String id, int flagged})> adminSaveEvent(Map<String, Object?> event) async {
    calls.add('adminSaveEvent ${[for (final e in event.entries) if (e.key != 'place') '${e.key}=${e.value}'].join(' ')}');
    _maybeThrow();
    final place = event['place'] is Map ? Place((event['place'] as Map)['label'] as String,
        (event['place'] as Map)['address'] as String, 0, 0) : null;
    final problem = eventProblem(title: event['title'] as String? ?? '', venue: event['venue'] as String? ?? '',
        place: place, startsAt: DateTime.tryParse(event['starts_at'] as String? ?? ''),
        endsAt: DateTime.tryParse(event['ends_at'] as String? ?? ''), url: event['url'] as String?);
    if (problem != null) throw ApiException(problem);
    final id = event['id'] as String?;
    if (id != null) {
      final i = deskEventRows.indexWhere((e) => e['id'] == id);
      if (i < 0) throw const ApiException('That event was not found.');
      deskEventRows[i] = {...deskEventRows[i], ...event};
      return (id: id, flagged: eventFlagged);
    }
    final newId = 'event-${deskEventRows.length + 1}';
    deskEventRows.insert(0, {...event, 'id': newId, 'linked_rides': 0});
    return (id: newId, flagged: 0);
  }

  @override
  Future<List<ChatThreadSummary>> adminChats({bool waitingOnly = true}) async {
    calls.add('adminChats $waitingOnly');
    _maybeThrow();
    return ChatThreadSummary.listFrom(
        [for (final t in deskThreadRows) if (!waitingOnly || (t['with_desk'] == true && t['waiting_since'] != null)) t]);
  }

  Map<String, Object?> _deskChat(String threadId) {
    final c = deskChatRows[threadId];
    if (c == null) throw const ApiException('That conversation was not found.');
    return c;
  }

  @override
  Future<DeskChat> adminChat(String threadId) async {
    calls.add('adminChat $threadId');
    _maybeThrow();
    return DeskChat.fromJson(_deskChat(threadId))!;
  }

  @override
  Future<bool> adminChatReply(String threadId, String body, String key) async {
    calls.add('adminChatReply $threadId $key $body');
    _maybeThrow();
    final c = _deskChat(threadId);
    if (key.length < 8 || key.length > 80) throw const ApiException('Something went wrong. Try again.');
    if (_deskKeys.contains(key)) return true;
    final b = body.trim();
    if (b.isEmpty || b.length > 4000) throw const ApiException('Write a reply (up to 4,000 characters).');
    _deskKeys.add(key);
    (c['messages'] as List).add(_line('desk', b, author: 'Morgan'));
    c['with_desk'] = true;
    c['waiting_since'] = null;
    for (final t in deskThreadRows) {
      if (t['id'] == threadId) {
        t['with_desk'] = true;
        t['waiting_since'] = null;
      }
    }
    return false;
  }

  @override
  Future<void> adminReleaseChat(String threadId) async {
    calls.add('adminReleaseChat $threadId');
    _maybeThrow();
    final c = _deskChat(threadId);
    if (c['with_desk'] != true) return;
    c['with_desk'] = false;
    c['waiting_since'] = null;
    (c['messages'] as List).add(_line('system', 'The concierge answers here again. Ask for a person any time.'));
    for (final t in deskThreadRows) {
      if (t['id'] == threadId) {
        t['with_desk'] = false;
        t['waiting_since'] = null;
      }
    }
  }

  /// What `admin_health` answers.
  final healthRows = <Map<String, Object?>>[];

  @override
  Future<List<HealthCheck>> adminHealth() async {
    calls.add('adminHealth');
    _maybeThrow();
    return HealthCheck.listFrom(healthRows);
  }

  /// The person's details, and the email changes asked for.
  MyDetails me = const MyDetails(name: 'Avery Lane', email: 'avery@example.test');
  final emailChanges = <String>[];

  /// When set, saving details and changing the email wait for it, so a test can tap again meanwhile.
  Completer<void>? detailsGate;

  @override
  Future<MyDetails> myDetails() async {
    calls.add('myDetails');
    _maybeThrow();
    return me;
  }

  /// Like the database: a name is required; the rest of its checks are tested there.
  @override
  Future<MyDetails> updateMyDetails(String name, String phone) async {
    calls.add('updateMyDetails $name|$phone');
    await detailsGate?.future;
    _maybeThrow();
    final n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (n.isEmpty) throw const ApiException('Type your name.');
    return me = MyDetails(name: n, phone: phone.trim().isEmpty ? null : phone.trim(), email: me.email);
  }

  @override
  Future<void> changeEmail(String email) async {
    calls.add('changeEmail $email');
    await detailsGate?.future;
    _maybeThrow();
    emailChanges.add(email);
  }

  /// What `my_data` answers.
  Map<String, Object?> myDataRows = {'account': {'email': 'avery@example.test'}};

  @override
  Future<String> myData() async {
    calls.add('myData');
    _maybeThrow();
    return const JsonEncoder.withIndent('  ').convert(myDataRows);
  }

  /// What stops this person closing their account (the database's sentences).
  final closureBlockerList = <String>[];
  bool accountClosed = false;

  @override
  Future<List<String>> closureBlockers() async {
    calls.add('closureBlockers');
    _maybeThrow();
    return [...closureBlockerList];
  }

  @override
  Future<void> deleteMyAccount() async {
    calls.add('deleteMyAccount');
    _maybeThrow();
    if (closureBlockerList.isNotEmpty) throw ApiException(closureBlockerList.first);
    accountClosed = true;
    _userId = null;
    _users.add(null);
  }

  /// Accounts the desk can look up, by id, and the closings asked for.
  final personAccounts = <String, PersonAccount>{};
  Completer<void>? closeGate;

  @override
  Future<PersonAccount> adminAccount(String userId) async {
    calls.add('adminAccount $userId');
    _maybeThrow();
    final a = personAccounts[userId];
    if (a == null) throw const ApiException('That account was not found.');
    return a;
  }

  /// Like the database: a reason, not an admin, nothing still to come; twice is harmless.
  @override
  Future<bool> deskCloseAccount(String userId, String reason) async {
    calls.add('deskCloseAccount $userId|$reason');
    await closeGate?.future;
    _maybeThrow();
    final a = personAccounts[userId];
    if (a == null) throw const ApiException('That account was not found.');
    if (a.role == 'admin') throw const ApiException('This is a desk account: take the admin role away first.');
    if (reason.trim().length < 3) throw const ApiException('Say why the account is closed.');
    if (a.closed) return true;
    if (a.blockers.isNotEmpty) throw ApiException(a.blockers.first);
    personAccounts[userId] = PersonAccount(id: a.id, role: a.role, closedAt: DateTime.utc(2026, 12, 6, 15));
    return false;
  }
}

/// An event shaped like `event_json`.
Map<String, Object?> fakeEventRow({String id = 'event-1', String title = 'Winter Warehouse Night',
        DateTime? startsAt, Duration length = const Duration(hours: 5), bool active = true, int? linkedRides,
        String address = '132 Queens Quay E, Toronto'}) {
  final s = startsAt ?? DateTime.now().toUtc().add(const Duration(days: 2));
  return {
    'id': id,
    'source': 'bottlesup',
    'title': title,
    'venue': 'The Warehouse',
    'place': {'label': 'The Warehouse', 'address': address, 'lat': 43.644, 'lng': -79.3667},
    'starts_at': s.toIso8601String(),
    'ends_at': s.add(length).toIso8601String(),
    'url': 'https://example.com/events/winter',
    'active': active,
    if (linkedRides != null) 'linked_rides': linkedRides,
  };
}

/// A place shaped like `listing_json` (the host's or desk's side, with its address).
Map<String, Object?> fakeListingRow({
  String id = 'listing-1',
  String kind = 'villa',
  String title = 'Lakeside villa',
  String area = 'Muskoka, Ontario',
  int price = 80000,
  int fee = 25000,
  int minUnits = 2,
  int maxGuests = 8,
  bool active = true,
  bool hidden = false,
  String? hiddenNote,
  List<String> missing = const [],
  List<Map<String, Object?>> blocks = const [],
  List<Map<String, Object?>> takenDays = const [],
  int openBookings = 0,
}) => {
  'id': id,
  'kind': kind,
  'title': title,
  'description': 'Four bedrooms on the water.',
  'area': area,
  'address': kind == 'yacht' ? 'Marina Quay West, berth 12' : '12 Shore Road, Port Carling',
  'max_guests': maxGuests,
  'bedrooms': kind == 'yacht' ? 2 : 4,
  'price_minor': price,
  'fee_minor': fee,
  'min_units': minUnits,
  'notice_hours': 48,
  'free_cancel_days': 7,
  'late_cancel_percent': 50,
  'cancel_terms': cancelTermsText(7, 50),
  'host_name': 'Vale Villas',
  'active': active,
  'hidden_by_desk': hidden,
  'hidden_note': hiddenNote,
  'missing': missing,
  'blocks': [...blocks],
  'taken_days': takenDays,
  'host_email': 'host@example.com',
  'open_bookings': openBookings,
};

/// A stay shaped like `stay_json`: three nights at the villa (or four hours on the yacht).
Map<String, Object?> fakeStayRow({
  String id = 'stay-1',
  String status = 'requested',
  bool yacht = false,
  String? guest,
  bool canCancel = true,
  Minor cancelFee = 0,
  String? cancelMessage = 'Nothing is booked yet, so cancelling is free.',
  String? declineReason,
  String? cancelledBy,
  String? cancelReason,
  Minor? charged,
  String? note,
}) {
  final sub = yacht ? 255000 : 265000;
  return {
    'id': id,
    'listing_id': yacht ? 'listing-2' : 'listing-1',
    'kind': yacht ? 'yacht' : 'villa',
    'title': yacht ? 'Harbour cruiser' : 'Lakeside villa',
    'area': yacht ? 'Toronto Harbour' : 'Muskoka, Ontario',
    'host_name': 'Vale Villas',
    'check_in': yacht ? null : '2026-12-18',
    'check_out': yacht ? null : '2026-12-21',
    'starts_at': yacht ? '2026-12-12T19:00:00Z' : '2026-12-18T20:00:00Z',
    'ends_at': yacht ? '2026-12-12T23:00:00Z' : '2026-12-21T16:00:00Z',
    'units': yacht ? 4 : 3,
    'guests': 2,
    'lines': [
      {'label': yacht ? '4 hours × CA\$600.00' : '3 nights × CA\$800.00', 'amount_minor': yacht ? 240000 : 240000,
        'kind': 'price'},
      {'label': yacht ? 'Crew and fuel' : 'Cleaning', 'amount_minor': sub - 240000, 'kind': 'fee'},
      {'label': 'HST 13%', 'amount_minor': taxOn(sub, 1300), 'kind': 'tax'},
    ],
    'subtotal_minor': sub,
    'tax_minor': taxOn(sub, 1300),
    'total_minor': sub + taxOn(sub, 1300),
    'cancel_terms': cancelTermsText(7, 50),
    'note': note,
    'status': status,
    'respond_by': '2026-12-06T20:00:00Z',
    'decline_reason': declineReason,
    'cancelled_by': cancelledBy,
    'cancel_reason': cancelReason,
    'cancellation_charged_minor': charged,
    'address': status == 'accepted' || status == 'completed' || guest != null
        ? (yacht ? 'Marina Quay West, berth 12' : '12 Shore Road, Port Carling')
        : null,
    'can_cancel': (status == 'requested' || status == 'accepted') && canCancel,
    'cancel_fee_minor': cancelFee,
    'cancel_message': status == 'requested' || status == 'accepted' ? cancelMessage : null,
    'guest_first_name': guest,
    'guest_name': guest == null ? null : '$guest Lane',
    'guest_email': guest == null ? null : 'avery@example.com',
    'host_email': guest == null ? null : 'host@example.com',
  };
}

/// A quote shaped like `travel_quote_json`.
Map<String, Object?> fakeTravelQuoteRow({
  String id = 'tq-1',
  String supplier = 'Example Air',
  String status = 'open',
  List<Map<String, Object?>>? lines,
  String terms = 'Changes for a fee of \$300 per person; no refunds.',
}) {
  final l = lines ??
      [
        {'label': 'Two business class seats, taxes included', 'amount_minor': 840000},
        {'label': 'CONCIERGE service', 'amount_minor': 25000},
      ];
  return {
    'id': id,
    'supplier': supplier,
    'lines': l,
    'total_minor': l.fold<int>(0, (a, x) => a + (x['amount_minor'] as int)),
    'terms': terms,
    'valid_until': DateTime.now().toUtc().add(const Duration(days: 3)).toIso8601String(),
    'status': status,
  };
}

/// A hotel or flight request shaped like `travel_json` (the desk's side when [customer] is given).
Map<String, Object?> fakeTravelRow({
  String id = 'travel-1',
  String kind = 'flight',
  String status = 'requested',
  List<Map<String, Object?>>? quotes,
  String? reference,
  String? closedNote,
  String? customer,
}) => {
  'id': id,
  'kind': kind,
  'destination': kind == 'flight' ? 'London Heathrow' : 'Paris',
  'origin': kind == 'flight' ? 'Toronto Pearson' : null,
  'depart_on': dayIso(TorontoTime.today().add(const Duration(days: 30))),
  'return_on': kind == 'flight' ? null : dayIso(TorontoTime.today().add(const Duration(days: 34))),
  'travellers': 2,
  'rooms': kind == 'flight' ? null : 1,
  'cabin': kind == 'flight' ? 'business' : null,
  'budget_minor': null,
  'notes': 'Aisle seats.',
  'status': status,
  'booking_reference': reference,
  'closed_note': closedNote,
  'customer_name': customer,
  'customer_email': customer == null ? null : 'avery@example.com',
  'quotes': quotes ?? <Object?>[],
};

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
        Minor? cancellationCharged, String? note}) =>
    RideSummary.fromRow({
      'chauffeur_note': note,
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

/// A notice as `my_notices` answers it.
Notice fakeNotice(int id, {NoticeKind kind = NoticeKind.ride, String title = 'Sam is confirmed',
        String body = 'Yorkville Avenue → Union Station', String? rideId = 'ride-1', String? lostId, bool read = false}) =>
    Notice(id: id, kind: kind, title: title, body: body, at: DateTime.utc(2026, 12, 6, 20).add(Duration(minutes: id)),
        rideId: rideId, lostId: lostId, read: read);

/// A lost property report as the desk sees it (each side's screen reads only its own fields).
LostItem fakeLost({String id = 'lost-1', String rideId = 'ride-1', String description = 'A black umbrella',
        LostStatus status = LostStatus.reported, String? chauffeurNote, String? deskNote, bool closed = false}) =>
    LostItem(id: id, rideId: rideId, description: description, status: status, reportedAt: DateTime.utc(2026, 12, 5, 21),
        pickupAt: DateTime.utc(2026, 12, 5, 18), pickup: 'Yorkville Avenue', dropoff: 'Union Station',
        chauffeurNote: chauffeurNote, deskNote: deskNote, closedAt: closed ? DateTime.utc(2026, 12, 6, 9) : null,
        answeredAt: status == LostStatus.reported ? null : DateTime.utc(2026, 12, 5, 23), chauffeurName: 'Sam',
        customerFirstName: 'Avery', customerName: 'Avery Lane', customerEmail: 'avery@example.test',
        customerPhone: '+14165550100', chauffeurPhone: '+14165550111');

/// A `ride_detail` answer.
RideDetail fakeDetail({String id = 'ride-1', RideStatus status = RideStatus.accepted, String side = 'customer',
        String? chauffeurName = 'Robin', Minor creditUsed = 0, Map<String, Object?>? rating, String? rateUntil,
        String? lostUntil, String? note}) =>
    RideDetail.fromJson({
      'chauffeur_note': note,
      'rating': rating,
      'rate_until': rateUntil,
      'lost_until': lostUntil,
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
  List<Map<String, Object?>> chauffeurs = const [],
  int vehicles = 2,
}) => Journey.fromJson({
  'id': id,
  'occasion': 'wedding',
  'status': status.db,
  'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave, Toronto, ON', 'lat': 43.6708, 'lng': -79.3935},
  'dropoff': {'label': 'Casa Loma', 'address': '1 Austin Terrace, Toronto, ON', 'lat': 43.678, 'lng': -79.4094},
  'starts_at': DateTime.now().toUtc().add(const Duration(days: 10)).toIso8601String(),
  'passengers': 8,
  'bags': 2,
  'vehicles': vehicles,
  'notes': 'Two black SUVs for the bridal party.',
  'closed_note': closedNote,
  'accepted_quote_id': acceptedQuoteId,
  'business_account': account == null ? null : {'id': 'acct-1', 'name': account},
  'booked_by': 'Avery Lane',
  'quotes': quotes ?? [fakeJourneyQuote()],
  'chauffeurs': chauffeurs,
})!;

/// A `my_journey_offers` row.
Map<String, Object?> fakeJourneyOffer({String id = 'jd-1', String status = 'offered', List<String> crew = const [],
        String? withdrawnReason, String? endsAt}) =>
    {
      'id': id,
      'status': status,
      'withdrawn_reason': withdrawnReason,
      'occasion': 'wedding',
      'category': 'black_suv',
      'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave, Toronto, ON', 'lat': 43.6708, 'lng': -79.3935},
      'dropoff': {'label': 'Casa Loma', 'address': '1 Austin Terrace, Toronto, ON', 'lat': 43.678, 'lng': -79.4094},
      'starts_at': '2026-12-16T20:00:00Z',
      'ends_at': endsAt ?? '2026-12-17T02:00:00Z',
      'passengers': 8,
      'bags': 2,
      'vehicles': 2,
      'notes': 'Two black SUVs for the bridal party, ribbons please.',
      'customer_first_name': 'Avery',
      'car': {'make': 'GMC', 'model': 'Yukon', 'colour': 'Black', 'plate': 'JRNY01', 'seats': 6},
      'crew': crew,
    };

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
