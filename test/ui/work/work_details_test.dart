// Work links as the person reads them. All requests and image decodes are answered here.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/kit/picture_decode.dart';
import 'package:ghost_messaging/ui/work/work_card.dart';
import 'package:ghost_messaging/ui/work/work_details.dart';
import 'package:ghost_messaging/ui/work/work_ledger.dart';
import 'package:ghost_messaging/ui/work/work_parts.dart';
import 'package:ghost_messaging/ui/work/work_source.dart';
import 'package:ghost_messaging/ui/work/work_watch.dart';
import 'package:ghost_messaging/work/work.dart';
import 'package:ghost_messaging/work/work_item.dart';
import 'package:ghost_messaging/work/work_link.dart';
import 'package:ghost_messaging/work/work_net.dart';

import '../../support/list_harness.dart';

final _build = WorkLink.parse('https://expo.dev/accounts/harbor/projects/mobile/builds/0a1b2c3d-0000-4000-8000-000000000001')!;
final _issue = WorkLink.parse('https://harbor.sentry.io/issues/4509/')!;

class _Deploy extends WorkSource {
  final _changes = ChangeNotifier();
  int calls = 0;

  @override
  Listenable get changes => _changes;
  @override
  Object get version => 1;
  @override
  bool reads(WorkLink link) => link == _build;
  @override
  WorkItem? shown(WorkLink link) => null;
  @override
  Future<WorkItem> read(WorkLink link, {bool fresh = false}) async {
    final building = ++calls == 1;
    return WorkItem(link: link, title: building ? 'Compiling' : 'Available', moving: building, progress: building ? .42 : null);
  }
}

// Match the two display pixels per point of pumpScreen. A failed request can be released once drawn.
Future<Completer<ImageInfo>> _picture(String url, {bool wide = false}) async {
  final image = fittedPicture(NetworkImage(url), wide ? 1200 : 480, wide ? 340 : 256);
  final key = await image.obtainKey(ImageConfiguration.empty);
  final cache = PaintingBinding.instance.imageCache;
  final pending = Completer<ImageInfo>();
  cache.putIfAbsent(key, () => OneFrameImageStreamCompleter(pending.future));
  addTearDown(() => cache.evict(key));
  return pending;
}

ImageInfo _frame() {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xff225588), BlendMode.src);
  final picture = recorder.endRecording();
  final frame = picture.toImageSync(64, 96);
  picture.dispose();
  return ImageInfo(image: frame);
}

