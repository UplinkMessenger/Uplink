import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:crypto/crypto.dart' show sha256;
import '../../sms.dart' show Sms;
import '../../platform_info.dart';
import '../../stardust/stardust_v2.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../../wallet/chains.dart';
import '../../l10n/words.dart';
import '../../wallet/username_chain.dart';

/// A cached chart is a display aid only. No callers in the approval, balance
/// or fee paths read this cache. Both device storage and the bounded hot
/// cache are scoped to the Uplink identity, network, wallet and period.
typedef _ReadingScope = ({String owner, String holder, int seconds});

class WalletReading extends ChangeNotifier {
  WalletReading._(this._scope);
  final _ReadingScope _scope;
  WalletSeries? data;
  bool loading = false;
  bool stale = false;
  DateTime? requested;
  static final Map<_ReadingScope, WalletReading> _hot = {};
  late final _slot =
      'wallet_chart_v1_${sha256.convert(utf8.encode(jsonEncode([143, _scope.owner, _scope.holder, _scope.seconds])))}';
  bool get _current =>
      identical(_hot[_scope], this) &&
      _scope.owner == StardustV2.instance.api.me;
  bool get _device => _scope.owner.isNotEmpty && !PlatformInfo.isWeb;
  bool _young(DateTime at) {
    final age = DateTime.now().difference(at);
    return age.inMinutes >= -3 && age.inHours < 24;
  }

  Future<void> _restore() async {
    if (!_device) return;
    try {
      final text = await Sms.instance.secretRead(_slot);
      if (!_current || data != null || text == null || text.length > 6000) {
        return;
      }
      final obj = jsonDecode(text) as Map<String, dynamic>;
      if (obj['account'] != _scope.owner ||
          obj['wallet'] != _scope.holder ||
          obj['period'] != _scope.seconds) {
        return;
      }
      final records = obj['points'] as List;
      if (records.length != 9) return;
      final units = RegExp(r'^[0-9]{1,78}$');
      String? number(dynamic s) {
        if (s != null && (s is! String || !units.hasMatch(s))) {
          throw const FormatException();
        }
        return s as String?;
      }

      final rows = <core.PortfolioSample>[];
      for (final row in records) {
        if (row is! List || row.length != 6 || row.first is! int) return;
        final at = row.first as int;
        if (at <= 0 ||
            at > DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300 ||
            rows.isNotEmpty && at <= rows.last.at) {
          return;
        }
        rows.add((
          at: at,
          mon: number(row[1])!,
          usdc: number(row[2]),
          usdm: number(row[3]),
          stardust: number(row[4]),
          cents: number(row[5]),
        ));
      }
      final restored = WalletSeries(rows);
      if (!_young(restored.end)) return;
      final span = restored.rows.last.at - restored.rows.first.at;
      if ((span - _scope.seconds).abs() > _scope.seconds ~/ 4) return;
      data = restored;
      stale = true;
      notifyListeners();
    } catch (_) {
      /* Missing, locked or unreadable. Let the fresh read win. */
    }
  }

  Future<void> _keep(WalletSeries series) async {
    if (!_current || !_device) return;
    try {
      await Sms.instance.secretKeep(
        _slot,
        jsonEncode({
          'account': _scope.owner,
          'wallet': _scope.holder,
          'period': _scope.seconds,
          'points': [
            for (final r in series.rows)
              [r.at, r.mon, r.usdc, r.usdm, r.stardust, r.cents],
          ],
        }),
      );
    } catch (_) {
      /* Cache in memory only if the device store is unavailable. */
    }
  }

  void refresh({bool force = false}) {
    final now = DateTime.now();
    if (!_current) return;
    if (loading ||
        !force &&
            requested != null &&
            now.difference(requested!).inSeconds <
                (stale || data == null ? 25 : 90)) {
      return;
    }
    if (data != null && !_young(data!.end)) data = null;
    if (data != null) stale = true;
    requested = now;
    loading = true;
    if (data == null) unawaited(_restore());
    unawaited(_update());
  }

  Future<void> _update() async {
    try {
      final fresh = WalletSeries(
        await UsernameChain().portfolioHistory(_scope.holder, _scope.seconds),
      );
      if (!_current) return;
      data = fresh;
      stale = false;
      unawaited(_keep(fresh));
    } catch (_) {
      stale = true;
    } finally {
      loading = false;
      notifyListeners();
    }
  }
}

