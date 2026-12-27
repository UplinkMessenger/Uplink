/// Sending souls to a friend from a chat with them, and the card that says so (GMFB-39, "Payments between friends").
/// What is sent, how it is carried and when a card is true are
/// lib/souls/souls_send.dart; here are the page souls are sent from and the card as it is drawn.
///
/// The words everywhere are souls and nothing else: they are the app's points, a thank-you, and are never said as
/// anything that could be bought, sold or owed.
library;

import 'dart:async';
import 'package:uplink_core/uplink_core.dart' as core;
import '../../wallet/money_host.dart';
import 'dart:math' as math;

import 'package:flutter/services.dart' show FilteringTextInputFormatter, HapticFeedback, TextCapitalization, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../me/me.dart';
import '../../souls/souls_send.dart';
import '../../stardust/stardust_v2.dart';
import '../common/common.dart';
import '../wallet/engraved.dart';
import '../motion/motion.dart';
import 'souls.dart' show SoulFlame, soulsCount;
import '../../l10n/words.dart';

/// The light of stardust on its way, and round a card of it as it settles: its jewel's own.
const stardustLight = Color(0xFFFFBD65);

/// The page souls are sent from: how many, a few words to go with them if wanted, and Send, which asks once more
/// before anything goes. [to] is the friend's Uplink id and [name] what they are called here; [write] sends the card's
/// words into the conversation (true where they went). Closes once the souls are sent.
///
/// [transfer] allows the widget harness to supply its own response.
class SendSoulsScreen extends StatefulWidget {
  const SendSoulsScreen({super.key, required this.to, required this.name, required this.write, this.transfer, this.onChain, this.wallet});
  final String to;
  final String name;
  final Future<bool> Function(String words) write;
  final Future<({String words, bool finalised})> Function(core.GiftReview shown, String note)? transfer;
  final bool Function()? onChain;

  /// The friend's wallet as they signed it (Buddies.walletOf), or null where their app hasn't said one.
  final String? Function()? wallet;

  @override
  State<SendSoulsScreen> createState() => _SendSoulsScreenState();
}

