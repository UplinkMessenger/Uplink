import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/work/work.dart';
import 'package:ghost_messaging/work/work_net.dart';

void main() {
  final cases = jsonDecode(File('native/core/vectors/work_reads_v1.json').readAsStringSync()) as Map;

  test('vault names, field order, omitted values and unreadable data', () async {
    expect(Work.vaultKey(''), 'work_accounts_local');
    expect(Work.vaultKey('ABC'), 'work_accounts_abc');
    for (final row in (cases['vault'] as List).cast<List>()) {
      final work = Work(read: () async => row[0] as String, write: (_) async {});
      if (row[1] == null) {
        await expectLater(work.load(), throwsA(isA<WorkError>().having((e) => e.trouble, 'trouble', WorkTrouble.storage)));
        expect(work.loaded, isFalse);
      } else {
        await work.load();
        final kept = work.accounts.map((a) => a.toJson()).toList();
        expect(kept.isEmpty ? '' : jsonEncode(kept), row[1]);
      }
      work.dispose();
    }
  });

  Future<Object?> answer(Future<Object?> Function() ask) async {
    try {
      return await ask();
    } on WorkError catch (e) {
      return e.trouble.name;
    }
  }

  test('the HTTP answer and the number of attempts', () async {
    for (final row in (cases['http'] as List).cast<List>()) {
      var attempts = 0;
      final ask = WorkAsk((method, url, headers, body) async {
        attempts++;
        return (status: row[1] as int, body: row[2] as String, wait: row[3] == null ? null : Duration(milliseconds: row[3] as int));
      }, 'example.invalid', {});
      expect(await answer(() => ask.ask(row[0] as String, '/item')), row[4], reason: row.toString());
      expect(attempts, row[5]);
    }
  });

  test('GraphQL failures take precedence over partial data', () async {
    for (final row in (cases['graph'] as List).cast<List>()) {
      final ask = WorkAsk((method, url, headers, body) async => (status: 200, body: jsonEncode(row[1]), wait: null), 'example.invalid', {});
      expect(await answer(() => ask.graph('/graphql', row[0] as String)), row[2]);
    }
  });
}
