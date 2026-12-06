import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:typed_data';

import 'package:concierge_core/concierge_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:uuid/uuid.dart';

import 'api.dart';

const _rideColumns =
    'id,status,category,kind,mode,pickup,dropoff,hours,pickup_at,total_minor,final_total_minor,cancellation_charged_minor,'
    'chauffeur_note';

/// Every call to the CONCIERGE database, as the signed-in person. The database checks who may do what.
class SupabaseConciergeApi implements ConciergeApi {
  SupabaseConciergeApi(this.client);
  final SupabaseClient client;

  Future<T> _call<T>(String what, Future<T> Function() run) async {
    try {
      return await run();
    } on PostgrestException catch (e) {
      if (e.code == 'P0001') throw ApiException(e.message);
      if (e.code == 'PGRST202' || e.code == '42883' || e.code == 'PGRST205') {
        throw const ApiException('This is not set up on this server yet.', notSetUp: true);
      }
      dev.log('$what failed: ${e.code} ${e.message}', name: 'concierge');
      throw ApiException('Could not $what. Try again.');
    } on StorageException catch (e) {
      dev.log('$what failed: ${e.statusCode} ${e.message}', name: 'concierge');
      throw ApiException(e.statusCode == '413' ? 'Choose a file under 10 MB.' : 'Could not $what. Try again.');
    } on AuthException catch (e) {
      dev.log('$what failed: ${e.statusCode} ${e.message}', name: 'concierge');
      throw ApiException(_authSentence(e.message, what));
    } on ApiException {
      rethrow;
    } catch (e) {
      dev.log('$what failed: $e', name: 'concierge');
      throw ApiException('Could not $what. Check your connection and try again.');
    }
  }

  static String _authSentence(String m, String what) {
    final t = m.toLowerCase();
    if (t.contains('invalid login')) return 'That email and password do not match.';
    if (t.contains('already registered')) return 'There is already an account with that email. Sign in instead.';
    if (t.contains('password')) return 'Choose a password of at least 8 characters.';
    if (t.contains('email not confirmed')) return 'Confirm your email first: open the link we sent you.';
    return 'Could not $what. Try again.';
  }

  Object? _rpcResult(Object? v) => v;

  // Signing in.
  @override
  String? get userId => client.auth.currentUser?.id;
  @override
  Stream<String?> get userChanges => client.auth.onAuthStateChange.map((s) => s.session?.user.id);
  @override
  Future<void> signIn(String email, String password) =>
      _call('sign in', () => client.auth.signInWithPassword(email: email.trim(), password: password));
  @override
  Future<void> signUp(String email, String password, String fullName) => _call('create your account',
      () => client.auth.signUp(email: email.trim(), password: password, data: {'full_name': fullName.trim()}));
  @override
  Future<void> signOut() => _call('sign out', () => client.auth.signOut());
  @override
  Future<String?> myRole() => _call('load your account', () async => (await client.rpc('my_role')) as String?);

  // Customer.
  @override
  Future<Quote> quote(BookingDraft draft) => _call('get a price', () async {
        final q = Quote.fromJson(_rpcResult(await client.rpc('quote_ride', params: {'p': draftToJson(draft)})));
        if (q == null) throw const ApiException('Could not get a price. Try again.');
        return q;
      });

  @override
  Future<({String rideId, bool already})> book(BookingDraft draft, String idempotencyKey, Minor expectedTotal) =>
      _call('book', () async {
        final r = await client.rpc('book_ride', params: {
          'p': draftToJson(draft),
          'p_idempotency_key': idempotencyKey,
          'p_expected_total_minor': expectedTotal,
        });
        if (r is! Map || r['ride_id'] is! String) throw const ApiException('Could not book. Try again.');
        return (rideId: r['ride_id'] as String, already: r['already'] == true);
      });

  @override
  Future<List<RideSummary>> myRides() => _call('load your trips', () async => RideSummary.listFrom(await client
      .from('rides')
      .select(_rideColumns)
      .eq('customer_id', userId ?? '')
      .order('pickup_at', ascending: false)
      .limit(200)));

  @override
  Future<RideDetail> rideDetail(String rideId) => _call('load this ride', () async {
        final d = RideDetail.fromJson(await client.rpc('ride_detail', params: {'p_ride': rideId}));
        if (d == null) throw const ApiException('Could not load this ride. Try again.');
        return d;
      });

  @override
  Future<CancelTerms> cancelTerms(String rideId) => _call('check the cancellation fee', () async {
        final t = CancelTerms.fromJson(await client.rpc('cancel_terms', params: {'p_ride': rideId}));
        if (t == null) throw const ApiException('Could not check the cancellation fee. Try again.');
        return t;
      });

  @override
  Future<Minor> cancel(String rideId, Minor expectedFee, {String? reason}) => _call('cancel', () async {
        final r = await client.rpc('cancel_ride',
            params: {'p_ride': rideId, 'p_expected_fee_minor': expectedFee, 'p_reason': reason});
        return (r is Map && r['fee_minor'] is int) ? r['fee_minor'] as int : expectedFee;
      });

  // Chauffeur.
  @override
  Future<ChauffeurMe?> chauffeurMe() => _call('load your account', () async =>
      ChauffeurMe.fromRow(await client.from('chauffeurs').select('id,display_name,approved,online').eq('id', userId ?? '').maybeSingle()));

  @override
  Future<void> setOnline(bool online, {double? lat, double? lng}) => _call(online ? 'go online' : 'go offline',
      () => client.rpc('set_online', params: {'p_online': online, 'p_lat': lat, 'p_lng': lng}));

