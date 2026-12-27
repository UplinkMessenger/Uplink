import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// Android's side of the app, read as text (performance audit 6, batch "android"): there is no Android here to run it
/// on. What a conversation, a signature or a reading of the list waits behind (android1), what an arriving text does on
/// the thread the app is drawn on (android3), and what the home screen's widgets ask for that none of them shows
/// (android4). What decides is run by the phone's own tests: LanesTest.kt, GmReadingTest.kt, InTurnTest.kt and UnreadTest.kt
/// (android/app/src/test). Each number is printed as `PERF|<finding>|<what>|<number>|<unit>`.
///
///   flutter test --no-pub test/perf_audit6_android_test.dart

const _kt = 'android/app/src/main/kotlin/com/infamousvague/ghostmessaging';

/// A file of the app's Android side without its notes: a line that is only a note says nothing of what is done.
String _code(String name) => File('$_kt/$name').readAsLinesSync().where((l) => !l.trimLeft().startsWith(RegExp(r'//|\*|/\*'))).join('\n');

/// What is between [from] and the next [to] in [text].
String _between(String text, String from, String to) {
  final at = text.indexOf(from), end = text.indexOf(to, at + from.length);
  expect(at, isNonNegative, reason: from);
  expect(end, isNonNegative, reason: to);
  return text.substring(at, end);
}

/// Dart's calls as MainActivity answers them: each by its name, with all that is written for it.
Map<String, String> _calls() {
  final out = <String, String>{};
  String? name;
  for (final line in _between(_code('MainActivity.kt'), 'when (call.method) {', 'else -> result.notImplemented()').split('\n')) {
    name = RegExp(r'^ {16}"(\w+)"\s*->').firstMatch(line)?[1] ?? name;
    if (name != null) out[name] = '${out[name] ?? ''}$line\n';
  }
  expect(out.length, greaterThan(150));
  return out;
}

/// The calls [Lanes] keeps under [name], where it keeps such a list.
List<String> _lane(String name) {
  final list = RegExp('val $name = setOf\\(([^)]*)\\)').firstMatch(_code('Lanes.kt'))?[1] ?? '';
  return [for (final m in RegExp(r'"(\w+)"').allMatches(list)) m[1]!];
}

