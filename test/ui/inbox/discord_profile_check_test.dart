// The Discord name check under Settings › Connections (lib/ui/inbox/discord_profile_check.dart): verify, cancel, retry and
// forget. It is separate from the Discord inbox and never turns that on.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/discord_oauth.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/inbox/discord_profile_check.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../../support/space_call_harness.dart';

class _Approval implements DiscordOAuth {
  final result = Completer<String>();
  bool cancelled = false;
  @override
  Future<String> authorize(Future<bool> Function(String) open, {Duration timeout = const Duration(minutes: 5)}) =>
      result.future;
  @override
  void cancel() => cancelled = true;
}

void main() {
  testWidgets('Connections offers the configured pilot even with no installed chat helpers', (tester) async {
    final h = await SpaceHarness.load(tester);
    final oldStandalone = Sms.standalone;
    Sms.standalone = true;
    Inbox.instance = Inbox.of([]);
    addInboxSettings();
    addTearDown(() {
      Sms.standalone = oldStandalone;
      Inbox.instance = null;
      SettingsSources.remove(inboxSettingsSections);
    });
    await h.shoot(
      tester,
      const SettingsSectionScreen('connections'),
      'discord-settings',
      dir: '../build/discord-pilot',
      size: const Size(540, 420),
    );
    expect(find.byType(DiscordProfileCheck), DiscordOAuth.configured ? findsOneWidget : findsNothing);
    expect(
      find.byKey(const ValueKey('discord-profile-verify')),
      DiscordOAuth.configured ? findsOneWidget : findsNothing,
    );
    expect(Inbox.instance.ready, isEmpty);
  });

  group('desktop profile check', () {
    final attempts = <_Approval>[];
    const channel = MethodChannel('ghost_messaging/sms');
    setUp(() {
      attempts.clear();
      final standalone = Sms.standalone;
      final owner = Net.instance.id;
      Sms.standalone = true;
      Net.instance.id = 'localowner';
      addTearDown(() {
        Sms.standalone = standalone;
        Net.instance.id = owner;
      });
    });

    Future<void> open(WidgetTester tester, {Future<Object?> Function(MethodCall)? store}) async {
      final h = await SpaceHarness.load(tester);
      if (store != null) tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, store);
      await h.shoot(tester, GhostPage(
        title: 'Connections',
        back: false,
        body: ListView(children: [
          DiscordProfileCheck(attempt: () {
            final attempt = _Approval();
            attempts.add(attempt);
            return attempt;
          }),
        ]),
      ), 'profile-check', size: const Size(540, 670), dir: '../build/discord-pilot');
    }

    Future<void> start(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('discord-profile-verify')));
      await tester.pump();
      expect(find.text('Waiting for Discord…'), findsOneWidget);
    }

    testWidgets('expiry and failed verification explain how to retry, while cancellation clears the error', (tester) async {
      await open(tester);
      for (final (failure, message) in [
        (DiscordSignInProblem.expired, 'Sign-in timed out. Start again to get a new link.'),
        (DiscordSignInProblem.verification, 'Couldn’t verify your Discord profile. Check your connection and try again.'),
        (DiscordSignInProblem.cancelled, null),
      ]) {
        await start(tester);
        attempts.last.result.completeError(failure);
        await tester.pumpAndSettle();
        if (message != null) expect(find.text(message), findsOneWidget);
        expect(find.text('Verify with Discord'), findsOneWidget);
      }
      expect(find.textContaining('Couldn’t verify'), findsNothing);
      expect(find.textContaining('Sign-in timed out'), findsNothing);
    });

    testWidgets('storage failure leaves a session-only result and a failed removal can be retried', (tester) async {
      final writes = <String>[];
      await open(tester, store: (call) async {
        if (call.method == 'secretKeep') {
          expect(call.arguments['name'], 'discord_profile_check_localowner');
          writes.add(call.arguments['value'] as String);
          if (writes.length < 3) throw PlatformException(code: 'locked');
        }
        return null;
      });
      await start(tester);
      attempts.last.result.complete('@sky');
      await tester.pumpAndSettle();
      expect(find.text('Verified for this session. Uplink couldn’t save the name.'), findsOneWidget);
      expect(find.text('Last verified as @sky'), findsOneWidget);
      await tester.tap(find.text('Forget verified name'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t remove the saved name. Try again.'), findsOneWidget);
      expect(find.text('Last verified as @sky'), findsOneWidget);
      await tester.tap(find.text('Forget verified name'));
      await tester.pumpAndSettle();
      expect(find.textContaining('@sky'), findsNothing);
      expect(writes, ['@sky', '', '']);
    });

    testWidgets('forgetting a verified name wins over a stale restore from the local store', (tester) async {
      final read = Completer<String>();
      await open(tester, store: (call) async => call.method == 'secretRead' ? read.future : null);
      await start(tester);
      attempts.last.result.complete('@sky');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Forget verified name'));
      await tester.pumpAndSettle();
      read.complete('@before');
      await tester.pumpAndSettle();
      expect(find.textContaining('@before'), findsNothing);
      expect(find.text('Verify with Discord'), findsOneWidget);
    });

    testWidgets('a late restore cannot show a different account’s verified name', (tester) async {
      final read = Completer<String>();
      await open(tester, store: (call) async => call.method == 'secretRead' ? read.future : null);
      Net.instance.id = 'otherowner';
      read.complete('@private');
      await tester.pumpAndSettle();
      expect(find.textContaining('@private'), findsNothing);
    });
  });

  testWidgets('verify, cancel, retry and forget a local name without enabling an inbox', (tester) async {
    final h = await SpaceHarness.load(tester);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final oldStandalone = Sms.standalone;
    final oldId = Net.instance.id;
    Sms.standalone = true;
    Net.instance.id = 'testowner';
    addTearDown(() {
      Sms.standalone = oldStandalone;
      Net.instance.id = oldId;
    });
    final saved = <String, String>{};
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'secretKeep') {
        saved[call.arguments['name']] = call.arguments['value'];
      }
      if (call.method == 'secretRead') return saved[call.arguments['name']];
      return null;
    });
    final attempts = <_Approval>[];
    Widget page() => GhostPage(
      title: 'Connections',
      back: false,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DiscordProfileCheck(
            attempt: () {
              final a = _Approval();
              attempts.add(a);
              return a;
            },
          ),
        ],
      ),
    );
    await h.shoot(tester, page(), 'discord-profile-check', size: const Size(500, 400), dir: '../build/discord-pilot');
    final button = find.byKey(const ValueKey('discord-profile-verify'));
    expect(find.text('Verify with Discord'), findsOneWidget);
    await tester.tap(button);
    await tester.pump();
    expect(find.text('Waiting for Discord…'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(attempts.first.cancelled, isTrue);
    await tester.tap(button);
    await tester.pump();
    attempts.first.result.complete('@late');
    attempts.last.result.completeError(DiscordSignInProblem.denied);
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    expect(find.textContaining('didn’t grant'), findsOneWidget);
    await tester.tap(button);
    await tester.pump();
    attempts.last.result.complete('@mira');
    await h.again(tester, 'discord-profile-checked', dir: '../build/discord-pilot');
    expect(find.textContaining('Last verified as @mira'), findsOneWidget);
    expect(saved, {'discord_profile_check_testowner': '@mira'});
    await h.shoot(
      tester,
      page(),
      'discord-profile-restored',
      dark: true,
      dir: '../build/discord-pilot',
      size: const Size(340, 500),
    );
    expect(find.textContaining('Last verified as @mira'), findsOneWidget);
    await tester.tap(find.text('Forget verified name'));
    await tester.pumpAndSettle();
    expect(saved.values.single, isEmpty);
    expect(find.textContaining('@mira'), findsNothing);
    await tester.tap(button);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(attempts.last.cancelled, isTrue);
  });
}
