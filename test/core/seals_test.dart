import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/sealed_forms.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  test('what 0.16.6 sealed opens, and its keys and signatures come out the same', () async => checkForms(jsonDecode(File('native/core/vectors/seals_v1.json').readAsStringSync()) as Map<String, dynamic>));

  test('what is sealed now opens', () async => checkForms(jsonDecode(jsonEncode(await recordForms())) as Map<String, dynamic>));

  // For a check by hand of the other way about: what this build seals, for an older one to open.
  final out = Platform.environment['SEALED_FORMS_OUT'];
  test('writes them down', skip: out == null ? 'SEALED_FORMS_OUT says where' : null, () async => File(out!).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(await recordForms())));
}