void _perf(String finding, String what, int number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

void main() {
  group('android1: the thread nearly every call is answered on', () {
    // Late: read by the first test that asks, for what is checked as they are read may only be checked inside one.
    late final calls = _calls();
    // Each is answered by a block of its own, `bg { … }`; the thread it is done on is the one Lanes gives its name.
    late final shared = {for (final MapEntry(:key, :value) in calls.entries) if (RegExp(r'\bbg \{').hasMatch(value) && !_lane('THINKS').contains(key) && !_lane('SENDS').contains(key)) key: value};

    test('what the phone\'s model is asked, and what is sent, on the thread the texts are read on', () {
      final thinks = shared.keys.where((k) => shared[k]!.contains(RegExp(r'Summaries\.|SmartReplies\.')));
      final sends = shared.keys.where((k) => shared[k]!.contains(RegExp(r'\bSender\.|GmBridge\.sendGroup')));
      _perf('android1', 'kinds of call to the phone\'s model that hold the thread chats are read on', thinks.length, 'calls');
      _perf('android1', 'kinds of send that hold the thread chats are read on', sends.length, 'calls');
      expect(thinks, isEmpty);
      // The offer of a key writes down that it went, once it has: it keeps its place among what is read and written there.
      expect(sends, ['e2eOffer']);
    });

    test('a call that Lanes knows by name is one of the calls it answers', () {
      final named = [..._lane('THINKS'), ..._lane('SENDS'), ..._lane('READS'), ..._lane('HOLDS')];
      expect(named.length, greaterThan(20));
      expect(named.toSet(), hasLength(named.length), reason: 'each in one place only');
      for (final name in named) {
        expect(calls[name], matches(RegExp(r'\bbg \{')), reason: name);
      }
    });

    test('a voice message stops the microphone at once, not when it is its turn to go', () {
      final send = calls['voiceSend']!;
      expect(send, contains('FutureTask { Voice.stop() }'));
      expect(send.indexOf('io.execute('), inExclusiveRange(0, send.indexOf('bg {')));
      expect('Voice.stop()'.allMatches(send), hasLength(1));
    });

    test('words put away as they are sent stay until what is sent before them has gone', () {
      // The rest is LanesTest.kt's. Words still being typed, and a draft with nothing in it, wait for nothing.
      final draft = calls['setDraft']!, drop = calls['netTextDrop']!;
      final waits = draft.indexOf('if (text.isBlank() && store.hasDraft(t)) lanes.allSent()');
      expect(waits, inExclusiveRange(draft.indexOf('bg {'), draft.indexOf('store.setDraft(')));
      expect(drop.indexOf('lanes.allSent()'), inExclusiveRange(drop.indexOf('bg {'), drop.indexOf('Friends.dropRow(')));
    });

    test('what is made ready for Dart on the thread the app is drawn on', () {
      final on = _between(_code('MainActivity.kt'), 'fun on(executor', 'fun bg(work');
      final packed = 'main.post { result.'.allMatches(on).length;
      _perf('android1', 'kinds of answer (one that worked, one that failed) packed up on the thread the app is drawn on', packed, 'answers');
      expect(packed, 0);
      // What the app is told of by itself is another matter: that goes from the drawing thread alone.
      expect(on, isNot(contains('events')));
    });
  });

  group('android3: a text arriving', () {
    test('what is read to say it came', () {
      final incoming = _between(_code('Notifier.kt'), 'fun incoming(context: Context, thread: Long)', 'manager(context).notify(');
      // Count every full read, including one that omitted the limit and would get Store's default.
      final reads = RegExp(r'\.messages\s*\(([^)]*)\)').allMatches(incoming).map((m) => m[1]!.replaceAll(RegExp(r'\s+'), ''));
      expect(reads, ['thread,PhoneActions.lineLimit']);
      expect(_code('PhoneActions.kt'), contains(RegExp(r'\blineLimit\b[^\n]*Core\.ask\("notice_limits"\)\s*\{\s*\}\.int\b')));
      final limit = core.noticeLimits().lines;
      expect(limit, 8, reason: 'the last few it shows');
      // SMS and MMS each use this limit before the merged page is trimmed. The icon needs a separate
      // full read only where Google Messages has its own messages to match against Android's (Store.unread).
      final messages = _between(_code('Store.kt'), 'fun messages(thread: Long', 'fun unread(thread: Long');
      expect(r'date DESC LIMIT $limit'.allMatches(messages), hasLength(2));
      expect(messages, contains('withBridgedMessages(thread, out, limit)'));
      _perf('android3', 'notification page size for a chat without Google Messages', limit, 'messages');
      // How many are unread in all, for the app's icon, is counted from what stands beside the words (UnreadTest.kt).
      expect(incoming, contains('.setNumber(store.unread(thread, 300)'));
      expect(_between(_code('Store.kt'), 'fun unread(thread: Long', 'fun recentInbox('), isNot(contains('"body"')));
    });

    test('what is done for it on the thread the app is drawn on, once it is kept', () {
      final receive = _between(_code('Messaging.kt'), 'class SmsDeliverReceiver', 'class MmsPushReceiver');
      final kept = receive.substring(receive.indexOf('store.insertSmsInbox('));
      final worker = kept.indexOf('goAsync()');
      final onMain = worker < 0 ? kept : kept.substring(0, worker);
      const steps = ['E2eCrypto.keyIn(', 'E2e.received(', 'GhostMark.has(', 'store.threadOfSms(', 'Backgrounds.isGhostText(', 'store.setArchived(', 'Notifier.incoming(', 'E2e.arrived(', 'DeskService.sync(', 'Bus.changed(', 'Codes.arrived('];
      // Each is still done, once, in this order.
      final at = [for (final s in steps) kept.indexOf(s)];
      expect(at, everyElement(isNonNegative));
      expect(at, [...at]..sort());
      final left = steps.where(onMain.contains).toList();
      _perf('android3', 'steps taken for an arriving text on the thread the app is drawn on, after it is kept', left.length, 'steps');
      // What it brought is written down there, before the app can read any of it. That it came is said elsewhere, in its turn
      // (InTurnTest.kt): its notification, which can mean reading every contact, and all that followed it.
      expect(left, steps.takeWhile((s) => s != 'Notifier.incoming('));
    });

    test('the app goes on while it is said, and neither leaves up what is read meanwhile nor ends in the middle', () {
      final calls = _calls();
      for (final name in ['markRead', 'deleteThread', 'deleteThreads', 'setOpenThread']) {
        expect(calls[name], contains('Notifier.putAway(applicationContext, t'), reason: name);
        expect(calls[name], isNot(contains(RegExp(r'Notifier\.(seen|cancel)\('))), reason: name);
      }
      expect(calls['restartApp'], contains('if (InTurn.texts.busy)'));
    });
  });

  group('android4: the home screen\'s widgets', () {
    test('what is asked for a row that no widget shows', () {
      final widgets = _code('GhostWidgets.kt');
      expect(widgets, isNot(contains('"heard"')), reason: 'none of them shows what someone last wrote apart from the last words');
      // Every reading of the list they make, wherever in the file it stands.
      final reads = RegExp(r'\bconversationsPage\s*\(([^)]*)\)').allMatches(widgets);
      expect(reads, isNotEmpty);
      for (final read in reads) {
        expect(read[1], matches(RegExp(r'\bheard\s*=\s*false\b')), reason: 'a widget must opt out on every page');
      }
      // Check the store passes the caller's choice to Rust and only requests the extra row on its say-so.
      final store = _code('Store.kt');
      final page = _between(store, 'fun conversationsPage(', 'private fun latestHeard(');
      expect(page, contains('"sms_head_hints"'));
      expect(page, contains(RegExp(r'\bflag\(\s*heard\s*\)')));
      expect(RegExp(r'\b(?:latestHeard|readLatestHeard)\s*\(').allMatches(page), hasLength(1));
      final guard = RegExp(r'if\s*\(\s*(\w+)\s*\)\s*latestHeard\s*\(').firstMatch(page)?[1];
      expect(guard, isNotNull);
      expect(page, contains(RegExp('val\\s+$guard\\s*=\\s*\\w+\\.flag\\(\\)')));
      // An unnamed, single recipient is the case where a normal list really does ask for that row.
      bool needsRow(bool heard) => core.smsHeadHints(addresses: const ['415'], heard: heard, named: false).hear;
      expect(needsRow(true), isTrue);
      final asks = 'resolver.query('.allMatches(_between(store, 'private fun readLatestHeard(', 'private fun latestSnippet(')).length;
      expect(asks, isPositive);
      final asked = needsRow(false) ? asks : 0;
      _perf('android4', 'questions to Android, for each conversation a widget reads with someone not in the contacts, about something no widget shows', asked, 'questions');
      expect(asked, 0);
    });

    test('how often they are read and drawn again as a chat is opened', () {
      // Opening it takes its notification down, and reading it marks it read.
      final calls = _calls();
      final draws = [
        for (final name in ['setOpenThread', 'markRead'])
          if (calls[name]!.contains(RegExp(r'Notifier\.(seen|putAway)\(applicationContext, t(?!, redraw = false)'))) name,
      ];
      _perf('android4', 'times every widget is read and drawn again as one chat is opened', draws.length, 'times');
      // Opened, nothing they show has changed. Read, it has; and whatever else did, they are drawn again as the app is left.
      expect(draws, ['markRead']);
      expect(calls['setOpenThread'], isNot(contains('store.')));
      expect(_between(_code('MainActivity.kt'), 'override fun onPause() {', 'super.onPause()'), contains('GhostWidgets.refresh(this)'));
    });
  });
}
