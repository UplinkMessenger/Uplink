/// Tipping a message with Stardust, and the badge a tipped message wears (GMFB-161; docs/payments/tips-and-pay-to-dm.md). What
/// a tip is and how it is counted is lib/stardust/tips.dart; here are the page it is made from and the badge.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show FilteringTextInputFormatter, HapticFeedback, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../../stardust/pay_to_dm.dart';
import '../../stardust/stardust_bridge_api.dart' show StardustHoldInfo, StardustTipPaid;
import '../../stardust/stardust_here.dart';
import '../../store_build.dart';
import '../../stardust/stardust_v2.dart';
import '../../stardust/tips.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../motion/motion.dart';
import '../people/souls.dart' show SoulFlame, soulsCount;
import '../people/souls_send.dart' show stardustLight;

/// A message's tips under it, beside its reactions: the Stardust sign, what was tipped in all, and how many people
/// where more than one did. Pressed, [onTap] (who tipped what).
class TipBadge extends StatelessWidget {
  const TipBadge({super.key, required this.tally, this.onTap, this.message = ''});
  final TipTally tally;
  final VoidCallback? onTap;

  /// The message it is under, by its key: a tip is seen to come down here from the page it was made on.
  final String message;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (tally.isEmpty) return const SizedBox.shrink();
    final h = t.lenOf('1.9rem');
    final people = tally.people > 1 ? ' · ${tally.people}' : '';
    return Padding(
      padding: EdgeInsets.only(top: t.space(1)),
      child: GlacierPressable(
        key: const ValueKey('tip-badge'),
        onPressed: onTap,
        semanticLabel: tally.people > 1 ? '{n} stardust in tips from {people} people'.tf({'n': '${tally.n}', 'people': '${tally.people}'}) : '{n} stardust in tips'.tf({'n': '${tally.n}'}),
        builder: (context, state) => Settled(
          id: Places.money(message),
          waiting: false,
          done: true,
          color: stardustLight,
          radius: h,
          child: Container(
            height: h,
            padding: EdgeInsets.symmetric(horizontal: t.space(3)),
            decoration: BoxDecoration(
              color: t.color('app-paper-3'),
              borderRadius: BorderRadius.circular(h),
              border: Border.all(color: const Color(0x00000000), width: 1.2),
            ),
            child: Center(
              widthFactor: 1,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Leaving(id: Places.money(message), child: const SoulFlame(size: 14)),
                SizedBox(width: t.space(1) * 1.5),
                Text('${soulsCount(tally.n)}$people', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink-2'))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The page a tip is made from: a few amounts, or another, what reaches [name] after Uplink's share, and Tip. [to] is
/// the message's author's Uplink id; [hashFor] the hash the relay keeps the tip under, from its id
/// (lib/stardust/tips.dart); [said] tells the chat once it is paid (true where it went). Closes once it is tipped.
class TipScreen extends StatefulWidget {
  const TipScreen({super.key, this.message = '', required this.to, required this.name, required this.hashFor, required this.said, this.stardust, this.book});

  /// The message, by its key ([TipBadge.message]).
  final String message;
  final String to, name;
  final String Function(String tip) hashFor;
  final Future<bool> Function(int n, String tip) said;

  /// The app's own unless a test says.
  final StardustV2? stardust;
  final TipBook? book;

  @override
  State<TipScreen> createState() => _TipScreenState();
}

class _TipScreenState extends State<TipScreen> {
  final _other = TextEditingController();
  int? _picked = tipChoices[1];
  bool _sending = false;
  String? _problem;
  StardustHoldInfo? _hold;
  bool _asked = false;

  /// This tip's name at the relay: kept while the amount is the same, so a Tip pressed again after a lost answer asks
  /// for the same tip, which the relay makes once.
  String? _id;
  int? _idFor;

  StardustV2 get _v2 => widget.stardust ?? StardustV2.instance;

  @override
  void initState() {
    super.initState();
    _other.addListener(_changed);
    Me.instance.addListener(_changed);
    _hold = _v2.hold;
    unawaited(_v2.holdInfo().then((h) {
      if (!mounted) return;
      setState(() {
        _hold = h;
        _asked = true;
      });
    }));
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      // Another amount written in stands for the one picked.
      if (_other.text.trim().isNotEmpty) _picked = null;
    });
  }

  @override
  void dispose() {
    Me.instance.removeListener(_changed);
    _other.dispose();
    super.dispose();
  }

  int get _have => Me.instance.souls;
  int? get _n => _picked ?? int.tryParse(_other.text.trim());

  String? get _why {
    final h = _hold;
    if (h == null) return _asked ? 'Tips aren\'t taken on this relay yet.'.t : 'Asking the relay…'.t;
    final n = _n;
    if (_have < 1) return 'You have no stardust to tip yet.'.t;
    if (n == null || n < h.tipMin) return 'Say how much stardust to tip.'.t;
    if (n > h.tipMax) return 'Up to {n} stardust a tip.'.tf({'n': '${h.tipMax}'});
    if (n > _have) return 'You have {n} stardust.'.tf({'n': soulsCount(_have)});
    return null;
  }

  Future<void> _tip() async {
    final n = _n;
    if (_why != null || n == null || _sending) return;
    if (_id == null || _idFor != n) {
      _id = newTipId();
      _idFor = n;
    }
    final id = _id!;
    setState(() {
      _sending = true;
      _problem = null;
    });
    // The sheet may close before the result arrives. Keep the original chat,
    // sender and receipt store together for the whole operation.
    final tip = widget;
    final book = tip.book ?? TipBook.instance;
    final spend = _v2;
    final sender = spend.api.me;
    final hash = tip.hashFor(id);
    try {
      final result = await spend.tip(tip.to, n, id, hash);
      if (!result.done) {
        if (mounted) {
          toast(context, 'Still waiting for confirmation. Check your wallet before paying again.'.t);
          Navigator.of(context).pop();
        }
        return;
      }
      book.madeHere(StardustTipPaid(id: id, from: sender, to: tip.to, n: n, m: hash));
      var written = false;
      try {
        written = await tip.said(n, id);
      } catch (_) {}
      HapticFeedback.lightImpact();
      if (!mounted) return;
      if (written) sendOver(context, from: Places.sending, to: Places.money(tip.message), color: stardustLight, child: const StardustIcon(size: 28));
      toast(context, written ? 'Tipped {n} to {name}'.tf({'n': soulsCount(n), 'name': widget.name}) : '{name} got your tip, but the chat couldn\'t be told. Tell them yourself.'.tf({'name': widget.name}));
      Navigator.of(context).pop();
    } on StardustSpendError catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _problem = e.code == 'unreachable' ? 'Couldn\'t reach the relay. Tip again: nothing is tipped twice.'.t : e.message;
        if (e.code != 'unreachable') _id = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(height: t.space(5));
    final n = _n, why = _why, h = _hold;
    Widget amount(int a) {
      final on = _picked == a;
      final size = t.lenOf('2.4rem');
      return GlacierPressable(
        key: ValueKey('tip-amount-$a'),
        onPressed: _sending
            ? null
            : () {
                _other.clear();
                setState(() => _picked = a);
              },
        semanticLabel: '{n} stardust'.tf({'n': '$a'}),
        builder: (context, state) => Container(
          height: size,
          padding: EdgeInsets.symmetric(horizontal: t.space(4)),
          decoration: BoxDecoration(
            color: on ? t.chosenWash : t.color('app-paper-3'),
            borderRadius: BorderRadius.circular(size),
            border: Border.all(color: on ? t.chosen : const Color(0x00000000), width: 1.2),
          ),
          child: Center(
            widthFactor: 1,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const SoulFlame(size: 14),
              SizedBox(width: t.space(1) * 1.5),
              Text('$a', style: pageText(t, t.fontSize('md'), weight: 'semibold', color: on ? t.chosen : t.color('app-ink'))),
            ]),
          ),
        ),
      );
    }

    return GhostPage(
      title: 'Tip',
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: LayoutBuilder(builder: (context, box) {
          final side = math.max(t.space(4), (box.maxWidth - 640) / 2);
          return ListView(padding: EdgeInsetsDirectional.fromSTEB(side, t.space(2), side, t.space(8) + MediaQuery.paddingOf(context).bottom), children: [
            Padding(
              padding: EdgeInsets.symmetric(vertical: t.space(3)),
              child: Row(children: [
                const SoulFlame(size: 22),
                SizedBox(width: t.space(2)),
                Expanded(
                  child: Text(
                    'You have {n} stardust. Tip {name} for this message.'.tf({'n': soulsCount(_have), 'name': widget.name}),
                    key: const ValueKey('tip-have'),
                    style: pageText(t, t.fontSize('md'), color: t.color('app-ink-2'), height: 1.4),
                  ),
                ),
              ]),
            ),
            PaneSection(title: 'How much', children: [
              SettingRowBox(
                child: Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [for (final a in tipChoices) amount(a)]),
              ),
              SettingRowBox(
                child: GlacierInput(
                  key: const ValueKey('tip-other'),
                  controller: _other,
                  placeholder: 'Another amount'.t,
                  ariaLabel: 'Another amount',
                  inputMode: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 4,
                  disabled: _sending,
                ),
              ),
            ]),
            gap,
            PaneSection(children: [
              bonedWhile(h == null && !_asked, label: 'Asking the relay…', SettingRow(
                key: const ValueKey('tip-send'),
                icon: const Leaving(id: Places.sending, child: StardustIcon()),
                label: _sending ? 'Tipping…'.t : (why == null && n != null ? 'Tip {n} to {name}'.tf({'n': soulsCount(n), 'name': widget.name}) : 'Tip'.t),
                hint: Text(
                  _problem ?? why ?? '{name} gets {got}; Uplink keeps {fee}%.'.tf({'name': widget.name, 'got': soulsCount(h!.afterFee(n!)), 'fee': _percent(h.feeBps)}),
                  key: const ValueKey('tip-hint'),
                ),
                disabled: why != null || _sending,
                onPress: why == null && !_sending ? () => unawaited(_tip()) : null,
              )),
            ]),
          ]);
        }),
      ),
    );
  }
}

/// [bps] hundredths of a percent as a person reads a percentage: "5", "2.5".
String _percent(int bps) => bps % 100 == 0 ? '${bps ~/ 100}' : (bps / 100).toStringAsFixed(bps % 10 == 0 ? 1 : 2);

/// Who tipped a message what: a sheet of names and amounts, the most first. [nameOf] says a tipper's name.
Future<void> showTippers(
  BuildContext context, {
  required List<TipSaid> said,
  required String author,
  required String Function(String id) hashOf,
  required String Function(String id) nameOf,
  bool Function(String, String)? same,
}) {
  final by = <String, int>{};
  final book = TipBook.instance;
  for (final claim in said) {
    // A receipt can be real but belong to another conversation. Apply the same
    // author, sender and message checks as the badge before showing its value.
    final p = book.paid(claim.id);
    if (p == null || book.tally([claim], author: author, hashOf: hashOf, same: same).isEmpty) continue;
    by[p.from] = (by[p.from] ?? 0) + p.n;
  }
  final rows = by.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  return showChoices(context, title: 'Tips'.t, choices: [
    for (final r in rows) Choice('{name} · {n} stardust'.tf({'name': nameOf(r.key), 'n': soulsCount(r.value)}), Lucide.sparkles, () {}, mark: const StardustIcon()),
  ]);
}

/// The prices someone may ask of someone new (Settings › Privacy › Pay to DM me); the relay takes 5 to 1,000.
const payToDmChoices = [0, 5, 25, 100, 250];

/// Whether Pay to DM me is offered on this device: not on an iPhone, nor in a store build.
bool get payToDmHere => StardustHere.spends && !StoreBuild.on;

/// What Settings' list says of Pay to DM me.
String payToDmSummary() {
  final n = PayToDm.instance.price;
  return n <= 0 ? 'Off'.t : '{n} stardust'.tf({'n': '$n'});
}

/// Settings › Privacy › Pay to DM me (GMFB-161): a price someone new pays for their request to reach Messages, back
/// to them if it is answered, kept (less Uplink's 5%) if they are blocked, back by itself after 7 days.
class PayToDmPane extends StatefulWidget {
  const PayToDmPane({super.key, this.pay});

