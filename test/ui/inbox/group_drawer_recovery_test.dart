// A group's drawer on another network (lib/ui/inbox/group_drawer.dart) when the network refuses a change, answers late, or
// the group is gone.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/inbox/group_drawer.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';

class _Groups extends FakeNetwork {
  _Groups() : super('signal', 'Signal', const [], {});
  bool denied = false;
  bool missing = false;
  bool photo = false;
  String title = 'Walking club', description = 'Weekends only';
  Completer<void>? delayed;
  final changes = <GroupChange>[];
  GroupDetails get current => GroupDetails(
    title: title,
    description: description,
    admin: true,
    canEditInfo: true,
    canAddPeople: true,
    supports: const {
      GroupFeature.title,
      GroupFeature.description,
      GroupFeature.photo,
      GroupFeature.addPeople,
      GroupFeature.inviteLink,
    },
    photo: photo ? File('assets/stickers/mischief/01.png').absolute.path : null,
    inviteLink: 'https://example.invalid/group',
    people: const [GroupPerson(id: 'u1', name: 'Alex', me: true)],
    pending: const [GroupPerson(id: 'u2', name: 'Jamie')],
  );
  @override
  List<InboxContact> get contacts => const [
    InboxContact(network: 'signal', id: 'u1', name: 'Alex'),
    InboxContact(network: 'signal', id: 'u2', name: 'Jamie'),
  ];
  @override
  Future<GroupDetails?> groupDetails(String chatId) async {
    if (missing) throw StateError('No longer available');
    return current;
  }

  @override
  Future<GroupDetails?> changeGroup(String chatId, GroupChange change) async {
    expect(chatId, 'club');
    changes.add(change);
    await delayed?.future;
    if (denied) throw StateError('Permission denied');
    title = change.title ?? title;
    description = change.description ?? description;
    if (change.photo != null) photo = change.photo!.isNotEmpty;
    return current;
  }
}

void main() {
  late _Groups net;
  late ListPhone phone;
  setUp(() {
    phone = ListPhone([])..install();
    net = _Groups();
    Inbox.instance = Inbox.of([net]);
    addTearDown(() => Inbox.instance = null);
  });
  final title = find.byType(EditableText).first;
  final description = find.byType(EditableText).last;
  Future<void> open(WidgetTester t) async {
    final page = GroupDrawer(network: net, chatId: 'club');
    expect(page.usagePage, 'drawer/group');
    await pumpScreen(t, await loadSheet(t), page, AppState(), size: const Size(580, 1300));
  }

  Future<void> finish(WidgetTester t) async {
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
  }

  Future<void> tap(WidgetTester t, String text) async {
    final choice = find.text(text);
    await t.ensureVisible(choice);
    await t.pump();
    await t.tap(choice);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('Unavailable groups display a readable reason and no stale controls', (t) async {
    net.missing = true;
    await open(t);
    expect(find.text('No longer available'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await close(t);
  });

  testWidgets('The description can be retried after denial and cleared without resaving unchanged text', (t) async {
    await open(t);
    net.denied = true;
    await t.enterText(description, '  Meetup soon  ');
    await finish(t);
    expect(find.text("Couldn't change the group: Permission denied"), findsOneWidget);
    expect(net.description, 'Weekends only');
    net.denied = false;
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await t.enterText(description, 'Meetup soon');
    await finish(t);
    expect(net.description, 'Meetup soon');
    await t.enterText(description, '   ');
    await finish(t);
    expect(net.description, isEmpty);
    await t.enterText(description, '');
    await finish(t);
    expect(net.changes.map((c) => c.description), ['Meetup soon', 'Meetup soon', '']);
    await close(t);
  });

  testWidgets('A late rename result preserves a description typed while the request was pending', (t) async {
    final response = net.delayed = Completer<void>();
    await open(t);
    await t.enterText(title, 'Outdoor club');
    await finish(t);
    await t.enterText(description, 'Tomorrow morning');
    response.complete();
    await settle(t);
    expect(net.title, 'Outdoor club');
    expect(t.widget<EditableText>(description).controller.text, 'Tomorrow morning');
    await finish(t);
    expect(net.description, 'Tomorrow morning');
    await close(t);
  });

  for (final mode in ['pickImages', 'cacheCopy', 'cancel', 'set', 'remove']) {
    testWidgets('Group picture $mode affects only this group and surfaces a device failure', (t) async {
      net.photo = mode == 'remove';
      final copies = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async {
          if (call.method == mode) throw PlatformException(code: 'denied', message: 'Photo access denied');
          if (call.method == 'pickImages') return mode == 'cancel' ? <String>[] : ['content:first', 'content:second'];
          if (call.method == 'cacheCopy') {
            copies.add(call.arguments['uri'] as String);
            return 'picked.png';
          }
          return null;
        },
      );
      await open(t);
      await tap(t, 'Change picture');
      await tap(t, mode == 'remove' ? 'Remove the picture' : 'Choose a picture');
      if (mode == 'set') {
        expect(copies, ['content:first']);
        expect(net.changes.single.photo, 'picked.png');
      } else if (mode == 'remove') {
        expect(net.changes.single.photo, '');
      } else {
        expect(net.changes, isEmpty);
        if (mode != 'cancel') expect(find.textContaining('Photo access denied'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await close(t);
    });
  }

  testWidgets('Pending invites are not offered twice and copying shares the exact link', (t) async {
    await open(t);
    await tap(t, 'Add people');
    expect(find.text('Everyone in your Signal contacts is in this group already'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, 'Copy invite link');
    expect(phone.copied, [net.current.inviteLink]);
    expect(net.changes, isEmpty);
    await close(t);
  });
}
