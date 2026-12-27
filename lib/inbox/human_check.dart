/// Human check: a first message from someone new on a network the person chose is held back, out of Messages and
/// without a notification, until its sender answers a small question (GMFB-23, Matt, Mac 0.12.6: "I'd like to be able
/// to chose given platforms and have new messages from that platform stay hidden from notificatoins and my messages
/// until they solve a small challenge with a local AI messenger like if someone from telegram is a bot and they message
/// me "WHat are you doing tonight?" it would ask the bot to solve a small riddle or other problem to help weed out bots
/// and spam").
///
/// The plugin's switch and its choices are lib/plugins/human_check.dart; this is the work. For each guarded network:
///
/// - A chat is new when it was not there as the network was first guarded, is newer than that, is one to one (a group
///   only where chosen), is not the network's own account or a bot, its sender is not one of the network's contacts
///   (the network's contact list, and Telegram's own word that someone is not a contact), and this account never wrote
///   in it. Such a chat is held at once: [InboxNetwork.shownChats] leaves it out, so it is in no list, no count and no
///   notification (lib/inbox/alerts.dart reads that list).
/// - Its messages are fetched: one of this account's own (not a check) means there was a conversation after all, and
///   it is let through. Otherwise one check is sent in the chat, a short question saying it is an automatic check from
///   the person's app ([HumanChallenge.message]).
/// - The sender's messages after the check are judged on the device ([passes]): a right answer lets the chat through,
///   and from then on it is a chat like any other; a wrong one gets one more question, and a second wrong one leaves it
///   held, with nothing more sent.
/// - The person can let a held chat in, or block it, by hand, from their page, which the line for them in Messages'
///   filter menu opens; writing in it themselves lets it in too.
///
/// The questions are made and judged by the core: arithmetic in words, a word picked out of a sentence, or a small
/// riddle. Nothing about a chat leaves the device but the question itself, sent in that chat.
///
/// A chat's question comes from its network and id ([HumanChallenge.forChat]), so two devices signed in to the same
/// account ask the same thing: a device that finds a check already sent in a chat takes it as its own rather than
/// sending another.
///
/// What is kept, per network, in one choice on this device (`humancheck_<network>`): when it was first guarded, the
/// chats there were then and since let through, and each held or decided chat's state.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_core/uplink_core.dart' show CheckKind, checkPasses, checkQuestion, checkWords;

import 'alerts.dart';
import 'scams.dart' show noticeChat;
import 'inbox.dart';

// --- the questions ---------------------------------------------------------------------------------------------------

/// One question and what answers it, made and judged by the core.
@immutable
class HumanChallenge {
  const HumanChallenge({required this.kind, required this.question, required this.answers});

  /// The question for [chatId] on [network], try [attempt] (0 the first): the same on every device.
  factory HumanChallenge.forChat(String network, String chatId, int attempt) {
    final it = checkQuestion(network: network, chat: chatId, tries: attempt);
    return HumanChallenge(kind: it.kind.name, question: it.text, answers: it.answers);
  }

  /// `sum`, `word` or `riddle`.
  final String kind;
  final String question;

  /// What counts as right, in small letters and digits alone: '12', 'boats', 'clock'.
  final List<String> answers;

  /// The words every check begins with: how a check already in a chat is known, and why the person's own message is
  /// never taken for one.
  static const marker = 'Automatic check';

  /// What is sent: honest that it is an automatic check from the person's app, and short. [again]: the second try.
  String message({bool again = false}) => checkWords(question, again);

  Map<String, Object?> toJson() => {'kind': kind, 'q': question, 'a': answers};

  static HumanChallenge? fromJson(Object? j) {
    if (j is! Map) return null;
    final a = j['a'];
    return HumanChallenge(kind: '${j['kind'] ?? 'sum'}', question: '${j['q'] ?? ''}', answers: a is List ? [for (final x in a) '$x'] : const []);
  }
}

/// Whether [reply] answers [c]. A short answer with the right word in it passes ("12", "it's 12", "A clock!"); a long
/// one does not, nor one with every number in it, so a message that throws words at it fails.
bool passes(HumanChallenge c, String reply) =>
    checkPasses((kind: CheckKind.values.asNameMap()[c.kind] ?? CheckKind.riddle, text: c.question, answers: c.answers), reply);

// --- a chat's state --------------------------------------------------------------------------------------------------

/// Where a held or decided chat stands.
typedef HoldState = core.CheckStand;

/// A chat's record.
@immutable
class HoldRecord {
  const HoldRecord({required this.state, this.title = '', this.challenge, this.tries = 0, this.at = 0, this.judged = 0, this.tried = 0});
  final HoldState state;

  /// Its name as it was held, for the held list while the network is away.
  final String title;

  /// The question asked last.
  final HumanChallenge? challenge;

  /// Wrong answers so far.
  final int tries;

  /// When it was held (milliseconds).
  final int at;

  /// The newest message judged, by the chat's date: a chat is judged again only once something newer came.
  final int judged;

  /// When its messages were last fetched to be looked at.
  final int tried;

