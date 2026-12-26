// The palette's search of messages: only the answer to what is typed now is shown, and an Enter waits for it.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app/searches.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;

import '../../support/search_pilot.dart';

class _TestAccount extends Account {
  _TestAccount() : super(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore(), profiles: AppAccountProfiles());

  void change(String address) {
    store = MemoryMeStore()..kept['acct_address'] = address;
    notifyListeners();
  }
}

void main() {
  List<String> labels() => CommandPalette.live!.rows.map((r) => r.command.label).toList();
  InboxMessage item(String id, String text) => InboxMessage(id: id, text: text, date: DateTime.utc(2026), mine: false);
  late List<InboxMessage> history;
  setUp(() => history = [item('1', 'Alpha'), item('2', 'Beta')]);

  /// Types and presses Enter before anything else can go on.
  void typeAndEnter(WidgetTester t, String text) {
    t.testTextInput.enterText(text);
    t.widget<EditableText>(searchPilotField).onSubmitted!(text);
  }

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(searchPilotField, text);
    await t.pump();
  }

  testWidgets('an older answer does not take the place of a newer one, nor of what a filter finds', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    final found = Searches.of(AppState.of(AppShellState.live!.context)).found;
    await type(t, 'alpha');
    expect(labels(), ['Alpha']);
    final old = found.value;
    await type(t, 'beta');
    expect(labels(), ['Beta']);
    found.value = old;
    await t.pump();
    expect(labels(), ['Beta']);
    await type(t, 'is:unread');
    expect(labels(), isEmpty);
    found.value = old;
    await t.pump();
    expect(labels(), isEmpty);
    await closeSearchPilot(t, network);
  });

  testWidgets('narrow mobile search asks of the selected chat alone', (t) async {
    final network = await openSearchPilot(t, {
      '0': history,
      '1': [item('3', 'Beta from another chat')],
    }, mobile: true);
    await type(t, 'alpha');
    await t.tap(find.byKey(const ValueKey('command-related')));
    await t.pump();
    await type(t, 'beta');
    expect(labels(), ['Beta']);
    await closeSearchPilot(t, network);
  });

  testWidgets('more of a chat is gone through once that is asked for', (t) async {
    final network = await openSearchPilot(t, {
      '0': [item('old', 'Older text'), for (var i = 0; i < 30; i++) item('$i', 'Recent text')],
    });
    await type(t, 'older');
    expect(labels(), isEmpty);
    await t.tap(find.byKey(const ValueKey('command-extend-empty')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(labels(), ['Older text']);
    await closeSearchPilot(t, network);
  });

  testWidgets('Enter does not run the row before, and is let go of when something else is typed', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'alpha');
    typeAndEnter(t, 'beta');
    t.testTextInput.enterText('other');
    await t.pump();
    await t.pump();
    expect(labels(), isEmpty);
    expect(AppShellState.live!.paletteOpen, isTrue);
    await closeSearchPilot(t, network);
  });

  testWidgets('All merges message winners with live chats and preserves the uncapped total', (t) async {
    final network = await openSearchPilot(t, {
      for (var c = 0; c < 3; c++) '$c': [for (var i = 0; i < 30; i++) item('$i', 'Harbor $c:$i')],
    });
    await t.tap(find.byKey(const ValueKey('command-filter-all')));
    await t.pump();
    await type(t, 'harbor');
    expect(labels(), hasLength(60));
    expect(labels().take(3), ['Harbor', 'Harbor', 'Harbor']);
    expect(find.text('93 results', findRichText: true), findsOneWidget);
    await type(t, 'harbor is:read');
    await t.pump(const Duration(milliseconds: 100));
    expect(labels(), hasLength(60));
    expect(labels(), isNot(contains('Harbor')));
    expect(find.text('90 results', findRichText: true), findsOneWidget);
    await closeSearchPilot(t, network);
  });

  testWidgets('switching to All lets go of an Enter', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    typeAndEnter(t, 'beta');
    t.widget<GlacierPressable>(find.byKey(const ValueKey('command-filter-all'))).onPressed!();
    await t.pump();
    await t.pump();
    expect(labels(), contains('Beta'));
    expect(AppShellState.live!.paletteOpen, isTrue);
    await closeSearchPilot(t, network);
  });

  testWidgets('a full page builds visible rows and follows End, wraparound and Home', (t) async {
    final network = await openSearchPilot(t, {
      for (var c = 0; c < 3; c++) '$c': [for (var i = 0; i < 30; i++) item('$i', 'Travel chat$c $i')],
    });
    await type(t, 'travel');
    final rows = CommandPalette.live!.rows.toList();
    expect(rows, hasLength(60));
    Finder hit(int index) => find.byKey(ValueKey('command-hit-${rows[index].command.id}'));
    expect(hit(0).hitTestable(), findsOneWidget);
    expect(hit(59), findsNothing);
    for (final (key, visible) in [
      (LogicalKeyboardKey.end, 59),
      (LogicalKeyboardKey.arrowDown, 0),
      (LogicalKeyboardKey.arrowUp, 59),
      (LogicalKeyboardKey.home, 0),
    ]) {
      await t.sendKeyEvent(key);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(hit(visible).hitTestable(), findsOneWidget, reason: key.keyLabel);
    }
    await type(t, 'travel chat1');
    expect(labels(), hasLength(30));
    expect(t.takeException(), isNull);
    await closeSearchPilot(t, network);
  });

  testWidgets('switching accounts lets go of an Enter', (t) async {
    final original = Account.instance;
    final account = _TestAccount()..change('account-a');
    Account.instance = account;
    addTearDown(() => Account.instance = original);
    final network = await openSearchPilot(t, {'0': history});
    typeAndEnter(t, 'beta');
    account.change('account-b');
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(AppShellState.live!.paletteOpen, isFalse);
    await closeSearchPilot(t, network);
  });

  testWidgets('Enter waits for the active query before opening its result', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    typeAndEnter(t, 'BeTa');
    expect(AppShellState.live!.paletteOpen, isTrue);
    expect(network.read, isEmpty);
    await t.pump();
    await t.pump();
    expect(AppShellState.live!.paletteOpen, isFalse);
    expect(network.read, ['0']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
