import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:uplink_core/uplink_core.dart' show Core, PhoneEvent, PhoneFetch, PhoneProgress, PhoneAsk, listReading, listNotify, listRequest, listRemaining;

import '../sms.dart';
import 'phone_list.dart';

/// The conversations the list shows, as they are read from wherever this device keeps them (the phone's own store, the
/// phone a computer is paired with, an account's own chats): [items], the newest first, and how the reading stands.
///
/// The reading was the list's own, among its drawing
/// (lib/ui/chat/conversations.dart). Here it is one thing, with one rule: **a conversation's row is the newest reading of
/// it, and a reading never puts an older copy over a newer one**.
///
/// - [load] reads everything: the first lot at once (what fills the screen, and what heads it however old: the
///   pinned, the newest unread), then the rest a lot at a time behind it. What was shown before stays until it is read
///   again, and what the whole reading did not find has gone. A conversation read twice in one reading (a pinned one
///   comes with the first lot and again in its place) keeps the copy with the newer message: a phone's later lot used
///   to lay a conversation's last SMS over the newer RCS message the first lot had for it.
/// - [changed] is for a text that came or went: the newest lot is read again, and the conversation named is read by
///   itself where that lot did not bring it (one far down the list whose newest message was deleted, or was read on
///   another device), and taken out where it is gone.
/// - [refresh] reads one conversation's row again and nothing else: it was read here, or come back from.
/// - [patch], [patchAll] and [remove] change what is held at once, before the phone has answered: a row changes as
///   the finger lets go, not when the reading that follows comes back.
class ConversationFeed extends ChangeNotifier {
  ConversationFeed({this.archived = false, this.onRead, this.stale, Core? running}) : _running = running;

  final Core? _running;
  PhoneList? _pages;
  PhoneList get _phone => _pages ??= PhoneList(_running);

  /// The archived conversations alone, which are few: asked for by name, all at once.
  final bool archived;

  /// Told of each lot as it is read, before it is shown: the plugins sort what is new (lib/plugins).
  final void Function(List<Conversation> lot)? onRead;

  /// Whether the list as it was last drawn is behind in something the conversations do not say themselves. Asked where a
  /// reading found nothing new in them, which is told all the same then.
  final bool Function()? stale;

  static final _readingPlan = listReading();
  static int get mostAlone => _readingPlan.mostAlone;

  /// The conversations held, the newest first; null until the first reading answers.
  List<Conversation>? get items => _items;
  List<Conversation>? _items;

  /// Why the last whole reading failed, in the phone's words; null when it did not.
  String? get error => _error;
  String? _error;

  /// A reading has been going for long enough to say so.
  bool get slow => _state?.slow ?? false;

  /// Older conversations are still being read behind the ones held.
  bool get more => _state?.more ?? false;

  /// While [more]: the date every conversation newer than which is held. Older ones may be held too (the pinned, the
  /// newest unread, what was held before), with others still to come between them.
  DateTime? get floor => more ? _floor : null;
  DateTime? _floor;

  /// How many whole readings have ended: after each, [items] is all there is.
  int get whole => _state?.whole ?? 0;
  PhoneProgress? _state;

  bool _gone = false;
  int _reads = 0;
  Timer? _slowTimer;
  Timer? _soon;
  Timer? _atMost;

  PhoneAsk _step(PhoneEvent event, {int? thread, bool last = false}) {
    final ask = listRequest(state: _state, event: event, thread: thread, archived: archived, loaded: _items != null, last: last);
    _state = ask.state;
    if (ask.quiet) _slowTimer?.cancel();
    if (!_gone && ask.wait != null) {
      _soon?.cancel();
      _soon = Timer(Duration(milliseconds: ask.wait!), _catchUp);
      _atMost ??= Timer(Duration(milliseconds: ask.latest!), _catchUp);
    }
    if (ask.tell) _say();
    return ask;
  }

  @override
  void dispose() {
    _gone = true;
    _pages?.dispose();
    _slowTimer?.cancel();
    _unwait();
    super.dispose();
  }

  void _say() {
    _saidOn = clock().day;
    if (!_gone) notifyListeners();
  }

  /// The day anything was last said. A row says its time by the day ("Yesterday") and nothing tells of midnight, so the
  /// first reading of a new day is said though nothing in it is new.
  int _saidOn = 0;

