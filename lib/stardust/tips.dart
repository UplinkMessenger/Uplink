/// Stardust tips on messages (GMFB-161; docs/payments/tips-and-pay-to-dm.md). A tip is signed to the relay's hold wallet, which
/// pays it on to the message's author less Uplink's 5% (services/relay/lib/stardust_hold.dart). Once it is final the chat is
/// told, as a reaction is:
///
/// - **in a chat by username**, a tip line ([tipText]), "Tipped ✦25 to “…” · tip `id`", folded onto the message it
///   names as a reaction text is ([foldTips]);
/// - **in a circle space**, a `{"t":"tip"}` packet (lib/voice/hangout.dart).
///
/// Either says only that a tip was made. A badge counts a tip only once the relay says it was paid, from that person
/// to that message's author ([TipBook]): a line or a packet alone, which anyone could send, adds nothing.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:uplink_crypto/crypto.dart';
import '../chat/reactions.dart' show quoteMatches;
import '../sms.dart';
import 'stardust_bridge_api.dart';

/// A tip one chat said was made: [id] its name at the relay, [by] who made it ('' for you, in a chat by username), and
/// [n] the Stardust it says.
@immutable
class TipSaid {
  const TipSaid({required this.id, required this.by, required this.n});
  final String id, by;
  final int n;
}

/// The amounts offered first in the tip sheet.
const tipChoices = [5, 25, 100, 500];

/// A new tip's name: 32 hex, as the relay takes them.
String newTipId([math.Random? random]) {
  final r = random ?? math.Random.secure();
  return NetCrypto.hex([for (var i = 0; i < 16; i++) r.nextInt(256)]);
}

/// The hash the relay keeps a tip's receipt under (never the words): a space's message by its room and id.
String tipHashInSpace(String room, String message) => NetCrypto.hex(NetCrypto.sha256(utf8.encode('uplink-tip v1\nspace\n$room\n$message')));

/// The same for a message in a chat by username between [a] and [b] (either way round), by its tip's id: the two hold
/// no shared id for a message, and the relay learns nothing more from the hash than that a tip was made.
String tipHashInChat(String a, String b, String tip) {
  final two = [a, b]..sort();
  return NetCrypto.hex(NetCrypto.sha256(utf8.encode('uplink-tip v1\nchat\n${two.join('\n')}\n$tip')));
}

/// What the tip line quotes of [target]: its words, cut as a reaction text cuts them, or "a picture".
String _quoteOf(Message target) {
  final body = target.body.trim();
  if (body.isEmpty) return 'a picture';
  return '“${body.length > 120 ? '${body.substring(0, 100).trimRight()}…' : body}”';
}

/// The line that tells a chat by username of a tip of [n] on [target], under [id].
String tipText(int n, Message target, String id) => 'Tipped ✦$n to ${_quoteOf(target)} · tip $id';

final _tipLine = RegExp(r'^Tipped ✦(\d{1,7}) to (.+) · tip ([0-9a-f]{32})$', dotAll: true);

/// [text] read as a tip line: the amount, what it quotes (null for a picture) and the tip's id; null for anything else.
({int n, String? quote, String id})? parseTip(String text) {
  final m = _tipLine.firstMatch(text.trim());
  if (m == null) return null;
  final n = int.parse(m.group(1)!);
  final rest = m.group(2)!.trim();
  if (n <= 0) return null;
  if (rest == 'a picture') return (n: n, quote: null, id: m.group(3)!);
  if (rest.length < 2 || !'"“'.contains(rest[0]) || !'"”'.contains(rest[rest.length - 1])) return null;
  return (n: n, quote: rest.substring(1, rest.length - 1), id: m.group(3)!);
}

/// Takes the tip lines out of [newestFirst] and hangs each on the message it names, the nearest before it with the
/// words it quotes (or with a picture): what's left to draw, and the tips said on each message by its key. A line
/// that names no message here stays a bubble, as a reaction text does.
({List<Message> messages, Map<String, List<TipSaid>> tips}) foldTips(List<Message> newestFirst) {
  final hidden = <String>{};
  final tips = <String, List<TipSaid>>{};
  // A tip counts on one message at most: the first line that names it (one paid tip said again on another message
  // adds nothing; security review, L5).
  final seen = <String>{};
  final oldestFirst = newestFirst.reversed.toList();
  for (var i = 0; i < oldestFirst.length; i++) {
    final m = oldestFirst[i];
    if (m.attachments.isNotEmpty) continue;
    final t = parseTip(m.body);
    if (t == null) continue;
    Message? found;
    for (var j = i - 1; j >= 0 && j >= i - 400; j--) {
      final c = oldestFirst[j];
      if (hidden.contains(c.key) || parseTip(c.body) != null) continue;
      if (t.quote == null ? c.attachments.isNotEmpty : quoteMatches(t.quote!, c.body)) {
        found = c;
        break;
      }
    }
    if (found == null) continue;
    hidden.add(m.key);
    if (!seen.add(t.id)) continue;
    final list = tips.putIfAbsent(found.key, () => []);
    if (!list.any((x) => x.id == t.id)) list.add(TipSaid(id: t.id, by: m.outgoing ? '' : m.address, n: t.n));
  }
  return (messages: [for (final m in newestFirst) if (!hidden.contains(m.key)) m], tips: tips);
}

