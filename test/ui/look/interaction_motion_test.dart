// The small animations (lib/ui/look/interaction_motion.dart, lib/ui/motion/): badges, new rows, reaction counts, the plus
// button and pictures opening. They stop at rest, and reduced motion turns them off. See docs/app/motion.md.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/sms.dart' show Conversation;
import 'package:ghost_messaging/ui/chat/chat_rows.dart';
import 'package:ghost_messaging/ui/chat/chat_settings.dart';
import 'package:ghost_messaging/ui/common/common.dart' show UnreadBadge;
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/chat/picture_overlay.dart';
import 'package:ghost_messaging/ui/chat/skeleton.dart' show SkeletonPicture;
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/look/interaction_motion.dart';
import 'package:ghost_messaging/ui/chat/reaction_stickers.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import 'package:ghost_messaging/ui/motion/motion.dart' show Fold, Posed, RenderFold, RenderPosed;

void main() {
  testWidgets('the count cue plays when a badge goes up or down', (tester) async {
    final sheet = await loadSheet(tester);
    final app = AppState();
    final number = ValueNotifier(1);
    addTearDown(number.dispose);
    await pumpScreen(
      tester,
      sheet,
      ValueListenableBuilder<int>(
        valueListenable: number,
        builder: (_, value, _) => MotionCue(cue: Cue.count, value: value, child: Text('$value')),
      ),
      app,
    );
    for (final n in [2, 1]) {
      number.value = n;
      await settle(tester);
      expect(find.text('$n'), findsOneWidget);
    }
  });

  testWidgets('Appearance persists the style and Off reaches Glacier without replacing the navigator', (tester) async {
    final phone = ListPhone([])..install();
    final state = AppState();
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const SettingsSectionScreen('look'), state);
    final row = find.byKey(const ValueKey('interface-motion'));
    await tester.ensureVisible(row);
    await settle(tester);
    final nav = tester.state(find.byType(Navigator).first);
    expect(UiMotion.of(tester.element(row)), UiMotion.subtle);
    for (final label in ['Playful', 'Off', 'Subtle']) {
      final target = find.descendant(of: row, matching: find.text(label));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await settle(tester);
      expect(phone.prefs['interface_motion'], label.toLowerCase());
      expect(UiMotion.of(tester.element(row)).name, label.toLowerCase());
      expect(LiquidMotion.of(tester.element(row)).name, label.toLowerCase());
      expect(tester.element(row).tokens.reducedMotion, label == 'Off');
      expect(tester.state(find.byType(Navigator).first), same(nav));
    }
  });

  testWidgets('a system reduced motion request interrupts a cue even with Playful selected', (tester) async {
    ListPhone([]).install();
    final state = AppState()..setMotion('playful');
    Future<void> draw(bool reduced) => tester.pumpWidget(
      AppScope(
        state: state,
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: MotionCue(child: SizedBox.square(dimension: 20)),
          ),
        ),
      ),
    );
    double opacity() => tester.renderObject<RenderPosed>(find.byType(Posed)).pose.light ?? 1;
    await draw(false);
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 50));
    expect(opacity(), inExclusiveRange(0, 1));
    await draw(true);
    expect(opacity(), 1);
    await draw(false);
    expect(opacity(), 1);
  });

  testWidgets('only new rows at the foot move, even when a pending id is replaced', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final initial = List.generate(40, (i) => 'old-$i');
    Future<void> draw(List<String> messages, {bool mine = true}) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ChatListView.builder(
          controller: scroll,
          reverse: true,
          idOf: (i) => messages[i],
          itemCount: messages.length,
          sentAt: mine ? DateTime.now() : null,
          findChildIndexCallback: (key) {
            final index = messages.indexOf((key as ValueKey<String>).value);
            return index < 0 ? null : index;
          },
          itemBuilder: (context, i) => SendBubble(key: ValueKey(messages[i]), newest: i == 0, child: const SizedBox(height: 48)),
        ),
      ),
    );
    // How much of it is there (lib/ui/motion/fold.dart).
    double opacity(String id) => tester
        .renderObject<RenderFold>(
          find.descendant(of: find.byKey(ValueKey(id), skipOffstage: false), matching: find.byType(Fold, skipOffstage: false), skipOffstage: false),
        )
        .shown;
    await draw(initial);
    expect(opacity(initial.first), 1);
    await draw(['pending', ...initial]);
    expect(opacity('pending'), 0);
    await tester.pump(const Duration(milliseconds: 60));
    final mid = opacity('pending');
    expect(mid, inExclusiveRange(0, 1));
    await draw(['confirmed', ...initial]);
    expect(opacity('confirmed'), closeTo(mid, .01));
    await tester.pumpAndSettle();
    // One that comes in rises too, from its own side (lib/ui/chat/chat_rows.dart, docs/app/motion.md).
    await draw(['incoming', 'confirmed', ...initial], mine: false);
    expect(opacity('incoming'), 0);
    await tester.pumpAndSettle();
    expect(opacity('incoming'), 1);
    scroll.jumpTo(100);
    await tester.pump();
    await draw(['later', 'incoming', 'confirmed', ...initial]);
    expect(opacity('later'), 1);
    expect(scroll.offset, greaterThanOrEqualTo(100));
  });

  testWidgets('reaction counts roll in the direction of the vote and stop at rest', (tester) async {
    final sheet = await loadSheet(tester);
    var n = 2;
    await pumpScreen(
      tester,
      sheet,
      Center(
        child: StatefulBuilder(
          builder: (_, update) => ReactionChips(kinds: [(emoji: '🔥', count: n, mine: n == 3)], onToggle: (_) => update(() => n = n == 2 ? 3 : 2)),
        ),
      ),
      AppState(),
    );
    // The new digit comes from below where there are more, from above where there are fewer (lib/ui/motion/roll.dart).
    for (final sign in [1, -1]) {
      await tester.tap(find.text('🔥'));
      await tester.pump();
      expect(find.text('$n'), findsOneWidget);
      expect(find.ancestor(of: find.text('$n'), matching: find.byWidgetPredicate((w) => w is CustomPaint)).first, paints..paragraph(offset: predicate<Offset>((o) => o.dy * sign > 0, 'from the side of the vote')));
      await settle(tester);
      expect(find.text('$n'), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
  });

  testWidgets('the attachment button turns for the picker and ignores a second tap', (tester) async {
    final waiting = Completer<void>();
    var opens = 0;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Center(
        child: Builder(
          builder: (context) => composerButtons(
            context.tokens,
            hasSomething: false,
            onSticker: null,
            onRecord: null,
            onSend: null,
            onAttach: () {
              opens++;
              return waiting.future;
            },
          ).plus,
        ),
      ),
      AppState(),
    );
    final plus = find.byKey(const ValueKey('composer-plus'));
    double turns() => tester.widget<AnimatedRotation>(find.ancestor(of: plus, matching: find.byType(AnimatedRotation))).turns;
    await tester.tap(plus);
    await tester.pump();
    expect(turns(), .125);
    await tester.tap(plus);
    expect(opens, 1);
    waiting.complete();
    await settle(tester);
    expect(turns(), 0);
  });

  testWidgets('marking a list read clears the visible badges in sequence', (tester) async {
    final phone = ListPhone([for (var i = 1; i <= 3; i++) ListPhone.conversation(i, '+1555100000$i', 'Hello', name: 'Friend $i', minutes: i, unread: true)])
      ..install();
    await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), AppState());
    await settle(tester);
    final badges = find.byType(UnreadBadge);
    expect(badges.evaluate().length, greaterThanOrEqualTo(3));
    await tester.tap(find.byKey(const ValueKey('quick-mark-read')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final opacity = find.ancestor(of: badges, matching: find.byType(FadeTransition));
    expect(tester.widgetList<FadeTransition>(opacity).map((f) => f.opacity.value).where((n) => n < 1).toSet().length, greaterThan(1));
    expect(phone.asked.where((s) => s.startsWith('markRead ')).length, 3);
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(badges, findsNothing);
  });

  testWidgets('a pin is visible while the phone is still saving it', (tester) async {
    final data = ListPhone.conversation(7, '+15555550007', 'Morning', name: 'Jules');
    final phone = ListPhone([data])..install();
    await pumpScreen(
      tester,
      await loadSheet(tester),
      ChatSettingsScreen(thread: 7, people: Conversation.from(data).people),
      AppState(),
      size: const Size(412, 1850),
    );
    final pin = find.byWidgetPredicate((w) => w is GlacierSwitch && w.ariaLabel == 'Pin to top');
    await tester.ensureVisible(pin);
    await settle(tester);
    phone.held.add('threadFlag');
    await tester.tap(pin);
    await tester.pump();
    expect(tester.widget<GlacierSwitch>(pin).checked, isTrue);
    await tester.tap(pin);
    await tester.pump();
    expect(tester.widget<GlacierSwitch>(pin).checked, isFalse);
    phone.release();
    await settle(tester);
  });

  testWidgets('a picture opens at the thumbnail and travels to the center', (tester) async {
    final key = GlobalKey();
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox.square(key: key, dimension: 80),
      ),
      AppState(),
    );
    unawaited(showPictureOverlay(key.currentContext!, title: 'Preview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5));
    final picture = find.byType(SkeletonPicture);
    expect(tester.widget<PictureOverlay>(find.byType(PictureOverlay)).origin, const Rect.fromLTWH(0, 0, 80, 80));
    final start = tester.getCenter(picture);
    await settle(tester);
    expect(start.dx, lessThan(tester.getCenter(picture).dx));
    expect(start.dy, lessThan(tester.getCenter(picture).dy));
    Navigator.of(key.currentContext!).pop();
    await settle(tester);
  });
}