  /// For a test or a picture; the app's own otherwise.
  final PayToDm? pay;

  @override
  State<PayToDmPane> createState() => _PayToDmPaneState();
}

class _PayToDmPaneState extends State<PayToDmPane> {
  PayToDm get _pay => widget.pay ?? PayToDm.instance;
  bool _saving = false, _reading = false;

  @override
  void initState() {
    super.initState();
    if (!_pay.priceRead) {
      _reading = true;
      unawaited(_pay.readPrice().whenComplete(() {
        if (mounted) setState(() => _reading = false);
      }));
    }
  }

  Future<void> _set(int n) async {
    setState(() => _saving = true);
    try {
      await _pay.setPrice(n);
    } catch (e) {
      if (mounted) toast(context, n <= 0 ? 'Couldn\'t turn it off. Try again.'.t : 'Couldn\'t set the price. Try again.'.t, tone: GlacierToastTone.danger);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _pay,
        builder: (context, _) {
          final price = _pay.price;
          final shown = payToDmChoices.contains(price) ? price : payToDmChoices.reduce((a, b) => (a - price).abs() <= (b - price).abs() ? a : b);
          return PaneSection(
            footer: const Tr('Friend requests from someone new come as before. One who pays your price lands at the top of Messages instead. Answer it and the stardust goes back to them; block them and you keep it, less Uplink\'s 5%. Unanswered, it goes back after 7 days.'),
            children: [
              SettingRow(
                key: const ValueKey('pay-to-dm'),
                icon: const StardustIcon(),
                label: 'Pay to DM me',
                hint: const Tr('What someone who isn\'t your friend pays for their request to reach Messages.'),
                layout: SettingRowLayout.stacked,
                disabled: _saving || !_pay.priceRead,
                control: bonedWhile(_reading && !_pay.priceRead, label: 'Loading…', GlacierSegmentedControl(
                  key: const ValueKey('pay-to-dm-price'),
                  fullWidth: true,
                  value: '$shown',
                  onValueChange: (v) => unawaited(_set(int.tryParse(v) ?? 0)),
                  ariaLabel: 'Pay to DM me',
                  options: [
                    for (final n in payToDmChoices) GlacierSegmentedOption(value: '$n', label: n == 0 ? const Tr('Off') : Text('$n')),
                  ],
                )),
              ),
            ],
          );
        },
      );
}