void main() {
  late ListPhone phone;
  final opened = <String>[];
  setUp(() {
    opened.clear();
    phone = ListPhone([])..install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'openLink') {
        opened.add(call.arguments['url'] as String);
        return true;
      }
      return null;
    });
  });

  testWidgets('only a build still in progress refreshes, and its percentage leaves when it completes', (t) async {
    final source = _Deploy();
    addTearDown(source._changes.dispose);
    await pumpScreen(t, await loadSheet(t), Center(child: WorkCard(entry: WorkEntry(_build, from: source))), AppState());
    expect(find.text('Compiling'), findsOneWidget);
    expect(source.calls, 1);
    final fill = t.widget<FractionallySizedBox>(find.descendant(of: find.byType(WorkProgress), matching: find.byType(FractionallySizedBox)));
    expect(fill.widthFactor, .42);
    expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.value == '42%'), findsOneWidget);
    await t.pump(Work.again);
    await settle(t);
    expect(source.calls, 2);
    expect(find.text('Available'), findsOneWidget);
    expect(find.byType(WorkProgress), findsNothing);
    await t.pump(Work.again * 2);
    expect(source.calls, 2);
  });

  testWidgets('install and copy use the build destination, and only desktop shows the QR code', (t) async {
    const scan = 'https://expo.dev/artifacts/eas/demo';
    final item = WorkItem(link: _build, title: 'Preview', scan: scan, acts: const [
      WorkAct('install', label: 'Install', icon: Lucide.externalLink, does: WorkDoes.open, url: scan),
      WorkAct('copy', label: 'Copy install link', icon: Lucide.copy, does: WorkDoes.copy, url: scan),
    ]);
    final details = WorkDetails(entry: WorkEntry(_build), item: item);
    final sheet = await loadSheet(t);
    await pumpScreen(t, sheet, Center(child: details), AppState(), platform: 'desktop', size: const Size(740, 650));
    expect(t.widget<QrView>(find.byType(QrView)).data, scan);
    expect(find.text('Scan it with your phone to install.'), findsOneWidget);
    await t.tap(find.text('Copy install link'));
    await settle(t);
    expect(phone.copied, [scan]);
    expect(find.text('Link copied'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await pumpScreen(t, sheet, Center(child: details), AppState());
    expect(find.byType(QrView), findsNothing);
    await t.tap(find.text('Install'));
    await settle(t);
    expect(opened, [scan]);
  });

  testWidgets('a refreshed Sentry issue shows the hourly chart only after an event', (t) async {
    final sheet = await loadSheet(t);
    final app = AppState();
    Future<void> show(List<int> hours) async {
      final item = WorkItem(link: _issue, title: 'Startup error', bars: hours);
      await pumpScreen(t, sheet, Center(child: WorkDetails(entry: WorkEntry(_issue), item: item)), app);
    }
    await show([0, 0, 0]);
    expect(find.byType(WorkBars), findsNothing);
    await show([0, 2, 4]);
    expect(t.widget<WorkBars>(find.byType(WorkBars)).values, [0, 2, 4]);
    expect(find.bySemanticsLabel('The last 3 hours'), findsOneWidget);
  });

  testWidgets('the chart preserves zero hours and puts the newest hour at the reading end', (t) async {
    const ink = Color(0xff885533);
    final sheet = await loadSheet(t);
    final app = AppState();
    for (final direction in TextDirection.values) {
      final rtl = direction == TextDirection.rtl;
      await pumpScreen(t, sheet, const Center(child: SizedBox(width: 120, child: WorkBars([0, 2, 4], color: ink))), app, direction: direction);
      expect(find.bySemanticsLabel('The last 3 hours'), findsOneWidget);
      RRect bar(double x, double height) => RRect.fromRectXY(Rect.fromLTWH(x, 40 - height, 37, height), 2, 2);
      expect(find.byType(WorkBars), paints
        ..rrect(rrect: bar(rtl ? 80 : 0, 2))
        ..rrect(rrect: bar(40, 20), color: ink)
        ..rrect(rrect: bar(rtl ? 0 : 80, 40), color: ink));
    }
  });

  testWidgets('a design fills its preview with the first frame and opens the design itself', (t) async {
    final link = WorkLink.parse('https://www.figma.com/design/AbCdEfGhIjKlMnOp/Map')!;
    const image = WorkPicture('https://fixture.invalid/frame.png', own: true, name: 'First frame');
    final pending = await _picture(image.url, wide: true);
    final item = WorkItem(link: link, title: 'Route planner', pictures: const [image, WorkPicture('https://fixture.invalid/ignored.png')]);
    await pumpScreen(t, await loadSheet(t), Center(child: WorkDetails(entry: WorkEntry(link), item: item)), AppState());
    pending.complete(_frame());
    await settle(t);
    final picture = find.descendant(of: find.byType(WorkPictures), matching: find.byType(Image));
    expect(t.widget<Image>(picture).fit, BoxFit.cover);
    expect(t.getSize(picture), const Size(412, 170));
    await t.tap(picture);
    await settle(t);
    expect(opened, [link.url]);
  });

  testWidgets('issue screenshots move below fields on a phone and a missing image leaves the others usable', (t) async {
    final pictures = List.generate(4, (i) => WorkPicture('https://fixture.invalid/step$i.png', own: true));
    final frames = [for (final p in pictures.take(3)) await _picture(p.url)];
    final item = WorkItem(
      link: _issue,
      title: 'Startup error',
      code: 'TypeError at app.start',
      fields: const [WorkField('Platform', 'Android')],
      pictures: pictures,
    );
    final panel = Center(child: WorkDetails(entry: WorkEntry(_issue), item: item));
    final app = AppState(), sheet = await loadSheet(t);
    await pumpScreen(t, sheet, panel, app, size: const Size(760, 750));
    final shots = find.byType(WorkPictures);
    expect(find.text('TypeError at app.start'), findsOneWidget);
    expect(find.descendant(of: shots, matching: find.byType(Image)), findsNWidgets(3));
    frames.first.complete(_frame());
    frames[1].complete(_frame());
    frames.last.completeError(StateError('Image expired'));
    await settle(t);
    final field = find.text('Android');
    expect(t.getTopLeft(shots).dx, greaterThan(t.getTopRight(field).dx));
    final visible = find.descendant(of: shots, matching: find.byType(RawImage));
    expect(visible, findsNWidgets(2));
    await pumpScreen(t, sheet, panel, app, size: const Size(390, 760));
    expect(t.getTopLeft(shots).dy, greaterThan(t.getBottomLeft(field).dy));
    await t.tap(visible.first);
    await settle(t);
    expect(opened, [_issue.url]);
  });

  testWidgets('a single-service run shows the latest eight first and reveals the rest in posting order', (t) async {
    final entries = [
      for (var i = 0; i < 10; i++) WorkEntry(_issue, copy: WorkItem(link: _issue, title: 'Alert $i'), still: true, at: DateTime(2026, 1, 1, 9, i)),
    ];
    await pumpScreen(t, await loadSheet(t), SingleChildScrollView(child: WorkRun(entries: entries)), AppState(),
        platform: 'desktop', size: const Size(850, 1300));
    expect(find.text('Show 2 earlier'), findsOneWidget);
    expect(find.text('Alert 1'), findsNothing);
    expect(find.text('Alert 9'), findsOneWidget);
    await t.tap(find.text('Show 2 earlier'));
    await settle(t);
    expect(find.text('Show 2 earlier'), findsNothing);
    expect(t.getTopLeft(find.text('Alert 0')).dy, lessThan(t.getTopLeft(find.text('Alert 1')).dy));
    expect(find.byType(WorkWatch), findsNWidgets(10));
    Focus.of(t.element(find.text('Alert 0'))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await settle(t);
    await t.tap(find.text('Copy link'));
    await settle(t);
    expect(phone.copied, [_issue.url]);
  });

  testWidgets('a card context menu opens its own message options', (t) async {
    var menus = 0;
    final item = WorkItem(link: _issue, title: 'Lost request');
    final entry = WorkEntry(_issue, copy: item, still: true, onMenu: () => menus++);
    await pumpScreen(t, await loadSheet(t), Center(child: WorkCard(entry: entry)), AppState(), platform: 'desktop');
    await t.tapAt(t.getCenter(find.byType(WorkMark)), buttons: 2);
    await settle(t);
    await t.tap(find.text('Message options'));
    await settle(t);
    expect(menus, 1);
    expect(opened, isEmpty);
  });

  testWidgets('a failed GitHub preview names what was linked and retains retry and open actions', (t) async {
    const repo = 'https://github.com/harbor/mobile';
    final sheet = await loadSheet(t);
    for (final (url, label) in [(repo, 'GitHub repository'), ('$repo/commit/0123456789abcdef0123456789abcdef01234567', 'GitHub commit')]) {
      final entry = WorkEntry(WorkLink.parse(url)!, still: true);
      await pumpScreen(t, sheet, Center(child: WorkCard(entry: entry)), AppState());
      expect(find.text(label), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('work-card-open')));
      await settle(t);
      expect(opened.last, url);
    }
  });

  testWidgets('each failure gives a specific explanation and lets the reader try again', (t) async {
    final sheet = await loadSheet(t);
    final retried = <WorkTrouble>[];
    for (final (problem, words) in [
      (WorkTrouble.readOnly, 'This Sentry account may read this and not change it.'),
      (WorkTrouble.busy, 'Sentry is busy. Try again in a moment.'),
      (WorkTrouble.offline, 'Couldn’t reach Sentry. Try again.'),
      (WorkTrouble.cancelled, 'Couldn’t reach Sentry. Try again.'),
      (WorkTrouble.odd, 'Sentry gave an answer Uplink couldn’t read.'),
      (WorkTrouble.storage, 'Couldn’t open this device’s vault. Try again.'),
    ]) {
      await pumpScreen(t, sheet, Center(child: WorkTroubled(
        entry: WorkEntry(_issue), error: WorkError(problem), again: () => retried.add(problem),
      )), AppState());
      expect(find.text(words), findsOneWidget);
      expect(find.byKey(const ValueKey('work-sign-in')), findsNothing);
      await t.tap(find.text('Try again'));
      await settle(t);
      expect(retried.last, problem);
    }
  });
}