class _SendSoulsScreenState extends State<SendSoulsScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  bool _sending = false;

  /// Why the last try didn't go, under Send until something is changed.
  String? _problem;

  @override
  void initState() {
    super.initState();
    _amount.addListener(_changed);
    _note.addListener(_changed);
    Me.instance.addListener(_changed);
  }

  @override
  void didUpdateWidget(SendSoulsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.to == widget.to) return;
    _problem = null;
    _amount.clear();
    _note.clear();
  }

  // A provider can finish while this pane is showing another friend.
  // Only the original destination should receive the result or error.
  bool _stillSendingTo(String recipient) {
    if (recipient == widget.to) return true;
    setState(() => _sending = false);
    return false;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    Me.instance.removeListener(_changed);
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  int get _have => Me.instance.souls;
  int? get _n => core.screenGiftAmount(_amount.text);

  /// Why Send can't be pressed yet, in words under it; null where it can.
  String? get _why => switch (core.giftProblem(_have, _n ?? 0)) {
    core.GiftProblem.noneHeld => 'You have no stardust to send yet.',
    core.GiftProblem.noAmount => 'Say how much stardust to send.',
    core.GiftProblem.tooMany => 'Up to $soulsAtOnce stardust at a time.',
    core.GiftProblem.tooMuch => 'You have ${soulsWords(_have)}.',
    null => null,
  };

  core.GiftReview _review(int count) {
    final service = widget.transfer == null ? StardustV2.instance : null;
    return (
      from: service?.api.me ?? '',
      to: widget.to,
      count: count,
      wallet: widget.wallet?.call(),
      chain: service?.on ?? widget.onChain?.call() ?? false,
      own: service?.wallet.own?.address,
    );
  }

  void _ask() {
    final n = _n;
    if (n == null || _sending) return;
    // Asked once more, with the number and the name: souls sent are the friend's from then on.
    // On the chain it goes to a wallet: one the friend's own app signed as theirs, or else the relay's word alone, which is
    // said (the contracts' audit, L7).
    final shown = _review(n);
    final consent = core.giftConsent(have: _have, current: shown);
    if (consent == core.GiftConsent.blocked) return;
    final unsure = consent == core.GiftConsent.warn;
    final ask = 'Send ${soulsWords(n)} to ${widget.name}? They can\'t be taken back.';
    final note = '{name}\'s app hasn\'t confirmed which wallet is theirs yet, so Uplink has only the relay\'s word for where this goes.'.tf({'name': widget.name});
    showChoices(
      context,
      title: unsure ? '$ask\n\n$note' : ask,
      choices: [
        Choice('Send ${soulsWords(n)}', Lucide.sparkles, () {
          if (!mounted || _sending) return;
          final decision = core.giftConsent(have: _have, current: _review(_n ?? 0), shown: shown);
          if (decision == core.GiftConsent.changed) {
            setState(() => _problem = 'The transfer details changed. Review them and confirm again.'.t);
            return;
          }
          if (decision == core.GiftConsent.approved) unawaited(_send(shown));
        }, mark: const StardustIcon()),
      ],
    );
  }

  /// Seen to go: from Send into its card in the chat under this page.
  void _goesOver(String id) => sendOver(context, from: Places.sending, to: Places.money(id), color: stardustLight, child: const StardustIcon(size: 28));

  Future<void> _send(core.GiftReview shown) async {
    final write = widget.write, transfer = widget.transfer, note = _note.text;
    setState(() {
      _sending = true;
      _problem = null;
    });
    try {
      var finalised = true;
      late final String words;
      if (transfer != null) {
        final reply = await transfer(shown, note);
        words = reply.words;
        finalised = reply.finalised;
      } else {
        final v2 = StardustV2.instance;
        v2.watch();
        await v2.wallet.load();
        if (!mounted || !_stillSendingTo(shown.to)) return;
        final seat = v2.seat;
        await seat.core.shopAccount(shown.from);
        if (!mounted || !_stillSendingTo(shown.to)) return;
        final current = _review(_n ?? 0);
        try {
          words = await seat.money<String>((it, n) => it.giftSend(number: n, shown: shown, current: current, note: note));
        } on MoneyFault catch (e) {
          if (e.no != core.MoneyNo.underway) rethrow;
          words = e.said;
          finalised = false;
        }
      }
      var written = false;
      try {
        written = await write(words);
      } catch (_) {}
      unawaited(HapticFeedback.lightImpact());
      if (!mounted || !_stillSendingTo(shown.to)) return;
      final values = {'name': widget.name, 'n': soulsWords(shown.count)};
      final card = SoulsCard.of(words);
      if (written && card != null) _goesOver(card.id);
      toast(context, switch ((finalised, written)) {
        (true, true) => 'Sent {n} to {name}'.tf(values),
        (true, false) => "{name} got {n}, but the card couldn't be put in the chat. Tell them yourself.".tf(values),
        (false, true) => 'Signed and on its way to {name}.'.tf(values),
        (false, false) => "Signed and on its way to {name}. The card couldn't be put in the chat.".tf(values),
      });
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted || !_stillSendingTo(shown.to)) return;
      setState(() {
        _sending = false;
        _problem = switch (e) {
          SoulsSendError(code: 'unreachable') ||
          StardustSpendError(code: 'unreachable') ||
          MoneyFault(no: core.MoneyNo.stardust, said: 'unreachable') ||
          MoneyFault(no: core.MoneyNo.silent) => "Couldn't reach the relay. Send again: nothing is sent twice.".t,
          SoulsSendError(:final message) || StardustSpendError(:final message) => message,
          MoneyFault(no: core.MoneyNo.changed) => 'The transfer details changed. Review them and confirm again.'.t,
          MoneyFault(no: core.MoneyNo.stardust, :final said) => stardustSpendWords(said),
          _ => "Couldn't confirm the transfer. Check your balance before trying again.".t,
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(height: t.space(5));
    final n = _n;
    final why = _why;
    return GhostPage(
      title: 'Send stardust',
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
                    'You have ${soulsCount(_have)} stardust. Send some to ${widget.name} to say thanks.',
                    key: const ValueKey('send-souls-have'),
                    style: pageText(t, t.fontSize('md'), color: t.color('app-ink-2'), height: 1.4),
                  ),
                ),
              ]),
            ),
            PaneSection(title: 'How many', children: [
              SettingRowBox(
                child: GlacierInput(
                  key: const ValueKey('send-souls-amount'),
                  controller: _amount,
                  placeholder: 'Up to $soulsAtOnce',
                  ariaLabel: 'How much stardust',
                  autoFocus: true,
                  inputMode: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 3,
                  disabled: _sending,
                ),
              ),
            ]),
            gap,
            PaneSection(title: 'A note, if you like', children: [
              SettingRowBox(
                child: GlacierInput(
                  key: const ValueKey('send-souls-note'),
                  controller: _note,
                  placeholder: 'Thanks for the help'.t,
                  ariaLabel: 'A note',
                  autoCapitalize: TextCapitalization.sentences,
                  maxLength: soulsNoteMost,
                  disabled: _sending,
                ),
              ),
            ]),
            gap,
            PaneSection(children: [
              SettingRow(
                key: const ValueKey('send-souls-send'),
                icon: const Leaving(id: Places.sending, child: StardustIcon()),
                label: _sending ? 'Sending…' : (why == null && n != null ? 'Send ${soulsWords(n)} to ${widget.name}' : 'Send'),
                hint: Text(_problem ?? why ?? 'A card in the chat tells ${widget.name}.', key: const ValueKey('send-souls-hint')),
                disabled: why != null || _sending,
                onPress: why == null && !_sending ? _ask : null,
              ),
            ]),
          ]);
        }),
      ),
    );
  }
}

