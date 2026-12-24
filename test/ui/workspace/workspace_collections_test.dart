// The checks a workspace collection plugin's file must pass (lib/plugins/pack/pack.dart), while developed and when
// submitted. Asking for one permission or feature too many is refused.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import '../../support/plugin_modules.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';

void main() {
  test('A workspace collection is valid for development and submission', () {
    final bytes = canonicalBytes(collectionModule());
    final file = jsonDecode(utf8.decode(bytes)) as Map;
    final result = parsePack(bytes, appVersion: '0.14.9');
    expect(result.errors.map((i) => '${i.path} ${i.code}'), isEmpty);
    expect(result.pack!.spaces, contains('pins'));
    file['developer'] = 'exampleuser';
    PackParse check() => parsePack(utf8.encode(jsonEncode(file)), appVersion: '0.14.9', submission: true);
    expect(check().errors.map((i) => '${i.path} ${i.code}'), isEmpty);
    file['permissions'] = ['write'];
    expect(check().ok, isFalse);
    file['permissions'] = ['ui.spaces'];
    file['rules']['spaces']['features'].add('read');
    expect(check().ok, isFalse);
    file['rules']['spaces']['features'].removeLast();
    file['rules']['form'] = {};
    expect(check().ok, isFalse);
  });
}
