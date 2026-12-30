import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../../art/app_icon.dart' show Lucide, AppIcon;
import '../../app_state.dart';
import '../../art/stardust_icon.dart';
import '../../stardust/stardust_chain.dart';
import '../../stardust/stardust_here.dart';
import '../../stardust/stardust_v2.dart';
import '../../store_build.dart';
import '../circles/members_drawer.dart' show showMembersDrawer;
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';

/// Portfolio invites a review. No link or claim is submitted by this button.
class StardustBanner extends StatelessWidget {
  const StardustBanner({
    super.key,
    required this.title,
    required this.detail,
    required this.open,
    this.link = false,
  });
  final String title, detail;
  final VoidCallback open;
  final bool link;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = link
        ? t.color('app-accent')
        : t.isDark
        ? const Color(0xffffd978)
        : const Color(0xff9a6500);
    final radius = t.lenOf('1.35rem');
    return Padding(
      padding: EdgeInsets.only(top: t.space(4)),
      child: GlacierPressable(
        semanticLabel: '$title. $detail',
        onPressed: open,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: radius,
          child: Container(
            padding: EdgeInsets.all(t.space(4)),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              color: Color.alphaBlend(
                accent.withValues(alpha: state.pressed ? .16 : .07),
                t.color('app-paper-2'),
              ),
              border: Border.all(color: accent.withValues(alpha: .22)),
            ),
            child: Row(
              children: [
                if (link)
                  AppIcon(Lucide.link, size: 22, color: accent)
                else
                  const StardustIcon(size: 30),
                SizedBox(width: t.space(3)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: pageText(
                          t,
                          t.fontSize('md'),
                          weight: 'semibold',
                        ),
                      ),
                      SizedBox(height: t.space(1)),
                      Text(
                        detail,
                        style: pageText(
                          t,
                          t.fontSize('sm'),
                          color: t.color('app-ink-2'),
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: t.space(2)),
                AppIcon(
                  Lucide.chevronRight,
                  size: 17,
                  color: t.color('app-ink-2'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The relay decides admission and maturity. Merely opening the wallet
/// never takes a place or prompts a transaction.
class StardustLaunchCard extends StatefulWidget {
  const StardustLaunchCard({super.key, required this.load, this.onView});

  /// On Portfolio the entire banner opens the details. Only the explicit
  /// claim action on the details card can send a claim.
  final VoidCallback? onView;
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
      if (!_valid(reply)) {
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
    if (widget.onView case final open?) {
      if (!_invited.contains(_status)) return const SizedBox.shrink();
      return StardustBanner(
        key: const ValueKey('wallet-launch-banner'),
        title: '5,000 Stardust launch bonus'.t,
        detail: eligible ? 'See how to claim. Locked for 90 days.'.t : detail,
        open: open,
      );
    }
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

const _invited = {'eligible', 'phone', 'wallet'};
bool _valid(Map<String, dynamic> reply) =>
    reply['ok'] == true && reply['amount'] == 5000 && reply['days'] == 90;

/// A stale button must never submit for a replacement account or wallet.
Widget launchOffer({VoidCallback? onView}) {
  if (StoreBuild.on || !StardustHere.spends || !StardustChain.mainnet) {
    return const SizedBox.shrink();
  }
  final stardust = StardustV2.instance;
  final owner = stardust.api.me;
  if (owner.isEmpty) return const SizedBox.shrink();
  final wallet = stardust.chain?.wallet;
  return StardustLaunchCard(
    key: ValueKey((owner, wallet, stardust)),
    onView: onView,
    load: (claim) {
      if (stardust != StardustV2.instance ||
          owner != stardust.api.me ||
          wallet != stardust.chain?.wallet) {
        throw StateError('Wallet changed');
      }
      return stardust.launchBonus(claim);
    },
  );
}

/// A single reminder per account on this installation. Count only time
/// in the foreground, outside calls, dialogs and the lock screen.
class StardustLaunchReminder {
  StardustLaunchReminder({
    required this.app,
    required this.ready,
    required this.owner,
    required this.read,
    required this.show,
  }) {
    _timer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_tick()),
    );
  }

  final AppState app;
  final bool Function() ready;
  final String Function() owner;
  final Future<Map<String, dynamic>> Function(bool) read;
  final VoidCallback show;
  late final Timer _timer;
  String _owner = '';
  int _ticks = 0;
  bool _checking = false;

  Future<void> _tick() async {
    if (_checking || !ready()) return;
    final id = owner();
    if (_owner != id) {
      _ticks = 0;
      _owner = id;
    }
    if (id.isEmpty) return;
    final key = 'stardust_launch_seen_$id';
    if (app.choice(key, '') == '1') return dispose();
    if (++_ticks < 12) return;
    _checking = true;
    _ticks = 0;
    try {
      final result = await read(false);
      if (!_timer.isActive || !ready() || owner() != id || !_valid(result)) {
        return;
      }
      final state = result['state'];
      if (_invited.contains(state)) {
        show();
        app.keep(key, '1');
        dispose();
      } else if (const {
        'locked',
        'review',
        'paid',
        'pending',
        'used',
        'full',
      }.contains(state)) {
        dispose();
      }
    } catch (_) {
      // Offline. Leave it unseen and wait another three foreground minutes.
    } finally {
      _checking = false;
    }
  }

  void dispose() => _timer.cancel();
}

Future<void> showLaunchReminder(BuildContext context) => showMembersDrawer(
  context,
  title: '5,000 Stardust launch bonus'.t,
  subtitle: 'Wallet → Stardust → Launch bonus'.t,
  face: const StardustIcon(size: 40),
  list: (_) => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: launchOffer(),
  ),
);
