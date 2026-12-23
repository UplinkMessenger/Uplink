// Run as a separate Flutter release entry point with a synthetic inbox.
// Keep the same UI and Flutter engine for both backends. See docs/rust-port/search-v1.md.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/compute/search_factory.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides;
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/nav_style.dart';
import 'package:ghost_messaging/ui/shell.dart';
import 'package:glacier/glacier.dart';

class _Phone implements SmsCalls, PhoneSide {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    return switch (method) {
          'conversationsPage' => {'items': [], 'next': null},
          'archivedCount' => 0,
          'prefs' || 'arriving' => <String, String>{},
          'messages' || 'searchContacts' => [],
          'status' => {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true},
          _ => null,
        }
        as T?;
  }
}

class _Network extends InboxNetwork {
  _Network(this.chats, this.histories);
  @override
  final id = 'telegram';
  @override
  final name = 'Telegram';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@synthetic';
  @override
  final List<InboxChat> chats;
  final Map<String, List<InboxMessage>> histories;
  @override
  List<InboxMessage> messagesOf(String chatId) => histories[chatId]!;
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async => throw StateError('unexpected send');
  @override
  Future<void> markRead(String chatId) async => throw StateError('unexpected read');
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

final mode = Platform.environment['UPLINK_BENCH'];
final rust = mode == 'rust';
final inline = mode == 'inline';
final binding = WidgetsFlutterBinding.ensureInitialized();
final timings = <ui.FrameTiming>[];
final samples = <List<int>>[];
final complete = StreamController<MessageReply>.broadcast();

class _Measured implements MessageWorker {
  _Measured(SearchInput input) : inner = platformSearch!(input, native: rust) {
    if (input.length != 50010) throw StateError('unexpected size ${input.length}');
  }
  final MessageWorker inner;
  @override
  void cancel() => inner.cancel();
  @override
  void close() => inner.close();
  @override
  Future<MessageReply?> find(MessageQuery query) async {
    final r = await inner.find(query);
    if (r != null) complete.add(r);
    return r;
  }
}

Element pick(bool Function(Element) matches) {
  Element? found;
  void visit(Element e) {
    if (matches(e)) {
      found = e;
      return;
    }
    if (found == null) e.visitChildren(visit);
  }

  visit(CommandPalette.live!.context as Element);
  return found ?? (throw StateError('control missing'));
}

Future<void> measure(int id, void Function() edit) async {
  final done = inline ? null : complete.stream.first;
  final start = Timeline.now;
  edit();
  final sync = Timeline.now - start;
  final r = done == null ? null : await done.timeout(const Duration(seconds: 12));
  final reply = Timeline.now - start;
  if (r != null && r.native != rust) throw StateError('unexpected fallback');
  await binding.endOfFrame;
  final frame = binding.platformDispatcher.frameData.frameNumber;
  final drawn = Timeline.now - start;
  final rows = CommandPalette.live!.rows;
  if (r != null && rows.length != r.slots.length) throw StateError('unexpected result');
  // Verify what was published even for the synchronous palette. The synthetic
  // workload assigns a unique (flight, seat) to each title.
  int position(String label) {
    if (label == 'Missing boarding pass') return 30;
    final m = RegExp(r'flight (\d+), seat (\d+)').firstMatch(label)!;
    return 30 * int.parse(m[1]!) + int.parse(m[2]!);
  }

  samples.add([id, start, sync, reply, drawn, frame, r?.total ?? -1, for (final row in rows) position(row.command.label)]);
}

Future<void> main() async {
  if (!{'inline', 'dart', 'rust'}.contains(mode)) throw ArgumentError('Set UPLINK_BENCH to inline, dart or rust');
  binding.platformDispatcher.onError = (error, stack) {
    stderr.writeln('$error\n$stack');
    exit(6);
  };
  FlutterError.onError = (e) {
    stderr.writeln('UI error $e');
    exit(5);
  };
  binding.addTimingsCallback(timings.addAll);
  Sms.calls = _Phone();
  final histories = {
    for (var c = 0; c < 1667; c++)
      '$c': [
        for (var i = 1; i <= 30; i++)
          InboxMessage(
            id: '$i',
            text: 'Boarding pass for flight $c, seat $i. Please meet at the gate.',
            date: DateTime.utc(2026).add(Duration(seconds: 31 * c + i)),
            mine: false,
          ),
      ],
  };
  final net = _Network([
    for (final id in histories.keys) InboxChat(network: 'telegram', id: id, title: 'Harbor', date: DateTime.utc(2026), group: true),
  ], histories);
  Inbox.instance = Inbox.of([net]);
  PluginRegistry.instance = PluginRegistry(const []);
  final sheet = await loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css']);
  installSettingsStyles(sheet);
  final state = AppState()
    ..setTheme('dark')
    ..set(NavStyle.pref, NavStyle.rail.name);
  if (!inline) CommandPalette.debugSearchWorker = (input, {required native}) => _Measured(input);
  runApp(
    AppScope(
      state: state,
      child: WidgetsApp(
        color: const Color(0xff4f5bd5),
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
        builder: (context, child) => GlacierTheme(
          sheet: sheet,
          attrs: ghostAttrs(state, 'desktop'),
          child: InkOverrides(child: GlacierToastProvider(child: child!)),
        ),
        home: const AppShell(),
      ),
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 800));
  AppShellState.live!.quickSwitch();
  await Future<void>.delayed(const Duration(milliseconds: 500));
  final tab = pick((e) => e.widget.key == const ValueKey('command-filter-messages')).widget as GlacierPressable;
  if (inline) {
    // The original scanner has no completion signal. Only compare warm edits.
    tab.onPressed!();
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!CommandPalette.live!.rows.first.command.label.contains('flight 1666, seat 30.')) throw StateError('incomplete scan');
  } else {
    await measure(-1, tab.onPressed!);
  }
  final field = (pick((e) => e.widget is EditableText) as StatefulElement).state as EditableTextState;
  var id = 0;
  for (var run = 0; run < 7; run++) {
    for (final term in ['b', 'bo', 'board', 'pass', 'flight 1', 'harbor gate', 'excluded', 'missing']) {
      await Future<void>.delayed(const Duration(milliseconds: 70));
      await measure(
        id++,
        () => field.updateEditingValue(
          TextEditingValue(
            text: term,
            selection: TextSelection.collapsed(offset: term.length),
          ),
        ),
      );
    }
  }
  histories['0']!.last = InboxMessage(id: '30', text: 'Missing boarding pass', date: DateTime.utc(2026), mine: false);
  if (!inline) {
    await measure(-2, () => net.notifyChat('0'));
    if (CommandPalette.live!.rows.single.command.label != 'Missing boarding pass') throw StateError('refresh failed');
  }
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  final frames = {for (final t in timings) t.frameNumber: t};
  int raster(List<int> sample) => frames[sample[5]]!.timestampInMicroseconds(ui.FramePhase.rasterFinish) - sample[1];
  final warm = samples.where((s) => s[0] >= 8).toList();
  int p95(int Function(List<int>) read) {
    final times = warm.map(read).toList()..sort();
    return times[(times.length * .95).ceil() - 1];
  }

  if (samples.length != (inline ? 56 : 58) || samples.any((s) => !frames.containsKey(s[5]) || raster(s) < s[3])) {
    throw StateError('Missing frame or mismatched clock');
  }
  final data = jsonEncode({
    'mode': mode,
    if (!inline) 'coldUs': raster(samples.first),
    'p95EditUs': p95((s) => s[2]),
    if (!inline) 'p95WorkerUs': p95((s) => s[3]),
    'p95ToRasterUs': p95(raster),
    'p95BuildUs': p95((s) => frames[s[5]]!.buildDuration.inMicroseconds),
    'p95RasterUs': p95((s) => frames[s[5]]!.rasterDuration.inMicroseconds),
    if (!inline) 'refreshUs': raster(samples.last),
    'peakRss': ProcessInfo.maxRss,
    'samples': samples,
    'frames': [
      for (final t in timings)
        [
          t.frameNumber,
          t.timestampInMicroseconds(ui.FramePhase.rasterFinish),
          t.buildDuration.inMicroseconds,
          t.rasterDuration.inMicroseconds,
        ],
    ],
  });
  stdout.writeln('PALETTE $data');
  await stdout.flush();
  exit(0);
}
