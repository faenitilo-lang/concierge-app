import 'category.dart';

/// Partners: people who drive, provide cars, offer services booked with rides, or host places to stay. Read from `partner_status()` and the desk's functions; tolerant like
/// the ride readers (a row that cannot be trusted is dropped).

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);
DateTime? _date(Object? v) {
  if (v is! String) return null;
  final d = DateTime.tryParse(v);
  return d == null ? null : DateTime.utc(d.year, d.month, d.day);
}

enum PartnerKind {
  chauffeur('chauffeur', 'Chauffeur', 'I drive. CONCIERGE or a car owner provides the car.'),
  ownerDriver('owner_driver', 'Owner-driver', 'I drive my own luxury car.'),
  vehicleOwner('vehicle_owner', 'Car owner', 'My cars, driven by CONCIERGE chauffeurs.'),
  fleet('fleet', 'Fleet', 'A company with several cars and drivers.'),
  services('services', 'Services', 'Photo and video, makeup and hair, spa, fitness, chef or butler, booked with rides.'),
  host('host', 'Host', 'Villas, private residences or yachts that guests book for stays and charters.');

  const PartnerKind(this.db, this.label, this.line);
  final String db, label, line;
  bool get drives => this == chauffeur || this == ownerDriver;
  bool get ownsCars => this == ownerDriver || this == vehicleOwner || this == fleet;
  static PartnerKind? fromDb(Object? v) {
    for (final k in values) {
      if (k.db == v) return k;
    }
    return null;
  }
}

enum ApplicationStatus {
  submitted('submitted', 'Waiting for the desk'),
  changesRequested('changes_requested', 'Changes requested'),
  approved('approved', 'Approved'),
  rejected('rejected', 'Not approved');

  const ApplicationStatus(this.db, this.label);
  final String db, label;
  static ApplicationStatus? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

enum DocState {
  approved('approved', 'Approved'),
  pending('pending', 'Waiting for review'),
  rejected('rejected', 'Not accepted'),
  expired('expired', 'Expired'),
  missing('missing', 'Missing');

  const DocState(this.db, this.label);
  final String db, label;
  static DocState? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

/// Where one required document stands (`document_state`).
class DocumentStatus {
  const DocumentStatus({required this.docType, required this.label, required this.state, this.vehicleId,
      this.expiresOn, this.renewalPending = false, this.note});
  final String docType, label;
  final DocState state;
  final String? vehicleId;
  final DateTime? expiresOn;
  final bool renewalPending;
  final String? note;

  /// Approved but ending within 30 days (Toronto dates), with no renewal sent yet.
  bool expiresSoon(DateTime today) =>
      state == DocState.approved && !renewalPending && expiresOn != null &&
      expiresOn!.difference(DateTime.utc(today.year, today.month, today.day)).inDays <= 30;

  bool get needsUpload => state == DocState.missing || state == DocState.rejected || state == DocState.expired;

  static DocumentStatus? fromJson(Object? j) {
    if (j is! Map) return null;
    final type = _str(j['doc_type']), label = _str(j['label']), state = DocState.fromDb(j['state']);
    if (type == null || label == null || state == null) return null;
    return DocumentStatus(docType: type, label: label, state: state, vehicleId: _str(j['vehicle_id']),
        expiresOn: _date(j['expires_on']), renewalPending: j['renewal_pending'] == true, note: _str(j['note']));
  }
}

class PartnerApplication {
  const PartnerApplication({required this.id, required this.kind, required this.status, required this.displayName,
      required this.phone, this.companyName, this.reviewNote});
  final String id;
  final PartnerKind kind;
  final ApplicationStatus status;
  final String displayName, phone;
  final String? companyName, reviewNote;
  static PartnerApplication? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), kind = PartnerKind.fromDb(j['kind']), status = ApplicationStatus.fromDb(j['status']);
    final name = _str(j['display_name']), phone = _str(j['phone']);
    if (id == null || kind == null || status == null || name == null || phone == null) return null;
    return PartnerApplication(id: id, kind: kind, status: status, displayName: name, phone: phone,
        companyName: _str(j['company_name']), reviewNote: _str(j['review_note']));
  }
}

