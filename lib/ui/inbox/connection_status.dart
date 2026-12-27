/// How each network's connection stands, as Settings › Connections shows it (lib/inbox/connection_check.dart): all of them
/// together over the list, a dot and a word at the end of the row of one that isn't well, and on its own page what that
/// means and when its service last answered. Either can be asked for afresh.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../inbox/account_helper.dart' show AccountHelper;
import '../../inbox/connection_check.dart';
import '../../inbox/inbox_network.dart';
import '../../inbox/workspaces.dart' show workspacesOf;
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';

/// A state in a word or two.
String linkWords(LinkState s) => switch (s) {
      LinkState.none => '',
      LinkState.connecting => 'Connecting…'.t,
      LinkState.up => 'Connected'.t,
      LinkState.silent => 'Not answering'.t,
      LinkState.lost => 'Reconnecting…'.t,
      LinkState.down => 'Not connected'.t,
      LinkState.offline => 'Offline'.t,
      LinkState.held => 'Paused'.t,
    };

Color _colour(Tokens t, LinkState s) => switch (s) {
      LinkState.up => t.online,
      LinkState.connecting || LinkState.lost || LinkState.silent => t.warn,
      LinkState.down || LinkState.held => t.danger,
      LinkState.none || LinkState.offline => t.color('app-ink-4'),
    };

/// What a state means, in a sentence: for [n]'s own page.
String linkDetail(InboxNetwork n) {
  final checks = ConnectionCheck.instance;
  final a = checks.answerOf(n);
  final out = a?.out ?? const <String>[];
  switch (checks.stateOf(n)) {
    case LinkState.none:
      return '';
    case LinkState.up:
      // Signed in, but not for long: Signal lets go of the devices linked to a phone nobody uses.
      if (a?.phoneIdle ?? false) return '{name} hasn\'t been opened on your phone for a long time. Open it there soon, or it may sign this device out.'.tf({'name': n.name});
      if (out.isNotEmpty) {
        final all = workspacesOf(n)?.everyWorkspace ?? const [];
        return 'Not connected: {names}'.tf({'names': [for (final id in out) all.where((w) => w.id == id).firstOrNull?.name ?? id].join(', ')});
      }
      final heard = a?.heard;
      return heard == null ? '' : _ago(heard, 'Answered just now'.t, (m) => 'Answered {n} min ago'.tf({'n': m}), (h) => 'Answered {n} h ago'.tf({'n': h}));
    case LinkState.connecting:
      return 'Uplink is connecting to {name}.'.tf({'name': n.name});
    case LinkState.lost:
      return 'The connection dropped a moment ago. Uplink is connecting again.'.t;
    case LinkState.silent:
      return '{name} isn\'t answering right now. Uplink will keep trying.'.tf({'name': n.name});
    case LinkState.down:
      return 'Uplink can\'t reach {name} at the moment. It will keep trying, and you stay signed in.'.tf({'name': n.name});
    case LinkState.offline:
      return 'This device isn\'t on a network. Uplink will connect again once it is.'.t;
    case LinkState.held:
      return a?.held ?? '';
  }
}

String _ago(DateTime at, String now, String Function(int) minutes, String Function(int) hours) {
  final age = core.loginAgo(at.millisecondsSinceEpoch, DateTime.now().millisecondsSinceEpoch);
  if (age.count == 0) return now;
  return age.hours ? hours(age.count) : minutes(age.count);
}

core.LoginNetwork loginNetwork(InboxNetwork n) => (
  official: n.official, soon: n.soon, enabled: n.enabled, state: n.state.name,
  canPing: n.canPing, wanting: n.wanting, fetching: n.fetching != null,
  finish: n is AccountHelper && n.waitsForPasscode, troubled: n.troubled, error: n.error != null,
);

// Repainting rows or advancing a download does not change the actions on a card.
final _cards = Expando<({core.LoginNetwork input, core.LoginCard card})>();
core.LoginCard loginCard(InboxNetwork n) {
  final input = loginNetwork(n);
  final last = _cards[n];
  if (last != null && last.input == input) return last.card;
  final card = core.loginCard(input);
  _cards[n] = (input: input, card: card);
  return card;
}

bool linkSignedOut(InboxNetwork n) => loginCard(n).signedOut;

class _Dot extends StatelessWidget {
  const _Dot(this.colour, {super.key}) : size = 8;
  _Dot.of(BuildContext context, LinkState s, {this.size = 8}) : colour = _colour(context.tokens, s), super(key: ValueKey('link-${s.name}'));
  final Color colour;
  final double size;

  @override
  Widget build(BuildContext context) => Container(width: size, height: size, decoration: BoxDecoration(color: colour, shape: BoxShape.circle));
}