/// What a souls card says, by where it stands: its headline, and the line under it (null for none). [mine]: this
/// account wrote the message. [repeat]: the same receipt is on a message further up, so this one says nothing new.
({String title, String? line}) soulsCardWords(SoulsCard card, SoulsCardState state, {required bool mine, required String name, bool repeat = false}) {
  final n = soulsWords(card.souls);
  if (repeat) return (title: 'Stardust card, repeated', line: 'The same $n as the card above. Nothing more was sent.');
  return switch (state) {
    SoulsCardState.confirmed => (title: mine ? 'You sent $name $n' : '$name sent you $n', line: card.note.isEmpty ? null : card.note),
    SoulsCardState.unknown => (title: mine ? '$n to $name' : '$n from $name', line: 'Not confirmed yet. Checking with the relay.'),
    SoulsCardState.refused => (title: 'Not confirmed', line: mine ? 'This says you sent $n, but the relay has no record of it.' : 'This says $name sent you $n, but the relay has no record of it.'),
  };
}

/// A message that is a souls card ([SoulsCard.of]), drawn as one: the flame, who sent how many to whom, and the note.
/// It says souls were sent only once the relay's receipt agrees ([SoulsReceipts]): from the one who wrote the message
/// ([from], an Uplink id) to the other ([to]). Until then it says it isn't confirmed, and where the relay knows of no
/// such sending it says that.
///
/// [line] draws it as one line of words instead (Dial-Up's transcript). [api] and [receipts] are for a test.
class SoulsSentCard extends StatefulWidget {
  const SoulsSentCard({super.key, required this.card, required this.mine, required this.name, required this.from, required this.to, this.repeat = false, this.maxWidth = 320, this.onLongPress, this.line, this.api, this.receipts});
  final SoulsCard card;
  final bool mine;
  final String name;
  final String from;
  final String to;
  final bool repeat;
  final double maxWidth;
  final VoidCallback? onLongPress;
  final Widget Function(String words)? line;
  final SoulsApi? api;
  final SoulsReceipts? receipts;