  /// What time it is: the device's clock, but for a test of a new day.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// Reads the conversations, the newest first.
  Future<void> load() async {
    final read = ++_reads;
    _unwait();
    _step(PhoneEvent.begin);
    _slowTimer?.cancel();
    _slowTimer = Timer(Duration(milliseconds: _readingPlan.slow), () {
      if (!_gone && read == _reads) _step(PhoneEvent.slow);
    });
    try {
      if (archived) {
        final page = await Sms.instance.conversationsPage(archived: true);
        if (_gone || read != _reads) return;
        onRead?.call(page.items);
        _items = page.items;
        _error = null;
        _step(PhoneEvent.page, last: true);
        return;
      }
      int? at = 0;
      while (at != null) {
        final page = await Sms.instance.conversationsPage(limit: at == 0 ? _readingPlan.first : _readingPlan.lot, offset: at, pinned: at == 0);
        if (_gone || read != _reads) return;
        final last = page.next == null;
        final rows = await _phone.read(page.items, start: at == 0, last: last, floor: page.floor);
        if (_gone || read != _reads) return;
        onRead?.call(page.items);
        _items = rows;
        _error = null;
        _floor = _phone.floor;
        _step(PhoneEvent.page, last: last);
        at = page.next;
      }
    } catch (e) {
      if (_gone || read != _reads) return;
      _items ??= const [];
      _error = '$e';
      _step(PhoneEvent.failed);
    } finally {
      if (read == _reads) _step(PhoneEvent.finished);
    }
  }

  /// A text came or went. A thread of -1 means the device did not name it.
  void changed([int thread = -1]) => _step(PhoneEvent.changed, thread: thread);

  /// This conversation was just read or returned from.
  void refresh(int thread) => _step(PhoneEvent.refresh, thread: thread);

  void _unwait() {
    _soon?.cancel();
    _atMost?.cancel();
    _soon = _atMost = null;
  }

  /// Reads what [changed] and [refresh] asked for. A whole reading under way is left to finish, and this follows it.
  Future<void> _catchUp() async {
    _unwait();
    if (_gone) return;
    final ask = _step(PhoneEvent.catchUp);
    if (ask.fetch == PhoneFetch.wait) return;
    if (ask.fetch == PhoneFetch.load) return load();
    final read = _reads, wasMore = more;
    var wanted = ask.wanted;
    try {
      final fresh = <Conversation>[];
      final gone = <int>[];
      var all = false;
      if (ask.fetch == PhoneFetch.recent) {
        final page = await Sms.instance.conversationsPage(limit: _readingPlan.first, pinned: true);
        if (_gone || read != _reads) return;
        onRead?.call(page.items);
        // A list short enough to come in one lot came whole: what it has not is gone.
        all = page.next == null;
        fresh.addAll(page.items);
        wanted = listRemaining(wanted: wanted, seen: [for (final c in page.items) c.id], whole: all);
      }
      for (final thread in wanted) {
        final c = await Sms.instance.conversation(thread);
        if (_gone || read != _reads) return;
        if (c == null) {
          gone.add(thread);
        } else {
          onRead?.call([c]);
          fresh.add(c);
        }
      }
      final next = await _phone.read(fresh, start: true, last: all, gone: gone);
      if (_gone || read != _reads) return;
      _step(PhoneEvent.updated, last: all);
      // Compare the rows the user actually sees, including edits made during the read.
      final tell = listNotify(error: _error != null, moreChanged: more != wasMore, newDay: _saidOn != clock().day,
          same: sameConversations(_items!, next), stale: false);
      if (!tell && !(stale?.call() ?? false)) return;
      _items = next;
      _error = null;
      _say();
    } catch (_) {
      // The list shown stands; the next whole reading says what is wrong.
    }
  }

  /// What is held of conversation [id] is changed at once.
  void patch(int id, Conversation Function(Conversation) change) => patchAll({id}, change);

  /// What is held of each of [ids] is changed at once.
  void patchAll(Set<int> ids, Conversation Function(Conversation) change) {
    final held = _items;
    if (held == null || ids.isEmpty) return;
    _items = [for (final c in held) ids.contains(c.id) ? change(c) : c];
    _pages?.patch(_items!);
    _say();
  }

  /// [ids] are gone from what is held, at once.
  void remove(Iterable<int> ids) {
    final held = _items;
    final gone = ids.toSet();
    if (held == null || gone.isEmpty) return;
    _items = [for (final c in held) if (!gone.contains(c.id)) c];
    _pages?.remove(_items!, gone);
    _say();
  }
}
