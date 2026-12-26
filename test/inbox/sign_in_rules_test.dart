import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/sign_in_rules.dart';

/// Whether a device signs in with a sign-in the account keeps, held to the cases any copy in another language is held to
/// (test/sign_in_vectors.json).
void main() {
  final cases = (jsonDecode(File('test/sign_in_vectors.json').readAsStringSync()) as Map)['cases'] as List;
  for (final c in cases.cast<Map<String, dynamic>>()) {
    test(c['what'] as String, () {
      final use = syncedUse(
        mark: c['mark'] as String,
        at: c['at'] as int,
        now: c['now'] as int,
        phone: c['phone'] as bool,
        on: c['on'] as bool,
        canConnect: c['canConnect'] as bool,
        always: c['always'] as bool,
        passcode: c['passcode'] as bool,
        switchedOff: c['switchedOff'] as bool,
        asked: c['asked'] as bool,
        askedAt: c['askedAt'] as int,
        done: c['done'] as String,
        tried: c['tried'] as String,
        applied: c['applied'] as int,
        failed: FailedSignIn.read(c['failed'] as String),
      );
      expect(use.name, c['use']);
    });
  }

  test('a failure is read back as it was written', () {
    expect(FailedSignIn.read(const FailedSignIn('0011223344556677', 3, 1700000000000).words).words, '0011223344556677:3:1700000000000');
  });
}
