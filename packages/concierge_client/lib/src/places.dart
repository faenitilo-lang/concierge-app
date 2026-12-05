import 'package:concierge_core/concierge_core.dart';

/// Sample Toronto places to choose from until address search (Google Places) is connected. Each is a real public
/// address with its coordinates; the screen says these are samples.
const samplePlaces = <Place>[
  Place('Toronto Pearson, Terminal 1', '6301 Silver Dart Dr, Mississauga, ON', 43.6777, -79.6248),
  Place('Toronto Pearson, Terminal 3', '6301 Silver Dart Dr, Mississauga, ON (T3)', 43.6813, -79.6127),
  Place('Billy Bishop Airport', '2 Eireann Quay, Toronto, ON', 43.6287, -79.3962),
  Place('Union Station', '65 Front St W, Toronto, ON', 43.6453, -79.3806),
  Place('Yorkville Avenue', '100 Yorkville Ave, Toronto, ON', 43.6708, -79.3935),
  Place('Royal York (Fairmont)', '100 Front St W, Toronto, ON', 43.6455, -79.3817),
  Place('Scotiabank Arena', '40 Bay St, Toronto, ON', 43.6435, -79.3791),
  Place('Rogers Centre', '1 Blue Jays Way, Toronto, ON', 43.6414, -79.3894),
  Place('Distillery District', '55 Mill St, Toronto, ON', 43.6503, -79.3596),
  Place('Royal Ontario Museum', '100 Queens Park, Toronto, ON', 43.6677, -79.3948),
  Place('Bayview Village', '2901 Bayview Ave, North York, ON', 43.7692, -79.3864),
  Place('Square One', '100 City Centre Dr, Mississauga, ON', 43.5931, -79.6424),
  Place('Niagara Falls (Table Rock)', '6650 Niagara Pkwy, Niagara Falls, ON', 43.0790, -79.0786),
];

List<Place> searchPlaces(String q) {
  final t = q.trim().toLowerCase();
  if (t.isEmpty) return samplePlaces;
  return [for (final p in samplePlaces) if (p.label.toLowerCase().contains(t) || p.address.toLowerCase().contains(t)) p];
}
