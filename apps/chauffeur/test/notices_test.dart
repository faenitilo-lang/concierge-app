import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/drive_screen.dart';
import 'package:concierge_chauffeur/lost_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chauffeur_test.dart' show start;

void main() {
  testWidgets('the bell is in the Partner app bar; a ride notice opens the ride, a lost one Lost property', (t) async {
    final api = FakeApi(userId: 'd')
      ..partner = const PartnerStatus(role: 'chauffeur')
      ..chauffeur = const ChauffeurMe('d', 'Sam', true, false)
      ..details['ride-9'] = fakeDetail(id: 'ride-9', side: 'chauffeur')
      ..notices = [
        fakeNotice(1, title: 'The guest changed their note', body: 'Sign: LANE', rideId: 'ride-9'),
        fakeNotice(2, kind: NoticeKind.lost, title: 'A guest left something in your car', lostId: 'lost-1',
            rideId: 'ride-9'),
      ];
    await start(t, api);
    expect((t.widget(find.byKey(const Key('notices-unread'))) as Text).data, '2');
    await t.tap(find.byKey(const Key('notices-bell')));
    await t.pumpAndSettle();
    expect(api.calls, contains('readNotices 2'));
    await t.tap(find.byKey(const Key('notice-1')));
    await t.pumpAndSettle();
    expect(find.byType(DriveScreen), findsOneWidget);
    expect(api.calls, contains('rideDetail ride-9'));
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('notice-2')));
    await t.pumpAndSettle();
    expect(find.byType(LostItemsScreen), findsOneWidget);
  });
}
