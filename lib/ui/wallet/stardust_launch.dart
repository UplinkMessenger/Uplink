import 'dart:async';
import 'package:flutter/widgets.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';

/// The relay decides admission and maturity. Merely opening the wallet
/// never takes a place or prompts a transaction.
class StardustLaunchCard extends StatefulWidget {
  const StardustLaunchCard({super.key, required this.load});
  final Future<Map<String, dynamic>> Function(bool claim) load;
  @override
  State<StardustLaunchCard> createState() => _StardustLaunchCardState();
}

class _StardustLaunchCardState extends State<StardustLaunchCard> {
  String _status = 'checking';
  bool _pending = false;
  DateTime? _until;

  @override
  void initState() {
    super.initState();
    unawaited(_read(false));
  }

  Future<void> _read(bool claim) async {
    if (_pending || claim && _status != 'eligible') return;
    setState(() => _pending = true);
    try {
      final reply = await widget.load(claim);
      if (!mounted) return;
      if (reply['amount'] != 5000 || reply['days'] != 90 || reply['ok'] != true) {
        throw const FormatException();
      }
      _until = reply['until'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              reply['until'] as int,
              isUtc: true,
            );
      _status = reply['state'] as String;
      if (_status == 'locked' && _until == null) throw const FormatException();
    } catch (_) {
      _status = 'retry';
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final eligible = _status == 'eligible';
    final detail = switch (_status) {
      'checking' => 'Checking…'.t,
      'eligible' =>
        'Free for the first 1,000 eligible accounts. Locked for 90 days. Changing your phone number or wallet puts your claim on hold.'.t,
      'locked' =>
        'Locked until {date}. Keep your verified number and linked wallet.'.tf({
          'date': _until!.toLocal().toString().substring(0, 16),
        }),
      'account' => 'Sign in to your Uplink account to claim.'.t,
      'phone' => 'Verify a phone number in your profile to claim.'.t,
      'wallet' => 'Link your Uplink wallet to claim.'.t,
      'used' => 'An account, number or wallet can claim only once.'.t,
      'full' => 'All 1,000 launch bonuses have been claimed.'.t,
      'review' => 'On hold for recovery review. Your claim is saved.'.t,
      'pending' => 'Waiting for payout to your linked wallet.'.t,
      'paid' => 'Paid to your linked wallet.'.t,
      _ => 'Couldn’t check your claim. Try again.'.t,
    };
    final done = const {'paid', 'full', 'used'}.contains(_status);
    return Semantics(
      liveRegion: true,
      child: PaneSection(
        title: 'Launch bonus'.t,
        children: [
          SettingRow(
            key: const ValueKey('stardust-launch-action'),
            label: eligible ? 'Claim 5,000 Stardust'.t : '5,000 Stardust'.t,
            hint: Text(detail),
            disabled: _pending,
            value: done
                ? null
                : Text(
                    _pending
                        ? 'Checking…'.t
                        : eligible
                        ? 'Claim'.t
                        : 'Refresh'.t,
                  ),
            onPress: done || _pending ? null : () => unawaited(_read(eligible)),
          ),
        ],
      ),
    );
  }
}
