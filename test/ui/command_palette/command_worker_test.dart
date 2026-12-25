// The palette's search while its worker (lib/compute/message_search.dart) is late, refuses or gives a broken answer.
// The worker here ignores being cancelled, so an old reply always arrives and must never be shown.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/compute/search_factory.dart';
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

/// Deliberately ignore cancellation to exercise late replies after disposal.
class _Delayed implements MessageWorker {
  _Delayed(this.input);
  final SearchInput input;
  final calls = <(MessageQuery, Completer<MessageReply?>)>[];
  bool closed = false, reject = false;

  @override
  FutureOr<MessageReply?> find(MessageQuery query) {
    if (query.text.isEmpty) return MessageReply(query.snapshot, query.id, 0, const []);
    if (reject) return null;
    final result = Completer<MessageReply?>();
    calls.add((query, result));
    return result.future;
  }

  void answer({int? at, List<int>? slots}) {
    final (q, c) = calls[at ?? calls.length - 1];
    final matches =
        slots ??
        [
          for (var i = 0; i < input.length; i++)
            if (input.row(i).title.toLowerCase().contains(q.text)) i,
        ];
    c.complete(MessageReply(q.snapshot, q.id, matches.length, matches.take(messageLimit).toList()));
  }

  @override
  void cancel() {}
  @override
  void close() => closed = true;
}

void main() {
  final workers = <_Delayed>[];
  List<String> labels() => CommandPalette.live!.rows.map((r) => r.command.label).toList();
  InboxMessage item(String id, String text) => InboxMessage(id: id, text: text, date: DateTime.utc(2026), mine: false);
  late List<InboxMessage> history;
  setUp(() {
    history = [item('1', 'Alpha'), item('2', 'Beta')];
    CommandPalette.debugSearchWorker = (input) {
      final w = _Delayed(input);
      workers.add(w);
      return w;
    };
  });
  tearDown(() {
    CommandPalette.debugSearchWorker = null;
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
    expect(workers.last.input.snapshot, isNot(old.input.snapshot));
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

  testWidgets('narrow mobile search restricts the worker and recovery to the selected chat', (t) async {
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
    expect(scoped.input.length, 2);
    await type(t, 'beta');
    scoped.answer(slots: [999]);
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
    expect(recent.input.length, 30);
    recent.answer();
    await t.pump();
    await t.tap(find.byKey(const ValueKey('command-extend-empty')));
    await t.pump();
    expect(recent.closed, isTrue);
    expect(workers.last.input.length, 31);
    workers.last.answer();
    await t.pump();
    expect(workers.last.input.snapshot, isNot(recent.input.snapshot));
    expect(labels(), ['Older text']);
    await closeSearchPilot(t, network);
  });

  testWidgets('an unavailable index still permits stateless Rust searches', (t) async {
    var attempts = 0;
    CommandPalette.debugSearchWorker = (_) {
      attempts++;
      throw StateError('Library unavailable');
    };
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'beta');
    expect(labels(), ['Beta']);
    await type(t, 'alpha');
    expect(labels(), ['Alpha']);
    expect(attempts, 1);
    await closeSearchPilot(t, network);
  });

  testWidgets('a rejected synchronous query retires the index and retries immediately', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    final native = workers.single..reject = true;
    await type(t, 'beta');
    expect(native.closed, isTrue);
    expect(labels(), ['Beta']);
    await closeSearchPilot(t, network);
  });

  testWidgets('a malformed batch retries via the stateless Rust matcher', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'beta');
    final native = workers.single;
    native.answer(slots: [0, 0]);
    await t.pump();
    expect(native.closed, isTrue);
    expect(workers, hasLength(1));
    expect(labels(), ['Beta']);
    await closeSearchPilot(t, network);
  });

  testWidgets('timeout retires the handle and recovers the active query', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'alpha');
    await t.pump(const Duration(seconds: 4));
    expect(workers.last.closed, isTrue);
    expect(labels(), ['Alpha']);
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
    CommandPalette.debugSearchWorker = null;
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

  for (final fail in [false, true]) {
    testWidgets('Enter waits for the active query before opening its result, fallback = $fail', (t) async {
      final network = await openSearchPilot(t, {'0': history});
      await type(t, 'BeTa');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(AppShellState.live!.paletteOpen, isTrue);
      expect(network.read, isEmpty);
      if (fail) {
        workers.single.answer(slots: [999]);
      } else {
        workers.single.answer();
      }
      await t.pump();
      await t.pump();
      expect(AppShellState.live!.paletteOpen, isFalse);
      expect(network.read, ['0']);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }
}
