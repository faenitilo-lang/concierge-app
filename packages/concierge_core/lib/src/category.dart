/// The car classes. The ids are the database's (`ride_category` enum).
enum Category {
  blackSuv('black_suv', 'Black SUV', 'Our standard. A black full-size luxury SUV with a professional chauffeur.',
      'Cadillac Escalade, Chevrolet Suburban Premier, GMC Yukon Denali or comparable', 6, 6),
  executive('executive', 'Executive', 'Luxury sedans for business and quiet journeys.',
      'Mercedes-Benz S-Class, BMW 7 Series or comparable', 3, 3),
  prestige('prestige', 'Prestige', 'Flagship cars for the moments that matter.',
      'Mercedes-Maybach S-Class, Rolls-Royce Phantom or comparable', 3, 3),
  group('group', 'Group', 'Executive Sprinters and luxury vans for groups.',
      'Mercedes-Benz Sprinter executive, luxury vans or comparable', 12, 12);

  const Category(this.db, this.label, this.line, this.examples, this.seats, this.bags);
  final String db;
  final String label;
  final String line;
  final String examples;
  final int seats;
  final int bags;

  static const standard = Category.blackSuv;

  /// `null` for a value this app does not know (a newer server), so it is never shown as the wrong class.
  static Category? fromDb(String? v) {
    for (final c in Category.values) {
      if (c.db == v) return c;
    }
    return null;
  }
}
