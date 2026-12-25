import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostSpinner;
import 'package:ghost_messaging/ui/people/username_friends.dart';

import '../support/list_harness.dart';

// An incoming request before either side accepts. No real contacts or invitations.
class _Request extends Fake implements Introduction {
  @override
  String get id => 'pending';
  @override
  IntroRole get role => IntroRole.guest;
  @override
  String get mine => 'sam';
  @override
  String get friendName => 'jane';
  @override
  String get question => 'Who plays piano?';
  @override
  int get until => DateTime(2030, 12, 1).millisecondsSinceEpoch;
  @override
  bool get offered => true;
  @override
  String get note => 'They like jazz';
  @override
  bool get connected => false;
  @override
  bool get needsAnswer => true;
}

class _Answers extends Fake implements Introductions {
  @override
  bool available = true;
  @override
  List<Introduction> items = [_Request()];
  @override
  List<Buddy> get choices => [
    for (var i = 0; i < 8; i++) Buddy(username: 'user$i', name: 'Person $i', id: 'contact-$i', key: ''),
  ];

  final closed = <String>[];
  late final decision = Completer<void>();
  @override
  Future<void> close(String id) async {
    closed.add(id);
    await decision.future;
    items.clear();
  }
}

class _Buddies extends Fake with ChangeNotifier implements Buddies {
  final answers = _Answers();
  @override
  Introductions get introductions => answers;
}

void main() {
  late _Buddies friends;
  setUp(() {
    friends = _Buddies();
    ListPhone([]).install();
    addTearDown(friends.dispose);
  });

  Future<void> show(WidgetTester t) async {
    final store = MemoryMeStore()
      ..setFlag('me_share_links', true)
      ..set('me_links', '{"forum":"@test_user"}');
    await t.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => t.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    await pumpScreen(
      t,
      await loadSheet(t),
      IntroductionsPage(buddies: friends),
      AppState(),
      size: const Size(580, 1300),
    );
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  for (final outcome in ['closed', 'offline', 'expired']) {
    testWidgets('Declining an introduction shows the actual result ($outcome)', (t) async {
      await show(t);
      expect(find.text('forum · @test_user'), findsOneWidget);
      await t.tap(find.text('Decline'));
      await settle(t);
      expect(find.byType(GhostSpinner), findsOneWidget);
      expect(friends.answers.closed, ['pending']);
      if (outcome == 'closed') {
        friends.answers.decision.complete();
      } else {
        friends.answers.decision.completeError(outcome == 'offline' ? StateError('offline') : MeError('Offer expired'));
      }
      await settle(t);
      expect(find.byType(GhostSpinner), findsNothing);
      expect(find.text('Decline'), outcome == 'closed' ? findsNothing : findsOneWidget);
      if (outcome == 'offline') expect(find.textContaining('Try again when connected.'), findsOneWidget);
      if (outcome == 'expired') expect(find.text('Offer expired'), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('Introduction search filters the local choices and hides them if access is lost', (t) async {
    await show(t);
    await t.tap(find.text('Ask friends'));
    await settle(t);
    expect(find.text('Person 0'), findsOneWidget);
    await t.enterText(find.byType(EditableText).last, 'UsEr7');
    await settle(t);
    expect(find.text('Person 0'), findsNothing);
    expect(find.text('Person 7'), findsOneWidget);
    friends.answers.available = false;
    await t.pump(const Duration(minutes: 1));
    expect(find.text('This introduction is no longer available.'), findsOneWidget);
    expect(find.text('Person 7'), findsNothing);
    expect(friends.answers.closed, isEmpty);
    await close(t);
  });
}