  @override
  Future<List<OfferView>> myOffers() => _call('load your offers', () async {
        final offers = [
          for (final o in await client.from('offers').select('id,ride_id,status,expires_at')
              .eq('chauffeur_id', userId ?? '').eq('status', 'pending').order('expires_at')) ?Offer.fromRow(o)
        ];
        if (offers.isEmpty) return <OfferView>[];
        final rides = RideSummary.listFrom(
            await client.from('rides').select(_rideColumns).inFilter('id', [for (final o in offers) o.rideId]));
        final byId = {for (final r in rides) r.id: r};
        return [for (final o in offers) if (byId[o.rideId] != null) OfferView(o, byId[o.rideId]!)];
      });

  @override
  Future<({String status, String? message})> respondOffer(String offerId, bool accept) =>
      _call(accept ? 'accept' : 'decline', () async {
        final r = await client.rpc('respond_offer', params: {'p_offer': offerId, 'p_accept': accept});
        if (r is! Map || r['status'] is! String) throw const ApiException('Could not answer the offer. Try again.');
        return (status: r['status'] as String, message: r['message'] as String?);
      });

  @override
  Future<List<RideSummary>> myDrives() => _call('load your rides', () async => RideSummary.listFrom(await client
      .from('rides')
      .select(_rideColumns)
      .eq('chauffeur_id', userId ?? '')
      .order('pickup_at')
      .limit(200)));

  @override
  Future<void> advance(String rideId, RideStatus to) =>
      _call('move the ride on', () => client.rpc('advance_ride', params: {'p_ride': rideId, 'p_to': to.db}));

  @override
  Future<void> withdraw(String rideId, String reason) =>
      _call('give the ride back', () => client.rpc('withdraw_from_ride', params: {'p_ride': rideId, 'p_reason': reason}));

  // Admin.
  @override
  Future<List<Rate>> rates() => _call('load the rates',
      () async => [for (final r in await client.from('rates').select().order('category')) ?Rate.fromRow(r)]);

  @override
  Future<void> setRate(Category category, Map<String, Object> changes) =>
      _call('save the rate', () => client.rpc('admin_set_rate', params: {'p_category': category.db, 'p': changes}));

  @override
  Future<List<ChauffeurAdmin>> chauffeurs() => _call('load the chauffeurs', () async {
        final rows = await client.rpc('admin_chauffeurs');
        return [
          for (final c in (rows is List ? rows : const []))
            if (c is Map && c['id'] is String && c['display_name'] is String)
              ChauffeurAdmin(
                id: c['id'] as String,
                name: c['display_name'] as String,
                approved: c['approved'] == true,
                online: c['online'] == true,
                vehicleId: (c['vehicle'] as Map?)?['id'] as String?,
                vehicleLine: c['vehicle'] is Map
                    ? '${c['vehicle']['colour']} ${c['vehicle']['make']} ${c['vehicle']['model']} · ${c['vehicle']['plate']}'
                    : null,
                vehicleCategory: Category.fromDb((c['vehicle'] as Map?)?['category'] as String?),
                vehicleApproved: (c['vehicle'] as Map?)?['approved'] == true,
              ),
        ];
      });

  @override
  Future<List<RideSummary>> allRides({int limit = 200}) => _call('load the rides', () async =>
      RideSummary.listFrom(await client.from('rides').select(_rideColumns).order('pickup_at', ascending: false).limit(limit)));

  @override
  Future<Person?> findPerson(String email) => _call('find that person', () async {
        final r = await client.rpc('admin_find_person', params: {'p_email': email});
        if (r is! Map || r['id'] is! String) return null;
        return Person(r['id'] as String, r['full_name'] as String?, (r['role'] as String?) ?? 'customer');
      });

  @override
  Future<void> makeChauffeur(String userId, String displayName) => _call('make them a chauffeur',
      () => client.rpc('admin_make_chauffeur', params: {'p_user': userId, 'p_display_name': displayName}));

  @override
  Future<void> approveChauffeur(String chauffeurId, bool approved) => _call('save',
      () => client.rpc('admin_approve_chauffeur', params: {'p_chauffeur': chauffeurId, 'p_approved': approved}));

  @override
  Future<String> saveVehicle(Map<String, Object?> vehicle) =>
      _call('save the car', () async => (await client.rpc('admin_save_vehicle', params: {'p': vehicle})) as String);

  @override
  Future<void> approveVehicle(String vehicleId, bool approved) => _call('save',
      () => client.rpc('admin_approve_vehicle', params: {'p_vehicle': vehicleId, 'p_approved': approved}));

  @override
  Future<RideStatus?> dispatch(String rideId) => _call('send the ride out', () async {
        final r = await client.rpc('admin_dispatch', params: {'p_ride': rideId});
        return r is Map ? RideStatus.fromDb(r['status'] as String?) : null;
      });

  @override
  Future<List<RideCandidate>> rideCandidates(String rideId) => _call('load the chauffeurs',
      () async => RideCandidate.listFrom(await client.rpc('admin_ride_candidates', params: {'p_ride': rideId})));

  @override
  Future<bool> offerRide(String rideId, String chauffeurId) => _call('offer the ride', () async {
        final r = await client.rpc('admin_offer_ride', params: {'p_ride': rideId, 'p_chauffeur': chauffeurId});
        return r is Map && r['already'] == true;
      });

  // Partners.
  @override
  Future<PartnerStatus> partnerStatus() => _call('load your account', () async {
        final st = PartnerStatus.fromJson(await client.rpc('partner_status'));
        if (st == null) throw const ApiException('Could not load your account. Try again.');
        return st;
      });