class PartnerVehicle {
  const PartnerVehicle({required this.id, required this.category, required this.make, required this.model,
      required this.colour, required this.plate, required this.year, required this.approved, this.driverName,
      this.driverIsMe = false, this.invitedName});
  final String id;
  final Category category;
  final String make, model, colour, plate;
  final int year;
  final bool approved, driverIsMe;
  final String? driverName, invitedName;
  String get line => '$colour $make $model · $plate';
  static PartnerVehicle? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), c = Category.fromDb(j['category'] as String?), make = _str(j['make']),
        model = _str(j['model']), colour = _str(j['colour']), plate = _str(j['plate']), year = _int(j['year']);
    if (id == null || c == null || make == null || model == null || colour == null || plate == null || year == null) {
      return null;
    }
    return PartnerVehicle(id: id, category: c, make: make, model: model, colour: colour, plate: plate, year: year,
        approved: j['approved'] == true, driverName: _str(j['driver_name']), driverIsMe: j['driver_is_me'] == true,
        invitedName: _str(j['invited_name']));
  }
}

class PairingInvite {
  const PairingInvite(this.id, this.vehicle, this.ownerName);
  final String id, vehicle;
  final String? ownerName;
}

/// One block of hours a chauffeur takes reservations (Toronto time). weekday 0 = Sunday; minutes from midnight.
class AvailabilityWindow {
  const AvailabilityWindow(this.weekday, this.start, this.end);
  final int weekday, start, end;

  static const days = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

  static String clock(int minute) {
    if (minute == 1440) return 'midnight';
    final h = minute ~/ 60, m = minute % 60;
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
  }

  String get label => '${clock(start)} – ${clock(end)}';
  Map<String, int> toJson() => {'weekday': weekday, 'start_minute': start, 'end_minute': end};
  bool overlaps(AvailabilityWindow o) => o.weekday == weekday && o.start < end && start < o.end;

  static AvailabilityWindow? fromJson(Object? j) {
    if (j is! Map) return null;
    final d = _int(j['weekday']), s = _int(j['start_minute']), e = _int(j['end_minute']);
    if (d == null || s == null || e == null || d < 0 || d > 6 || s < 0 || e > 1440 || e <= s) return null;
    return AvailabilityWindow(d, s, e);
  }
}

/// The same checks and sentences as `set_availability`, before sending.
String? availabilityProblem(List<AvailabilityWindow> windows) {
  if (windows.length > 28) return 'Send up to 28 time windows.';
  for (final w in windows) {
    if (w.end <= w.start || w.start < 0 || w.end > 1440) return 'Each window must end after it starts, within the day.';
  }
  for (var i = 0; i < windows.length; i++) {
    for (var k = i + 1; k < windows.length; k++) {
      if (windows[i].overlaps(windows[k])) return 'Two of your windows overlap on the same day.';
    }
  }
  return null;
}

/// The same checks and sentences as `apply_as_partner`, before sending.
String? applicationProblem(PartnerKind? kind, String name, String phone, String company) {
  if (kind == null) return 'Choose how you want to work with CONCIERGE.';
  final n = name.trim();
  if (n.isEmpty || n.length > 60) return 'Enter the name customers will see (up to 60 characters).';
  if (!RegExp(r'^\+?[0-9 ()-]{7,20}$').hasMatch(phone.trim())) return 'Enter a phone number the desk can reach you on.';
  if (kind == PartnerKind.fleet && company.trim().isEmpty || company.trim().length > 120) {
    return 'Enter your company\'s name.';
  }
  return null;
}

/// `partner_status()`: everything the partner app shows.
class PartnerStatus {
  const PartnerStatus({required this.role, this.application, this.approvedKinds = const {}, this.documents = const [],
      this.vehicles = const [], this.invitations = const [], this.availability = const []});
  final String role;
  final PartnerApplication? application;
  final Set<PartnerKind> approvedKinds;
  final List<DocumentStatus> documents;
  final List<PartnerVehicle> vehicles;
  final List<PairingInvite> invitations;
  final List<AvailabilityWindow> availability;

  bool get ownsCars => approvedKinds.any((k) => k.ownsCars);
  bool get offersServices => approvedKinds.contains(PartnerKind.services);
  bool get hosts => approvedKinds.contains(PartnerKind.host);
  bool get isChauffeur => role == 'chauffeur';
  List<DocumentStatus> get personal => [for (final d in documents) if (d.vehicleId == null) d];
  List<DocumentStatus> forVehicle(String id) => [for (final d in documents) if (d.vehicleId == id) d];

