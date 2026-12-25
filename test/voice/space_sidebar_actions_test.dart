// Spaces in the sidebar: the person's own groups of them (lib/voice/space_groups.dart), kept on this device only,
// and the controls beside each caller in a space (lib/ui/shell/sidebar_voice.dart).
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/shell/sidebar_voice.dart';
import 'package:ghost_messaging/ui/spaces/space_groups_ui.dart';
import 'package:ghost_messaging/voice/space_groups.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/list_harness.dart';
import '../support/open_space_fakes.dart';

void main() {
  Future<void> tap(WidgetTester t, Finder target) async {
    await t.tap(target);
    await settle(t);
  }

  testWidgets('a local group can fold, rename and release one space before deleting the group', (t) async {
    ListPhone(const []).install();
    final app = AppState();
    final groups = SpaceGroups.instance..start(app);
    addTearDown(groups.reset);
    final id = groups.make('Weekend');
    final lounge = VoiceChannel.make('Lounge');
    final walks = VoiceChannel.make('Walks');
    groups
      ..move(walks.seed, id)
      ..move(lounge.seed, id);
    await pumpScreen(
      t,
      await loadSheet(t),
      ListenableBuilder(
        listenable: groups,
        builder: (context, _) => ListView(
          children: [
            for (final row in spaceRows([walks, lounge]))
              if (row is SpaceGroupHeading)
                SpaceGroupRow(heading: row)
              else if (row is VoiceChannel)
                GestureDetector(onTap: () => pickSpaceGroup(context, row), child: Text(row.name)),
          ],
        ),
      ),
      app,
    );
    expect(find.text('Lounge'), findsOneWidget);
    await tap(t, find.text('WEEKEND'));
    expect(groups.folded(id), isTrue);
    expect(find.text('Lounge'), findsNothing);
    await t.longPress(find.text('WEEKEND'));
    await settle(t);
    await tap(t, find.text('Rename group'));
    expect(t.widget<EditableText>(find.byType(EditableText)).controller.text, 'Weekend');
    await t.enterText(find.byType(EditableText), '  Outdoors  ');
    await tap(t, find.text('Save'));
    expect(groups.byId(id)!.name, 'Outdoors');
    expect(groups.folded(id), isTrue);
    await tap(t, find.text('OUTDOORS'));
    await tap(t, find.text('Walks'));
    await tap(t, find.text('No group'));
    expect(groups.groupOf(walks.seed), isNull);
    expect(groups.groupOf(lounge.seed), id);
    expect(t.getCenter(find.text('Walks')).dy, lessThan(t.getCenter(find.text('OUTDOORS')).dy));
    await tap(t, find.byWidgetPredicate((w) => w is IconTap && w.label == 'Outdoors options'));
    await tap(t, find.text('Delete group'));
    expect(groups.groups, isEmpty);
    expect(groups.groupOf(lounge.seed), isNull);
    expect(find.text('Lounge'), findsOneWidget);
    expect(find.text('Walks'), findsOneWidget);
  });

  for (final active in [true, false]) {
    testWidgets('participant controls follow current call membership for a linked account, active=$active', (t) async {
      ListPhone(const []).install();
      final session = VoiceSession(channel: VoiceChannel.make('Games'), route: FakeRoute(FakeHub(), 'local'), media: FakeMedia(), name: 'Sam');
      addTearDown(session.leave);
      if (active) session.members['remote'] = const VoiceMember('remote', name: 'Jo');
      final roster = SidebarVoicePeople(
        prefix: 'linked',
        people: const [SidebarVoicePerson(id: 'profile', levelId: 'remote', name: 'Jo', picture: SizedBox.square(dimension: 32))],
        total: 1,
        session: session,
      );
      await pumpScreen(
        t,
        await loadSheet(t),
        Center(child: roster),
        AppState(),
        size: const Size(950, 850),
        platform: 'desktop',
      );
      await t.tap(find.byKey(const ValueKey('linked-profile')), buttons: kSecondaryButton);
      await settle(t);
      expect(find.text('Copy name'), findsOneWidget);
      final controls = find.text('Participant controls');
      if (active) {
        await tap(t, controls);
        expect(find.text('In the call'), findsOneWidget);
        expect(find.text('Whisper'), findsOneWidget);
        expect(find.text('Left the call'), findsNothing);
      } else {
        expect(controls, findsNothing);
      }
      await t.pumpWidget(const SizedBox());
    });
  }
}
