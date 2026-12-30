// Changing your username, from Account and from Profile. The old one stays until the new one is saved.
// A taken name, a lost connection and a half-typed draft must not lose what was written.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart';
import 'package:ghost_messaging/ui/people/profile.dart';
import 'package:ghost_messaging/ui/people/username_editor.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/profile_actions.dart' show greetProfile;

Finder key(String name) => find.byKey(ValueKey(name));
Finder get input => find.descendant(of: key('username-field'), matching: find.byType(EditableText));
bool saveEnabled(WidgetTester tester) => tester.widget<GlacierPressable>(key('username-save')).onPressed != null;

void main() {
  final me = Me.instance;
  late List<Map<String, Object?>> requests;
  late Future<Map<String, dynamic>> Function(Map<String, Object?>) change;
  setUp(() {
    ListPhone([]).install();
    requests = [];
    change = (request) async {
      requests.add(request);
      return {'ok': true};
    };
  });
  tearDown(() {
    me.asking = null;
    Account.instance = null;
  });

  Future<void> open(WidgetTester tester, {bool profile = false, bool named = true, bool ready = true, bool narrow = false}) async {
    final store = MemoryMeStore()
      ..set('acct_address', '0x1234567890abcdef')
      ..set('me_display', 'Maya Chen');
    if (named) store.set('me_username', 'maya');
    Account.instance.store = store;
    await me.start(store, ValueNotifier(0), () => null);
    await greetProfile((request) => change(request), ready: ready);
    final screen = profile ? const ProfileScreen() : SettingsPaneScope(
      finder: SettingsFinder(),
      child: Builder(builder: (context) => ListView(padding: const EdgeInsets.all(26), children: [accountSection(context)])),
    );
    await pumpScreen(tester, await loadSheet(tester), screen, AppState()..setTheme('dark'),
        theme: 'dark', size: narrow ? const Size(350, 640) : const Size(800, 800), platform: narrow ? 'mobile' : 'desktop');
    await tester.tap(key('edit-username'));
    await settle(tester);
    expect(key('username-editor'), findsOneWidget);
    expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(input, text);
    await tester.pump();
  }

  testWidgets('Display as identifies the original handle without claiming or renaming it', (tester) async {
    final store = MemoryMeStore()..set('me_username', 'maya');
    await me.start(store, ValueNotifier(0), () => null);
    me.asking = change;
    await pumpScreen(tester, await loadSheet(tester), Builder(builder: displayUsernameRow), AppState());
    expect(find.text('@maya'), findsOneWidget);
    await tester.tap(key('display-username'));
    await settle(tester);
    expect(find.text('Your original username still works.'), findsOneWidget);
    await tester.tap(find.text('@maya').last);
    await settle(tester);
    expect(me.username, 'maya');
    expect(requests, isEmpty);
  });

  testWidgets('a rejected display change leaves the original selection available for retry', (tester) async {
    final attempts = <String>[];
    await pumpScreen(tester, await loadSheet(tester), RegisteredUsernames(
      original: 'maya',
      selected: null,
      names: const ['luna'],
      save: (name) async {
        attempts.add(name);
        return false;
      },
    ), AppState());
    await tester.tap(key('display-as-luna'));
    await settle(tester);
    expect(attempts, ['luna']);
    expect(find.textContaining('Couldn’t verify this username'), findsOneWidget);
    expect(find.descendant(of: key('display-as-'), matching: find.text('Currently displayed')), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Account keeps the old username until a valid change is explicitly saved', (tester) async {
    await open(tester);
    expect(saveEnabled(tester), isFalse);
    expect(find.textContaining('Anyone can claim @maya'), findsOneWidget);
    for (final text in ['ab', 'two words', 'a..b', '_first', 'x' * 21, '@MAYA']) {
      await type(tester, text);
      expect(saveEnabled(tester), isFalse, reason: text);
    }
    expect(find.text('This is already your username.'), findsOneWidget);
    await type(tester, ' @Maya.Chen_2 ');
    expect(find.text('You’ll be @maya.chen_2'), findsOneWidget);
    expect(saveEnabled(tester), isTrue);
    expect(requests, isEmpty);
    await tester.tap(key('username-cancel'));
    await settle(tester);
    expect(key('username-editor'), findsNothing);
    expect(me.username, 'maya');
    expect(requests, isEmpty);
  });

  testWidgets('Profile rejects a taken name inline, allows correction and keeps the display name', (tester) async {
    await open(tester, profile: true);
    change = (request) async {
      requests.add(request);
      return request['name'] == 'taken' ? {'ok': false, 'err': 'taken'} : {'ok': true};
    };
    await type(tester, 'taken');
    await tester.tap(key('username-save'));
    await settle(tester);
    expect(find.text('@taken is taken.'), findsOneWidget);
    expect(saveEnabled(tester), isFalse);
    await type(tester, '@TAKEN');
    expect(saveEnabled(tester), isFalse);
    expect(me.username, 'maya');
    await type(tester, '@Maya.Chen');
    expect(find.text('@taken is taken.'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(requests, [{'dir': 'claim', 'name': 'taken'}, {'dir': 'claim', 'name': 'maya.chen'}]);
    expect(key('username-editor'), findsNothing);
    expect(find.descendant(of: key('edit-username'), matching: find.text('@maya.chen')), findsOneWidget);
    expect(me.displayName, 'Maya Chen');
    expect(me.username, 'maya.chen');
  });

  testWidgets('A failed connection can retry the same draft', (tester) async {
    await open(tester);
    change = (request) async {
      requests.add(request);
      if (requests.length == 1) throw MeError('Connection lost');
      return {'ok': true};
    };
    await type(tester, 'maya.chen');
    await tester.tap(key('username-save'));
    await settle(tester);
    expect(find.text('Connection lost'), findsOneWidget);
    expect(saveEnabled(tester), isTrue);
    expect(me.username, 'maya');
    await tester.tap(key('username-save'));
    await settle(tester);
    expect(me.username, 'maya.chen');
    expect(requests.length, 2);
  });

  testWidgets('Offline drafts survive reconnect, save once, and cannot be cancelled mid-request', (tester) async {
    await open(tester, ready: false, narrow: true);
    await type(tester, 'new_maya');
    expect(find.textContaining('offline'), findsOneWidget);
    expect(saveEnabled(tester), isFalse);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(requests, isEmpty);
    me.seed(ready: true);
    await tester.pump();
    expect(saveEnabled(tester), isTrue);
    final reply = Completer<Map<String, dynamic>>();
    change = (request) {
      requests.add(request);
      return reply.future;
    };
    await tester.tap(key('username-save'));
    await tester.tap(key('username-save'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Saving…'), findsOneWidget);
    expect(requests, [{'dir': 'claim', 'name': 'new_maya'}]);
    expect(me.username, 'maya');
    reply.complete({'ok': true});
    await settle(tester);
    expect(key('username-editor'), findsNothing);
    expect(find.text('@new_maya'), findsOneWidget);
  });

  testWidgets('First claim has no release warning and Escape discards the draft', (tester) async {
    await open(tester, named: false);
    expect(find.textContaining('Anyone can claim'), findsNothing);
    await type(tester, 'maya');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(key('username-editor'), findsNothing);
    expect(me.username, isNull);
    expect(requests, isEmpty);
  });
}
