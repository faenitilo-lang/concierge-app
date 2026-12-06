import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every database function the apps call exists in the migrations, with exactly the argument names sent, and is
/// granted to the signed-in role. A renamed function or argument fails here, not on a phone.
void main() {
  final sql = Directory('../../supabase/migrations')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.sql'))
      .map((f) => f.readAsStringSync())
      .join('\n');
  final api = File('lib/src/supabase_api.dart').readAsStringSync();

  test('every rpc and its arguments', () {
    final calls = RegExp(r"rpc\('(\w+)'(?:,\s*params:\s*\{([^}]*)\})?").allMatches(api).toList();
    expect(calls.length, greaterThan(15));
    for (final c in calls) {
      final name = c.group(1)!;
      final sent = RegExp(r"'(p|p_\w+)'\s*:").allMatches(c.group(2) ?? '').map((m) => m.group(1)!).toSet();
      final def = RegExp('create function public\\.$name\\(([^)]*)\\)').firstMatch(sql);
      expect(def, isNotNull, reason: '$name is not in the migrations');
      final declared = {
        for (final arg in def!.group(1)!.split(',').map((a) => a.trim()).where((a) => a.isNotEmpty)) arg.split(RegExp(r'\s+')).first
      };
      expect(sent, declared, reason: '$name arguments');
      expect(RegExp('grant execute on function[^;]*public\\.$name\\(', dotAll: true).hasMatch(sql), isTrue,
          reason: '$name is not granted');
    }
  });

  test('every edge function called is in supabase/functions', () {
    final names = RegExp(r"functions\.invoke\('([\w-]+)'").allMatches(api).map((m) => m.group(1)!).toSet();
    expect(names, containsAll(['concierge-chat', 'delete-account']));
    for (final n in names) {
      expect(File('../../supabase/functions/$n/index.ts').existsSync(), isTrue, reason: n);
    }
  });

  test('the ride columns read are columns of rides', () {
    final cols = RegExp(r"const _rideColumns =\s*'([^']+)'").firstMatch(api)!.group(1)!.split(',');
    final table = RegExp(r'create table public\.rides \((.*?)\n\);', dotAll: true).firstMatch(sql)!.group(1)!;
    for (final c in cols) {
      expect(RegExp('^\\s+$c ', multiLine: true).hasMatch(table), isTrue, reason: c);
    }
  });
}
