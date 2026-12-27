import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../sms.dart';
import 'plugin.dart';
import 'registry.dart';

/// The tags of the conversations the list holds, worked out once for each and kept until its last words change.
///
/// The list must open as fast with thousands of conversations as it does without plugins, so the classifiers are
/// never run over all of them before a frame. What is handed over ([take]) is looked at in the order it came, the
/// newest first: the first [atOnce] are classified there and then, which is the first screen, so its rows never
/// start in the main list and jump to a section a frame later; after those, classifying goes on only until
/// [slice] has passed, and the rest is done in slices of that length between frames, with a word to whoever listens
/// when a slice changes something. A conversation not looked at yet has no tags and stands in the main list.
///
/// Read again with the same last words, date and contact, a conversation is not classified again. When a plugin is
/// switched on or off ([bind] sees it) every one held is, in the same slices; a plugin's other choices, and where
/// conversations are filed, change nothing a classifier says, and nothing is classified again for them.
class TagStore extends ChangeNotifier {
  TagStore(this.registry, {int? atOnce, Duration? slice, this.onTagged})
      : atOnce = atOnce ?? _limits.initial,
        slice = slice ?? Duration(milliseconds: _limits.sliceMs);

  static final _limits = core.hostListLimits();

  final PluginRegistry registry;

  /// How many are classified at once whatever the clock says: more than the list's first lot.
  final int atOnce;

  /// How long classifying may go on at a time once those are done.
  final Duration slice;

  /// Told of each conversation as it is classified, the first time and whenever its words have changed: where the
  /// rules for a message that has just come are run (list.dart).
  final void Function(MessageFacts facts, TagSet tags)? onTagged;

  PluginStore? _store;

  /// Which plugins were on when the tags held were worked out ([PluginRegistry.switches]).
  String? _switches;
  final _held = <int, _Held>{};
  final _waiting = <int, _Held>{};
  Timer? _later;
  bool _gone = false;

  /// Goes up whenever some conversation's tags change.
  int version = 0;

  /// How many conversations are still to be classified.
  int get waiting => _waiting.length;

  /// The tags of the conversation [thread]: none until it has been looked at.
  TagSet of(int thread) => _held[thread]?.tags ?? TagSet.none;

  /// What is held of the conversation [thread], as it was last handed over; null where it never was.
  MessageFacts? facts(int thread) => (_waiting[thread] ?? _held[thread])?.facts;

  /// The person's choices, given before anything is classified and again whenever they may have changed. Where a
  /// plugin has been switched on or off, everything held is classified again.
  void bind(PluginStore store) {
    _store = store;
    final switches = registry.switches(store);
    final refresh = core.pluginTagRefresh(_switches, switches);
    if (refresh == null) return;
    _switches = switches;
    if (refresh) {
      for (final thread in core.hostTagQueue(_held.keys.toList(), _waiting.keys.toList())) {
        _waiting[thread] = _held[thread]!;
      }
    }
    _work(now: true);
  }

  /// Conversations that have just been read, the newest first.
  void take(Iterable<Conversation> fresh) {
    final rows = fresh.map(SmsFacts.conversation).toList(growable: false);
    // Only send comparisons for entries with a cached value. On the first
    // page there can be thousands of conversations and nothing to compare.
    final reuse = core.pluginTagReuse([
      if (_held.isNotEmpty)
        for (final facts in rows)
          if (_held[facts.thread]?.facts case final had?) (
            thread: facts.thread, waiting: _waiting.containsKey(facts.thread),
            previous: had.date?.millisecondsSinceEpoch, at: facts.date!.millisecondsSinceEpoch,
            sameContact: had.contact == facts.contact, sameWords: had.text == facts.text,
          ),
    ]);
    var compared = 0;
    for (final facts in rows) {
      final held = _held[facts.thread];
      final cache = held != null && reuse[compared++] ? _held : _waiting;
      cache[facts.thread] = _Held(facts, held?.tags ?? TagSet.none);
    }
    _work(now: true);
  }

  /// Classifies what waits, oldest asked first: for as long as [slice] allows, and [atOnce] of them whatever the time
  /// where [now] (the list is about to draw them). The rest go on in a timer of their own, a slice at a time.
  void _work({required bool now}) {
    final store = _store;
    if (store == null || _gone) return;
    final clock = Stopwatch()..start();
    var done = 0;
    var changed = false;
    while (_waiting.isNotEmpty) {
      // A slice between frames always does one, so it ends however slow a classifier is.
      final width = core.pluginTagBatch(now: now, done: done, initial: atOnce, elapsed: clock.elapsedMicroseconds, slice: slice.inMicroseconds);
      if (width == 0) break;
      final batch = _waiting.entries.take(width).toList();
      final answers = registry.classifyMany([for (final item in batch) item.value.facts], store);
      for (final (i, item) in batch.indexed) {
        final thread = item.key, next = item.value;
        if (!identical(next, _waiting[thread])) continue;
        _waiting.remove(thread);
        final tags = answers[i];
        if (!next.tags.same(tags)) changed = true;
        _held[thread] = _Held(next.facts, tags);
        onTagged?.call(next.facts, tags);
        done++;
      }
    }
    final result = core.pluginTagSlice(waiting: _waiting.isNotEmpty, changed: changed, now: now);
    if (result.schedule) {
      _later ??= Timer(Duration.zero, () {
        _later = null;
        _work(now: false);
      });
    }
    if (result.changed) version++;
    if (result.notify) notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    _later?.cancel();
    super.dispose();
  }
}

/// One conversation's facts and the tags worked out of them (or, while it waits, the tags it had before).
class _Held {
  const _Held(this.facts, this.tags);
  final MessageFacts facts;
  final TagSet tags;
}