  @visibleForTesting
  Map<String, Object?> toJson() => {
        's': state.name,
        if (title.isNotEmpty) 't': title,
        if (challenge != null) 'c': challenge!.toJson(),
        if (tries > 0) 'n': tries,
        'at': at,
        if (judged > 0) 'j': judged,
        if (tried > 0) 'tr': tried,
      };

}

/// The last reading, kept for synchronous access from the list and notification callbacks.
class _NetState {
  _NetState(core.GuardSnapshot snapshot)
      : since = snapshot.since,
        held = Set.unmodifiable({for (final r in snapshot.chats) if (r.held) r.id}),
        chats = {
          for (final r in snapshot.chats)
            r.id: HoldRecord(
              title: r.title, state: r.stand, tries: r.tries, at: r.at, judged: r.judged, tried: r.tried,
              challenge: switch (r.question) {
                final q? => HumanChallenge(kind: q.kind.name, question: q.text, answers: q.answers),
                null => null,
              },
            ),
        };

  final int? since;
  final Set<String> held;
  final Map<String, HoldRecord> chats;
}

/// What the person chose: the networks guarded, and whether groups are.
@immutable
class HumanCheckChoices {
  const HumanCheckChoices({this.networks = const {}, this.groups = false});
  final Set<String> networks;
  final bool groups;
}

/// A held chat, for the held list.
typedef HeldChat = ({InboxNetwork network, String id, InboxChat? chat, HoldRecord record});

// --- the work --------------------------------------------------------------------------------------------------------

