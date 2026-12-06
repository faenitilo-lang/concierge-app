import 'package:concierge_core/concierge_core.dart';

/// A refusal or failure, in a sentence that can be shown as it is. The database's own refusals (raised with
/// code P0001) are passed through; anything technical becomes a plain sentence and is logged, never shown.
class ApiException implements Exception {
  const ApiException(this.message, {this.notSetUp = false});
  final String message;

  /// The function does not exist on this server: the migrations have not been applied.
  final bool notSetUp;
  @override
  String toString() => message;
}

/// What a chauffeur sees of an offer: the offer and the ride it is for.
class OfferView {
  const OfferView(this.offer, this.ride);
  final Offer offer;
  final RideSummary ride;
}

/// A chauffeur as the desk sees them.
class ChauffeurAdmin {
  const ChauffeurAdmin({required this.id, required this.name, required this.approved, required this.online,
      this.vehicleId, this.vehicleLine, this.vehicleCategory, this.vehicleApproved = false});
  final String id, name;
  final bool approved, online;
  final String? vehicleId, vehicleLine;
  final Category? vehicleCategory;
  final bool vehicleApproved;
}

/// A person found by email (to make them a chauffeur).
/// Where an account stands, for the desk (`admin_account`).
class PersonAccount {
  const PersonAccount({required this.id, this.name, this.role = 'customer', this.closedAt, this.blockers = const []});
  final String id;
  final String? name;
  final String role;
  final DateTime? closedAt;

  /// What stops it being closed, in the words shown to the person. Empty once closed.
  final List<String> blockers;
  bool get closed => closedAt != null;

  static PersonAccount fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) throw const ApiException('That account was not found.');
    final b = j['blockers'];
    return PersonAccount(
      id: j['id'] as String,
      name: j['name'] is String ? j['name'] as String : null,
      role: j['role'] is String ? j['role'] as String : 'customer',
      closedAt: j['closed_at'] is String ? DateTime.tryParse(j['closed_at'] as String) : null,
      blockers: [if (b is List) for (final x in b) if (x is String) x],
    );
  }
}

class Person {
  const Person(this.id, this.name, this.role);
  final String id;
  final String? name;
  final String role;
}

/// The signed-in person's own details.
class MyDetails {
  const MyDetails({this.name, this.phone, this.email});
  final String? name, phone, email;

  static MyDetails fromJson(Object? j) {
    String? s(Object? v) => v is String && v.isNotEmpty ? v : null;
    return j is Map ? MyDetails(name: s(j['name']), phone: s(j['phone']), email: s(j['email'])) : const MyDetails();
  }
}

/// Every call an app makes. One implementation talks to Supabase; tests use a fake.
abstract class ConciergeApi {
  // Signing in.
  String? get userId;
  Stream<String?> get userChanges;
  Future<void> signIn(String email, String password);
  Future<void> signUp(String email, String password, String fullName);
  Future<void> signOut();

  /// customer, chauffeur or admin (null if the profile cannot be read).
  Future<String?> myRole();

  // Customer.
  Future<Quote> quote(BookingDraft draft);
  Future<({String rideId, bool already})> book(BookingDraft draft, String idempotencyKey, Minor expectedTotal);
  Future<List<RideSummary>> myRides();
  Future<RideDetail> rideDetail(String rideId);
  Future<CancelTerms> cancelTerms(String rideId);
  Future<Minor> cancel(String rideId, Minor expectedFee, {String? reason});

  // Chauffeur.
  Future<ChauffeurMe?> chauffeurMe();
  Future<void> setOnline(bool online, {double? lat, double? lng});
  Future<List<OfferView>> myOffers();

  /// accepted, declined or expired (with the sentence to show for expired).
  Future<({String status, String? message})> respondOffer(String offerId, bool accept);
  Future<List<RideSummary>> myDrives();
  Future<void> advance(String rideId, RideStatus to);
  Future<void> withdraw(String rideId, String reason);

  // Admin (the desk).
  Future<List<Rate>> rates();
  Future<void> setRate(Category category, Map<String, Object> changes);
  Future<List<ChauffeurAdmin>> chauffeurs();
  Future<List<RideSummary>> allRides({int limit = 200});
  Future<Person?> findPerson(String email);
  Future<void> makeChauffeur(String userId, String displayName);
  Future<void> approveChauffeur(String chauffeurId, bool approved);
  Future<String> saveVehicle(Map<String, Object?> vehicle);
  Future<void> approveVehicle(String vehicleId, bool approved);
  Future<RideStatus?> dispatch(String rideId);