  @override
  Future<void> apply(PartnerKind kind, String displayName, String phone, String? companyName) =>
      _call('send your application', () => client.rpc('apply_as_partner', params: {
            'p': {
              'kind': kind.db,
              'display_name': displayName.trim(),
              'phone': phone.trim(),
              if (companyName != null && companyName.trim().isNotEmpty) 'company_name': companyName.trim(),
            }
          }));

  @override
  Future<String> uploadDocumentFile(List<int> bytes, String extension) => _call('upload the file', () async {
        final path = '$userId/${const Uuid().v4()}.$extension';
        await client.storage.from(documentBucket).uploadBinary(path, Uint8List.fromList(bytes),
            fileOptions: FileOptions(contentType: documentContentType(extension), upsert: false));
        return path;
      });

  @override
  Future<void> addDocument(String docType, String filePath, DateTime expiresOn, {String? vehicleId}) =>
      _call('save the document', () => client.rpc('add_document', params: {
            'p_doc_type': docType,
            'p_file_path': filePath,
            'p_expires_on': isoDate(expiresOn),
            'p_vehicle': vehicleId,
          }));

  @override
  Future<String> partnerSaveVehicle(Map<String, Object?> car) =>
      _call('save the car', () async => (await client.rpc('partner_save_vehicle', params: {'p': car})) as String);

  @override
  Future<void> inviteDriver(String vehicleId, String email) =>
      _call('send the invitation', () => client.rpc('invite_driver', params: {'p_vehicle': vehicleId, 'p_email': email.trim()}));

  @override
  Future<String> answerPairing(String pairingId, bool accept) => _call('answer the invitation',
      () async => (await client.rpc('answer_pairing', params: {'p_pairing': pairingId, 'p_accept': accept})) as String);

  @override
  Future<void> endPairing(String vehicleId) =>
      _call('stop the pairing', () => client.rpc('end_pairing', params: {'p_vehicle': vehicleId}));

  @override
  Future<void> setAvailability(List<AvailabilityWindow> windows) => _call('save your hours',
      () => client.rpc('set_availability', params: {'p': [for (final w in windows) w.toJson()]}));

  // The desk.
  @override
  Future<List<ReviewApplication>> applications({bool openOnly = true}) => _call('load the applications', () async {
        final rows = await client.rpc('admin_applications', params: {'p_open_only': openOnly});
        return [for (final r in (rows is List ? rows : const [])) ?ReviewApplication.fromJson(r)];
      });

  @override
  Future<List<ReviewDocument>> pendingDocuments() => _call('load the documents', () async {
        final rows = await client.rpc('admin_pending_documents');
        return [for (final r in (rows is List ? rows : const [])) ?ReviewDocument.fromJson(r)];
      });

  @override
  Future<void> reviewDocument(String documentId, bool approve, {String? note}) => _call('save the review',
      () => client.rpc('admin_review_document', params: {'p_document': documentId, 'p_approve': approve, 'p_note': note}));

  @override
  Future<void> reviewApplication(String applicationId, String decision, {String? note}) => _call('save the decision',
      () => client.rpc('admin_review_application',
          params: {'p_application': applicationId, 'p_decision': decision, 'p_note': note}));

  @override
  Future<String> documentUrl(String filePath) =>
      _call('open the file', () => client.storage.from(documentBucket).createSignedUrl(filePath, 300));

  // Bespoke journeys.
  @override
  Future<String> requestJourney(JourneyDraft draft, String key) => _call('send your request', () async {
        final r = await client.rpc('request_journey', params: {'p': draft.toJson(), 'p_idempotency_key': key});
        final id = r is Map ? r['id'] : null;
        if (id is! String) throw const ApiException('Could not send your request. Try again.');
        return id;
      });

  @override
  Future<List<Journey>> myJourneys() =>
      _call('load your journeys', () async => Journey.listFrom(await client.rpc('my_journeys')));

  @override
  Future<void> acceptJourneyQuote(String quoteId, Minor expectedTotal) => _call('accept the quote',
      () => client.rpc('accept_journey_quote', params: {'p_quote': quoteId, 'p_expected_total_minor': expectedTotal}));

  @override
  Future<CancelTerms> journeyCancelTerms(String journeyId) => _call('check the cancellation terms', () async {
        final t = CancelTerms.fromJson(await client.rpc('journey_cancel_terms', params: {'p_request': journeyId}));
        if (t == null) throw const ApiException('Could not check the cancellation terms. Try again.');
        return t;
      });

  @override
  Future<Minor> cancelJourney(String journeyId, Minor expectedFee, {String? reason}) =>
      _call('cancel the journey', () async {
        final r = await client.rpc('cancel_journey',
            params: {'p_request': journeyId, 'p_expected_fee_minor': expectedFee, 'p_reason': reason});
        final fee = r is Map ? r['fee_minor'] : null;
        return fee is int ? fee : expectedFee;
      });

  // Business accounts.
  @override
  Future<void> applyBusiness(String name, String billingEmail, String taxNumber) => _call('send the application',
      () => client.rpc('apply_business_account', params: {
            'p': {
              'name': name.trim(),
              'billing_email': billingEmail.trim(),
              if (taxNumber.trim().isNotEmpty) 'tax_number': taxNumber.trim(),
            },
          }));

  @override
  Future<List<BusinessAccountSummary>> myBusinessAccounts() => _call('load your business accounts',
      () async => BusinessAccountSummary.listFrom(await client.rpc('my_business_accounts')));