class WalletTimeline {
  int period = 604800;
  int _revision = 0;
  final _refreshed = <int, int>{};
  void clear() => _revision++;
  WalletReading? at(String? address, {int? range}) {
    if (address == null || !RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(address)) {
      return null;
    }
    final seconds = range ?? period;
    final scope = (
      owner: StardustV2.instance.api.me,
      holder: address.toLowerCase(),
      seconds: seconds,
    );
    final hot = WalletReading._hot;
    final item = hot.remove(scope) ?? WalletReading._(scope);
    hot[scope] = item;
    while (hot.length > 16) {
      hot.remove(hot.keys.first);
    }
    item.refresh(force: _revision != 0 && _refreshed[seconds] != _revision);
    _refreshed[seconds] = _revision;
    return item;
  }
}

class HistoryView extends StatelessWidget {
  const HistoryView(this.reading, {super.key, required this.builder});
  final WalletReading? reading;
  final Widget Function(WalletSeries?, bool, bool) builder;
  @override
  Widget build(BuildContext context) {
    final item = reading;
    if (item == null || !item._current) return builder(null, false, false);
    return ListenableBuilder(
      listenable: item,
      builder: (_, _) => item._current
          ? builder(item.data, item.loading, item.stale)
          : builder(null, false, false),
    );
  }
}

String walletReadingLabel(WalletSeries series, bool loading, bool stale) {
  final values = {'time': walletAsOf(series)};
  if (loading) return 'Updating · {time}'.tf(values);
  return stale ? 'Cached · {time}'.tf(values) : 'As of {time}'.tf(values);
}

String walletAsOf(WalletSeries series) {
  final t = series.end;
  return '${t.month}/${t.day}  ${t.hour.toString().padLeft(2, "0")}:${t.minute.toString().padLeft(2, "0")}';
}

class WalletSeries {
  WalletSeries(this.rows);
  final List<core.PortfolioSample> rows;

  // Some token contracts did not exist at the oldest block. A daily
  // movement only needs two consecutive successful readings.
  BigInt? change(WalletAsset asset, int index) {
    String? pick(core.PortfolioSample row) => asset == WalletAsset.stardust
        ? row.stardust
        : asset == WalletAsset.usdcMonad
        ? row.usdc
        : asset == WalletAsset.usdmMonad
        ? row.usdm
        : asset == WalletAsset.mon
        ? row.mon
        : null;
    final a = pick(rows[index - 1]);
    final b = pick(rows[index]);
    return a == null || b == null ? null : BigInt.parse(b) - BigInt.parse(a);
  }

  DateTime time(int index) =>
      DateTime.fromMillisecondsSinceEpoch(rows[index].at * 1000);
  DateTime get end => time(rows.length - 1);
  List<BigInt>? _read(String? Function(core.PortfolioSample) select) {
    final values = <BigInt>[];
    for (final row in rows) {
      final number = select(row);
      if (number == null) return null;
      values.add(BigInt.parse(number));
    }
    return values;
  }

  late final usd = _read((r) => r.cents);
  late final mon = _read((r) => r.mon)!;
  late final usdc = _read((r) => r.usdc);
  late final usdm = _read((r) => r.usdm);
  late final stardust = _read((r) => r.stardust);
  List<BigInt>? balances(WalletAsset a) => a == WalletAsset.mon
      ? mon
      : a == WalletAsset.usdcMonad
      ? usdc
      : a == WalletAsset.usdmMonad
      ? usdm
      : a == WalletAsset.stardust
      ? stardust
      : null;
}

String walletDollars(BigInt cents) {
  final n = cents.abs();
  final whole = core.moneyGrouped(
    value: (n ~/ BigInt.from(100)).toString(),
    places: 0,
    most: 0,
  );
  final frac = (n % BigInt.from(100)).toString().padLeft(2, '0');
  return '${cents.isNegative ? "−" : ""}\$$whole.$frac';
}

String walletPercent(List<BigInt> series) {
  final start = series.first;
  if (start == BigInt.zero) return series.last == start ? '0%' : '—';
  final delta = series.last - start;
  final percent = delta.abs() * BigInt.from(10000) ~/ start;
  return '${delta.isNegative
      ? "−"
      : delta == BigInt.zero
      ? ""
      : "+"}${coinsAbout(percent, places: 2, most: 2)}%';
}
