// Single controls worked on their own: the recording fader and meter, the sync monitor, the Marketplace's forms, emoji
// shortcodes, bubble colours, subtitles and release notes.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/backgrounds.dart';
import 'package:ghost_messaging/changelog.dart';
import 'package:ghost_messaging/emoji/emoji_data.dart';
import 'package:ghost_messaging/ui/chat/emoji_suggestions.dart';
import 'package:ghost_messaging/ui/market/market_forms.dart';
import 'package:ghost_messaging/ui/calls/recording_float.dart';
import 'package:ghost_messaging/ui/settings/sync_watch.dart';
import 'package:ghost_messaging/ui/calls/video_engine.dart';
import 'package:ghost_messaging/ui/shell/whats_new.dart';

import 'support/list_harness.dart';

class _Level extends ValueNotifier<double> {
  _Level(super.value);

  bool get observed => hasListeners;
}

Future<void> _show(WidgetTester tester, Widget child, {bool rtl = false}) async {
  ListPhone(const []).install();
  await pumpScreen(
    tester,
    await loadSheet(tester),
    child,
    AppState(),
    size: const Size(360, 740),
    direction: rtl ? TextDirection.rtl : TextDirection.ltr,
  );
}

void main() {
  testWidgets('recording fader reaches silence and gain, double tap resets, disabled ignores input', (tester) async {
    final gains = <double>[];
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    await _show(
      tester,
      Center(
        child: SizedBox(
          height: 220,
          child: ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (_, on, _) => MixFader(gain: 1, onChanged: gains.add, label: 'Mic gain', enabled: on),
          ),
        ),
      ),
    );
    final fader = find.bySemanticsLabel('Mic gain');
    expect(fader, findsOneWidget);
    final center = tester.getCenter(fader);
    await tester.dragFrom(center, const Offset(0, 107));
    expect(gains.last, 0);
    await tester.dragFrom(center, const Offset(0, -107));
    expect(gains.last, greaterThan(1));
    await tester.tap(fader);
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tap(fader);
    await tester.pumpAndSettle();
    expect(gains.last, 1);
    enabled.value = false;
    await tester.pump();
    gains.clear();
    await tester.dragFrom(center, const Offset(0, 90));
    await tester.pumpAndSettle();
    expect(gains, isEmpty);
  });

  testWidgets('recording meter switches its source, clears clipping and detaches on close', (tester) async {
    final a = _Level(0), b = _Level(0.5);
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    var clipped = true;
    var source = a;
    await _show(
      tester,
      Center(
        child: SizedBox(
          width: 220,
          height: 140,
          child: StatefulBuilder(
            builder: (context, update) => LevelMeter(
              listenable: source,
              read: () => (peak: source.value, rms: source.value / 2),
              vertical: clipped,
              scale: true,
              clipped: clipped,
              onClearClip: () => update(() {
                clipped = false;
                source = b;
              }),
            ),
          ),
        ),
      ),
    );
    expect(a.observed, isTrue);
    a.value = 1;
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Clipped. Clear'));
    await tester.pump();
    expect(find.bySemanticsLabel('Clipped. Clear'), findsNothing);
    expect(a.observed, isFalse);
    expect(b.observed, isTrue);
    b.value = 0;
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    expect(b.observed, isFalse);
  });

  testWidgets('sync monitor tracks late progress, moves and closes without losing the page', (tester) async {
    var visible = true;
    var rooms = 1;
    await _show(
      tester,
      StatefulBuilder(
        builder: (_, update) => ColdSyncWatch(
          visible: visible,
          progress: () => '$rooms of 3 rooms',
          onDismiss: () => update(() => visible = false),
          child: const Text('Room list'),
        ),
      ),
      rtl: true,
    );
    final monitor = find.byKey(const ValueKey('sync-watch'));
    expect(tester.getCenter(monitor).dy, greaterThan(370));
    await tester.tap(find.textContaining('1 of 3 rooms'));
    rooms = 3;
    await tester.pump(const Duration(seconds: 2));
    expect(tester.getCenter(monitor).dy, lessThan(370));
    expect(find.textContaining('3 of 3 rooms'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Close sync monitor'));
    await tester.pump();
    expect(monitor, findsNothing);
    expect(find.text('Room list'), findsOneWidget);
  });

  testWidgets('Marketplace retry calls the loader once per press', (tester) async {
    var attempts = 0;
    await _show(
      tester,
      Center(
        child: MarketUnreachable(words: 'Offline', onRetry: () => attempts++),
      ),
    );
    expect(find.text('Offline'), findsOneWidget);
    expect(attempts, 0);
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(attempts, 1);
  });

  testWidgets('Marketplace input keeps complete emoji, caps UTF-16 length and restores the placeholder', (tester) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    final changes = <String>[];
    await _show(
      tester,
      Center(
        child: MarketTextArea(controller: c, label: 'Review', placeholder: 'Your experience', most: 4, onChanged: changes.add),
      ),
    );
    final field = find.byType(EditableText);
    expect(find.text('Your experience'), findsOneWidget);
    await tester.enterText(field, 'abc🙂');
    await tester.pump();
    expect(changes.last, 'abc');
    expect(c.selection, const TextSelection.collapsed(offset: 3));
    expect(find.text('Your experience'), findsNothing);
    await tester.enterText(field, 'ab🙂c');
    expect(c.text, 'ab🙂');
    expect(changes.last, c.text);
    await tester.enterText(field, '');
    await tester.pump();
    expect(find.text('Your experience'), findsOneWidget);
  });

  testWidgets('a shortcode pick in the middle of a draft preserves both sides and the caret', (tester) async {
    await tester.runAsync(EmojiData.load);
    final c = TextEditingController();
    final suggestions = EmojiShortcodeSuggester(c);
    addTearDown(c.dispose);
    addTearDown(suggestions.dispose);
    await _show(tester, Center(child: EmojiSuggestions(suggester: suggestions)), rtl: true);
    c.value = const TextEditingValue(text: 'Hi :joy there', selection: TextSelection.collapsed(offset: 7));
    await tester.pump();
    // Once the list has opened.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('emoji-suggestion-joy')));
    await tester.pump();
    expect(c.text, 'Hi 😂 there');
    expect(c.selection, const TextSelection.collapsed(offset: 5));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('emoji-suggestions')), findsNothing);
  });

  testWidgets('compact bubble colors announce the selection and restore inheritance', (tester) async {
    var chosen = 'theme';
    await _show(
      tester,
      Center(
        child: StatefulBuilder(
          builder: (_, update) => BubbleSwatches(chosen: chosen, compact: true, same: true, onPick: (id) => update(() => chosen = id)),
        ),
      ),
      rtl: true,
    );
    expect(find.bySemanticsLabel('Theme, chosen'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Ink'));
    await settle(tester);
    expect(chosen, 'ink');
    expect(find.bySemanticsLabel('Ink, chosen'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Same'));
    await settle(tester);
    expect(chosen, isEmpty);
    expect(find.bySemanticsLabel('Same, chosen'), findsOneWidget);
  });

  testWidgets('subtitles appear below the picture center and disappear in a blank interval', (tester) async {
    final line = ValueNotifier('Good morning');
    addTearDown(line.dispose);
    await _show(tester, ValueListenableBuilder<String>(valueListenable: line, builder: (_, text, _) => SubtitleLine(text)));
    expect(tester.getCenter(find.text('Good morning')).dy, greaterThan(370));
    line.value = '  ';
    await tester.pump();
    expect(find.descendant(of: find.byType(SubtitleLine), matching: find.byType(Text)), findsNothing);
  });

  testWidgets('release notes add version headings only when showing more than one release', (tester) async {
    const releases = [
      ReleaseNotes('2.0', '', ['Files: New folders']),
      ReleaseNotes('1.0', '', ['Improved calls']),
    ];
    final count = ValueNotifier(1);
    addTearDown(count.dispose);
    await _show(
      tester,
      ValueListenableBuilder<int>(
        valueListenable: count,
        builder: (_, n, _) => WhatsNewList(notes: releases.take(n).toList()),
      ),
    );
    expect(find.text('Files: New folders', findRichText: true), findsOneWidget);
    expect(find.text('2.0'), findsNothing);
    count.value++;
    await tester.pump();
    expect(find.text('2.0'), findsOneWidget);
    expect(find.text('1.0'), findsOneWidget);
    expect(find.text('Improved calls', findRichText: true), findsOneWidget);
  });
}
