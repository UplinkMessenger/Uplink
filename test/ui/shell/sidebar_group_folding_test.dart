// Folded groups in the sidebar stay folded after leaving and after a restart, for Slack, Discord and circles.
// Each workspace keeps its own folds (lib/inbox/workspace_layout.dart).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/workspace_layout.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart';

import '../../support/circle_sample.dart';
import '../../inbox/inbox_account_helper_test.dart' show FakeHelper, settle;
import '../../support/space_call_harness.dart';

void main() {
  Future<SpaceHarness> setup(
    WidgetTester tester,
    Map<String, String> prefs,
  ) async {
    final h = await SpaceHarness.load(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (
          call,
        ) async {
          if (call.method == 'prefs') return Map.of(prefs);
          if (call.method == 'setPref') {
            final args = (call.arguments as Map).cast<String, String>();
            prefs[args['key']!] = args['value']!;
          }
          return null;
        });
    return h;
  }

  for (final network in ['discord', 'slack']) {
    testWidgets(
      '$network remembers folded groups after leaving and restarting, separately per workspace',
      (tester) async {
        final prefs = <String, String>{};
        final h = await setup(tester, prefs);
        final dir = Directory.systemTemp.createTempSync(
          'uplink-sidebar-folding',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        final helper = FakeHelper()..linked = true;
        helper.answer = (r) => switch (r['op']) {
          'workspaces' => [
            for (final id in ['100', '200'])
              {'id': id, 'name': 'Workspace $id', 'me': '9', 'connected': true},
          ],
          'channels' => [
            {
              'id': network == 'discord'
                  ? 'guild:${r['team']}:5'
                  : '${r['team']}:C5',
              'name': 'chess',
              'member': true,
            },
          ],
          _ => null,
        };
        final n = AccountHelper(
          network == 'discord' ? discordService : slackService,
          link: () async => helper.lines,
          folder: dir.path,
        );
        addTearDown(n.dispose);
        await tester.runAsync(() async {
          await n.start(AppState());
          await settle();
        });
        for (final id in ['100', '200']) {
          final channel = network == 'discord' ? 'guild:$id:5' : '$id:C5';
          prefs[WorkspaceLayouts.pref('$network:$id')] = jsonEncode({
            'groups': <String>[],
            'placed': {channel: 'own:w'},
            'order': <String, List<String>>{},
            'own': {'own:w': 'Games'},
          });
        }
        var app = AppState();
        await app.load();
        Future<void> open(String id) async {
          await h.shoot(
            tester,
            AppScope(
              state: app,
              child: WorkspaceScreen(network: n, workspace: id),
            ),
            'sidebar-folding-$network',
            size: SpaceHarness.computer,
          );
          await tester.runAsync(settle);
          await tester.pumpAndSettle();
        }

        final heading = find.text('GAMES');
        final channel = find.text('chess');
        await open('100');
        expect(channel, findsOneWidget);
        await tester.tap(heading);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(channel, findsNothing);
        await tester.pumpWidget(const SizedBox());
        await open('200');
        expect(
          channel,
          findsOneWidget,
          reason: 'the same group ID in another workspace is independent',
        );
        await tester.pumpWidget(const SizedBox());
        await open('100');
        expect(
          channel,
          findsNothing,
          reason: 'the original workspace is still folded',
        );
        await tester.pumpWidget(const SizedBox());
        app = AppState();
        await app.load();
        await open('100');
        expect(
          channel,
          findsNothing,
          reason: 'a fresh app reads the saved choice',
        );
        await tester.tap(heading);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(channel, findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        app = AppState();
        await app.load();
        await open('100');
        expect(channel, findsOneWidget, reason: 'opening a group is saved too');
        await tester.pump(const Duration(seconds: 6));
      },
    );
  }

  testWidgets(
    'Circle remembers folded groups and keeps unread spaces visible',
    (tester) async {
      final prefs = <String, String>{};
      final h = await setup(tester, prefs);
      var app = AppState();
      await app.load();
      Future<void> open() => h.shoot(
        tester,
        AppScope(
          state: app,
          child: CircleSpaceList(view: sampleCircleView(canEdit: false)),
        ),
        'sidebar-folding-circle',
      );
      final heading = find.text('ROOMS');
      final quiet = find.text('Study room');
      await open();
      expect(quiet, findsOneWidget);
      await tester.tap(heading);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(quiet, findsNothing);
      expect(
        find.text('Movie night'),
        findsOneWidget,
        reason: 'unread spaces stay visible',
      );
      await tester.pumpWidget(const SizedBox());
      await open();
      expect(quiet, findsNothing);
      await tester.pumpWidget(const SizedBox());
      app = AppState();
      await app.load();
      await open();
      expect(quiet, findsNothing);
      await tester.tap(heading);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(quiet, findsOneWidget);
    },
  );
}