  /// Who the desk may offer this ride to, nearest first.
  Future<List<RideCandidate>> rideCandidates(String rideId);

  /// Offers the ride to one chauffeur. Returns whether they already had the offer.
  Future<bool> offerRide(String rideId, String chauffeurId);

  // Partners (apply, documents, cars, pairing, hours).
  Future<PartnerStatus> partnerStatus();
  Future<void> apply(PartnerKind kind, String displayName, String phone, String? companyName);

  /// Uploads a document file into this person's own folder and returns its path. Kept by the screen, so a retry of
  /// [addDocument] does not upload the file twice.
  Future<String> uploadDocumentFile(List<int> bytes, String extension);
  Future<void> addDocument(String docType, String filePath, DateTime expiresOn, {String? vehicleId});
  Future<String> partnerSaveVehicle(Map<String, Object?> car);
  Future<void> inviteDriver(String vehicleId, String email);

  /// accepted or declined.
  Future<String> answerPairing(String pairingId, bool accept);
  Future<void> endPairing(String vehicleId);
  Future<void> setAvailability(List<AvailabilityWindow> windows);

  // The desk reviews partners.
  Future<List<ReviewApplication>> applications({bool openOnly = true});
  Future<List<ReviewDocument>> pendingDocuments();
  Future<void> reviewDocument(String documentId, bool approve, {String? note});

  /// decision: approve, changes or reject.
  Future<void> reviewApplication(String applicationId, String decision, {String? note});

  /// A link to the file that works for five minutes (the bucket is private).
  Future<String> documentUrl(String filePath);

  // Bespoke journeys.
  /// Returns the request's id. [key] is kept across retries of the same request.
  Future<String> requestJourney(JourneyDraft draft, String key);
  Future<List<Journey>> myJourneys();
  Future<void> acceptJourneyQuote(String quoteId, Minor expectedTotal);
  Future<CancelTerms> journeyCancelTerms(String journeyId);
  Future<Minor> cancelJourney(String journeyId, Minor expectedFee, {String? reason});

  // Business accounts.
  Future<void> applyBusiness(String name, String billingEmail, String taxNumber);
  Future<List<BusinessAccountSummary>> myBusinessAccounts();
  Future<BusinessOverview> businessOverview(String accountId);

  /// added, changed or unchanged.
  Future<String> addBusinessMember(String accountId, String email, bool admin);
  Future<void> removeBusinessMember(String accountId, String userId);

  // The desk: journeys, accounts, invoices.
  Future<List<Journey>> adminJourneys({bool openOnly = true});
  Future<void> adminQuoteJourney(String journeyId, Map<String, Object?> quote);
  Future<void> adminWithdrawQuote(String quoteId);
  Future<void> adminCloseJourney(String journeyId, String note);
  Future<void> adminCompleteJourney(String journeyId);

  /// Who the desk may give a booked journey to.
  Future<List<JourneyCandidate>> journeyCandidates(String journeyId);

  /// Gives the journey to a chauffeur; true when they already had it.
  Future<bool> offerJourney(String journeyId, String chauffeurId);

  /// Takes a journey back from a chauffeur, with a reason they see.
  Future<void> withdrawJourneyDriver(String driverId, String reason);

  /// The signed-in chauffeur's journeys: to answer, accepted, or taken back lately.
  Future<List<JourneyOffer>> myJourneyOffers();

  /// The chauffeur accepts or declines (a reason is optional).
  Future<void> answerJourney(String offerId, bool accept, {String? reason});

  /// The customer rates their finished ride; true when it was already rated exactly so.
  Future<bool> rateRide(String rideId, int stars, {String? comment});

  /// The signed-in chauffeur's own standing.
  Future<RatingSummary> myRatingSummary();

  /// The desk's ratings: the low ones nobody followed up, or all of them; with each chauffeur's standing.
  Future<DeskRatings> adminRatings({bool waitingOnly = true});

  /// The desk says what it did about a rating; true when it was already followed up.
  Future<bool> followUpRating(String rideId, String note);

  /// The customer changes the note for the chauffeur until the ride starts (blank removes it); true when it was
  /// already so.
  Future<bool> setRideNote(String rideId, String? note);

  // Notices: what happened to the signed-in person's rides and reports.
  Future<MyNotices> myNotices();

  /// Marks them read up to the newest one shown; how many were marked.
  Future<int> readNotices(int upTo);

  // Saved places. Saving the same name again moves that place; true when nothing changed.
  Future<MyPlaces> myPlaces();
  Future<bool> savePlace(String name, Place place);