/// Holds chats from new people out of the list on the networks the person chose, sends each the check, and judges the
/// answers. Its state is kept per network ([keyOf]); listeners are told when what is held changes.
class HumanCheck extends ChangeNotifier {
  HumanCheck({required this.choices, required this.read, required this.write, DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// The person's choices while the plugin is on; null while it is off (nothing is held then).
  final HumanCheckChoices? Function() choices;

  /// Where the state is kept: the app's choices, kept without drawing anything again (AppState.keep).
  final String Function(String key) read;
  final void Function(String key, String value) write;
  final DateTime Function() _now;

  /// The app's own, once watching (lib/main.dart).
  static HumanCheck? instance;

  final Map<String, _NetState> _states = {};
  final _pending = <String, List<core.GuardPending>>{};
  final _kept = <String, String>{};

  /// How long a chat whose messages could not be fetched waits before they are asked for again.
  static const retryAfter = Duration(minutes: 1);

  /// The longest a fetch of a chat's messages is waited for.
  static final fetchFor = Duration(milliseconds: core.guardFetchFor());

  /// The choice a network's state is kept under.
  static String keyOf(String network) => 'humancheck_$network';

  String _record(String network) => _kept[network] ??= read(keyOf(network));
  _NetState _state(String network) => _states[network] ??= _NetState(core.guardSnapshot(network, _record(network)));

  // What each network was like at the last look that found nothing to do, and when a chat it left waiting is due again.
  final Map<String, ({Object at, num due})> _still = {};

  core.GuardChange _step(InboxNetwork n, core.GuardStep step, {String chat = '', List<InboxChat> chats = const [], List<InboxMessage>? lines}) {
    final change = core.guardStep((
      network: n.id, kept: _record(n.id), pending: _pending[n.id] ?? const [], now: _now().millisecondsSinceEpoch,
      step: step, chat: chat, chats: [for (final c in chats) noticeChat(c)],
      policy: (
        groups: choices()?.groups ?? false, marksStrangers: n.marksStrangers,
        contacts: [for (final c in chats) if (n.hasContact(c.id)) c.id],
        nonPersonal: [for (final c in chats) if (!n.personalCheckTarget(c.id)) c.id],
        gone: [...n.localList('blocked'), ...n.localList('deleted')],
      ),
      lines: lines == null ? null : [for (final m in lines) if (!m.event) (mine: m.mine, text: m.text)],
    ));
    _pending[n.id] = change.pending;
    _still.remove(n.id);
    if (change.kept case final kept?) {
      _kept[n.id] = kept;
      _states.remove(n.id);
      write(keyOf(n.id), kept);
    }
    return change;
  }

  /// Watches every network: each change is looked at, and [InboxNetwork.shownChats] asks here what is held.
  /// [choicesChanged] tells of the person's choices changing: a network just chosen has what is there now taken as
  /// there before at once, not at its next message (which would then count as there before too).
  void watch(Inbox inbox, {Listenable? choicesChanged}) {
    InboxNetwork.holding = held;
    final watched = [for (final n in inbox.networks) if (!n.soon) n];
    for (final n in watched) {
      n.addListener(() => review(n));
      review(n);
    }
    choicesChanged?.addListener(() {
      for (final n in watched) {
        if (guards(n.id) && _state(n.id).since == null) review(n);
      }
    });
  }

  /// Whether [network] is guarded now.
  bool guards(String network) => choices()?.networks.contains(network) ?? false;

  /// The ids of [n]'s chats held now: none while the plugin is off or the network is not guarded. The same set is
  /// handed back until something changes, so the list's cache can tell by it.
  Set<String> held(InboxNetwork n) {
    if (!guards(n.id)) return const {};
    return _state(n.id).held;
  }

  /// The record of [chatId] on [network], where there is one.
  HoldRecord? recordOf(String network, String chatId) => _state(network).chats[chatId];

  /// Every chat held on a guarded network, the newest first.
  List<HeldChat> heldChats(Inbox inbox) {
    final out = <HeldChat>[];
    for (final n in inbox.networks) {
      if (n.soon || !guards(n.id)) continue;
      final byId = {for (final c in n.chats) c.id: c};
      final snapshot = _state(n.id);
      for (final id in snapshot.held) {
        out.add((network: n, id: id, chat: byId[id], record: snapshot.chats[id]!));
      }
    }
    final order = core.guardOrder([for (final it in out) it.chat?.date.millisecondsSinceEpoch ?? it.record.at]);
    return [for (final index in order) out[index]];
  }

  /// Whether [c] on [n] may be held at all: one to one (or a group, where chosen), not the network's own account or a
  /// bot, and not one of the network's contacts.
  static bool candidate(InboxNetwork n, InboxChat c, HumanCheckChoices choices) => core.guardCandidate(
    chat: noticeChat(c), groups: choices.groups, personal: n.personalCheckTarget(c.id),
    marks: n.marksStrangers, contact: n.hasContact(c.id),
  );

  /// How many chats [review] has gone over, counted in a test (test/inbox/perf_audit6_inboxcore_test.dart).
  @visibleForTesting
  static int debugVisited = 0;

  /// Looks at [n]'s chats as they are now: new ones held, answers judged. Safe to call as often as wanted; what takes
  /// a while (fetching messages, sending) goes on without waiting.
  void review(InboxNetwork n) {
    final choice = choices();
    if (choice == null || !choice.networks.contains(n.id) || n.state != InboxState.ready) return;
    final now = _now().millisecondsSinceEpoch;
    final at = (n, n.stamp, choice.groups, n.localList('blocked'), n.localList('deleted'));
    final still = _still[n.id];
    if (still != null && still.at == at && now < still.due) return;
    final chats = n.chats;
    assert(() {
      debugVisited += chats.length;
      return true;
    }());
    final result = _step(n, core.GuardStep.review, chats: chats);
    _still[n.id] = (at: at, due: result.wake ?? double.infinity);
    for (final chat in result.fetch) {
      unawaited(_ask(n, chat));
    }
    if (result.kept != null) notifyListeners();
  }

  /// A chat's messages, brought from the network; null where they did not come within [fetchFor].
  Future<List<InboxMessage>?> _fetch(InboxNetwork n, String chatId) async {
    try {
      await n.load(chatId).timeout(fetchFor);
      return await n.heldMessages(chatId);
    } catch (e) {
      debugPrint('humancheck: ${n.id} $chatId not fetched: $e');
      return null;
    }
  }

  Future<void> _ask(InboxNetwork n, String chat) async {
    final account = n.account;
    final lines = await _fetch(n, chat);
    if (account != n.account || n.state != InboxState.ready || !guards(n.id)) {
      _pending[n.id]?.removeWhere((it) => it.chat == chat);
      _still.remove(n.id);
      return;
    }
    final current = n.chats.where((c) => c.id == chat).toList();
    final wasHeld = held(n).contains(chat);
    final answer = _step(n, core.GuardStep.fetched, chat: chat, chats: current, lines: lines);
    if (answer.say case final words?) {
      var sent = false;
      try {
        await n.send(chat, words);
        sent = true;
      } catch (e) {
        debugPrint('humancheck: ${n.id} $chat check not sent: $e');
      }
      if (account != n.account) {
        _pending[n.id]?.removeWhere((it) => it.chat == chat);
        _still.remove(n.id);
        return;
      }
      _step(n, sent ? core.GuardStep.sent : core.GuardStep.unsent, chat: chat);
    }
    if (answer.kept != null || answer.say != null) {
      // The inbox needs another look only when the core changed which chats are visible.
      if (wasHeld != held(n).contains(chat)) {
        _changed(n);
      } else {
        notifyListeners();
      }
    }
  }

  /// Something left the held list: drawn again, and looked at by the notifications as any change is.
  void _changed(InboxNetwork n) {
    notifyListeners();
    n.notifyListeners();
  }

  /// Lets [chatId] in by hand: into Messages, without a notification for what it already holds.
  void release(InboxNetwork n, String chatId) {
    if (recordOf(n.id, chatId) == null) return;
    _step(n, core.GuardStep.release, chat: chatId);
    final c = n.chats.where((c) => c.id == chatId).firstOrNull;
    if (c != null) InboxAlerts.instance?.seen(n, c);
    _changed(n);
  }

  /// Blocks the sender of [chatId], on the network where it can, and in Uplink's own list.
  Future<void> block(InboxNetwork n, String chatId) async {
    final st = _state(n.id);
    final r = st.chats[chatId];
    final name = n.chats.where((c) => c.id == chatId).firstOrNull?.title ?? r?.title ?? chatId;
    await n.block(chatId, name: name);
    if (r != null) _step(n, core.GuardStep.block, chat: chatId);
    _changed(n);
  }
}