  static PartnerStatus? fromJson(Object? j) {
    if (j is! Map || _str(j['role']) == null) return null;
    List<T> list<T>(Object? v, T? Function(Object?) read) =>
        [for (final x in (v is List ? v : const [])) ?read(x)];
    return PartnerStatus(
      role: j['role'] as String,
      application: PartnerApplication.fromJson(j['application']),
      approvedKinds: {for (final k in (j['approved_kinds'] is List ? j['approved_kinds'] as List : const [])) ?PartnerKind.fromDb(k)},
      documents: list(j['documents'], DocumentStatus.fromJson),
      vehicles: list(j['vehicles'], PartnerVehicle.fromJson),
      invitations: list(j['invitations'], (x) {
        if (x is! Map || _str(x['id']) == null || _str(x['vehicle']) == null) return null;
        return PairingInvite(x['id'] as String, x['vehicle'] as String, _str(x['owner_name']));
      }),
      availability: list(j['availability'], AvailabilityWindow.fromJson),
    );
  }
}

/// A document as the desk reviews it.
class ReviewDocument {
  const ReviewDocument({required this.id, required this.docType, required this.label, required this.filePath,
      required this.expiresOn, required this.status, this.vehicleId, this.vehicle, this.ownerName, this.reviewNote});
  final String id, docType, label, filePath;
  final DateTime expiresOn;
  final String status;
  final String? vehicleId, vehicle, ownerName, reviewNote;
  bool get isPdf => filePath.endsWith('.pdf');
  static ReviewDocument? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), type = _str(j['doc_type']), label = _str(j['label']), path = _str(j['file_path']);
    final exp = _date(j['expires_on']), status = _str(j['status']);
    if (id == null || type == null || label == null || path == null || exp == null || status == null) return null;
    return ReviewDocument(id: id, docType: type, label: label, filePath: path, expiresOn: exp, status: status,
        vehicleId: _str(j['vehicle_id']), vehicle: _str(j['vehicle']), ownerName: _str(j['owner_name']),
        reviewNote: _str(j['review_note']));
  }
}

/// An application as the desk sees it.
class ReviewApplication {
  const ReviewApplication({required this.id, required this.kind, required this.status, required this.displayName,
      required this.phone, required this.missing, required this.documents, this.email, this.companyName, this.reviewNote});
  final String id;
  final PartnerKind kind;
  final ApplicationStatus status;
  final String displayName, phone;
  final String? email, companyName, reviewNote;
  final List<String> missing;
  final List<ReviewDocument> documents;
  static ReviewApplication? fromJson(Object? j) {
    final a = PartnerApplication.fromJson(j);
    if (a == null || j is! Map) return null;
    return ReviewApplication(id: a.id, kind: a.kind, status: a.status, displayName: a.displayName, phone: a.phone,
        email: _str(j['email']), companyName: a.companyName, reviewNote: a.reviewNote,
        missing: [for (final m in (j['missing'] is List ? j['missing'] as List : const [])) if (m is String) m],
        documents: [for (final d in (j['documents'] is List ? j['documents'] as List : const [])) ?ReviewDocument.fromJson(d)]);
  }
}

/// The private bucket partners' documents go into (`<user id>/<new id>.<ext>`).
const documentBucket = 'partner-documents';
const documentMaxBytes = 10 * 1024 * 1024;

/// The extension a file is stored under (jpg, png or pdf), or null if it is not one the bucket accepts.
String? documentExtension(String fileName) {
  final ext = fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
  return switch (ext) { 'jpg' || 'jpeg' => 'jpg', 'png' => 'png', 'pdf' => 'pdf', _ => null };
}

String documentContentType(String ext) => switch (ext) { 'png' => 'image/png', 'pdf' => 'application/pdf', _ => 'image/jpeg' };

/// What is wrong with a chosen file, before uploading it.
String? documentFileProblem(String fileName, int bytes) {
  if (documentExtension(fileName) == null) return 'Upload a JPG, PNG or PDF.';
  if (bytes <= 0) return 'That file is empty. Choose another.';
  if (bytes > documentMaxBytes) return 'Choose a file under 10 MB.';
  return null;
}

const _monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Dec 5, 2026": a calendar date as people read it.
String shortDate(DateTime d) =>
    '${_monthNames[d.month - 1]} ${d.day}, ${d.year}';

String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
