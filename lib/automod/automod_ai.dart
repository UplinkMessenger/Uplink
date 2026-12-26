// A local model's second look at what the automod held.
//
// The automod stands on its own; this only advises. Its answer is one of [AutomodAiCall]'s, with a reason, shown beside
// a held message in the review list. Where a space's rules say `act`, a moderator's device that has a model lets
// through what it calls fine; it never takes anything away, so what the automod blocked stays out of sight unless a
// person says otherwise. Apple devices use Apple Intelligence. Other desktops use Qwen or a server
// on this computer that speaks OpenAI's chat completions (Ollama, llama.cpp's llama-server, LM Studio). Nothing leaves
// the computer: a server elsewhere is refused.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:ghost_relay/automod/automod.dart' show AutomodAi;
import 'package:uplink_core/uplink_core.dart' show Verdict;

import '../ai/qwen.dart';
import '../ai/local_ai.dart';
import '../voice/hangout.dart';

/// What the model makes of a held message.
enum AutomodAiCall {
  /// It breaks no rule: the automod took it wrongly (a word quoted, reclaimed, or meaning something else).
  fine,

  /// It does what the automod held it for.
  breaks,

  /// It can't tell.
  unsure,
}

/// A model's answer, and why, in a sentence.
class AutomodAiReview {
  const AutomodAiReview(this.answer, this.why);
  final AutomodAiCall answer;
  final String why;
}

/// What a category reads as, for the model and for people.
const automodCategoryWords = {
  'slur': 'a slur',
  'hate': 'hate against a group',
  'threat': 'a threat',
  'selfharm': 'urging someone to hurt themselves',
  'harassment': 'abuse aimed at someone',
  'sexual': 'sexual harassment',
  'profanity': 'swearing',
  'spam': 'spam or a scam',
  'custom': "one of the space's own words",
};

/// The question every model is asked: one word first, so the answer is read alike from any of them.
const automodAiQuestion =
    'You check messages from a group chat that a word filter flagged. Decide whether the message really breaks the rules: '
    'slurs or hate against people for who they are, abuse aimed at someone, threats, urging someone to hurt themselves, '
    'sexual harassment, or scams. Quoting or discussing such words, condemning them, words used in another sense, jokes '
    'with no one targeted, and ordinary swearing do not break the rules. '
    'Answer with one word, FINE, BREAKS or UNSURE, then a dash and one short sentence saying why.';

/// The words the model is given: what the filter found, then the message.
String automodAiPrompt(String text, Verdict v) {
  final found = {for (final r in v.reasons) automodCategoryWords[r.kind.name.toLowerCase()] ?? r.kind.name}.join(', ');
  return 'The filter flagged it for: $found.\nMessage:\n$text';
}

/// A model's answer, read: its first word, and what follows as why. Null where it gave none of the three.
AutomodAiReview? automodAiRead(String? said) {
  if (said == null) return null;
  final m = RegExp(r'^\W*(fine|breaks|unsure)\b\W*(.*)$', caseSensitive: false, dotAll: true).firstMatch(said.trim());
  if (m == null) return null;
  final call = AutomodAiCall.values.byName(m.group(1)!.toLowerCase());
  final why = m.group(2)!.trim().split('\n').first;
  return AutomodAiReview(call, why.length > 200 ? '${why.substring(0, 199)}…' : why);
}

/// Where a moderator's device asks: the app's model, or a server on this computer.
abstract class AutomodReviewer {
  /// A short name for the review list: "Qwen on this device", "llama3.2 at localhost:11434".
  String get label;

  /// What the model makes of [text], held as [v]; null where it couldn't answer.
  Future<AutomodAiReview?> review(String text, Verdict v);
}

/// The app's own model, where this device has it downloaded (Settings › AI).
class AppleReviewer implements AutomodReviewer {
  const AppleReviewer();
  @override
  String get label => 'Apple Intelligence';
  @override
  Future<AutomodAiReview?> review(String text, Verdict v) async => automodAiRead(
      await LocalAi.instance.review(automodAiQuestion, automodAiPrompt(text, v)));
}

class QwenReviewer implements AutomodReviewer {
  const QwenReviewer();
  @override
  String get label => '${Qwen.instance.active?.label ?? 'Qwen'} on this device';
  @override
  Future<AutomodAiReview?> review(String text, Verdict v) async => automodAiRead(await Qwen.instance.answer(automodAiQuestion, automodAiPrompt(text, v)));
}

