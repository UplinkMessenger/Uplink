import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import 'package:ghost_messaging/ui/wallet/wallet_history_chart.dart';
import 'package:ghost_messaging/ui/wallet/wallet_timeline.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/rpc.dart';

import '../../support/list_harness.dart';
import '../../support/stardust_relay.dart';

String _holder(int i) => '0x${i.toRadixString(16).padLeft(40, '0')}';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ghost_messaging/sms');
  final end = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  String cached(String wallet, {int period = 3600, bool invalid = false, bool repeated = false}) => jsonEncode({
    'account': 'reader',
    'wallet': wallet,
    'period': period,
    'points': [
      for (var i = 0; i <= 8; i++)
        [
          end - (repeated && i == 8 ? 1 : 8 - i) * (period ~/ 8),
          '${i + 1}',
          i == 0 ? null : '${i * 3}',
          '${i * 2}',
          invalid ? '-1' : '${10 - i}',
          '${(i + 1) * 100}',
        ],
    ],
  });
  String? stored;
  setUp(() {
    stored = null;
    final previous = StardustV2.instance;
    final service = StardustV2.instance = StardustV2(api: StardustRelay().api(const NamedSigner('reader')));
    final post = ChainRpc.post;
    ChainRpc.post = (_, _) async => throw StateError('offline');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => call.method == 'secretRead' ? stored : null);
    addTearDown(() {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      ChainRpc.post = post;
      StardustV2.instance = previous;
      service.dispose();
    });
  });

  testWidgets('restored samples show partial token history only where both readings exist', (t) async {
    final address = _holder(10);
    stored = cached(address);
    final timeline = WalletTimeline()..period = 3600;
    final item = timeline.at(address)!;
    await t.pump();
    expect(item.stale, isTrue);
    expect(item.loading, isFalse);
    final series = item.data!;
    expect(series.end.millisecondsSinceEpoch, end * 1000);
    expect(series.balances(WalletAsset.usdcMonad), isNull);
    expect(series.change(WalletAsset.usdcMonad, 1), isNull);
    expect(series.change(WalletAsset.usdcMonad, 2), BigInt.from(3));
    expect(series.change(WalletAsset.mon, 8), BigInt.one);
    expect(series.change(WalletAsset.usdmMonad, 8), BigInt.two);
    expect(series.change(WalletAsset.stardust, 8), -BigInt.one);
    expect(series.balances(WalletAsset.stardust)!.last, BigInt.two);
    expect(walletDollars(series.usd!.last), r'$9.00');
    expect(walletReadingLabel(series, false, true), startsWith('Cached · '));
    timeline.clear();
    expect(timeline.at(address), same(item));
    expect(item.loading, isTrue);
    expect(walletReadingLabel(series, item.loading, item.stale), startsWith('Updating · '));
    await t.pump();
    expect(item.data, same(series), reason: 'a failed refresh preserves recent history');
  });

  testWidgets('malformed, mismatched or out-of-order samples never populate a chart', (t) async {
    final timeline = WalletTimeline()..period = 3600;
    for (final (id, data) in [
      (11, cached(_holder(10))),
      (12, cached(_holder(12), period: 86400)),
      (13, cached(_holder(13), invalid: true)),
      (14, cached(_holder(14), repeated: true)),
      (15, '{'),
    ]) {
      stored = data;
      final item = timeline.at(_holder(id))!;
      await t.pump();
      expect(item.data, isNull, reason: 'sample set $id');
      expect(item.loading, isFalse);
    }
  });

  testWidgets('a late read cannot display cached data after the account changes', (t) async {
    final pending = Completer<void>();
    ChainRpc.post = (_, _) async {
      await pending.future;
      throw StateError('offline');
    };
    stored = cached(_holder(16));
    final item = WalletTimeline().at(_holder(16), range: 3600);
    await t.pumpWidget(
      HistoryView(
        item,
        builder: (data, loading, stale) => Text(data == null ? 'No data' : walletReadingLabel(data, loading, stale), textDirection: TextDirection.ltr),
      ),
    );
    await t.pump();
    expect(find.textContaining('Updating'), findsOneWidget);
    final replacement = StardustV2.instance = StardustV2(api: StardustRelay().api(const NamedSigner('other')));
    addTearDown(replacement.dispose);
    pending.complete();
    await settle(t);
    expect(find.text('No data'), findsOneWidget);
  });

  testWidgets('only the 16 most recent wallet ranges are kept in memory', (t) async {
    final timeline = WalletTimeline();
    final first = timeline.at(_holder(20));
    final second = timeline.at(_holder(21));
    for (var i = 22; i <= 35; i++) {
      timeline.at(_holder(i));
    }
    expect(timeline.at(_holder(20)), same(first));
    timeline.at(_holder(36));
    expect(timeline.at(_holder(21)), isNot(same(second)));
    await t.pump();
  });

  testWidgets('USD readings can be inspected by mouse, tap or drag and reset to the full change', (t) async {
    final at = DateTime(2026, 12, 1, 17);
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: WalletHistoryChart(points: [for (int i = 1; i <= 9; i++) BigInt.from(i * 100)], seconds: 86400, at: at, loading: false, usd: true),
      ),
      AppState(),
    );
    final chart = find.descendant(of: find.byType(WalletHistoryChart), matching: find.byType(GestureDetector));
    final center = t.getCenter(chart);
    final delta = find.text(r'+$8.00   +800%');
    expect(delta, findsOneWidget);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(center);
    await t.pump();
    expect(find.text(r'05:00   $5.00'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await t.pump();
    expect(delta, findsOneWidget);
    await mouse.removePointer();
    final press = await t.startGesture(center);
    await t.pump(const Duration(milliseconds: 150));
    expect(find.text(r'05:00   $5.00'), findsOneWidget);
    await press.up();
    await t.pump();
    expect(delta, findsOneWidget);
    final drag = await t.startGesture(center);
    await drag.moveBy(const Offset(-32, 0));
    await drag.moveTo(t.getTopLeft(chart).translate(0, 60));
    await t.pump();
    expect(find.text(r'17:00   $1.00'), findsOneWidget);
    await drag.up();
    await t.pump();
    expect(delta, findsOneWidget);
  });

  test('USD and percent changes retain sign and cents for large values', () {
    expect(walletDollars(BigInt.parse('-123456789012345678901')), r'−$1,234,567,890,123,456,789.01');
    expect(walletPercent([BigInt.from(3), BigInt.two]), '−33.33%');
    expect(walletPercent([BigInt.zero, BigInt.one]), '—');
    expect(walletPercent([BigInt.zero, BigInt.zero]), '0%');
  });
}
