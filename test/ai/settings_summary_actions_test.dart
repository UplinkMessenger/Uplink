// Settings for summaries: sharing them between a computer and a phone, and choosing, downloading or removing a model.
// No model runs and nothing is downloaded; lib/ai/qwen.dart is given an empty folder and a made-up state.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ai/summaries.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../support/list_harness.dart';
import '../support/settings_actions.dart';

class _PairedPhone extends Fake implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

void main() {
  final q = Qwen.instance;
  late AppState app;
  late SettingsModel model;
  late Directory data;
  final oldSms = Sms.calls;
  final oldStatus = Summaries.instance.status;
  final oldFolder = Qwen.folder;
  final oldInference = Qwen.debugInference;
  final oldSync = SummarySync.debugInstance;
  void sync({required bool desktop}) {
    SummarySync.debugInstance = SummarySync(desktop: desktop, account: () => null, send: (_) async => false);
  }

  setUp(() {
    ListPhone([]).install();
    app = AppState();
    model = SettingsModel(app);
    sync(desktop: true);
    data = Directory.systemTemp.createTempSync('uplink-summary-settings-');
    Qwen.folder = data.path;
    Qwen.debugInference = true;
    q.debugReset(state: QwenState.absent);
    Summaries.instance.status = 'unavailable';
  });
  tearDown(() {
    model.dispose();
    Sms.calls = oldSms;
    Summaries.instance.status = oldStatus;
    SummarySync.debugInstance = oldSync;
    Qwen.debugInference = oldInference;
    Qwen.folder = oldFolder;
    q.debugReset();
    data.deleteSync(recursive: true);
  });
  Future<void> show(WidgetTester tester) async {
    final page = settingsSectionsOn(SettingsWhere.phone).firstWhere((s) => s.id == 'messages');
    await drawSettings(
      tester,
      ListenableBuilder(
        listenable: Listenable.merge([q, model]),
        builder: (context, _) => SingleChildScrollView(child: Column(children: page.page(context, model))),
      ),
      app: app,
      size: const Size(560, 1900),
    );
  }

  Future<void> finish(WidgetTester tester) async {
    // The model manager persists choices using asynchronous file operations.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    for (var i = 0; i < 100 && q.busy; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await settle(tester);
    expect(q.busy, isFalse);
    expect(q.error, isNull);
  }

  testWidgets('an unpaired desktop can switch on sharing of locally generated summaries', (tester) async {
    Summaries.instance.status = 'available';
    await show(tester);
    final send = find.descendant(of: keyed('summary-send'), matching: find.byType(GlacierSwitch));
    expect(tester.widget<GlacierSwitch>(send).checked, isFalse);
    await press(tester, send);
    expect(app.flag(SummarySync.sendKey), isTrue);
    expect(find.text('Summaries are generated on your devices.'), findsOneWidget);
  });
  testWidgets('a paired device without its own network cannot claim to share its summaries', (tester) async {
    Summaries.instance.status = 'downloading';
    Sms.calls = _PairedPhone();
    app.setFlag(SummarySync.sendKey, true);
    await show(tester);
    expect(keyed('summary-send'), findsNothing);
    expect(find.textContaining('Apple Intelligence is still fetching'), findsOneWidget);
    expect(find.text('This device is preparing its local model.'), findsNothing);
  });
  testWidgets('a phone can display matching desktop summaries until the user opts out', (tester) async {
    sync(desktop: false);
    Qwen.debugInference = false;
    await show(tester);
    expect(keyed('summary-send'), findsNothing);
    expect(find.textContaining('can display matching desktop summaries'), findsOneWidget);
    final receive = find.descendant(of: keyed('summary-receive'), matching: find.byType(GlacierSwitch));
    expect(tester.widget<GlacierSwitch>(receive).checked, isTrue);
    await press(tester, receive);
    expect(app.flag(SummarySync.receiveKey), isFalse);
    expect(find.textContaining('has no on-phone model'), findsOneWidget);
  });
  testWidgets('an unavailable model explains how to choose a lightweight model and reports download progress', (tester) async {
    q.debugReset(state: QwenState.downloading, got: 1024 * 1024);
    await show(tester);
    expect(find.textContaining('Choose Lightweight under Summary quality'), findsWidgets);
    final row = keyed('qwen-qwen25');
    expect(find.descendant(of: row, matching: find.textContaining(' of ')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Stop')), findsOneWidget);
    expect(keyed('qwen-delete-qwen25'), findsNothing);
  });
  testWidgets('Automatic can switch to an installed lightweight model without downloading anything', (tester) async {
    await tester.runAsync(() async {
      q.debugReset(state: QwenState.ready);
      await q.useForSummaries(null);
    });
    expect(q.summaryModel, isNull);
    await show(tester);
    await press(tester, keyed('summary-quality'));
    await selectText(tester, 'Lightweight');
    await finish(tester);
    expect(q.summaryModel, QwenModel.qwen25);
    expect(q.active, QwenModel.qwen25);
    expect(File('${data.path}/models/summaries').readAsStringSync(), QwenModel.qwen25.file);
  });
  testWidgets('a model in use only for summaries is a row that says Resume, and says what a larger one costs in Summary quality', (tester) async {
    final target = QwenModel.qwen35Nine;
    Directory('${data.path}/models').createSync();
    final partial = File('${data.path}/models/${target.file}.part')..writeAsStringSync('test');
    q.debugReset();
    await tester.runAsync(q.look);
    expect(q.partialBytes(target), 4);
    await show(tester);
    final row = tester.widget<SettingRow>(keyed('qwen-${target.name}'));
    expect(row.onPress, isNotNull);
    expect(find.descendant(of: keyed('qwen-${target.name}'), matching: find.text('Resume')), findsOneWidget);
    await press(tester, keyed('summary-quality'));
    expect(find.textContaining('Uses more CPU, memory and battery'), findsWidgets);
    expect(find.textContaining(RegExp('Qwen2.5 1.5B.*CPU')), findsNothing, reason: 'Lightweight costs little');
    await popPage(tester);
    expect(q.summaryModel, isNull);
    expect(partial.readAsStringSync(), 'test');
  });
  testWidgets('removing an unfinished model needs confirmation and only deletes the selected partial file', (tester) async {
    Directory('${data.path}/models').createSync();
    final one = File('${data.path}/models/${QwenModel.qwen25.file}.part')..writeAsStringSync('first');
    final two = File('${data.path}/models/${QwenModel.qwen35Two.file}.part')..writeAsStringSync('second');
    Qwen.debugInference = false;
    // Built-in AI devices can still manage previous downloads. Other
    // desktops use their normal model manager for the same partial files.
    if (!Qwen.canManageFiles) Qwen.debugInference = true;
    q.debugReset();
    await tester.runAsync(q.look);
    await show(tester);
    if (!Qwen.deviceRunsIt) expect(find.byWidgetPredicate((w) => w is PaneSection && w.title == 'Previous downloads'), findsOneWidget);
    await press(tester, keyed('qwen-delete-qwen25'));
    expect(find.textContaining('Delete Qwen2.5 1.5B from this device?'), findsOneWidget);
    await popPage(tester);
    expect(one.existsSync(), isTrue);
    await press(tester, keyed('qwen-delete-qwen25'));
    await selectText(tester, 'Delete');
    await finish(tester);
    expect(one.existsSync(), isFalse);
    expect(two.readAsStringSync(), 'second');
    expect(keyed('qwen-delete-qwen25'), findsNothing);
  });
  testWidgets('selecting Ollama when unavailable reports the requirement and keeps automatic summaries', (tester) async {
    await show(tester);
    await press(tester, keyed('summary-quality'));
    await HttpOverrides.runZoned(() async {
      await selectText(tester, 'Ultra · Ollama');
      await finish(tester);
    }, createHttpClient: (_) => throw const SocketException('Offline fixture'));
    expect(q.usingOllama, isFalse);
    expect(q.summaryModel, isNull);
    expect(find.text('Start Ollama with Qwen 3.5 27B installed.'), findsOneWidget);
  });
}
