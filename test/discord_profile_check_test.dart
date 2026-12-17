import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/discord_oauth.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common.dart';
import 'package:ghost_messaging/ui/discord_profile_check.dart';
import 'package:ghost_messaging/ui/inbox_ui.dart';
import 'package:ghost_messaging/ui/settings.dart';

import 'support/space_call_harness.dart';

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