/// [network]'s state at the end of its row: a dot and its words, following it as it changes. Nothing for one that was
/// never signed in to, or can't say.
class LinkMark extends StatelessWidget {
  const LinkMark(this.network, {super.key, this.wellToo = true});
  final InboxNetwork network;

  /// Whether a connected one says so; else only what isn't well does.
  final bool wellToo;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ConnectionCheck.instance,
        builder: (context, _) {
          final s = ConnectionCheck.instance.stateOf(network), out = linkSignedOut(network);
          if ((s == LinkState.none || s == LinkState.up && !wellToo) && !out) return const SizedBox.shrink();
          return Row(mainAxisSize: MainAxisSize.min, children: [
            out ? _Dot(context.tokens.danger, key: const ValueKey('link-out')) : _Dot.of(context, s),
            SizedBox(width: context.tokens.space(2)),
            Flexible(child: Text(out ? 'Signed out'.t : linkWords(s), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ]);
        },
      );
}

/// A row that has the networks it speaks of asked as it comes on the screen, and says how long ago that was as the time
/// goes by.
abstract class _LinkRow extends StatefulWidget implements PaneRow, PaneFindable {
  const _LinkRow({super.key});
  Future<void> ask({bool byHand = false});
  SettingRow row(BuildContext context);

  @override
  State<_LinkRow> createState() => _LinkRowState();
}

class _LinkRowState extends State<_LinkRow> {
  late final Timer _passing;

  @override
  void initState() {
    super.initState();
    _passing = Timer.periodic(Duration(milliseconds: core.panelTiming().connection), (_) => setState(() {}));
    // After this frame: being asked is told to whoever listens, and they are being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.ask());
    });
  }

  @override
  void dispose() {
    _passing.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: ConnectionCheck.instance, builder: (context, _) => widget.row(context));
}

Widget _checkNow(bool busy, VoidCallback ask) => RowAction(
      key: const ValueKey('connection-check'),
      disabled: busy,
      onPress: ask,
      child: busy ? const Tr('Checking…') : const Tr('Check now'),
    );

/// One network's connection, on its own page.
class LinkRow extends _LinkRow {
  const LinkRow(this.network, {super.key});
  final InboxNetwork network;

  @override
  Future<void> ask({bool byHand = false}) => ConnectionCheck.instance.check(network, byHand: byHand);

  @override
  List<(String, String)> get findable => [(linkWords(ConnectionCheck.instance.stateOf(network)), linkDetail(network))];

  @override
  SettingRow row(BuildContext context) {
    final checks = ConnectionCheck.instance;
    final s = checks.stateOf(network), detail = linkDetail(network);
    return SettingRow(
      icon: SizedBox(width: 18, height: 18, child: Center(child: _Dot.of(context, s, size: 10))),
      label: linkWords(s),
      hint: detail.isEmpty ? null : Text(detail),
      control: _checkNow(checks.checking(network), () => unawaited(ask(byHand: true))),
    );
  }
}

/// All the networks signed in to together, over their list.
class LinksRow extends _LinkRow {
  const LinksRow({super.key});

  @override
  Future<void> ask({bool byHand = false}) => ConnectionCheck.instance.checkAll(byHand: byHand);

  static core.LoginHealth get _summary {
    final checks = ConnectionCheck.instance;
    return core.loginHealth([
      for (final n in checks.shown)
        (state: checks.stateOf(n).name, checked: checks.checkedAt(n)?.millisecondsSinceEpoch),
    ]);
  }

  static String _words(core.LoginHealth summary) =>
      '{n} of {total} connected'.tf({'n': summary.online, 'total': summary.total});

  static String _when(core.LoginHealth summary) {
    final at = summary.oldest;
    if (at == null) return '';
    return _ago(DateTime.fromMillisecondsSinceEpoch(at), 'Checked just now'.t, (m) => 'Checked {n} min ago'.tf({'n': m}), (h) => 'Checked {n} h ago'.tf({'n': h}));
  }

  @override
  List<(String, String)> get findable {
    final summary = _summary;
    return [(_words(summary), _when(summary))];
  }

  @override
  SettingRow row(BuildContext context) {
    final checks = ConnectionCheck.instance;
    final summary = _summary;
    final worst = LinkState.values.byName(summary.worst);
    final when = _when(summary);
    return SettingRow(
      icon: SizedBox(width: 18, height: 18, child: Center(child: _Dot.of(context, worst, size: 10))),
      label: _words(summary),
      hint: when.isEmpty ? null : Text(when),
      control: _checkNow(checks.checking(), () => unawaited(ask(byHand: true))),
    );
  }
}