  @override
  Future<BusinessOverview> businessOverview(String accountId) => _call('load the account', () async {
        final o = BusinessOverview.fromJson(await client.rpc('business_overview', params: {'p_account': accountId}));
        if (o == null) throw const ApiException('Could not load the account. Try again.');
        return o;
      });

  @override
  Future<String> addBusinessMember(String accountId, String email, bool admin) => _call(
      'add them',
      () async => (await client.rpc('business_add_member',
          params: {'p_account': accountId, 'p_email': email.trim(), 'p_role': admin ? 'admin' : 'booker'})) as String);

  @override
  Future<void> removeBusinessMember(String accountId, String userId) => _call('remove them',
      () => client.rpc('business_remove_member', params: {'p_account': accountId, 'p_user': userId}));

  // The desk.
  @override
  Future<List<Journey>> adminJourneys({bool openOnly = true}) => _call('load the journeys',
      () async => Journey.listFrom(await client.rpc('admin_journeys', params: {'p_open_only': openOnly})));

  @override
  Future<void> adminQuoteJourney(String journeyId, Map<String, Object?> quote) => _call('send the quote',
      () => client.rpc('admin_quote_journey', params: {'p_request': journeyId, 'p': quote}));

  @override
  Future<void> adminWithdrawQuote(String quoteId) =>
      _call('withdraw the quote', () => client.rpc('admin_withdraw_quote', params: {'p_quote': quoteId}));

  @override
  Future<void> adminCloseJourney(String journeyId, String note) => _call('close the request',
      () => client.rpc('admin_close_journey', params: {'p_request': journeyId, 'p_note': note}));

  @override
  Future<void> adminCompleteJourney(String journeyId) =>
      _call('complete the journey', () => client.rpc('admin_complete_journey', params: {'p_request': journeyId}));

  @override
  Future<List<JourneyCandidate>> journeyCandidates(String journeyId) => _call('load who can drive it',
      () async => JourneyCandidate.listFrom(await client.rpc('admin_journey_candidates', params: {'p_journey': journeyId})));

  @override
  Future<bool> offerJourney(String journeyId, String chauffeurId) => _call('give the journey', () async {
        final r = await client.rpc('admin_offer_journey', params: {'p_journey': journeyId, 'p_chauffeur': chauffeurId});
        return r is Map && r['already'] == true;
      });

  @override
  Future<void> withdrawJourneyDriver(String driverId, String reason) => _call('take the journey back',
      () => client.rpc('admin_withdraw_journey_driver', params: {'p_id': driverId, 'p_reason': reason}));

  @override
  Future<bool> rateRide(String rideId, int stars, {String? comment}) => _call('save your rating', () async {
        final r = await client.rpc('rate_ride', params: {'p_ride': rideId, 'p_stars': stars, 'p_comment': comment});
        return r is Map && r['already'] == true;
      });

  @override
  Future<RatingSummary> myRatingSummary() => _call('load your ratings', () async {
        final s = RatingSummary.fromJson(await client.rpc('my_rating_summary'));
        if (s == null) throw const ApiException('Could not load your ratings. Check your connection and try again.');
        return s;
      });

  @override
  Future<DeskRatings> adminRatings({bool waitingOnly = true}) => _call('load the ratings',
      () async => DeskRatings.fromJson(await client.rpc('admin_ratings', params: {'p_waiting_only': waitingOnly})));

  @override
  Future<bool> followUpRating(String rideId, String note) => _call('save the follow-up', () async {
        final r = await client.rpc('admin_follow_up_rating', params: {'p_ride': rideId, 'p_note': note});
        return r is Map && r['already'] == true;
      });

  @override
  Future<bool> setRideNote(String rideId, String? note) => _call('save the note', () async {
        final r = await client.rpc('set_ride_note', params: {'p_ride': rideId, 'p_note': note});
        return r is Map && r['already'] == true;
      });

  @override
  Future<MyNotices> myNotices() =>
      _call('load your notices', () async => MyNotices.fromJson(await client.rpc('my_notices')));

  @override
  Future<int> readNotices(int upTo) => _call('mark your notices read', () async {
        final r = await client.rpc('read_notices', params: {'p_up_to': upTo});
        return r is Map && r['marked'] is int ? r['marked'] as int : 0;
      });

  @override
  Future<MyPlaces> myPlaces() =>
      _call('load your places', () async => MyPlaces.fromJson(await client.rpc('my_places')));

  @override
  Future<bool> savePlace(String name, Place place) => _call('save the place', () async {
        final r = await client.rpc('save_place', params: {'p_name': name, 'p_place': place.toJson()});
        return r is Map && r['already'] == true;
      });

  @override
  Future<bool> removePlace(String id) => _call('remove the place', () async {
        final r = await client.rpc('remove_place', params: {'p_id': id});
        return r is Map && r['already'] == true;
      });

  @override
  Future<bool> reportLostItem(String rideId, String description) => _call('send the report', () async {
        final r = await client.rpc('report_lost_item', params: {'p_ride': rideId, 'p_description': description});
        return r is Map && r['already'] == true;
      });

  @override
  Future<List<LostItem>> myLostItems() =>
      _call('load your reports', () async => LostItem.listFrom(await client.rpc('my_lost_items')));

  @override
  Future<List<LostItem>> lostItemsForMe() =>
      _call('load the lost property', () async => LostItem.listFrom(await client.rpc('lost_items_for_me')));

  @override
  Future<bool> answerLostItem(String id, bool found, {String? note}) => _call('send your answer', () async {
        final r = await client.rpc('answer_lost_item', params: {'p_id': id, 'p_found': found, 'p_note': note});
        return r is Map && r['already'] == true;
      });