/// A server on this computer that speaks OpenAI's chat completions: `http://127.0.0.1:11434/v1` for Ollama,
/// `http://127.0.0.1:8080/v1` for llama-server.
class LocalServerReviewer implements AutomodReviewer {
  LocalServerReviewer(this.base, this.model, {HttpClient? client})
      : _client = client,
        _ownsClient = client == null;
  final Uri base;
  final String model;
  HttpClient? _client;
  final bool _ownsClient;
  bool _closed = false;

  HttpClient _http() => _client ??= HttpClient();

  /// Closes the underlying [HttpClient] when owned by this reviewer.
  void close({bool force = false}) {
    if (_closed) return;
    _closed = true;
    if (_ownsClient) {
      _client?.close(force: force);
      _client = null;
    }
  }

  /// Whether [u] is on this computer: nothing a moderator reviews is sent anywhere else.
  static bool local(Uri u) => (u.scheme == 'http' || u.scheme == 'https') && const {'localhost', '127.0.0.1', '::1', '[::1]'}.contains(u.host);

  /// The usual servers' addresses, to offer.
  static final ollama = Uri.parse('http://127.0.0.1:11434/v1'), llamaServer = Uri.parse('http://127.0.0.1:8080/v1');

  @override
  String get label => '$model at ${base.host}:${base.port}';

  @override
  Future<AutomodAiReview?> review(String text, Verdict v) async {
    if (_closed || !local(base)) return null;
    try {
      final req = await _http().postUrl(base.replace(path: '${base.path.replaceAll(RegExp(r'/+$'), '')}/chat/completions')).timeout(const Duration(seconds: 5));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'model': model,
        'temperature': 0,
        'max_tokens': 80,
        'messages': [
          {'role': 'system', 'content': automodAiQuestion},
          {'role': 'user', 'content': automodAiPrompt(text, v)},
        ],
      }));
      final res = await req.close().timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      final body = jsonDecode(await res.transform(utf8.decoder).join()) as Map;
      final said = ((body['choices'] as List).first as Map)['message']['content'];
      return automodAiRead(said is String ? said : null);
    } catch (_) {
      return null;
    }
  }

  /// The models the server has, by name; empty where it can't be reached.
  Future<List<String>> models() async {
    if (_closed || !local(base)) return const [];
    final transient = _ownsClient && _client == null;
    final client = transient ? HttpClient() : _http();
    var ok = false;
    try {
      final req = await client.getUrl(base.replace(path: '${base.path.replaceAll(RegExp(r'/+$'), '')}/models')).timeout(const Duration(seconds: 3));
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) {
        await res.drain<void>();
        ok = true;
        return const [];
      }
      final body = jsonDecode(await res.transform(utf8.decoder).join()) as Map;
      ok = true;
      return [for (final m in body['data'] as List) if (m is Map && m['id'] is String) m['id'] as String];
    } catch (_) {
      return const [];
    } finally {
      if (transient) client.close(force: !ok);
    }
  }
}

/// Which model a moderator's device asks, as they chose it (kept in the app's choices), and each held message's
/// answer once asked. Where a space's rules say `act`, it asks of what is held there as it comes, and lets through
/// what the model calls fine ([watch]).
class AutomodAssistant extends ChangeNotifier {
  AutomodAssistant({bool? appleDevice}) : appleDevice = appleDevice ?? LocalAi.appleDevice;
  static final AutomodAssistant instance = AutomodAssistant();

  /// Which local model providers the device offers.
  final bool appleDevice;

  /// Where the choice is kept: `automod_ai` (off, qwen, server), `automod_ai_url`, `automod_ai_model`.
  String Function(String key, String fallback)? _choice;
  void Function(String key, String value)? _set;

  void start({required String Function(String key, String fallback) choice, required void Function(String key, String value) set}) {
    _choice = choice;
    _set = set;
    _changedReviewer();
  }

  String get kind => _choice?.call('automod_ai', 'off') ?? 'off';
  Uri get server => Uri.tryParse(_choice?.call('automod_ai_url', '') ?? '') ?? LocalServerReviewer.ollama;
  String get model => _choice?.call('automod_ai_model', '') ?? '';

