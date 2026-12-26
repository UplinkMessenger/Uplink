// The settings of one chat (lib/ui/chat/chat_settings.dart), with a friend by username, a phone number or a group:
// verifying, blocking, dialling and renaming, and what is said when a change is refused.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/groups.dart';
import 'package:ghost_messaging/friends/safety_number.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/chat_settings.dart';

import '../../support/chat_group.dart';
import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';
import '../../support/settings_actions.dart';

class _Desktop implements SmsCalls {
  _Desktop(this.phone);
  final SmsCalls phone;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => phone.invokeMethod<T>(method, arguments);
}

class _Directory extends ProfileFriends {
  _Directory(NetKeys keys) : _local = (id: keys.id, key: base64Encode(keys.public));
  final ({String id, String key}) _local;
  @override
  ({String id, String key}) get me => _local;

  @override
  Future<void> block(String id, {String username = '', String key = ''}) async {
    calls.add('block $username');
    all = [Buddy(id: id, key: key, username: username, state: 'blocked')];
    notifyListeners();
  }

  @override
  Future<void> unblock(Buddy buddy) async {
    calls.add('unblock ${buddy.username}');
    all = [];
    notifyListeners();
  }
}

class _Managed extends ChatGroup {
  _Managed() : super(44);
  final names = <String>[];
  Completer<void>? saving;
  bool refuse = false;
  late Group current = Group(
    id: group.id,
    name: group.name,
    v: group.v,
    thread: 44,
    members: [
      const GroupMember(id: 'local', key: '', me: true, admin: true, name: 'Me'),
      group.members.last,
    ],
  );
  @override
  Group? ofThread(int thread) => thread == 44 ? current : null;

  @override
  Future<void> rename(String id, String name) async {
    names.add(name);
    if (saving != null) await saving!.future;
    if (refuse) throw StateError('offline');
    current = Group(id: id, name: name, v: current.v + 1, thread: 44, members: current.members);
    notifyListeners();
  }

  @override
  Future<void> setAdmin(String id, String member, bool admin) async => throw StateError('The group is unavailable');
}

void main() {
  const number = Person(address: '+15550100199', name: 'Maya');
  const handle = Person(address: '@maya', name: 'Maya');
  final keys = NetKeys.generate();
  final maya = Buddy(id: keys.id, key: base64Encode(keys.public), username: 'maya', name: 'Maya');
  late _Directory buddies;
  late AppState app;
  late ListPhone phone;
  setUp(() {
    phone = ListPhone([ListPhone.conversation(44, number.address, 'hello', name: number.name)])..install();
    app = AppState();
    buddies = _Directory(NetKeys.generate());
    final old = Buddies.instance;
    Buddies.instance = buddies;
    final calls = Sms.calls;
    addTearDown(() {
      Sms.calls = calls;
      Buddies.instance = old;
    });
  });

  Future<void> show(WidgetTester t, Person person) => drawSettings(
    t,
    ChatSettingsScreen(thread: 44, people: [person]),
    app: app,
    size: const Size(560, 1700),
  );

  testWidgets('username chat verifies a single buddy, then updates its privacy controls when blocked and unblocked', (tester) async {
    buddies.all = [maya];
    await show(tester, handle);
    await press(tester, keyed('chat-safety-number'));
    expect(keyed('friend-safety-digits'), findsOneWidget);
    await selectText(tester, 'They match: mark as verified');
    expect(SafetyNumber.verified(app, id: maya.id, key: maya.key), isTrue);
    expect(find.text('Verified: you compared it with Maya.'), findsOneWidget);
    await press(tester, keyed('chat-block'));
    expect(buddies.calls, isEmpty);
    await selectText(tester, 'Block');
    expect(buddies.calls, ['block maya']);
    expect(keyed('chat-safety-number'), findsNothing);
    expect(find.textContaining('You blocked Maya'), findsOneWidget);
    await press(tester, keyed('chat-unblock'));
    await selectText(tester, 'Unblock');
    expect(buddies.calls, ['block maya', 'unblock maya']);
    expect(keyed('chat-unblock'), findsNothing);
  });

  testWidgets('desktop copies a phone number and labels the clipboard action', (tester) async {
    Sms.calls = _Desktop(Sms.calls);
    await show(tester, number);
    await selectText(tester, number.address);
    expect(phone.copied, [number.address]);
    expect(find.text('Number copied'), findsOneWidget);
  });

  testWidgets('the phone dials a number but never forwards a username to its dialer', (tester) async {
    final dialled = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'dial') dialled.add(call.arguments['address'] as String);
      return null;
    });
    await show(tester, number);
    await selectText(tester, number.address);
    expect(dialled, [number.address]);
    await tester.pumpWidget(const SizedBox());
    await show(tester, handle);
    await selectText(tester, handle.address);
    expect(dialled, [number.address]);
    expect(phone.copied, [handle.address]);
    expect(find.text('Copied'), findsOneWidget);
  });

  testWidgets('a group admin gets feedback for an empty invite list and a declined role change', (tester) async {
    _Managed();
    await show(tester, number);
    await selectText(tester, 'Add people');
    expect(find.text('Every friend of yours is in it already'), findsOneWidget);
    await selectText(tester, 'Maya');
    await selectText(tester, 'Make admin');
    expect(find.text('The group is unavailable'), findsOneWidget);
  });

  testWidgets('submitting a shared name and losing focus while saving makes a single group update', (tester) async {
    final group = _Managed()..saving = Completer<void>();
    await show(tester, number);
    final input = find.byType(EditableText);
    await tester.enterText(input, '  Friday films  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester);
    group.saving!.complete();
    await settle(tester);
    expect(group.names, ['Friday films']);
    expect(tester.widget<EditableText>(input).controller.text, 'Friday films');
  });

  testWidgets('a refused group name remains editable and can be submitted again', (tester) async {
    final group = _Managed()..refuse = true;
    await show(tester, number);
    final input = find.byType(EditableText);
    await tester.enterText(input, 'Late show');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text("Couldn't save the name"), findsOneWidget);
    expect(tester.widget<EditableText>(input).controller.text, 'Late show');
    group.refuse = false;
    await tester.showKeyboard(input);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(group.current.name, 'Late show');
  });
}