  @override
  Future<List<LostItem>> adminLostItems({bool openOnly = true}) => _call('load the lost property',
      () async => LostItem.listFrom(await client.rpc('admin_lost_items', params: {'p_open_only': openOnly})));

  @override
  Future<bool> closeLostItem(String id, bool returned, String note) => _call('close the report', () async {
        final r = await client.rpc('admin_close_lost_item', params: {'p_id': id, 'p_returned': returned, 'p_note': note});
        return r is Map && r['already'] == true;
      });

  @override
  Future<List<JourneyOffer>> myJourneyOffers() =>
      _call('load your journeys', () async => JourneyOffer.listFrom(await client.rpc('my_journey_offers')));

  @override
  Future<void> answerJourney(String offerId, bool accept, {String? reason}) => _call('answer',
      () => client.rpc('answer_journey', params: {'p_id': offerId, 'p_accept': accept, 'p_reason': reason}));

  @override
  Future<List<DeskAccount>> adminBusinessAccounts() =>
      _call('load the accounts', () async => DeskAccount.listFrom(await client.rpc('admin_business_accounts')));

  @override
  Future<void> adminSetBusinessStatus(String accountId, String status, {String? note, int? termsDays}) =>
      _call('change the account', () => client.rpc('admin_set_business_status',
          params: {'p_account': accountId, 'p_status': status, 'p_note': note, 'p_terms_days': termsDays}));

  @override
  Future<String> adminIssueInvoice(String accountId, DateTime periodEnd) => _call('issue the invoice', () async {
        final r = await client.rpc('admin_issue_invoice',
            params: {'p_account': accountId, 'p_period_end': isoDate(periodEnd)});
        final n = r is Map ? r['number'] : null;
        if (n is! String) throw const ApiException('Could not issue the invoice. Try again.');
        return n;
      });

  @override
  Future<void> adminMarkInvoicePaid(String invoiceId, String reference) => _call('record the payment',
      () => client.rpc('admin_mark_invoice_paid', params: {'p_invoice': invoiceId, 'p_reference': reference}));

  @override
  Future<void> adminVoidInvoice(String invoiceId, String reason) => _call('void the invoice',
      () => client.rpc('admin_void_invoice', params: {'p_invoice': invoiceId, 'p_reason': reason}));

  // Wallet.
  static Wallet _wallet(Object? v, String what) {
    final w = Wallet.fromJson(v);
    if (w == null) throw ApiException('Could not $what. Try again.');
    return w;
  }

  @override
  Future<Wallet> myWallet() =>
      _call('load your wallet', () async => _wallet(await client.rpc('my_wallet'), 'load your wallet'));

  @override
  Future<({bool already, Minor value})> redeemPoints(int points, String key) => _call('use your points', () async {
        final r = await client.rpc('redeem_points', params: {'p_points': points, 'p_idempotency_key': key});
        final m = r is Map ? r : const {};
        return (already: m['already'] == true, value: m['value_minor'] is int ? m['value_minor'] as int : 0);
      });

  @override
  Future<bool> subscribePlan(String planId, Minor expectedTotal) => _call('choose the plan', () async {
        final r = await client.rpc('subscribe_plan', params: {'p_plan': planId, 'p_expected_total_minor': expectedTotal});
        return r is Map && r['already'] == true;
      });

  @override
  Future<int> cancelPlan() => _call('end the plan', () async {
        final r = await client.rpc('cancel_plan');
        return r is Map && r['months_voided'] is int ? r['months_voided'] as int : 0;
      });

  @override
  Future<({String id, bool already, int booked})> saveSchedule(ScheduleDraft draft, String key, Minor expectedTotal) =>
      _call('set up the schedule', () async {
        final r = await client.rpc('save_schedule',
            params: {'p': draft.toJson(), 'p_idempotency_key': key, 'p_expected_total_minor': expectedTotal});
        final id = r is Map ? r['id'] : null;
        if (id is! String) throw const ApiException('Could not set up the schedule. Try again.');
        return (id: id, already: r['already'] == true, booked: r['booked'] is int ? r['booked'] as int : 0);
      });

  @override
  Future<List<Schedule>> mySchedules() =>
      _call('load your schedules', () async => Schedule.listFrom(await client.rpc('my_schedules')));

  @override
  Future<({int booked, int ridesAhead})> setScheduleStatus(String scheduleId, ScheduleStatus status) =>
      _call('change the schedule', () async {
        final r = await client.rpc('set_schedule_status', params: {'p_schedule': scheduleId, 'p_status': status.db});
        final m = r is Map ? r : const {};
        return (
          booked: m['booked'] is int ? m['booked'] as int : 0,
          ridesAhead: m['rides_ahead'] is int ? m['rides_ahead'] as int : 0,
        );
      });

  @override
  Future<int> repriceSchedule(String scheduleId, Minor expectedTotal) => _call('accept the new price', () async {
        final r = await client.rpc('reprice_schedule',
            params: {'p_schedule': scheduleId, 'p_expected_total_minor': expectedTotal});
        return r is Map && r['booked'] is int ? r['booked'] as int : 0;
      });

  // The desk: plans, plan months, credit.
  @override
  Future<List<PlanOffer>> adminPlans() =>
      _call('load the plans', () async => PlanOffer.listFrom(await client.rpc('admin_plans')));

  @override
  Future<String> adminSavePlan(Map<String, Object?> plan) =>
      _call('save the plan', () async => (await client.rpc('admin_save_plan', params: {'p': plan})) as String);