  /// Asks nothing, the app's own model, or a server on this computer ([url] and [model]); a server elsewhere is refused.
  bool choose(String kind, {Uri? url, String? model}) {
    final set = _set;
    if (set == null || !const {'off', 'apple', 'qwen', 'server'}.contains(kind)) return false;
    if (kind != 'off' && (kind == 'apple') != appleDevice) return false;
    if (kind == 'server' && (url == null || !LocalServerReviewer.local(url) || (model ?? '').isEmpty)) return false;
    set('automod_ai', kind);
    if (url != null) set('automod_ai_url', '$url');
    if (model != null) set('automod_ai_model', model);
    _changedReviewer();
    return true;
  }

  // An answer from a former reviewer must not be displayed or automatically
  // release a message after changing providers or switching reviews off.
  int _generation = 0;
  LocalServerReviewer? _serverReviewer;

  void _closeServerReviewer() {
    _serverReviewer?.close();
    _serverReviewer = null;
  }

  LocalServerReviewer _serverReviewerFor(Uri base, String model) {
    final cur = _serverReviewer;
    if (cur != null && cur.base == base && cur.model == model) return cur;
    _closeServerReviewer();
    return _serverReviewer = LocalServerReviewer(base, model);
  }

  void _changedReviewer() {
    _generation++;
    _closeServerReviewer();
    _asking.clear();
    _opinions = Expando();
    notifyListeners();
  }

  @override
  void dispose() {
    _closeServerReviewer();
    super.dispose();
  }

  /// The model asked; null where none is chosen, or the one chosen isn't on this device.
  AutomodReviewer? get reviewer {
    switch (kind) {
      // Preserve opt-in across upgrades without starting a legacy local server.
      case 'apple' || 'qwen' || 'server' when appleDevice:
        _closeServerReviewer();
        return const AppleReviewer();
      case 'qwen' when Qwen.deviceRunsIt:
        _closeServerReviewer();
        return const QwenReviewer();
      case 'server' when model.isNotEmpty && LocalServerReviewer.local(server):
        return _serverReviewerFor(server, model);
      default:
        _closeServerReviewer();
        return null;
    }
  }

  /// For a test: the model asked, whatever is chosen.
  @visibleForTesting
  AutomodReviewer? debugReviewer;

  AutomodReviewer? get _asks => debugReviewer ?? reviewer;

  // IDs are local to a room. Scope the answer to the actual message version,
  // and let its answer go when the room lets the message go.
  var _opinions = Expando<({AutomodAiReview? answer})>();
  final Map<HangoutMessage, Future<AutomodAiReview?>> _asking = {};

  /// What the model made of [h]; null where it hasn't been asked, or couldn't answer.
  AutomodAiReview? opinionOf(HeldMessage h) => _opinions[h.message]?.answer;

  /// Whether [h] is being asked of now.
  bool asking(HeldMessage h) => _asking.containsKey(h.message);

  /// Asks the model of [h], once for each version of it.
  Future<AutomodAiReview?> ask(HeldMessage h) {
    final k = h.message, r = _asks;
    final known = opinionOf(h);
    if (known != null) return Future.value(known);
    if (r == null) return Future.value();
    final pending = _asking[k];
    if (pending != null) return pending;
    final generation = _generation;
    final answer = _asking[k] = r.review(automodTextOf(h.message), h.verdict).then((a) {
      if (generation != _generation) return null;
      _asking.remove(k);
      // An unavailable model can be retried by hand. Automatic review should
      // not ask it again on every unrelated change to the room.
      _opinions[k] = (answer: a);
      notifyListeners();
      return a;
    });
    notifyListeners();
    return answer;
  }

  /// Where [room]'s rules say `act` and this device may review there: asks of each held message as it comes, and lets
  /// through what the model calls fine. Never takes anything away.
  void watch(HangoutRoom room) => room.addListener(() => _act(room));

  void _act(HangoutRoom room) {
    if (!room.hasHeld || _asks == null || room.automod.ai != AutomodAi.act || !room.mayReview) return;
    for (final h in room.reviewable) {
      if (_opinions[h.message] != null || asking(h)) continue;
      unawaited(ask(h).then((a) {
        if (a?.answer != AutomodAiCall.fine || room.automod.ai != AutomodAi.act || opinionOf(h) != a || !room.mayReview) return;
        final still = room.reviewable.where((x) => identical(x.message, h.message)).firstOrNull;
        if (still != null) unawaited(room.approve(still));
      }));
    }
  }
}
