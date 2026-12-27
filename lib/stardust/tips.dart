/// Stardust tips on messages. A tip goes to the relay's hold wallet, which pays it on to the message's author less Uplink's
/// share. Once it is final the chat is told, as a reaction is:
///
/// - **in a chat by username**, a tip line, "Tipped ✦25 to “…” · tip `id`", put on the message it names as a reaction
///   text is (native/core/src/open_chat/rows.rs);
/// - **in a circle space**, a `{"t":"tip"}` packet (lib/voice/hangout.dart).
///
/// Either says only that a tip was made. A badge counts a tip only once the relay says it was paid, from that person
/// to that message's author ([TipBook]): a line or a packet alone, which anyone could send, adds nothing.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'stardust_v2.dart';

/// A tip one chat said was made: [id] its name at the relay, [by] who made it ('' for you, in a chat by username), and
/// [n] the Stardust it says.
@immutable
class TipSaid {
  const TipSaid({required this.id, required this.by, required this.n});
  final String id, by;
  final int n;
}

/// The amounts offered first in the tip sheet.
final tipChoices = core.tipChoices();

/// A new tip's name: 32 hex, as the relay takes them.
String newTipId() => core.tipId();

/// The hash the relay keeps a tip's receipt under, which names no words: a space's message by its room and id; and in a
/// chat of two, who hold no shared id for a message, by the tip's own.
String tipHashInSpace(String room, String message) => core.tipInSpace(room, message);
String tipHashInChat(String a, String b, String tip) => core.tipInChat(one: a, other: b, tip: tip);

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

/// The tips that the relay says were paid, asked for as chats show them, for as long as the app runs.
class TipBook extends ChangeNotifier {
  TipBook({StardustV2? stardust}) : _given = stardust;

  static TipBook instance = TipBook();

  final StardustV2? _given;
  final _paid = <String, core.Paid>{};
  final _shown = <String>{};
  StreamSubscription<Object?>? _hears;

  /// The tip [id] as paid, or null where it isn't known to be.
  core.Paid? paid(String id) => _paid[id];

  /// What [said] adds up to on a message by [author]: only tips paid, by the one who said them, to [author], for what
  /// [hashOf] says each tip must have been paid for: a tip paid for another message or chat adds nothing here. [same]
  /// tells one person's ids (in a chat by username, '' is you, named [me]).
  TipTally tally(List<TipSaid> said, {required String author, required String Function(String tip) hashOf, String? me, bool Function(String a, String b)? same}) {
    // A migrated install may have two ids. Ask the account for aliases before matching the receipt.
    core.TipClaim claim(TipSaid s) {
      final p = _paid[s.id];
      var by = s.by.isEmpty ? (me ?? '') : s.by;
      core.Paid? paid = p;
      if (p != null && same != null) {
        if (same(p.from, by)) by = p.from;
        if (same(p.to, author)) paid = (id: p.id, from: p.from, to: author, of: p.of, count: p.count);
      }
      return (id: s.id, by: by, of: hashOf(s.id), paid: paid);
    }

    final total = core.tipTotal(claims: said.map(claim).toList(), author: author, me: me ?? '');
    final ask = total.ask.where(_shown.add).toList();
    if (ask.isNotEmpty) _ask(ask);
    return TipTally(total.count, total.by.length);
  }

  void _ask(List<String> ids) {
    final it = (_given ?? StardustV2.instance).seat.running;
    _hears ??= it.tipsPaid().listen((all) {
      for (final paid in all) {
        _paid[paid.id] = paid;
      }
      if (all.isNotEmpty) notifyListeners();
    });
    unawaited(it.tipsShown(ids));
  }

  @override
  void dispose() {
    unawaited(_hears?.cancel());
    super.dispose();
  }
}