  @override
  Future<List<PlanPeriod>> adminPlanPeriods({bool dueOnly = true}) => _call('load the plan months',
      () async => PlanPeriod.listFrom(await client.rpc('admin_plan_periods', params: {'p_due_only': dueOnly})));

  @override
  Future<void> adminMarkPeriodPaid(String periodId, String reference) => _call('record the payment',
      () => client.rpc('admin_mark_period_paid', params: {'p_period': periodId, 'p_reference': reference}));

  @override
  Future<void> adminVoidPeriod(String periodId, String reason) => _call('void the month',
      () => client.rpc('admin_void_period', params: {'p_period': periodId, 'p_reason': reason}));

  @override
  Future<void> adminGrantCredit(String userId, Minor amount, String note, {int validDays = 365}) => _call(
      'give the credit',
      () => client.rpc('admin_grant_credit',
          params: {'p_user': userId, 'p_amount_minor': amount, 'p_note': note, 'p_valid_days': validDays}));

  @override
  Future<Wallet> adminWallet(String userId) => _call('load the wallet',
      () async => _wallet(await client.rpc('admin_wallet', params: {'p_user': userId}), 'load the wallet'));

  // Add-ons.
  @override
  Future<ServiceDesk> myServiceDesk() => _call('load your offers', () async {
        final d = ServiceDesk.fromJson(await client.rpc('my_service_desk'));
        if (d == null) throw const ApiException('Could not load your offers. Try again.');
        return d;
      });

  @override
  Future<String> saveOffer(OfferDraft draft) =>
      _call('save the offer', () async => (await client.rpc('save_offer', params: {'p': draft.toJson()})) as String);

  @override
  Future<String> respondAddon(String addonId, bool accept, {String? reason}) =>
      _call(accept ? 'accept' : 'decline', () async => (await client.rpc('respond_addon',
          params: {'p_addon': addonId, 'p_accept': accept, 'p_reason': reason})) as String);

  @override
  Future<void> completeAddon(String addonId) =>
      _call('mark it done', () => client.rpc('complete_addon', params: {'p_addon': addonId}));

  @override
  Future<bool> cancelAddon(String addonId, {String? reason}) => _call('cancel the add-on', () async {
        final r = await client.rpc('cancel_addon', params: {'p_addon': addonId, 'p_reason': reason});
        return r is Map && r['already'] == true;
      });

  @override
  Future<RideAddons> addonsForRide(String rideId) => _call('load the add-ons', () async {
        final r = RideAddons.fromJson(await client.rpc('addons_for_ride', params: {'p_ride': rideId}));
        if (r == null) throw const ApiException('Could not load the add-ons. Try again.');
        return r;
      });

  @override
  Future<({String id, bool already})> requestAddon(String rideId, String offerId, String note, String key,
          Minor expectedTotal) =>
      _call('send the request', () async {
        final r = await client.rpc('request_addon', params: {'p_ride': rideId, 'p_offer': offerId, 'p_note': note,
          'p_idempotency_key': key, 'p_expected_total_minor': expectedTotal});
        if (r is! Map || r['id'] is! String) throw const ApiException('Could not send the request. Try again.');
        return (id: r['id'] as String, already: r['already'] == true);
      });

  @override
  Future<List<ServiceOffer>> adminOffers() => _call('load the offers', () async {
        final r = await client.rpc('admin_offers');
        return [for (final o in (r is List ? r : const [])) ?ServiceOffer.fromJson(o)];
      });

  @override
  Future<void> adminHideOffer(String offerId, bool hidden, {String? note}) => _call(hidden ? 'hide the offer' : 'show the offer',
      () => client.rpc('admin_hide_offer', params: {'p_offer': offerId, 'p_hidden': hidden, 'p_note': note}));

  @override
  Future<List<RideAddon>> adminAddons({bool openOnly = true}) => _call('load the add-ons', () async {
        final r = await client.rpc('admin_addons', params: {'p_open_only': openOnly});
        return [for (final a in (r is List ? r : const [])) ?RideAddon.fromJson(a)];
      });

  // Travel.
  @override
  Future<HostDesk> myHostDesk() => _call('load your places', () async {
        final d = HostDesk.fromJson(await client.rpc('my_host_desk'));
        if (d == null) throw const ApiException('Could not load your places. Try again.');
        return d;
      });

  @override
  Future<String> saveListing(ListingDraft draft) =>
      _call('save the place', () async => (await client.rpc('save_listing', params: {'p': draft.toJson()})) as String);

  @override
  Future<String> blockDates(String listingId, DateTime first, DateTime last, {String? note}) =>
      _call('block those days', () async => (await client.rpc('block_dates', params: {'p_listing': listingId,
          'p_first': dayIso(first), 'p_last': dayIso(last), 'p_note': note})) as String);

  @override
  Future<void> unblockDates(String blockId) =>
      _call('open those days again', () => client.rpc('unblock_dates', params: {'p_block': blockId}));

  @override
  Future<String> respondStay(String bookingId, bool accept, {String? reason}) =>
      _call(accept ? 'accept' : 'decline', () async => (await client.rpc('respond_stay',
          params: {'p_booking': bookingId, 'p_accept': accept, 'p_reason': reason})) as String);

  @override
  Future<List<Listing>> browseStays({ListingKind? kind}) => _call('load the places',
      () async => Listing.listFrom(await client.rpc('browse_stays', params: {'p_kind': kind?.db})));

  @override
  Future<Listing> stayListing(String listingId) => _call('load the place', () async {
        final l = Listing.fromJson(await client.rpc('stay_listing', params: {'p_listing': listingId}));
        if (l == null) throw const ApiException('Could not load the place. Try again.');
        return l;
      });

