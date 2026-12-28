// Other networks' screens by keyboard and hover: the inbox tabs, the sign-in form (lib/ui/inbox/inbox_signin_helper.dart),
// and the replies in a thread (lib/ui/inbox/inbox_thread.dart).

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/chat/skeleton.dart' show SkeletonChat;
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_helper.dart';
import 'package:ghost_messaging/ui/inbox/inbox_thread.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/look/interaction_motion.dart';
import 'package:glacier/glacier.dart';

import 'control_motion_test.dart' show selector, tab, thumb;
import '../../support/list_harness.dart';

class _Helper extends AccountHelper {
  _Helper() : super(xService, link: () async => null);
  final submitted = <(String, String?)>[];
  @override
  Future<bool> signIn(String pasted, {String? passcode, bool share = true}) async {
    submitted.add((pasted, passcode));
    return false;
  }
}

class _Slack extends AccountHelper {
  _Slack() : super(slackService, link: () async => null);
  final started = Completer<String>();
  final requests = <(String, String)>[];
  static final time = DateTime(2026, 12, 15);
  final root = InboxMessage(
    id: 'origin',
    text: 'Updated plans',
    date: time,
    mine: false,
    senderId: 'a',
    sender: 'Alex',
    edited: true,
    versions: const ['Old plans'],
  );
  @override
  List<InboxChat> get chats => [InboxChat(network: 'slack', id: 'office', title: 'Office', date: time, group: true)];
  @override
  List<InboxMessage> messagesOf(String chatId) => [
    root,
    for (final minute in [1, 4, 10])
      InboxMessage(
        id: 'reply-$minute',
        text: 'Reply $minute',
        date: time.add(Duration(minutes: minute)),
        thread: root.id,
        mine: false,
        sender: 'Robin',
        senderId: 'b',
        replyTo: minute == 10 ? 'reply-1' : null,
        replySender: 'Robin',
        replyText: 'Reply 1',
      ),
  ];
  @override
  Future<String> loadThread(String chat, String root, {String cursor = '', String around = ''}) async {
    requests.add((chat, root));
    return started.future;
  }

  @override
  Future<void> readThread(String chat, String root, String upto) async {}
}

/// The message is said to have two replies, and none is held yet.
class _Unread extends _Slack {
  @override
  List<InboxMessage> messagesOf(String chatId) => [
    InboxMessage(id: 'origin', text: 'Updated plans', date: _Slack.time, mine: false, senderId: 'a', sender: 'Alex', replyCount: 2),
  ];
}

void main() {
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  for (final direction in TextDirection.values) {
    testWidgets('Preview reflects hover, vertical navigation and crossover between tab groups ($direction)', (t) async {
      final current = ValueNotifier<String?>('codes');
      addTearDown(current.dispose);
      final movements = <double>[];
      await pumpScreen(
        t,
        await loadSheet(t),
        MotionPreview(
          wrap: (effect, child, amount, selected, order) {
            if (effect == ControlEffect.network) {
              movements.add(amount as double);
            }
            return child;
          },
          child: selector(current),
        ),
        AppState(),
        direction: direction,
        platform: 'desktop',
      );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(t.getCenter(tab('One')));
      await settle(t);
      expect(current.value, 'codes');
      expect(movements.last, direction == TextDirection.ltr ? isNegative : isPositive);
      t.widget<GlacierPressable>(tab('Codes')).focusNode!.requestFocus();
      await t.pump();
      for (final (key, id, label) in [
        (LogicalKeyboardKey.arrowDown, 'one', 'One'),
        (LogicalKeyboardKey.arrowUp, 'codes', 'Codes'),
      ]) {
        await t.sendKeyEvent(key);
        await settle(t);
        expect(current.value, id);
        expect(t.widget<GlacierPressable>(tab(label)).focusNode!.hasFocus, isTrue);
        expect(t.getCenter(thumb).dx, closeTo(t.getCenter(tab(label)).dx, .1));
      }
      await mouse.removePointer();
      await close(t);
    });
  }
  testWidgets('Keyboard submission respects the same required fields as the helper sign-in button', (t) async {
    ListPhone([]).install();
    final network = _Helper();
    addTearDown(network.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      HelperSignInScreen(network: network, synced: () async => null),
      AppState(),
      size: const Size(700, 1600),
    );
    await t.tap(find.text('I understand, sign in to X'));
    await settle(t);
    Finder field(String name) =>
        find.descendant(of: find.byKey(ValueKey('helper-$name')), matching: find.byType(EditableText));
    Future<void> submit(String text) async {
      await t.enterText(field('pasted'), text);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
    }

    await submit('sample');
    expect(network.submitted, isEmpty);
    await t.enterText(field('passcode'), '1234');
    await submit('   ');
    expect(network.submitted, isEmpty);
    await submit('sample');
    expect(network.submitted, [('sample', '1234')]);
    await close(t);
  });
  Future<_Slack> thread(WidgetTester t, {_Slack? on, Finder? waiting}) async {
    ListPhone([]).install();
    final network = on ?? _Slack();
    Inbox.instance = Inbox.of([network]);
    addTearDown(() {
      Inbox.instance = null;
      network.dispose();
    });
    final page = InboxThreadScreen(network: network, chatId: 'office', root: network.root, chat: 'Office');
    expect(page.usagePage, 'conversation/slack/thread');
    await pumpScreen(t, await loadSheet(t), page, AppState(), size: const Size(730, 970));
    expect(network.requests, [('office', 'origin')]);
    expect(find.byType(SkeletonChat), waiting == null ? findsNothing : findsOneWidget);
    if (waiting != null) {
      expect(waiting, findsOneWidget);
      final rows = find.descendant(of: find.byType(SkeletonChat), matching: find.byType(InboxLine));
      expect(rows, findsWidgets);
      for (final line in t.widgetList<InboxLine>(rows)) {
        expect(line.inThread, isTrue);
        expect(line.onMenu, isNull);
        expect(line.onEditedTap, isNull);
        expect(line.onReact, isNull);
      }
      expect(rows.hitTestable(), findsNothing);
    }
    network.started.complete('');
    await settle(t);
    expect(find.byType(SkeletonChat), findsNothing);
    return network;
  }

  testWidgets('Replies said to be there and not held yet are stood in for until they come', (t) async {
    await thread(t, on: _Unread(), waiting: find.bySemanticsLabel('Loading replies…'));
    await close(t);
  });

  testWidgets('A thread groups replies within five minutes and retains the original edited message', (t) async {
    await thread(t);
    for (final minute in [1, 4, 10]) {
      expect(t.widget<InboxLine>(find.byKey(ValueKey('reply-$minute'))).first, minute != 4);
    }
    await t.tap(find.byKey(const ValueKey('edited-origin')));
    await settle(t);
    expect(find.textContaining('Old plans'), findsOneWidget);
    expect(find.text('Copy original'), findsOneWidget);
    await close(t);
  });
  for (final keyboard in [true, false]) {
    testWidgets('A reply menu is reachable by ${keyboard ? "keyboard" : "the message actions shortcut"}', (t) async {
      await thread(t);
      final line = find.byKey(const ValueKey('reply-4'));
      final context = t.element(line);
      if (keyboard) {
        Focus.of(context).requestFocus();
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      } else {
        final more = MessageMenuScope.more(context)!;
        expect(more.label, 'Message actions');
        more.onPress();
      }
      await settle(t);
      expect(find.text('Copy'), findsWidgets);
      await close(t);
    });
  }
}
