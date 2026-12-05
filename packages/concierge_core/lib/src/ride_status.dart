/// Where a ride stands. The ids are the database's (`ride_status` enum); the database decides every move.
enum RideStatus {
  searching('searching', 'Finding your chauffeur'),
  offered('offered', 'Offer sent to a chauffeur'),
  accepted('accepted', 'Confirmed'),
  enRoute('en_route', 'Chauffeur on the way'),
  arrived('arrived', 'Chauffeur has arrived'),
  inProgress('in_progress', 'On your journey'),
  completed('completed', 'Completed'),
  cancelled('cancelled', 'Cancelled'),
  noDriver('no_driver', 'No chauffeur available');

  const RideStatus(this.db, this.label);
  final String db;
  final String label;

  static RideStatus? fromDb(String? v) {
    for (final s in RideStatus.values) {
      if (s.db == v) return s;
    }
    return null;
  }

  bool get isOpen => !isFinal;
  bool get isFinal => this == completed || this == cancelled || this == noDriver;

  /// A chauffeur and car are on it.
  bool get isAssigned => this == accepted || this == enRoute || this == arrived || this == inProgress;

  /// The customer may ask to cancel (the database decides the fee). Once the journey has started, it is ended
  /// by the chauffeur instead.
  bool get customerCanCancel => isOpen && this != inProgress;

  /// The chauffeur's next step from here, and the words on the button. `null`: nothing to do.
  ({RideStatus to, String action})? get chauffeurNext => switch (this) {
        accepted => (to: enRoute, action: 'Start driving to the pickup'),
        enRoute => (to: arrived, action: 'I have arrived'),
        arrived => (to: inProgress, action: 'Start the journey'),
        inProgress => (to: completed, action: 'Complete the journey'),
        _ => null,
      };
}
