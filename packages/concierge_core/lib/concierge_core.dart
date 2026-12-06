/// Shared rules for the CONCIERGE apps. The server (Supabase) decides prices,
/// permissions and state changes; this package only describes them the same way
/// in every app, and checks a booking before it is sent.
library;

export 'src/money.dart';
export 'src/category.dart';
export 'src/ride_status.dart';
export 'src/quote.dart';
export 'src/toronto_time.dart';
export 'src/booking_check.dart';
export 'src/rides.dart';
export 'src/partners.dart';
export 'src/journeys.dart';
export 'src/wallet.dart';
export 'src/addons.dart';
export 'src/travel.dart';
export 'src/chat.dart';
export 'src/health.dart';
export 'src/ratings.dart';
export 'src/lost.dart';
export 'src/saved_places.dart';
export 'src/notices.dart';