  @override
  State<SoulsSentCard> createState() => _SoulsSentCardState();
}

class _SoulsSentCardState extends State<SoulsSentCard> {
  SoulsReceipts get _receipts => widget.receipts ?? SoulsReceipts.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void didUpdateWidget(SoulsSentCard old) {
    super.didUpdateWidget(old);
    if (old.card.id != widget.card.id || old.card.souls != widget.card.souls || old.from != widget.from || old.to != widget.to ||
        old.repeat != widget.repeat || old.receipts != widget.receipts || old.api != widget.api) {
      unawaited(_check());
    }
  }

  /// Asks the relay about this card where that isn't known. One that came and is found true: the count is asked for
  /// again, so the souls page says what the card does.
  Future<void> _check() async {
    if (!mounted || widget.repeat) return;
    final app = AppState.maybeOf(context);
    if (app != null && widget.receipts == null) _receipts.attach(app);
    final was = _receipts.stateOf(widget.card, from: widget.from, to: widget.to);
    if (was != SoulsCardState.unknown) return;
    await _receipts.check(widget.card, from: widget.from, to: widget.to, api: widget.api);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: _receipts,
      builder: (context, _) {
        final state = _receipts.stateOf(widget.card, from: widget.from, to: widget.to);
        final words = soulsCardWords(widget.card, state, mine: widget.mine, name: widget.name, repeat: widget.repeat);
        final draw = widget.line;
        if (draw != null) return draw(words.line == null ? '${words.title}.' : '${words.title}. ${words.line}');
        final real = state == SoulsCardState.confirmed && !widget.repeat;
        // One the relay has no record of, or a second card of the same: words, and nothing that looks like money.
        final plain = state == SoulsCardState.refused || widget.repeat;
        final box = !plain ? EngravedCard(
          key: ValueKey('souls-card-${widget.card.id}'),
          of: widget.card.id,
          id: Places.money(widget.card.id),
          done: real,
          color: stardustLight,
          mark: real ? const SoulFlame(size: 20) : const StardustIcon(size: 20),
          who: widget.mine ? (real ? 'You sent ${widget.name}' : 'To ${widget.name}') : (real ? '${widget.name} sent you' : 'From ${widget.name}'),
          amount: soulsCount(widget.card.souls),
          unit: 'stardust',
          line: words.line,
          maxWidth: widget.maxWidth,
        ) : Container(
          key: ValueKey('souls-card-${widget.card.id}'),
          constraints: BoxConstraints(maxWidth: math.min(widget.maxWidth, t.lenOf('22rem'))),
          padding: EdgeInsets.all(t.space(3)),
          decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-rule'))),
          child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Leaving(id: Places.money(widget.card.id), child: real ? const SoulFlame(size: 20) : const Opacity(opacity: .45, child: StardustIcon(size: 20))),
            ),
            SizedBox(width: t.space(2)),
            Flexible(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(words.title, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color(real ? 'app-ink' : 'app-ink-2'), height: 1.3)),
                if (words.line != null) ...[
                  SizedBox(height: t.space(1)),
                  Text(words.line!, style: pageText(t, t.fontSize('sm'), color: t.color(real ? 'app-ink-2' : 'app-ink-3'), height: 1.4)),
                ],
              ]),
            ),
          ]),
        );
        return Semantics(
          label: words.line == null ? words.title : '${words.title}. ${words.line}',
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: widget.onLongPress,
            onSecondaryTap: widget.onLongPress,
            child: Settled(id: Places.money(widget.card.id), waiting: state == SoulsCardState.unknown && !widget.repeat, done: real, color: stardustLight, radius: t.radius('lg'), child: box),
          ),
        );
      },
    );
  }
}