  /// True when it was already gone.
  Future<bool> removePlace(String id);

  // Lost property. Each returns true when it was already done (a repeat changes nothing).
  /// The customer reports something left in the car after a finished ride.
  Future<bool> reportLostItem(String rideId, String description);

  /// The customer's reports (closed ones for 90 days).
  Future<List<LostItem>> myLostItems();

  /// Reports on rides the signed-in chauffeur drove.
  Future<List<LostItem>> lostItemsForMe();

  /// The chauffeur looked: found (say where it is now) or not.
  Future<bool> answerLostItem(String id, bool found, {String? note});

  /// The desk's open reports (oldest first), or every report of the last 90 days.
  Future<List<LostItem>> adminLostItems({bool openOnly = true});

  /// The desk closes a report: returned, or closed, with a note the customer reads.
  Future<bool> closeLostItem(String id, bool returned, String note);
  Future<List<DeskAccount>> adminBusinessAccounts();

  /// status: active, rejected or suspended.
  Future<void> adminSetBusinessStatus(String accountId, String status, {String? note, int? termsDays});

  /// Returns the new invoice's number.
  Future<String> adminIssueInvoice(String accountId, DateTime periodEnd);
  Future<void> adminMarkInvoicePaid(String invoiceId, String reference);
  Future<void> adminVoidInvoice(String invoiceId, String reason);

  // Wallet: points, credit, plans.
  Future<Wallet> myWallet();

  /// [key] is kept across retries, so a lost answer sent again is one redemption.
  Future<({bool already, Minor value})> redeemPoints(int points, String key);

  /// Returns whether it was already chosen (the same plan, the same day).
  Future<bool> subscribePlan(String planId, Minor expectedTotal);

  /// Returns how many unpaid months were voided.
  Future<int> cancelPlan();

  // Weekly schedules.
  Future<({String id, bool already, int booked})> saveSchedule(ScheduleDraft draft, String key, Minor expectedTotal);
  Future<List<Schedule>> mySchedules();
  Future<({int booked, int ridesAhead})> setScheduleStatus(String scheduleId, ScheduleStatus status);

  /// Accepts today's price; returns how many skipped rides were booked.
  Future<int> repriceSchedule(String scheduleId, Minor expectedTotal);

  // The desk: plans, plan months, credit.
  Future<List<PlanOffer>> adminPlans();

  /// Returns the plan's id.
  Future<String> adminSavePlan(Map<String, Object?> plan);
  Future<List<PlanPeriod>> adminPlanPeriods({bool dueOnly = true});
  Future<void> adminMarkPeriodPaid(String periodId, String reference);
  Future<void> adminVoidPeriod(String periodId, String reason);
  Future<void> adminGrantCredit(String userId, Minor amount, String note, {int validDays = 365});
  Future<Wallet> adminWallet(String userId);

  // Add-ons: service partners' offers, requests on rides.
  /// The Partner app's Offers and Requests (`my_service_desk`).
  Future<ServiceDesk> myServiceDesk();

  /// Returns the offer's id.
  Future<String> saveOffer(OfferDraft draft);

  /// Returns 'accepted' or 'declined'.
  Future<String> respondAddon(String addonId, bool accept, {String? reason});
  Future<void> completeAddon(String addonId);

  /// The customer, the partner (with a reason) or the desk (with a reason). True when it was already cancelled.
  Future<bool> cancelAddon(String addonId, {String? reason});
  Future<RideAddons> addonsForRide(String rideId);

  /// [expectedTotal] is the total with tax the customer saw; [key] is kept across retries.
  Future<({String id, bool already})> requestAddon(String rideId, String offerId, String note, String key,
      Minor expectedTotal);
  Future<List<ServiceOffer>> adminOffers();
  Future<void> adminHideOffer(String offerId, bool hidden, {String? note});
  Future<List<RideAddon>> adminAddons({bool openOnly = true});

  // Travel: hosts and their places, stays and charters, hotels and flights through the desk.
  /// The Partner app's Places and Stays (`my_host_desk`).
  Future<HostDesk> myHostDesk();

  /// Returns the place's id.
  Future<String> saveListing(ListingDraft draft);

  /// Takes the nights (or days, for a yacht) from [first] to [last] off sale. Returns the block's id.
  Future<String> blockDates(String listingId, DateTime first, DateTime last, {String? note});
  Future<void> unblockDates(String blockId);

