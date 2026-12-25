// What was kept and can't be read back says nothing of what the person has: each says so of itself, so that none of it
// is taken for removed on the account's other devices (SharedPart.damaged), and the rest is read all the same.
import 'dart:convert';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_parts.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/space_groups.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('gm'), (_) async => null);

  const cut = '["one","tw';
  Set<String> damaged(AppState app) => {for (final p in [...sharedParts(app), ...sharedLook(app)]) if (p.damaged) p.id};

  test('nothing kept is no damage, and each list that was cut short says so by itself', () {
    expect(damaged(AppState()), isEmpty);
    final themes = AppState()..keep(CustomTheme.savedPref, cut);
    expect(damaged(themes), {'themes'});
    expect(damaged(AppState()..keep(CustomTheme.savedPref, '["one"]')), isEmpty);
    expect(damaged(AppState()..keep('map_bookmarks_chat', cut)), hasLength(1));
    expect(damaged(AppState()..keep('map_bookmarks_chat', '[]')), isEmpty);
    expect(damaged(AppState()..keep('inbox_telegram_blocked_names', '{"a":')), {'blocked_names'});
    expect(damaged(AppState()..keep('inbox_telegram_blocked_names', '{"a":"Ann"}')), isEmpty);
  });

  test('the archived spaces unreadable, the muted people beside them are still muted', () async {
    final app = AppState()
      ..keep('voice_archived', cut)
      ..keep('voice_people', jsonEncode({'m': ['ben'], 'v': {'amy': 0.5, 'broken': 'x'}}));
    await Voice.instance.start(app);
    expect(Voice.instance.silencedIds, {'ben'});
    expect(damaged(app), {'archived_spaces'});
  });

  test('the groups of spaces unreadable', () {
    SpaceGroups.instance.reset();
    addTearDown(SpaceGroups.instance.reset);
    SpaceGroups.instance.start(AppState());
    expect(damaged(AppState()), isNot(contains('space_groups')));
    SpaceGroups.instance.reset();
    SpaceGroups.instance.start(AppState()..keep('space_groups', '{"groups":[{'));
    expect(SpaceGroups.instance.unread, isTrue);
  });

  test('whether vouches show is told only once they are read', () {
    final before = Buddies.instance;
    addTearDown(() => Buddies.instance = before);
    expect(const VouchesPart().ready, isFalse);
    expect(const VouchesPart().first('shown', false, true), 1, reason: 'of two devices that never met, the one that shows less');
    expect(const VouchesPart().first('shown', true, false), -1);
  });
}
