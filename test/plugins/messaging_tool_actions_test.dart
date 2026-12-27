// The built-in plugins as pressed in a chat: message shortcuts, unknown senders, translation, reminders, reply
// summaries, captions, watch together and image embeds (lib/plugins/). CI runs it on a Mac too
// (tool/ci/optional_tests.dart).

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/summary_language.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show Pick;
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/plugins/replies.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/plugins/actions.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/live_captions.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/plugins/shown_store.dart';
import 'package:ghost_messaging/plugins/soundboard.dart';
import 'package:ghost_messaging/plugins/strangers.dart';
import 'package:ghost_messaging/plugins/translate.dart';
import 'package:ghost_messaging/plugins/watch_together.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/files/ui/file_actions.dart' show showFileMenu;
import 'package:ghost_messaging/ui/chat/translated_card.dart';
import 'package:ghost_messaging/voice/captions.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/voice/watch_together.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:uplink_crypto/signer.dart' show KeysSigner;

import 'pack_plugin_test.dart' show Recorder;
import 'translate_test.dart' show FakeHost;
import '../voice/spotify_music_test.dart' show Device;
import '../support/list_harness.dart';
import '../support/spotify_stand_ins.dart' show FakeHub;

class _Phone implements SmsCalls, PhoneSide {
  final previous = Sms.calls;
  final events = <String, List<Map>>{};
  bool blockError = false;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (arguments is Map) (events[method] ??= []).add(arguments);
    if (method == 'translate') return {'state': 'done', 'text': 'Good morning', 'from': 'es'} as T;
    if (['addEvent', 'openMap', 'openLink', 'addContact'].contains(method)) return false as T;
    if (method == 'setBlocked' && blockError) throw StateError('unavailable');
    return previous.invokeMethod<T>(method, arguments);
  }
}

class _Languages extends FakeHost {
  _Languages() : super({});
  final deleted = <String>[];
  @override
  Future<bool> model(String tag, {bool delete = false, bool wifiOnly = true}) async {
    if (delete) deleted.add(tag);
    return true;
  }

  @override
  Future<List<DeviceLanguage>> languages() async => [
    const DeviceLanguage('en', downloaded: true),
    if (!deleted.contains('es')) const DeviceLanguage('es', downloaded: true),
  ];
}

