// Making a circle and its spaces (lib/ui/circles/new_circle.dart): the draft is kept when creation fails, a picture may
// still be uploading, and only a device that can text may offer an SMS space.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart' show UsagePage;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/circles/circle_device.dart';
import 'package:ghost_messaging/ui/circles/circle_face.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch, TokenSheet;
import 'package:ghost_messaging/voice/hangout.dart' show HangoutPerson;

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';

class _SmsPhone extends CircleDevice {
  const _SmsPhone();
  @override
  bool get canHostSms => true;
}

class _Pictures extends Fake implements FilesStore {
  final sent = <OutgoingFile>[];
  @override
  Future<SpaceFile> uploadForChat(
    VoiceChannel c,
    OutgoingFile f, {
    required String byName,
    required int thumbMost,
    required void Function() moved,
    Object? source,
  }) async {
    sent.add(f);
    throw StateError('No relay');
  }
}

Finder _key(String value) => find.byKey(ValueKey(value));

void main() {
  final circles = Circles.instance;
  final voice = Voice.instance;
  late NetKeys owner;
  late SpaceHarness h;
  const sms = MethodChannel('ghost_messaging/sms');

  setUp(() {
    owner = NetKeys.generate();
    circles.signerOverride = KeysSigner(owner);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(sms, null);
    voice.clearHangouts();
    circles.signerOverride = null;
    await circles.clear();
  });
  Future<void> show(WidgetTester t, Widget page, {bool bevel = false, Size size = const Size(720, 2580)}) async {
    h = await SpaceHarness.load(t);
    final sheet = bevel ? TokenSheet.kept([...h.sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : h.sheet;
    await pumpScreen(t, sheet, page, AppState(), size: size);
  }

  Future<void> until(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
    await settle(t);
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pump();
    await t.tap(target);
    await settle(t);
  }

  Future<void> review(WidgetTester t) async {
    for (final step in ['Membership', 'Invite people', 'Review circle']) {
      expect(find.descendant(of: _key('circle-make'), matching: find.text(step)), findsWidgets);
      await tap(t, _key('circle-make'));
    }
  }


  Future<void> finish(WidgetTester t) async {
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  Future<Circle> create(WidgetTester t) async {
    final result = await t.runAsync(() => circles.make(name: 'Book club'));
    return result!;
  }

  testWidgets('adding each kind of space retains draft order and names after a failed creation', (t) async {
    final attempts = <List<CircleSpace>>[];
    final page = NewCircleScreen(
      make: ({required String name, String? hue, String icon = 'users', String? picture, List<CircleSpace>? spaces}) async {
        attempts.add(spaces!);
        if (attempts.length == 1) return null;
        return Circle(
          seed: 'ae' * 32,
          owner: '',
          manifest: CircleManifest(name: name, owner: ''),
        );
      },
    );
    await show(t, page, bevel: true);
    expect(page.usagePage, 'new/circle');
    await t.enterText(find.byType(EditableText).first, 'Friday');
    await settle(t);
    for (final kind in [SpaceKind.voice, SpaceKind.text, SpaceKind.files, SpaceKind.open]) {
      await tap(t, _key('new-circle-add-space'));
      await tap(t, find.text(spaceKindTitle(kind)).last);
    }
    await tap(t, _key('new-circle-space-2'));
    await tap(t, find.text('Rename').last);
    expect(t.allWidgets.whereType<UsagePage>().map((w) => w.usagePage), contains('new/circle/words'));
    await t.enterText(find.byType(EditableText).last, 'Studio');
    await tap(t, _key('words-save'));
    await review(t);
    await tap(t, _key('circle-make'));
    expect(find.textContaining("server isn't connected"), findsWidgets);
    expect(attempts.single.map((s) => s.name), ['General', 'Lounge', 'Studio', 'Chat', 'Files', 'Open']);
    expect(attempts.single.map((s) => s.order), orderedEquals([0, 1, 2, 3, 4, 5]));
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, _key('circle-make'));
    expect(attempts, hasLength(2));
    expect(attempts.last.map((s) => s.kind), [SpaceKind.text, SpaceKind.voice, SpaceKind.voice, SpaceKind.text, SpaceKind.files, SpaceKind.open]);
    expect(find.textContaining('Friday made'), findsWidgets);
    await finish(t);
  });

  testWidgets('when owner permission is lost the new space stays editable', (t) async {
    final c = await create(t);
    final page = NewCircleSpaceScreen(circle: c);
    await show(t, page, bevel: true);
    expect(page.usagePage, 'circle/new-space');
    await tap(t, _key('space-kind-files'));
    await t.enterText(find.byType(EditableText).first, 'Photos');
    circles.signerOverride = KeysSigner(NetKeys.generate());
    await tap(t, _key('circle-space-add'));
    expect(find.textContaining("only the circle's owner"), findsWidgets);
    expect(find.text('Photos'), findsOneWidget);
    expect(circles.bySeed(c.seed)!.spaces, hasLength(2));
    await finish(t);
  });

  testWidgets('a picture can be replaced with an icon or kept as a preview while its upload is offline', (t) async {
    final original = FilesStore.instance, uploads = _Pictures();
    FilesStore.instance = uploads;
    addTearDown(() => FilesStore.instance = original);
    await show(t, const NewCircleScreen());
    final folder = Directory.systemTemp.createTempSync('uplink-choice-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final cached = File('${folder.path}/cached.png');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      sms,
      (call) async => switch (call.method) {
        'pickImages' => ['content://profile/film.png'],
        'cacheCopy' => File('test/fixtures/circle-face.png').copySync(cached.path).path,
        _ => null,
      },
    );
    Future<void> pick() async {
      await tap(t, _key('circle-picture'));
      await until(t, () => _key('picture-crop').evaluate().isNotEmpty);
      await tap(t, _key('picture-crop-use'));
      await until(t, () => find.text('Use the icon instead').evaluate().isNotEmpty);
      expect(cached.existsSync(), isFalse);
    }

    await t.enterText(find.byType(EditableText).first, 'Films');
    await pick();
    await tap(t, find.text('Use the icon instead'));
    expect(find.text('Choose a picture'), findsOneWidget);
    await pick();
    await review(t);
    await tap(t, _key('circle-make'));
    await until(t, () => uploads.sent.isNotEmpty);
    expect(circles.all.single.manifest.picture, isNotEmpty);
    expect(uploads.sent.single.name, startsWith('picture.'));
    expect(File(uploads.sent.single.path).existsSync(), isFalse);
    await finish(t);
  });

  testWidgets('the desktop shell opens a newly created circle after closing the form', (t) async {
    final phone = ListPhone(const [])..install();
    await show(t, const AppShell(), size: const Size(1210, 1900));
    phone.install();
    final shell = AppShellState.live!;
    shell.show(const NewCircleScreen(), showing: 'new');
    await settle(t);
    await t.enterText(find.byType(EditableText).last, 'Studio');
    await settle(t);
    await review(t);
    await tap(t, _key('circle-make'));
    await until(t, () => circles.all.isNotEmpty && shell.openCircleSeed == circles.all.single.seed);
    expect(circles.all.single.name, 'Studio');
    expect(find.byType(NewCircleScreen), findsNothing);
    await finish(t);
  });

  testWidgets('a kick asks twice and removes a member from the local roster', (t) async {
    final c = await create(t);
    final guest = NetKeys.generate();
    final person = CirclePerson(id: guest.id, name: 'Sam');
    circles.noteSeen(c, {guest.id: 'Sam'});
    await show(t, const Text('Members'), size: const Size(780, 920));
    final context = t.element(find.text('Members'));
    showChoices(context, title: 'Sam', choices: circlePersonChoices(context, c, person));
    await settle(t);
    await tap(t, find.text('Kick from Book club'));
    expect(circles.isOut(c, guest.id), isFalse);
    await tap(t, find.text('Kick Sam'));
    await until(t, () => circles.isOut(circles.bySeed(c.seed)!, guest.id));
    expect(find.textContaining('Sam was kicked'), findsWidgets);
    expect(circlePeople(circles.bySeed(c.seed)!).any((p) => p.id == guest.id), isFalse);
    await finish(t);
  });

  testWidgets('a member keeps the last nameplate of their paired device when offline', (t) async {
    final h = await SpaceHarness.load(t);
    final room = h.room();
    circles.seat = room.store.seat;
    voice.putHangout(room);
    addTearDown(room.close);
    final previous = KeysSigner(NetKeys.generate()), now = NetKeys.generate().id;
    final seed = 'bc' * 32;
    final space = CircleSpace(seed: room.channel.seed, name: room.channel.name, kind: SpaceKind.voice);
    final c = Circle(
      seed: seed,
      owner: '',
      manifest: CircleManifest(name: 'Film', version: 1, owner: '', spaces: [space]),
    );
    await room.greets(HangoutPerson(previous.id, name: 'Maya', cosmetics: const Cosmetics(nameplate: 'lavender')));
    await circles.join(c);
    circles.noteSeen(c, {previous.id: 'Maya', now: 'Maya'});
    await circles.heardWas(c, previous, now);
    await circles.settled;
    final people = circlePeople(c);
    expect(people.any((p) => p.id == previous.id), isFalse);
    expect(people.singleWhere((p) => p.id == now).nameplate, 'lavender');
  });
  testWidgets('only an SMS-capable device can create a text bridge and its host is the signed-in owner', (t) async {
    final circle = await create(t);
    await show(t, NewCircleSpaceScreen(circle: circle, device: const _SmsPhone()));
    final control = _key('new-space-sms');
    final toggle = find.descendant(of: control, matching: find.byType(GlacierSwitch));
    await tap(t, toggle);
    expect(t.widget<GlacierSwitch>(toggle).checked, isTrue);
    await tap(t, _key('space-kind-voice'));
    expect(control, findsNothing);
    await tap(t, _key('space-kind-text'));
    await tap(t, _key('circle-space-add'));
    await until(t, () => circles.bySeed(circle.seed)!.spaces.length == 3);
    final added = circles.bySeed(circle.seed)!.spaces.last;
    expect(added.name, 'Texts');
    expect(added.kind, SpaceKind.text);
    expect(added.extra['sms'], {'by': owner.id});
    await finish(t);
  });
}