  @override
  Future<StayQuote> quoteStay(String listingId, Map<String, Object?> choice) => _call('price those dates', () async {
        final q = StayQuote.fromJson(await client.rpc('quote_stay', params: {'p_listing': listingId, 'p': choice}));
        if (q == null) throw const ApiException('Could not price those dates. Try again.');
        return q;
      });

  @override
  Future<({String id, bool already})> requestStay(String listingId, Map<String, Object?> choice, String key,
          Minor expectedTotal) =>
      _call('send the request', () async {
        final r = await client.rpc('request_stay', params: {'p_listing': listingId, 'p': choice,
          'p_idempotency_key': key, 'p_expected_total_minor': expectedTotal});
        if (r is! Map || r['id'] is! String) throw const ApiException('Could not send the request. Try again.');
        return (id: r['id'] as String, already: r['already'] == true);
      });

  @override
  Future<List<StayBooking>> myStays() =>
      _call('load your stays', () async => StayBooking.listFrom(await client.rpc('my_stays')));

  @override
  Future<Minor> cancelStay(String bookingId, Minor expectedFee, {String? reason}) => _call('cancel', () async {
        final r = await client.rpc('cancel_stay',
            params: {'p_booking': bookingId, 'p_expected_fee_minor': expectedFee, 'p_reason': reason});
        return r is Map && r['fee_minor'] is int ? r['fee_minor'] as int : 0;
      });

  @override
  Future<String> requestTravel(TravelDraft draft, String key) => _call('send the request', () async {
        final r = await client.rpc('request_travel', params: {'p': draft.toJson(), 'p_idempotency_key': key});
        if (r is! Map || r['id'] is! String) throw const ApiException('Could not send the request. Try again.');
        return r['id'] as String;
      });

  @override
  Future<List<TravelRequest>> myTravel() =>
      _call('load your travel', () async => TravelRequest.listFrom(await client.rpc('my_travel')));

  @override
  Future<void> acceptTravelQuote(String quoteId, Minor expectedTotal) => _call('accept the quote',
      () => client.rpc('accept_travel_quote', params: {'p_quote': quoteId, 'p_expected_total_minor': expectedTotal}));

  @override
  Future<void> cancelTravel(String requestId, {String? reason}) =>
      _call('cancel', () => client.rpc('cancel_travel', params: {'p_request': requestId, 'p_reason': reason}));

  @override
  Future<List<Listing>> adminListings() =>
      _call('load the places', () async => Listing.listFrom(await client.rpc('admin_listings')));

  @override
  Future<void> adminHideListing(String listingId, bool hidden, {String? note}) =>
      _call(hidden ? 'hide the place' : 'show the place', () => client.rpc('admin_hide_listing',
          params: {'p_listing': listingId, 'p_hidden': hidden, 'p_note': note}));

  @override
  Future<List<StayBooking>> adminStays({bool openOnly = true}) => _call('load the stays',
      () async => StayBooking.listFrom(await client.rpc('admin_stays', params: {'p_open_only': openOnly})));

  @override
  Future<List<TravelRequest>> adminTravel({bool openOnly = true}) => _call('load the travel requests',
      () async => TravelRequest.listFrom(await client.rpc('admin_travel', params: {'p_open_only': openOnly})));

  @override
  Future<String> adminQuoteTravel(String requestId, Map<String, Object?> quote) => _call('send the quote',
      () async => (await client.rpc('admin_quote_travel', params: {'p_request': requestId, 'p': quote})) as String);

  @override
  Future<void> adminWithdrawTravelQuote(String quoteId) =>
      _call('withdraw the quote', () => client.rpc('admin_withdraw_travel_quote', params: {'p_quote': quoteId}));

  @override
  Future<void> adminCloseTravel(String requestId, String note) =>
      _call('close the request', () => client.rpc('admin_close_travel', params: {'p_request': requestId, 'p_note': note}));

  @override
  Future<void> adminMarkTravelBooked(String requestId, String reference) => _call('record the booking',
      () => client.rpc('admin_mark_travel_booked', params: {'p_request': requestId, 'p_reference': reference}));

  // Concierge chat and BottlesUp events.
  @override
  Future<ChatPage> myChat({int? before}) => _call('load the conversation', () async {
        final p = ChatPage.fromJson(await client.rpc('my_chat', params: {'p_before': before}));
        if (p == null) throw const ApiException('Could not load the conversation. Try again.');
        return p;
      });

  @override
  Future<({ChatMessage message, bool withDesk, bool already})> sendChat(String body, String key) =>
      _call('send the message', () async {
        final r = await client.rpc('send_chat', params: {'p_body': body, 'p_key': key});
        final m = r is Map ? ChatMessage.fromJson(r['message']) : null;
        if (r is! Map || m == null) throw const ApiException('Could not send the message. Try again.');
        return (message: m, withDesk: r['with_desk'] == true, already: r['already'] == true);
      });

  @override
  Future<MyDetails> myDetails() =>
      _call('load your details', () async => MyDetails.fromJson(await client.rpc('my_details')));

  @override
  Future<MyDetails> updateMyDetails(String name, String phone) => _call('save your details', () async =>
      MyDetails.fromJson(await client.rpc('update_my_details', params: {'p_name': name, 'p_phone': phone})));

