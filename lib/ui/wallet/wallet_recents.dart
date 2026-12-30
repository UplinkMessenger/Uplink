import 'dart:convert';
import '../../sms.dart' show Sms;
import '../../stardust/stardust_v2.dart';
import '../../platform_info.dart';

/// Suggestions only. The ordinary destination validator, final confirmation,
/// live wallet and fee checks still run on every send.
class WalletRecents {
  static const _slot = 'wallet_recent_monad_v1';
  static final _valid = RegExp(r'^0x[0-9a-fA-F]{40}$');
  final String account = StardustV2.instance.api.me;
  final String sender;
  WalletRecents(this.sender);

  bool get active =>
      account == StardustV2.instance.api.me && _valid.hasMatch(sender);
  bool get persistent => !PlatformInfo.isWeb && account.isNotEmpty;
  late Future<List<String>> addresses = _read();

  Future<List<String>> _read() async {
    if (!active || !persistent) return const [];
    try {
      final raw = await Sms.instance.secretRead(_slot);
      if (!active || raw == null || raw.length > 2048) return const [];
      final saved = jsonDecode(raw);
      if (saved['account'] != account || saved['sender'] != sender) {
        return const [];
      }
      return (saved['to'] as List)
          .whereType<String>()
          .where(_valid.hasMatch)
          .take(6)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> remember(String to) async {
    if (!_valid.hasMatch(to) || !active) return;
    final previous = await addresses;
    if (!active) return;
    final next = [
      to,
      ...previous.where((s) => s.toLowerCase() != to.toLowerCase()).take(5),
    ];
    addresses = Future.value(next);
    if (!persistent) return;
    try {
      await Sms.instance.secretKeep(
        _slot,
        jsonEncode({'account': account, 'sender': sender, 'to': next}),
      );
    } catch (_) {
      /* This visit only. */
    }
  }
}
