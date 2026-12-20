import 'dart:async';

import 'package:flutter/services.dart';

import 'ai/qwen.dart';
import 'ai/summary_pacer.dart';
import 'ai/summary_sync.dart';
import 'ai/summary_prompt.dart';
import 'chat_topics.dart' show topicFromSummary;
import 'perf/profile.dart';
import 'sms.dart';

export 'ai/summary_prompt.dart' show SummaryKind;

/// One text of a conversation as the device's model reads it: the person's own or not, whose, the words, when.
typedef AiLine = ({bool mine, String who, String text, int at});

/// On-device models for suggested replies and summaries. This layer runs
/// inference locally. Model downloads require a choice in Settings.
///
/// - On an Android phone, replies by ML Kit's Smart Reply (android/.../SmartReplies.kt: a few megabytes inside the
///   app, on every phone, English only) and summaries by Gemini Nano where the phone has it (Summaries.kt).
/// - On a Mac or an iPhone, both by Apple Intelligence's own model (macos/Runner/LocalAi.swift, macOS and iOS 26 on,
///   where Apple Intelligence is on).
/// - Elsewhere (Windows, Linux, a browser, a device without one) nothing: [replies] and [summarize] answer null and
///   lib/plugins/replies.dart keeps to its own replies, worked out from the words.
///
/// - Qwen runs locally via llama.cpp on supported devices. Summary quality can
///   override just the summarizer while replies keep their own selection.
///   SummarySync handles optional sharing of finished automatic summaries.
///
/// Answers are kept by what was asked, so a conversation drawn again asks once.
class LocalAi {
  LocalAi._() {
    Qwen.instance.selection.addListener(_replies.clear);
    Qwen.instance.summarySelection.addListener(_summaries.clear);
  }
  static final LocalAi instance = LocalAi._();

  /// Stands in for the device in tests: each call by its method name and arguments.
  static Future<Object?> Function(String method, Map<String, Object?> args)? debugCalls;

  static const _apple = MethodChannel('ghost/local_ai');

  /// Null until asked; false where this device has no model to ask (so it is not asked again).
  bool? _here;

  final Map<String, Future<List<String>?>> _replies = {};
  final Map<String, Future<String?>> _summaries = {};
  static const _kept = 200;

  Future<Object?> _call(String method, Map<String, Object?> args, {bool Function()? wanted}) async {
    final test = debugCalls;
    if (test != null) return test(method, args);
    final qwen = Qwen.instance;
    if (Qwen.deviceRunsIt) await qwen.look();
    if (wanted?.call() == false) return null;
    if (Qwen.deviceRunsIt && method == 'status' && qwen.usingOllama) return await Qwen.hasOllamaModel() ? 'available' : 'unavailable';
    if (Qwen.deviceRunsIt && ((method == 'summarize' || method == 'status') ? qwen.summaryReady : qwen.ready)) {
      return switch (method) {
        'replies' => qwen.replies([
            for (final m in (args['messages'] as List).cast<Map>()) '${m['mine'] == true ? 'You' : (m['who'] as String? ?? '').isEmpty ? 'Them' : m['who']}: ${m['text']}',
          ].join('\n')),
        'summarize' => qwen.summarize(args['text'] as String, kind: SummaryKind.values.byName(args['kind'] as String), wanted: wanted),
        'topic' => qwen.topic(args['text'] as String, earlier: (args['earlier'] as List).cast<String>()),
        _ => 'available',
      };
    }
    // A phone whose own model only sums up (Gemini Nano): the topic is drawn from its summary. (A Mac's or an iPhone's
    // Apple Intelligence is asked for it itself, below.)
    if (method == 'topic' && !Sms.remote) return _topicFromSummary(args);
    final native = method == 'summarize' ? ProfileSession.begin(ProfileTask.systemSummary) : null;
    Object? answer;
    try {
      answer = await _systemCall(method, args);
      return answer;
    } finally {
      native?.end(empty: answer == null || answer == '');
    }
  }