  @override
  Future<void> changeEmail(String email) async {
    try {
      await client.auth.updateUser(UserAttributes(email: email.trim()));
    } on AuthException catch (e) {
      final t = e.message.toLowerCase();
      dev.log('change email failed: ${e.statusCode}', name: 'concierge');
      if (t.contains('already')) throw const ApiException('Another account uses that email address.');
      if (t.contains('rate') || t.contains('security purposes')) {
        throw const ApiException('Wait a minute before asking again.');
      }
      if (t.contains('invalid')) throw const ApiException('That email address does not look right.');
      throw const ApiException('Could not change your email. Try again.');
    } catch (e) {
      dev.log('change email failed: $e', name: 'concierge');
      throw const ApiException('Could not change your email. Check your connection and try again.');
    }
  }

  @override
  Future<String> myData() => _call('get a copy of your data',
      () async => const JsonEncoder.withIndent('  ').convert(await client.rpc('my_data')));

  @override
  Future<List<String>> closureBlockers() => _call('check your account', () async {
        final r = await client.rpc('my_closure_blockers');
        return [if (r is List) for (final x in r) if (x is String) x];
      });

  @override
  Future<PersonAccount> adminAccount(String userId) => _call('read that account',
      () async => PersonAccount.fromJson(await client.rpc('admin_account', params: {'p_user': userId})));

  @override
  Future<bool> deskCloseAccount(String userId, String reason) => _call('close that account', () async {
        try {
          final r = await client.functions.invoke('delete-account', body: {'user_id': userId, 'reason': reason});
          final d = r.data;
          return d is Map && d['already'] == true;
        } on FunctionException catch (e) {
          final d = e.details;
          if ((e.status == 409 || e.status == 400) && d is Map && d['error'] is String) {
            throw ApiException(d['error'] as String);
          }
          if (e.status == 404) throw const ApiException('This is not set up on this server yet.', notSetUp: true);
          dev.log('close that account failed: ${e.status}', name: 'concierge');
          throw const ApiException('The account could not be closed just now. Try again.');
        }
      });

  @override
  Future<void> deleteMyAccount() => _call('close your account', () async {
        try {
          await client.functions.invoke('delete-account', body: const {});
        } on FunctionException catch (e) {
          final d = e.details;
          if (e.status == 409 && d is Map && d['error'] is String) throw ApiException(d['error'] as String);
          if (e.status == 404) throw const ApiException('This is not set up on this server yet.', notSetUp: true);
          dev.log('close your account failed: ${e.status}', name: 'concierge');
          throw const ApiException('Your account could not be closed just now. Try again.');
        }
        try {
          // The sign-in no longer exists on the server: only this device's copy is left to forget.
          await client.auth.signOut(scope: SignOutScope.local);
        } on AuthException {
          // Nothing more to do: the account is closed.
        }
      });

  @override
  Future<String> askConcierge() => _call('reach the concierge', () async {
        final r = await client.functions.invoke('concierge-chat', body: const {});
        final d = r.data;
        return d is Map && d['status'] is String ? d['status'] as String : 'nothing';
      });

  @override
  Future<void> askForPerson() => _call('reach the desk', () => client.rpc('ask_for_person'));

  @override
  Future<List<BottlesUpEvent>> upcomingEvents() =>
      _call('load the events', () async => BottlesUpEvent.listFrom(await client.rpc('upcoming_events')));

  @override
  Future<void> linkRideEvent(String rideId, String eventId) => _call('link the event',
      () => client.rpc('link_ride_event', params: {'p_ride': rideId, 'p_event': eventId}));

  @override
  Future<void> unlinkRideEvent(String rideId) =>
      _call('unlink the event', () => client.rpc('unlink_ride_event', params: {'p_ride': rideId}));

  @override
  Future<RideEventLink?> rideEvent(String rideId) => _call('load the event',
      () async => RideEventLink.fromJson(await client.rpc('ride_event', params: {'p_ride': rideId})));

  @override
  Future<void> keepRideForEvent(String rideId) =>
      _call('keep the ride', () => client.rpc('keep_ride_for_event', params: {'p_ride': rideId}));

  @override
  Future<List<HealthCheck>> adminHealth() =>
      _call('load the checks', () async => HealthCheck.listFrom(await client.rpc('admin_health')));

  @override
  Future<List<BottlesUpEvent>> adminEvents() =>
      _call('load the events', () async => BottlesUpEvent.listFrom(await client.rpc('admin_events')));

  @override
  Future<({String id, int flagged})> adminSaveEvent(Map<String, Object?> event) => _call('save the event', () async {
        final r = await client.rpc('admin_save_event', params: {'p': event});
        if (r is! Map || r['id'] is! String) throw const ApiException('Could not save the event. Try again.');
        return (id: r['id'] as String, flagged: r['flagged'] is int ? r['flagged'] as int : 0);
      });

  @override
  Future<List<ChatThreadSummary>> adminChats({bool waitingOnly = true}) => _call('load the conversations',
      () async => ChatThreadSummary.listFrom(await client.rpc('admin_chats', params: {'p_waiting_only': waitingOnly})));

  @override
  Future<DeskChat> adminChat(String threadId) => _call('load the conversation', () async {
        final c = DeskChat.fromJson(await client.rpc('admin_chat', params: {'p_thread': threadId}));
        if (c == null) throw const ApiException('Could not load the conversation. Try again.');
        return c;
      });

  @override
  Future<bool> adminChatReply(String threadId, String body, String key) => _call('send the reply', () async {
        final r = await client.rpc('admin_chat_reply', params: {'p_thread': threadId, 'p_body': body, 'p_key': key});
        return r is Map && r['already'] == true;
      });

  @override
  Future<void> adminReleaseChat(String threadId) =>
      _call('hand it back', () => client.rpc('admin_release_chat', params: {'p_thread': threadId}));
}