  /// Returns 'accepted' or 'declined'.
  Future<String> respondStay(String bookingId, bool accept, {String? reason});
  Future<List<Listing>> browseStays({ListingKind? kind});

  /// One place, with the days (and a yacht's times) already taken.
  Future<Listing> stayListing(String listingId);

  /// [choice] is [stayChoiceJson]'s answer.
  Future<StayQuote> quoteStay(String listingId, Map<String, Object?> choice);

  /// [expectedTotal] is the total the guest saw; [key] is kept across retries.
  Future<({String id, bool already})> requestStay(String listingId, Map<String, Object?> choice, String key,
      Minor expectedTotal);
  Future<List<StayBooking>> myStays();

  /// The guest (with the fee they saw), the host or the desk (with a reason, at no fee). Returns the fee recorded.
  Future<Minor> cancelStay(String bookingId, Minor expectedFee, {String? reason});

  /// Returns the request's id. [key] is kept across retries.
  Future<String> requestTravel(TravelDraft draft, String key);
  Future<List<TravelRequest>> myTravel();
  Future<void> acceptTravelQuote(String quoteId, Minor expectedTotal);

  /// The customer, while nothing is booked; the desk, any open one, with a reason.
  Future<void> cancelTravel(String requestId, {String? reason});
  Future<List<Listing>> adminListings();
  Future<void> adminHideListing(String listingId, bool hidden, {String? note});
  Future<List<StayBooking>> adminStays({bool openOnly = true});
  Future<List<TravelRequest>> adminTravel({bool openOnly = true});

  /// [quote] is [travelQuoteJson]'s answer. Returns the quote's id.
  Future<String> adminQuoteTravel(String requestId, Map<String, Object?> quote);
  Future<void> adminWithdrawTravelQuote(String quoteId);
  Future<void> adminCloseTravel(String requestId, String note);
  Future<void> adminMarkTravelBooked(String requestId, String reference);

  // Concierge chat and BottlesUp events.
  /// The customer's conversation: the newest messages, or those before [before] (a message's `seq`).
  Future<ChatPage> myChat({int? before});

  /// [key] is kept across retries: the same key twice is one message.
  Future<({ChatMessage message, bool withDesk, bool already})> sendChat(String body, String key);

  /// Asks the AI concierge to answer the newest message (the `concierge-chat` edge function). Returns what it did
  /// (answered, handed_over, nothing...). The answer itself is read with [myChat].
  Future<String> askConcierge();
  Future<void> askForPerson();
  Future<List<BottlesUpEvent>> upcomingEvents();
  Future<void> linkRideEvent(String rideId, String eventId);
  Future<void> unlinkRideEvent(String rideId);

  /// Null when the ride is not linked to an event.
  Future<RideEventLink?> rideEvent(String rideId);
  Future<void> keepRideForEvent(String rideId);
  Future<List<BottlesUpEvent>> adminEvents();

  /// [event] is [eventSaveJson]'s answer. Returns its id and how many rides now need their customer's review.
  Future<({String id, int flagged})> adminSaveEvent(Map<String, Object?> event);
  Future<List<ChatThreadSummary>> adminChats({bool waitingOnly = true});
  Future<DeskChat> adminChat(String threadId);

  /// [key] is kept across retries. Returns whether it was already sent.
  Future<bool> adminChatReply(String threadId, String body, String key);
  Future<void> adminReleaseChat(String threadId);

  /// What the desk watches: the scheduled jobs and what is waiting for a person (admins only).
  Future<List<HealthCheck>> adminHealth();

  Future<MyDetails> myDetails();

  /// Name (required) and phone (empty for none). Returns what was saved.
  Future<MyDetails> updateMyDetails(String name, String phone);

  /// Asks to change the sign-in email: a link goes to the new address, and nothing changes until it is opened.
  Future<void> changeEmail(String email);

  /// Everything kept about the signed-in person, as readable JSON text.
  Future<String> myData();

  /// What stops the signed-in person closing their account, in the database's words. Empty: nothing.
  Future<List<String>> closureBlockers();

  /// Closes the signed-in person's account (the `delete-account` edge function) and forgets the sign-in on this
  /// device. Refused, with the reason, while something is still to come.
  Future<void> deleteMyAccount();

  /// The desk: where someone's account stands.
  Future<PersonAccount> adminAccount(String userId);

  /// The desk closes someone's account (the `delete-account` edge function with their id and the reason). Returns
  /// true when it was already closed. Refused, with the reason, while something is still to come.
  Future<bool> deskCloseAccount(String userId, String reason);
}
