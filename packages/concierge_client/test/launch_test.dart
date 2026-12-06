import 'dart:io';

import 'package:concierge_client/concierge_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// Keeps what the apps say they keep, the launch docs, the iOS privacy manifests and the Android manifests in step.
String read(String path) => File('../../$path').readAsStringSync();

/// The data types an iOS privacy manifest declares (not its purposes).
Set<String> declared(String app) => {
      for (final m in RegExp(r'<string>NSPrivacyCollectedDataType(\w+)</string>')
          .allMatches(read('apps/$app/ios/Runner/PrivacyInfo.xcprivacy')))
        if (!m[1]!.startsWith('Purpose')) m[1]!,
    };

/// The rows of STORE_LISTINGS.md's Apple table: data type -> (customer, partner).
Map<String, (bool, bool)> appleTable() {
  final doc = read('docs/launch/STORE_LISTINGS.md');
  final table = doc.substring(doc.indexOf('| Apple data type |'));
  return {
    for (final m in RegExp(r'^\| ([A-Za-z ]+) \| (yes|no) \| (yes|no) \|', multiLine: true)
        .allMatches(table.substring(0, table.indexOf('\n\n'))))
      m[1]!.replaceAll(' ', ''): (m[2] == 'yes', m[3] == 'yes'),
  };
}

void main() {
  test('DATA_COLLECTED.md lists exactly what the apps show', () {
    final doc = read('docs/launch/DATA_COLLECTED.md');
    final rows = [
      for (final m in RegExp(r'^\| (.+?) \| (.+?) \|$', multiLine: true).allMatches(doc))
        if (m[1] != 'What' && !m[1]!.startsWith('---')) (m[1]!, m[2]!),
    ];
    expect(rows, dataCollected);
  });

  test('the iOS privacy manifests: no tracking, in the app, and the same as the store table', () {
    final table = appleTable();
    expect(table, hasLength(9));
    for (final (app, partner) in [('customer', false), ('chauffeur', true)]) {
      final plist = read('apps/$app/ios/Runner/PrivacyInfo.xcprivacy');
      expect(plist, contains('<key>NSPrivacyTracking</key>\n\t<false/>'), reason: app);
      expect(plist, isNot(contains('<true/>\n\t\t\t<key>NSPrivacyCollectedDataTypePurposes')), reason: app);
      expect(RegExp('NSPrivacyCollectedDataTypeTracking</key>\\s*<true/>').hasMatch(plist), isFalse, reason: app);
      expect(declared(app), {for (final e in table.entries) if (partner ? e.value.$2 : e.value.$1) e.key}, reason: app);
      final project = read('apps/$app/ios/Runner.xcodeproj/project.pbxproj');
      expect(RegExp(r'/\* PrivacyInfo\.xcprivacy in Resources \*/,').allMatches(project), hasLength(1), reason: app);
      expect(project, contains('path = PrivacyInfo.xcprivacy;'), reason: app);
    }
    // A customer may add a phone number (Your details); the Partner application asks for one.
    expect(declared('customer'), contains('PhoneNumber'));
    expect(declared('customer'), isNot(contains('PhotosorVideos')));
    expect(declared('chauffeur'), containsAll(['PhoneNumber', 'PhotosorVideos']));
  });

  test('release builds can reach the server, and carry the names people see', () {
    for (final (app, name) in [('customer', 'CONCIERGE'), ('chauffeur', 'CONCIERGE Partner')]) {
      final manifest = read('apps/$app/android/app/src/main/AndroidManifest.xml');
      expect(manifest, contains('<uses-permission android:name="android.permission.INTERNET"/>'), reason: app);
      expect(manifest, contains('android:label="$name"'), reason: app);
      expect(read('apps/$app/ios/Runner/Info.plist'),
          matches(RegExp('<key>CFBundleDisplayName</key>\\s*<string>$name</string>')), reason: app);
    }
    expect(read('apps/chauffeur/ios/Runner/Info.plist'), contains('NSPhotoLibraryUsageDescription'));
  });
}
