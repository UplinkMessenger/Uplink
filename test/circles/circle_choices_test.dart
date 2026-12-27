// Synthetic, unsigned records. No device account, chat route or key store.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/relay_offers.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../support/circle_widgets.dart';

void main() {
  final recorded = jsonDecode(File('native/core/vectors/circle_choices_v2.json').readAsStringSync()) as Map<String, dynamic>;
  final owner = '02${'01' * 32}', first = 'bb' * 32, second = 'cc' * 32, last = 'dd' * 32;

  testCircleWidgets('a link waits for the member, survives Not now and disappears on dismissal', (tester) async {
    final circles = Circles.instance;
    final circle = Circle(seed: 'aa' * 32, owner: owner, manifest: CircleManifest(owner: owner, name: 'Night Owls'));
    final received = await circles.offerLink(circle.link, from: 'Maya');
    expect(received?.held, isNull);
    expect(received?.invite?.seed, circle.seed);
    expect(circles.invite?.from, 'Maya');
    await circles.laterInvite(circle.seed);
    expect(circles.invite, isNull);
    expect(circles.invites.single.later, isTrue);
    await circles.dismissInvite(circle.seed);
    expect(circles.invites, isEmpty);
    expect(circles.all, isEmpty);
  });

  test('the editor reproduces the original role letters, field order, space rooms and circle record', () {
    final extra = CircleManifest.roleWords(
      roles: const [
        CircleRole(id: 'writer', name: 'Writer', perms: {CirclePerm.write, CirclePerm.files}),
        CircleRole(id: 'helper', name: 'Helper', perms: {CirclePerm.invite}),
      ],
      assignments: const {'sam1': ['writer'], 'anne': ['helper', 'writer'], 'sam2': []},
      everyone: const {CirclePerm.claude, CirclePerm.voice},
      overrides: {
        first: const {
          'writer': CircleOverride(allow: {CirclePerm.invite}),
          '@': CircleOverride(deny: {CirclePerm.files}),
        },
        last: const {'writer': CircleOverride(deny: {CirclePerm.write})},
      },
    )..['mg1'] = {first: {'sam2': 'w'}};
    expect(jsonEncode(extra), jsonEncode(recorded['roles']));
    final record = CircleManifest(owner: owner, name: 'Names', extra: extra, spaces: [
      CircleSpace(seed: first, name: 'General', kind: SpaceKind.text, extra: const {'slow': 10}),
      CircleSpace(seed: second, name: 'General', order: 1, extra: const {'adm': true}),
      CircleSpace(seed: last, name: 'Read only', kind: SpaceKind.text, order: 2, extra: const {'rdo': true}),
    ]);
    final circle = Circle(seed: 'aa' * 32, owner: owner, manifest: record);
    expect(record.said, recorded['manifest']);
    expect(jsonEncode(circle.toJson()), jsonEncode(recorded['json']));
    expect(RelayOffers.roomsOf(circle).toList(), recorded['rooms']);
    expect(circle.awaitingManifest, isFalse);
    expect(record.spaceCount, 3);
    expect(record.moderates(record.ownerId), isTrue);
    expect(record.moderates('sam1'), isFalse);
  });

  test('circle system notes and capped names keep the old answers', () {
    for (final row in recorded['notes'] as List) {
      expect(CircleSystemNote.fromJson(row[0])?.toJson(), row[1]);
    }
    for (final row in recorded['names'] as List) {
      expect(capName(row[0] as String?), row[1]);
    }
    expect(slowModeChoices, [0, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600]);
  });

  test('only complete arguments offer access review, including duplicate names and room titles', () {
    for (final e in (recorded['commands'] as Map<String, dynamic>).entries) {
      final choices = core.circleCompletions(
        record: recorded['manifest'] as String, me: recorded['owner'] as String, input: e.key,
        people: const [
          (id: 'sam1', name: 'Sam', guest: false, quick: false),
          (id: 'sam2', name: 'Sam', guest: false, quick: false),
          (id: 'anne', name: 'Anne ~ Smith', guest: false, quick: false),
        ],
      );
      expect([for (final i in choices) i.kind == core.CircleSuggestion.review ? 'Check access' : i.token], e.value, reason: e.key);
    }
  });
}