  Future<Object?> _systemCall(String method, Map<String, Object?> args) async {
    if (!Sms.remote) {
      // The Android phone's own channel.
      return switch (method) {
        'replies' => Sms.instance.smartReplies(args['messages'] as List),
        'summarize' => Sms.instance.summarize(args['text'] as String),
        _ => Sms.instance.summaryStatus(),
      };
    }
    if (_here == false) return null;
    try {
      final r = await _apple.invokeMethod<Object?>(method, args);
      _here = true;
      return r;
    } on MissingPluginException {
      // A Mac's or an iPhone's side from before it named topics answers the rest still.
      if (method == 'topic') return _topicFromSummary(args);
      _here = false;
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _topicFromSummary(Map<String, Object?> args) async {
    final text = args['text'] as String;
    final said = await _call('summarize', {'text': text, 'kind': 'conversation'}) as String?;
    return said == null ? null : topicFromSummary(said, text, earlier: (args['earlier'] as List).cast<String>());
  }

  /// Where the model for summaries stands here: "available", "downloading", "downloadable" or "unavailable".
  Future<String> status() async => (await _call('status', const {})) as String? ?? 'unavailable';

  /// Up to three replies to the newest of [lines] (oldest first) by the device's model, or null where it has none:
  /// no model here, the newest is the person's own, a language it doesn't read, nothing that fits.
  Future<List<String>?> replies(List<AiLine> lines) {
    final talk = [for (final l in lines.length > 12 ? lines.sublist(lines.length - 12) : lines) if (l.text.trim().isNotEmpty) l];
    if (talk.isEmpty || talk.last.mine) return Future.value(null);
    final key = [for (final l in talk) '${l.mine ? 1 : 0}${l.who}\u0001${l.text}'].join('\u0000');
    return _keep(_replies, key, () async {
      final span = ProfileSession.begin(ProfileTask.replies);
      final r = await _call('replies', {
        'messages': [for (final l in talk) {'mine': l.mine, 'who': l.who, 'text': l.text, 'at': l.at}],
      }).whenComplete(() => span?.end());
      final list = [for (final s in (r as List?) ?? const []) if (s is String && s.trim().isNotEmpty) s.trim()];
      return list.isEmpty ? null : list.take(3).toList();
    });
  }

  /// Keep an independent answer for each use of the same transcript.
  Future<String?> summarize(String text, {SummaryKind kind = SummaryKind.conversation, bool refresh = false, ProfileTask task = ProfileTask.manual, bool Function()? wanted}) {
    if (text.trim().isEmpty || (kind.isRecap && !SummaryKind.hasContent(text))) return Future.value(null);
    final key = '${kind.name}:$text';
    if (refresh) _summaries.remove(key);
    Future<String?> local() {
      if (_summaries.containsKey(key)) ProfileSession.cacheHit();
      return _keep(_summaries, key, () => _generate(text, kind, task, wanted));
    }
    final automatic = task == ProfileTask.unread || task == ProfileTask.dashboard || task == ProfileTask.map || task == ProfileTask.prefetch || task == ProfileTask.week;
    if (refresh || !automatic || _summaries.containsKey(key) || !SummarySync.instance.receiving) return local();
    // Keep network waiting out of the model queue. Manual work stays
    // responsive, and a remote answer never enters the local answer cache.
    return _waitForDesktop(kind, text, wanted, local);
  }

  Future<String?> _waitForDesktop(SummaryKind kind, String text, bool Function()? wanted, Future<String?> Function() local) async {
    final span = ProfileSession.begin(ProfileTask.desktopWait);
    final answer = await SummarySync.instance.waitForDesktop(kind, text);
    span?.end(empty: answer == null);
    if (answer != null) return answer;
    if (wanted?.call() == false) return null;
    return local();
  }

  Future<String?> _generate(String text, SummaryKind kind, ProfileTask task, bool Function()? wanted) =>
    SummaryPacer.instance.run(task, () async {
      final r = await _call('summarize', {'text': text, 'kind': kind.name, if (kind.isRecap) 'instructions': kind.instructions(text)}, wanted: wanted);
      if (kind.isRecap) return SummaryKind.clean(r as String?);
      final s = (r as String?)?.trim();
      return s == null || s.isEmpty ? null : s;
    }, wanted: wanted);

  /// Fixed inputs, through the usual model and pacing with no answer cache,
  /// conversation lookup, sync, model preparation or download.
  Future<ProfileEnd> benchmark(ProfileSession profile) async {
    if (await status() != 'available') return ProfileEnd.unavailable;
    bool current() => profile.running && profile.model == Qwen.instance.summaryModel && profile.ollama == Qwen.instance.usingOllama;
    for (var i = 0; i < ProfileSession.trials; i++) {
      if (!current()) return ProfileEnd.changedModel;
      final chat = 'Alex: Is the train to the coast still leaving from platform ${i + 1}?\n'
          'You: The departure board just changed.\n'
          'Alex: It now says platform ${i + 4} at 10:30.\n'
          'You: I can bring the tickets.\n'
          'Alex: Can you meet me by the ticket office ten minutes before departure?';
      await _generate(chat, SummaryKind.tldr, ProfileTask.trial, current);
      if (!current()) return ProfileEnd.changedModel;
    }
    return ProfileEnd.completed;
  }

  /// What a part of a conversation ([text], its lines as [summarize] reads them) is about, in one to three words, for
  /// the chat's map (lib/chat_topics.dart): one of [earlier] (the chat's topics so far, oldest first) where it is back
  /// on one of them. Null where the device has no model or it can't say. Not kept here: the map keeps its own.
  Future<String?> topic(String text, {List<String> earlier = const []}) async {
    if (text.trim().isEmpty) return null;
    try {
      final r = await _call('topic', {'text': text, 'earlier': earlier});
      final s = (r as String?)?.trim();
      return s == null || s.isEmpty ? null : s;
    } catch (_) {
      return null;
    }
  }

  /// [make]'s answer kept under [key]; a failed one is dropped so it can be asked again.
  Future<T?> _keep<T>(Map<String, Future<T?>> kept, String key, Future<T?> Function() make) {
    final had = kept[key];
    if (had != null) return had;
    final f = make().catchError((Object _) => null);
    kept[key] = f;
    // A failed request must not hide a later recovery. A refresh may already
    // have replaced this request by the time the original failure arrives.
    unawaited(f.then((answer) {
      if (answer == null && identical(kept[key], f)) kept.remove(key);
    }));
    while (kept.length > _kept) {
      kept.remove(kept.keys.first);
    }
    return f;
  }

  void _clearAnswers() {
    _replies.clear();
    _summaries.clear();
  }

  /// Forgets what was kept, for tests.
  void debugReset() {
    _clearAnswers();
    _here = null;
  }
}
