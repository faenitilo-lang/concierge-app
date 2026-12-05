import 'dart:io';

import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

Map<String, Object?> offerRow({String category = 'photo_video', bool active = true, bool hidden = false,
        List<String> missing = const []}) =>
    {
      'id': 'o1',
      'category': category,
      'category_label': 'Photo and video',
      'title': 'Arrival portraits',
      'description': 'Twenty edited photos.',
      'price_minor': 30000,
      'duration_minutes': 90,
      'min_notice_hours': 24,
      'place': 'dropoff',
      'active': active,
      'hidden_by_desk': hidden,
      'hidden_note': hidden ? 'Add photos of your work first.' : null,
      'missing': missing,
    };

Map<String, Object?> optionRow({int tax = 3900, int? total}) => {
      'id': 'o1',
      'category': 'photo_video',
      'title': 'Arrival portraits',
      'description': '',
      'provider_name': 'Pike Studio',
      'place': 'dropoff',
      'starts_at': '2026-12-08T00:40:00Z',
      'ends_at': '2026-12-08T02:10:00Z',
      'duration_minutes': 90,
      'price_minor': 30000,
      'tax_minor': tax,
      'total_minor': total ?? 30000 + tax,
    };

Map<String, Object?> addonRow({String status = 'requested', String? cancelledBy, String? cancelReason,
        String? declineReason, int? total}) =>
    {
      'id': 'a1',
      'ride_id': 'r1',
      'offer_id': 'o1',
      'category': 'photo_video',
      'title': 'Arrival portraits',
      'provider_name': 'Pike Studio',
      'place': 'dropoff',
      'address': {'label': 'Pearson T3', 'address': '6301 Silver Dart Dr'},
      'starts_at': '2026-12-08T00:40:00Z',
      'ends_at': '2026-12-08T02:10:00Z',
      'price_minor': 30000,
      'tax_minor': 3900,
      'total_minor': total ?? 33900,
      'note': 'Two of us.',
      'status': status,
      'respond_by': '2026-12-06T20:00:00Z',
      'decline_reason': declineReason,
      'cancelled_by': cancelledBy,
      'cancel_reason': cancelReason,
      'can_cancel': true,
      'cancel_message': 'Cancelling is free.',
    };