void main() {
  late AppState app;
  late ListPhone phone;
  late _Phone calls;
  final registry = PluginRegistry.instance;
  final textHost = PluginRegistry.textHost;
  final shown = ShownStore.instance;
  const apple = MethodChannel('ghost/local_ai');
  const place = CallPlace(space: 'call', spaceName: 'Studio');
  const captions = LiveCaptionsPlugin();
  const translate = TranslatePlugin();
  const sounds = SoundboardPlugin();
  const watch = WatchTogetherPlugin();
  late PluginRegistry reg;
  late AppStore store;

  setUp(() {
    app = AppState();
    phone = ListPhone(const [])..install();
    calls = _Phone();
    Sms.calls = calls;
    ShownStore.instance = ShownStore();
    Voice.instance.testApp = app;
    reg = PluginRegistry.instance = PluginRegistry(const [captions, translate, sounds, watch]);
    store = AppStore(app);
    for (final p in reg.plugins) {
      reg.setOn(p, store, true);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(apple, (call) async {
      if (call.method != 'translate') return null;
      return {'state': 'done', 'text': 'Good morning', 'from': 'es'};
    });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(apple, null);
    Voice.instance.own = [];
    Voice.instance.testApp = null;
    Voice.instance.session = null;
    WatchTogether.instance.followSession(null);
    CallCaptions.instance.follow();
    CallCaptions.translate = null;
    PluginRegistry.instance = registry;
    PluginRegistry.textHost = textHost;
    ShownStore.instance = shown;
    TranslatePlugin.asked.clear();
    Sms.calls = calls.previous;
    await Circles.instance.clear();
  });
  Future<void> open(WidgetTester t, Widget screen) async {
    await pumpScreen(t, await loadSheet(t), screen, app, size: const Size(500, 1300));
  }

  Future<void> tap(WidgetTester t, String text) async {
    final f = find.text(text).last;
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  testWidgets('Message shortcuts delegate dates, parcels, addresses and calls to the correct phone actions', (t) async {
    const plugin = ActionsPlugin();
    expect(plugin.adds, isNotEmpty);
    expect(plugin.reaches, isNotEmpty);
    final now = DateTime(2026, 4, 14, 8);
    final event = actionsIn('Tomorrow 17:45\n${'Planning ' * 10}', now).singleWhere((a) => a.kind == 'event');
    expect(event.at, DateTime(2026, 4, 15, 17, 45));
    final track = actionsIn('Tracking number 1Z999AA10123456784', now).singleWhere((a) => a.kind == 'track');
    await open(
      t,
      ActionChips(
        actions: [
          event,
          track,
          const MessageAction('map', 'Open the map', '45 Fifth Street'),
          const MessageAction('code', 'Copy code', '8420'),
          const MessageAction('call', 'Call office', '5550101'),
        ],
      ),
    );
    await tap(t, event.label);
    final calendar = calls.events['addEvent']!.single;
    expect(calendar['title'], endsWith('…'));
    expect(calendar['title'], hasLength(61));
    expect(calendar['title'], isNot(contains('\n')));
    expect(calendar['notes'], event.value);
    await tap(t, track.label);
    expect(calls.events['openLink']!.single['url'], track.value);
    await tap(t, 'Open the map');
    expect(calls.events['openMap']!.single['place'], '45 Fifth Street');
    await tap(t, 'Copy code');
    expect(phone.copied, ['8420']);
    await tap(t, 'Call office');
    expect(calls.events['dial']!.single['address'], '5550101');
    await close(t);
  });

  testWidgets('Saving and blocking an unknown sender surface unavailable native actions', (t) async {
    const p = StrangersPlugin();
    expect(p.adds, isNotEmpty);
    expect(p.reaches, isNotEmpty);
    final local = PluginRegistry([p])..setOn(p, store, true);
    final place = ComposerPlace(
      thread: 1,
      senders: const ['5550101'],
      text: '',
      contact: false,
      group: false,
      lastIn: 'Hi',
    );
    await open(
      t,
      Builder(builder: (context) => Column(children: local.widgets(Slots.aboveComposer, context, place, store))),
    );
    await tap(t, 'Save');
    expect(find.textContaining('No contacts app'), findsWidgets);
    calls.blockError = true;
    await tap(t, 'Block');
    expect(find.textContaining("Couldn't block"), findsWidgets);
    calls.blockError = false;
    await tap(t, 'Block');
    expect(calls.events['setBlocked'], hasLength(2));
    await tap(t, 'Not now');
    expect(local.prefsOf(p, store).flag('away_1', fallback: false), isTrue);
    await close(t);
  });

  testWidgets('Inline translations expose copy and both directions of the original text toggle', (t) async {
    const original = 'Hola, ¿cómo estás? ¿Vienes a la fiesta esta noche?';
    const answer = 'Hello, will you come to the party tonight?';
    const id = 'sms:4';
    final facts = MessageFacts(
      thread: 1,
      senders: const ['5550101'],
      text: original,
      contact: true,
      outgoing: false,
      id: id,
      network: 'sms',
    );
    PluginRegistry.textHost = FakeHost({original: const DeviceTranslation('done', text: answer, from: 'es')});
    await open(t, ShownWords(facts: facts, builder: (_, view) => Text(view?.bubble ?? original)));
    expect(find.text(answer), findsOneWidget);
    final host = Recorder();
    final prefs = reg.prefsOf(translate, store);
    List<PluginAction> menu() => TranslatePlugin.menu(facts, prefs);
    await menu().first.run(host);
    expect(host.did, ['copy $answer / Copied']);
    await menu().last.run(host);
    await settle(t);
    expect(find.text(original), findsOneWidget);
    expect(menu().last.label, 'Show translated');
    await menu().last.run(host);
    await settle(t);
    expect(find.text(answer), findsOneWidget);
    await close(t);
  });

  testWidgets('Translation explains why an unpaired device cannot manage phone languages', (t) async {
    final previous = Sms.standalone;
    Sms.standalone = true;
    addTearDown(() => Sms.standalone = previous);
    PluginRegistry.textHost = FakeHost({}, canTranslate: false);
    await open(t, pluginsScreen(reg, 'translate'));
    expect(find.text('Translation unavailable'), findsOneWidget);
    expect(find.text('Pair an Android phone to translate here.'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
    await close(t);
  });

  testWidgets('Language picker filters, toggles known languages and can restore the device language', (t) async {
    final host = _Languages();
    PluginRegistry.textHost = host;
    await open(t, pluginsScreen(reg, 'translate'));
    final prefs = reg.prefsOf(translate, store);
    Future<void> pick(String label) async {
      final option = find.byWidgetPredicate((w) => w is Pick && w.label == label);
      await t.ensureVisible(option);
      await t.pump();
      await t.tap(option);
      await settle(t);
    }

    await tap(t, 'Your language');
    await t.enterText(find.byType(EditableText), 'qwertylanguage');
    await settle(t);
    expect(find.textContaining('No language matches'), findsOneWidget);
    await t.enterText(find.byType(EditableText), 'Spanish');
    await settle(t);
    await pick('Spanish');
    expect(prefs.get('to'), 'es');
    await tap(t, 'Your language');
    await pick('Device language (English)');
    expect(prefs.get('to') ?? '', isEmpty);
    await tap(t, 'Languages you also read');
    await t.enterText(find.byType(EditableText), 'French');
    await settle(t);
    await pick('French');
    expect(TranslatePlugin.knownOf(prefs), contains('fr'));
    await pick('French');
    expect(TranslatePlugin.knownOf(prefs), isNot(contains('fr')));
    Navigator.of(t.element(find.byType(EditableText))).pop();
    await settle(t);
    if (Sms.texts) {
      await tap(t, 'Delete');
      expect(host.deleted, ['es']);
      expect(find.text('Delete'), findsNothing);
    }
    await close(t);
  });

  testWidgets('Promise reminders keep the exact message and destination without sending a reply', (t) async {
    final p = RepliesPlugin(now: () => DateTime(2026, 5, 7, 12));
    expect(p.adds, isNotEmpty);
    expect(p.reaches, isNotEmpty);
    final local = PluginRegistry([p])..setOn(p, store, true);
    const words = "I'll call you tomorrow at 5pm";
    final place = ComposerPlace(thread: 7, senders: const ['5550101'], text: '', title: 'Sam', lastOut: words);
    await open(
      t,
      Builder(builder: (context) => Column(children: local.widgets(Slots.aboveComposer, context, place, store))),
    );
    await t.tap(find.textContaining('You promised something'));
    await settle(t);
    final args = calls.events['remind']!.single;
    expect(args['thread'], 7);
    expect(args['title'], 'Follow up with Sam');
    expect(args['body'], words);
    expect(find.textContaining("Couldn't set the reminder"), findsWidgets);
    await close(t);
  });

  testWidgets('A reply summary is cleared when language changes and reports an unavailable result', (t) async {
    SummaryLanguage.bind(app);
    addTearDown(() => SummaryLanguage.bind(AppState()));
    LocalAi.instance.debugReset();
    String? reply = 'Tomorrow at five';
    LocalAi.debugCalls = (method, args) async => switch (method) {
      'status' => 'available',
      'summarize' => reply,
      _ => null,
    };
    addTearDown(() {
      LocalAi.debugCalls = null;
      LocalAi.instance.debugReset();
    });
    await open(
      t,
      const SmartReplyChips(rules: ['Sure'], catchUp: (text: 'Sam: Tomorrow at five', message: false, count: 4)),
    );
    await tap(t, 'Summarize 4 messages');
    expect(find.textContaining('Tomorrow at five'), findsWidgets);
    app.set(SummaryLanguage.key, 'de');
    await settle(t);
    expect(find.textContaining('Tomorrow at five'), findsNothing);
    reply = null;
    await tap(t, 'Summarize 4 messages');
    expect(find.textContaining("Couldn't sum that up"), findsWidgets);
    await close(t);
  });

  testWidgets('Caption controls show partial and translated final speech only during the call', (t) async {
    expect(captions.adds, isNotEmpty);
    expect(captions.reaches, isNotEmpty);
    final d = Device(FakeHub(), VoiceChannel.make('Studio'), 'local');
    await t.runAsync(d.join);
    addTearDown(d.leave);
    Voice.instance.session = d.session;
    final cc = CallCaptions.instance..follow();
    final host = Recorder();
    final controls = reg.actionsIn(Slots.callControls, place, store).map((e) => e.action);
    if (CallCaptions.supported) {
      await controls.singleWhere((a) => a.label == 'Show captions').run(host);
    } else {
      expect(controls.map((a) => a.label), isNot(contains('Show captions')));
      cc.setOn(true);
    }
    await d.session.deckHost.core.settled;
    expect(cc.on, isTrue);
    await open(
      t,
      Builder(builder: (context) => Column(children: reg.widgetsIn(Slots.callBanner, context, place, store))),
    );
    expect(find.byType(CaptionsPanel), findsOneWidget);
    d.session.onCaption!('friend', 'Buenos', false);
    await settle(t);
    expect(find.textContaining('Buenos', findRichText: true), findsOneWidget);
    d.session.onCaption!('friend', 'Buenos días', true);
    await settle(t);
    expect(find.textContaining('Good morning', findRichText: true), findsOneWidget);
    expect(cc.lines.single.words, 'Buenos días');
    expect(cc.lines.single.shown, 'Good morning');
    cc.setOn(false);
    await d.session.deckHost.core.settled;
    expect(cc.on, isFalse);
    await close(t);
  });

  testWidgets('Watch party notices distinguish unavailable files from reachable circle videos and let listeners stop', (
    t,
  ) async {
    expect(watch.adds, isNotEmpty);
    expect(watch.reaches, isNotEmpty);
    expect(sounds.reaches, isNotEmpty);
    expect(sounds.adds, isNotEmpty);
    expect(sounds.pitch, isNotEmpty);
    final d = Device(FakeHub(), VoiceChannel.make('Studio'), 'local');
    await t.runAsync(d.join);
    addTearDown(d.leave);
    Voice.instance.session = d.session;
    expect(WatchTogetherPlugin.onInCall(), isTrue);
    expect(SoundboardPlugin.onInCall(), isTrue);
    final session = WatchTogether.instance..followSession(d.session);
    final room = VoiceChannel(seed: 'c6' * 32, name: 'Films', kind: SpaceKind.files);
    final file = SpaceFile(
      id: 'd3' * 16,
      name: 'Movie.mkv',
      size: 800,
      mime: 'video/x-matroska',
      sha: '',
      key: Uint8List(32),
      prefix: Uint8List(8),
      by: 'other',
      byName: 'Guest',
      at: 1,
    );
    // The menu looks up the file in the space's log. The space itself isn't reachable until the circle appears.
    final dir = Directory.systemTemp.createTempSync('watch-together');
    final files = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: dir);
    addTearDown(() async {
      await files.clear();
      dir.deleteSync(recursive: true);
    });
    files.put(room, [file]);
    expect(files.of(room).files, contains(file.id));
    const source = ValueKey('files-menu-source');
    await open(t, const SizedBox(key: source));
    showFileMenu(t.element(find.byKey(source)), room, file, store: files);
    await settle(t);
    await tap(t, 'Watch together in the call');
    expect(session.watching!.space, room.seed);
    expect(session.watching!.file.id, file.id);
    await open(
      t,
      Builder(builder: (context) => Column(children: reg.widgetsIn(Slots.callBanner, context, place, store))),
    );
    expect(find.textContaining('You are watching Movie.mkv'), findsOneWidget);
    expect(find.text('Watch'), findsNothing);
    watchNow(t.element(find.byType(WatchingLine)));
    expect(filesSpaceOf(room.seed), isNull);
    await tap(t, 'Stop');
    expect(session.watching, isNull);
    final circle = Circle(
      seed: 'a2' * 32,
      owner: '',
      manifest: CircleManifest(
        owner: '',
        version: 1,
        name: 'Garden',
        hue: 'blue',
        spaces: [CircleSpace(seed: room.seed, name: 'Films', kind: SpaceKind.files)],
      ),
    );
    Circles.instance.all = [circle];
    expect(filesSpaceOf(room.seed)?.name, 'Films');
    session.start(file, room);
    await settle(t);
    expect(find.text('Watch'), findsOneWidget);
    await tap(t, 'Stop');
    expect(session.watching, isNull);
    await close(t);
  });

  testWidgets('Image embeds keep a loading placeholder and an actionable link without a preview service', (t) async {
    const image = Embed(
      url: 'https://klipy.com/example',
      service: EmbedService('klipy', 'KLIPY', 0xff123456),
      image: 'https://assets.invalid/only-test.png',
      picture: true,
    );
    expect(Embeds.now('https://unknown.invalid/abc', others: false), (waiting: false, embed: null));
    await open(
      t,
      const Column(
        children: [
          EmbedView(embed: image, waiting: true),
          EmbedView(embed: image),
          EmbedView(
            embed: Embed(url: 'https://example.invalid/story', title: 'Garden tips'),
          ),
        ],
      ),
    );
    expect(find.byType(EmbedView), findsNWidgets(3));
    await tap(t, 'Powered by KLIPY');
    await tap(t, 'Garden tips');
    expect(calls.events['openLink']!.map((e) => e['url']), [image.url, 'https://example.invalid/story']);
    await close(t);
  });
}
