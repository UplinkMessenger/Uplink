// The palette's search of messages while its answers are late. The one here ignores being closed, so an old answer
// always comes, and must never be shown.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app/finding.dart';
import 'package:ghost_messaging/core/core.dart' as core;
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';

import '../../support/search_pilot.dart';

class _TestAccount extends Account {
  _TestAccount() : super(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore(), profiles: AppAccountProfiles());

  void change(String address) {
    store = MemoryMeStore()..kept['acct_address'] = address;
    notifyListeners();
  }
}

class _Late implements MessageSearch {
  _Late(this.length, this.message);
  @override
  final int length;
  @override
  final core.SearchMessage Function(int) message;
  final calls = <(String, Completer<core.SearchFound?>)>[];
  bool closed = false;

  @override
  Future<core.SearchFound?> find(String typed) {
    final answer = Completer<core.SearchFound?>();
    if (typed.isEmpty) {
      answer.complete((total: 0, places: const <int>[], about: const <int>[]));
    } else {
      calls.add((typed, answer));
    }
    return answer.future;
  }

  void answer({int? at}) {
    final (typed, answer) = calls[at ?? calls.length - 1];
    final found = [
      for (var i = 0; i < length; i++)
        if (message(i).title.toLowerCase().contains(typed.toLowerCase())) i,
    ];
    answer.complete((total: found.length, places: found.take(MessageSearch.most).toList(), about: const <int>[]));
  }

  @override
  void close() => closed = true;
}

void main() {
  final workers = <_Late>[];
  List<String> labels() => CommandPalette.live!.rows.map((r) => r.command.label).toList();
  InboxMessage item(String id, String text) => InboxMessage(id: id, text: text, date: DateTime.utc(2026), mine: false);
  late List<InboxMessage> history;
  setUp(() {
    history = [item('1', 'Alpha'), item('2', 'Beta')];
    CommandPalette.debugMessageSearch = (length, message) {
      final search = _Late(length, message);
      workers.add(search);
      return search;
    };
  });
  tearDown(() {
    CommandPalette.debugMessageSearch = null;
    workers.clear();
  });
  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(searchPilotField, text);
    await t.pump();
  }

  testWidgets('older replies cannot replace a newer query or leak into a filter', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'alpha');
    await type(t, 'beta');
    final first = workers.single;
    first.answer();
    await t.pump();
    expect(labels(), ['Beta']);
    first.answer(at: 0);
    await t.pump();
    expect(labels(), ['Beta']);
    await type(t, 'alpha');
    await type(t, 'is:unread');
    expect(first.closed, isTrue);
    first.answer();
    await t.pump();
    expect(labels(), isEmpty);
    await closeSearchPilot(t, network);
  });

  testWidgets('a source edit retires the snapshot immediately, even before the rebuild timer', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'alpha');
    final old = workers.single;
    history[0] = item('1', 'Revised');
    network.notifyChat('0');
    await t.pump(); // Look coalesces inbox notifications in a microtask.
    expect(old.closed, isTrue);
    old.answer();
    await type(t, 'revised');
    await t.pump(const Duration(milliseconds: 500));
    expect(workers.last, isNot(old));
    workers.last.answer();
    await t.pump();
    expect(labels(), ['Revised']);
    await type(t, 'beta');
    await closeSearchPilot(t, network);
    expect(workers.last.closed, isTrue);
    workers.last.answer();
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('narrow mobile search asks of the selected chat alone', (t) async {
    final network = await openSearchPilot(t, {
      '0': history,
      '1': [item('3', 'Beta from another chat')],
    }, mobile: true);
    await type(t, 'alpha');
    final broad = workers.single;
    broad.answer();
    await t.pump();
    await t.tap(find.byKey(const ValueKey('command-related')));
    await t.pump();
    expect(broad.closed, isTrue);
    final scoped = workers.last;
    expect(scoped.length, 2);
    await type(t, 'beta');
    scoped.answer();
    await t.pump();
    expect(labels(), ['Beta']);
    await closeSearchPilot(t, network);
  });

  testWidgets('extending the cache replaces the recent snapshot and searches older messages', (t) async {
    final network = await openSearchPilot(t, {
      '0': [item('old', 'Older text'), for (var i = 0; i < 30; i++) item('$i', 'Recent text')],
    });
    await type(t, 'older');
    final recent = workers.single;
    expect(recent.length, 30);
    recent.answer();
    await t.pump();
    await t.tap(find.byKey(const ValueKey('command-extend-empty')));
    await t.pump();
    expect(recent.closed, isTrue);
    expect(workers.last.length, 31);
    workers.last.answer();
    await t.pump();
    expect(labels(), ['Older text']);
    await closeSearchPilot(t, network);
  });

  testWidgets('Enter does not run the previous row and is discarded when the query changes', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'alpha');
    workers.single.answer();
    await t.pump();
    await type(t, 'beta');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(AppShellState.live!.paletteOpen, isTrue);
    await type(t, 'other');
    workers.single.answer(at: 1);
    workers.single.answer();
    await t.pump();
    expect(labels(), isEmpty);
    expect(AppShellState.live!.paletteOpen, isTrue);
    await closeSearchPilot(t, network);
  });

  testWidgets('All merges message winners with live chats and preserves the uncapped total', (t) async {
    CommandPalette.debugMessageSearch = null;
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

  testWidgets('switching to All reuses the pending message query but drops its Enter', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'beta');
    final first = workers.single;
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.tap(find.byKey(const ValueKey('command-filter-all')));
    await t.pump();
    expect(workers, hasLength(1));
    first.answer();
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
    workers.single.answer();
    await t.pump();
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
    workers.single.answer();
    await t.pump();
    expect(labels(), hasLength(30));
    expect(t.takeException(), isNull);
    await closeSearchPilot(t, network);
  });

  testWidgets('switching accounts drops the pending result and Enter', (t) async {
    final original = Account.instance;
    final account = _TestAccount()..change('account-a');
    Account.instance = account;
    addTearDown(() => Account.instance = original);
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'beta');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    account.change('account-b');
    workers.single.answer();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(AppShellState.live!.paletteOpen, isFalse);
    expect(workers.single.closed, isTrue);
    await closeSearchPilot(t, network);
  });

  testWidgets('Enter waits for the active query before opening its result', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'BeTa');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(AppShellState.live!.paletteOpen, isTrue);
    expect(network.read, isEmpty);
    workers.single.answer();
    await t.pump();
    await t.pump();
    expect(AppShellState.live!.paletteOpen, isFalse);
    expect(network.read, ['0']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