void main() {
  test('words for durations, notice and times', () {
    expect(durationText(45), '45 min');
    expect(durationText(60), '1 h');
    expect(durationText(90), '1 h 30 min');
    expect(noticeText(12), '12 hours\' notice');
    expect(noticeText(24), '1 day\'s notice');
    expect(noticeText(48), '2 days\' notice');
    expect(windowText(DateTime.utc(2026, 12, 8, 0, 40), DateTime.utc(2026, 12, 8, 2, 10)),
        'Mon, Dec 7 · 7:40 PM to 9:10 PM ET');
    expect(windowText(DateTime.utc(2026, 12, 8, 4, 0), DateTime.utc(2026, 12, 8, 6, 0)),
        'Mon, Dec 7 · 11:00 PM to Tue, Dec 8 · 1:00 AM ET');
  });

  group('offers', () {
    test('read, with a summary and where each stands', () {
      final o = ServiceOffer.fromJson(offerRow())!;
      expect(o.category, ServiceCategory.photoVideo);
      expect(o.summary, 'CA\$300.00 + tax · 1 h 30 min · At the drop-off · 1 day\'s notice');
      expect(o.live, isTrue);
      expect(o.standing, 'Shown to customers.');
      expect(ServiceOffer.fromJson(offerRow(active: false))!.standing, 'Switched off: customers do not see it.');
      expect(ServiceOffer.fromJson(offerRow(hidden: true))!.standing, 'Hidden by the desk: Add photos of your work first.');
      final chef = ServiceOffer.fromJson(offerRow(category: 'chef', missing: ['Food handler certificate']))!;
      expect(chef.live, isFalse);
      expect(chef.standing, 'Not shown yet: Food handler certificate needed.');
    });

    test('a row that cannot be trusted is dropped', () {
      expect(ServiceOffer.fromJson(offerRow(category: 'tattoo')), isNull);
      expect(ServiceOffer.fromJson({...offerRow(), 'place': 'car'}), isNull);
      expect(ServiceOffer.fromJson({...offerRow(), 'price_minor': -1}), isNull);
      expect(ServiceOffer.fromJson({...offerRow(), 'duration_minutes': 0}), isNull);
    });

    test('an option on a ride: dropped if the tax does not add up', () {
      final o = AddonOption.fromJson(optionRow())!;
      expect(o.priceText, 'CA\$339.00 (CA\$300.00 + CA\$39.00 tax)');
      expect(AddonOption.fromJson(optionRow(total: 33901)), isNull);
      expect(AddonOption.fromJson({...optionRow(), 'ends_at': '2026-12-08T00:40:00Z'}), isNull);
      expect(AddonOption.fromJson({...optionRow(), 'provider_name': null}), isNull);
    });
  });

  group('add-ons', () {
    test('read, and what happened in words', () {
      final a = RideAddon.fromJson(addonRow())!;
      expect(a.where, 'Pearson T3 · 6301 Silver Dart Dr');
      expect(a.when, 'Mon, Dec 7 · 7:40 PM to 9:10 PM ET');
      expect(a.statusText, 'Waiting for the partner');
      expect(a.partnerStatusText, 'New request · answer by Sun, Dec 6 · 3:00 PM ET');
      expect(a.canCancel, isTrue);
      expect(RideAddon.fromJson(addonRow(status: 'declined', declineReason: 'Booked.'))!.statusText, 'Declined: Booked.');
      expect(RideAddon.fromJson(addonRow(status: 'declined'))!.statusText, 'Declined');
      expect(
          RideAddon.fromJson(addonRow(status: 'cancelled', cancelledBy: 'provider', cancelReason: 'Camera broke.'))!
              .statusText,
          'Cancelled by the partner: Camera broke.');
      expect(
          RideAddon.fromJson(addonRow(status: 'cancelled', cancelledBy: 'system', cancelReason: 'The ride was cancelled.'))!
              .statusText,
          'Cancelled: The ride was cancelled.');
      expect(RideAddon.fromJson(addonRow(status: 'cancelled', cancelledBy: 'customer'))!.partnerStatusText,
          'Cancelled by the customer');
      expect(RideAddon.fromJson(addonRow(status: 'expired'))!.statusText, 'No answer in time');
    });

    test('a row that cannot be trusted is dropped', () {
      expect(RideAddon.fromJson(addonRow(total: 1)), isNull);
      expect(RideAddon.fromJson(addonRow(status: 'lost')), isNull);
      expect(RideAddon.fromJson({...addonRow(), 'respond_by': null}), isNull);
    });

    test('a ride\'s add-ons and the partner\'s desk keep only the rows they can trust', () {
      final r = RideAddons.fromJson({
        'can_add': true,
        'offers': [optionRow(), optionRow(total: 1)],
        'addons': [addonRow(), addonRow(total: 1)],
      })!;
      expect(r.options.length, 1);
      expect(r.addons.length, 1);
      expect(RideAddons.fromJson({'offers': []}), isNull);
      final d = ServiceDesk.fromJson({
        'approved': true,
        'missing': ['Police background check'],
        'offers': [offerRow(), offerRow(category: 'x')],
        'requests': [addonRow(), addonRow(status: 'accepted'), addonRow(status: 'expired')],
      })!;
      expect(d.offers.length, 1);
      expect(d.missing, ['Police background check']);
      expect([d.waiting.length, d.booked.length, d.past.length], [1, 1, 1]);
    });
  });

  group('the offer form', () {
    OfferDraft good() => OfferDraft(category: ServiceCategory.beauty, title: 'Makeup', price: '150',
        durationMinutes: 90, minNoticeHours: 24, place: AddonPlace.pickup);
    test('checks in the database\'s words', () {
      expect(offerProblem(OfferDraft()), 'Choose what kind of service this is.');
      expect(offerProblem(good()..title = ' ab '), 'Give the offer a title (3 to 80 characters).');
      expect(offerProblem(good()..description = 'x' * 501), 'Keep the description to 500 characters.');
      expect(offerProblem(good()..price = '9.99'), 'Set a price between \$10 and \$10,000.');
      expect(offerProblem(good()..price = '10000.01'), 'Set a price between \$10 and \$10,000.');
      expect(offerProblem(good()..price = 'ten'), 'Set a price between \$10 and \$10,000.');
      expect(offerProblem(good()..durationMinutes = 50),
          'Set how long it takes: 15 minutes to 12 hours, in steps of 15 minutes.');
      expect(offerProblem(good()..durationMinutes = 735),
          'Set how long it takes: 15 minutes to 12 hours, in steps of 15 minutes.');
      expect(offerProblem(good()..minNoticeHours = 1), 'Set the notice you need: 2 hours to 7 days.');
      expect(offerProblem(good()..minNoticeHours = 169), 'Set the notice you need: 2 hours to 7 days.');
      expect(offerProblem(good()..place = null), 'Choose where it happens: at the pickup or at the drop-off.');
      expect(offerProblem(good()..price = '10'), isNull);
      expect(offerProblem(good()..price = '10,000'), isNull);
      expect(addonNoteProblem('x' * 301), 'Keep the note to 300 characters.');
      expect(addonNoteProblem(' ${'x' * 300} '), isNull);
    });

    test('sends exactly what save_offer accepts; a change keeps the id', () {
      expect(good().toJson(), {
        'category': 'beauty',
        'title': 'Makeup',
        'description': '',
        'price_minor': 15000,
        'duration_minutes': 90,
        'min_notice_hours': 24,
        'place': 'pickup',
        'active': true,
      });
      final again = OfferDraft.of(ServiceOffer.fromJson(offerRow(active: false))!);
      expect(again.price, '300.00');
      expect(again.toJson()['id'], 'o1');
      expect(again.toJson()['active'], false);
    });
  });

  group('agrees with the database', () {
    final sql = File('../../supabase/migrations/20261209100000_addons.sql').readAsStringSync();
    test('categories, places, states and limits', () {
      for (final c in ServiceCategory.values) {
        expect(sql, contains("('${c.db}', '${c.label}'"), reason: c.db);
      }
      expect(sql, contains("place in (${AddonPlace.values.map((p) => "'${p.db}'").join(', ')})"));
      expect(sql, contains("check (status in (${AddonStatus.values.map((s) => "'${s.db}'").join(', ')}))"));
      for (final d in offerDurations) {
        expect(d >= 15 && d <= 720 && d % 15 == 0, isTrue, reason: '$d');
      }
      for (final h in offerNotices) {
        expect(h >= 2 && h <= 168, isTrue, reason: '$h');
      }
      expect(sql, contains('price_minor between 1000 and 1000000'));
      expect(sql, contains('duration_minutes between 15 and 720 and duration_minutes % 15 = 0'));
      expect(sql, contains('min_notice_hours between 2 and 168'));
    });

    test('the same sentences', () {
      for (final s in [
        'Choose what kind of service this is.', 'Give the offer a title (3 to 80 characters).',
        'Keep the description to 500 characters.', r'Set a price between $10 and $10,000.',
        'Set how long it takes: 15 minutes to 12 hours, in steps of 15 minutes.',
        'Set the notice you need: 2 hours to 7 days.', 'Choose where it happens: at the pickup or at the drop-off.',
        'Keep the note to 300 characters.', 'Cancelling is free.',
      ]) {
        expect(sql, contains(s), reason: s);
      }
    });

    test('the form sends only whitelisted fields; the fields read are returned', () {
      final white = RegExp(r"if k not in \('id', 'category', 'title'[^)]*\)").firstMatch(sql)!.group(0)!;
      for (final k in (OfferDraft(id: 'x', category: ServiceCategory.chef, place: AddonPlace.pickup).toJson().keys)) {
        expect(white, contains("'$k'"), reason: k);
      }
      for (final k in [
        'can_add', 'offers', 'addons', 'approved', 'missing', 'requests', 'provider_name', 'provider_email',
        'open_requests', 'starts_at', 'ends_at', 'respond_by', 'decline_reason', 'cancelled_by', 'cancel_reason',
        'can_cancel', 'cancel_message', 'customer_first_name', 'ride_status', 'can_complete', 'customer_name',
        'customer_email', 'hidden_by_desk', 'hidden_note', 'tax_minor', 'total_minor', 'address', 'note',
      ]) {
        expect(sql, contains("'$k'"), reason: k);
      }
    });
  });
}