/// What a message's badge shows: the Stardust tipped in all, and by how many people.
@immutable
class TipTally {
  const TipTally(this.n, this.people);
  final int n, people;
  static const none = TipTally(0, 0);
  bool get isEmpty => n == 0;

  @override
  bool operator ==(Object other) => other is TipTally && other.n == n && other.people == people;

  @override
  int get hashCode => Object.hash(n, people);
}

/// The tips the relay says were paid, asked as chats show them, kept for the app's life.
class TipBook extends ChangeNotifier {
  TipBook({StardustBridgeApi Function()? api, this.wait = const Duration(milliseconds: 400)}) : _api = api ?? StardustBridgeApi.live;

  static TipBook instance = TipBook();

  final StardustBridgeApi Function() _api;

  /// How long asks are gathered before one goes to the relay.
  final Duration wait;

  final Map<String, StardustTipPaid> _paid = {};

  /// Tips asked that the relay didn't know, with when they were asked: asked again after a minute, at most 3 times.
  final Map<String, ({int tries, DateTime at})> _unpaid = {};
  final Set<String> _asking = {}, _queued = {};
  Timer? _timer;

  /// The tip [id] as paid, or null where it isn't known to be.
  StardustTipPaid? paid(String id) => _paid[id];

  /// A tip this device made itself, final on the chain: counted at once.
  void madeHere(StardustTipPaid t) {
    _paid[t.id] = t;
    notifyListeners();
  }

  /// What [said] adds up to on a message by [author]: only tips paid, by the one who said them, to [author], for what
  /// [hashOf] says each tip must have been paid for (its message in a space, [tipHashInSpace]; its chat in a chat by
  /// username, [tipHashInChat]): a tip paid for another message or chat adds nothing here. [same] tells one person's
  /// ids (in a chat by username, '' is you, named [me]).
  TipTally tally(List<TipSaid> said, {required String author, required String Function(String tip) hashOf, String? me, bool Function(String a, String b)? same}) {
    if (said.isEmpty) return TipTally.none;
    final ask = <String>[];
    var n = 0;
    final people = <String>{};
    for (final s in said) {
      final p = _paid[s.id];
      if (p == null) {
        ask.add(s.id);
        continue;
      }
      final by = s.by.isEmpty ? (me ?? '') : s.by;
      bool sameId(String a, String b) => same?.call(a, b) ?? a == b;
      if (!sameId(p.from, by) || !sameId(p.to, author) || p.m != hashOf(s.id)) continue;
      n += p.n;
      people.add(p.from);
    }
    if (ask.isNotEmpty) want(ask);
    return TipTally(n, people.length);
  }

  /// Asks the relay of [ids] soon, those not known yet.
  void want(Iterable<String> ids) {
    final now = DateTime.now();
    for (final id in ids) {
      if (_paid.containsKey(id) || _asking.contains(id)) continue;
      final u = _unpaid[id];
      if (u != null && (u.tries >= 3 || now.difference(u.at) < const Duration(minutes: 1))) continue;
      _queued.add(id);
    }
    if (_queued.isEmpty) return;
    _timer ??= Timer(wait, () => unawaited(flush()));
  }

  /// Asks the relay now of what is queued.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    final ids = _queued.toList();
    _queued.clear();
    if (ids.isEmpty) return;
    _asking.addAll(ids);
    try {
      final got = await _api().tipsPaid(ids);
      final now = DateTime.now();
      for (final id in ids) {
        final p = got[id];
        if (p != null) {
          _paid[id] = p;
          _unpaid.remove(id);
        } else {
          _unpaid[id] = (tries: (_unpaid[id]?.tries ?? 0) + 1, at: now);
        }
      }
      if (got.isNotEmpty) notifyListeners();
    } catch (_) {
      // The relay not reached: asked again next time they're shown.
    } finally {
      _asking.removeAll(ids);
    }
  }
}
