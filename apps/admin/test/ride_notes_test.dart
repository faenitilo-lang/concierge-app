import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'admin_test.dart' show start;

void main() {
  testWidgets('the desk reads the guest\'s note on each ride that has one', (t) async {
    final api = FakeApi(userId: 'a', role: 'admin')
      ..rides.addAll([fakeRide(id: 'x', note: 'Flight AC 101. Sign: LANE.'), fakeRide(id: 'y')]);
    await start(t, api);
    final x = t.widget<ListTile>(find.byKey(const Key('ride-x')));
    expect((x.subtitle! as Text).data, endsWith('\nGuest\'s note: Flight AC 101. Sign: LANE.'));
    expect(x.isThreeLine, isTrue);
    final y = t.widget<ListTile>(find.byKey(const Key('ride-y')));
    expect((y.subtitle! as Text).data, isNot(contains('note')));
    expect(y.isThreeLine, isFalse);
  });
}
