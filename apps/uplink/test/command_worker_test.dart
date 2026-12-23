import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/compute/search_factory.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/shell.dart';

import 'support/search_pilot.dart';

class _TestAccount extends Account {
  _TestAccount() : super(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore(), profiles: AppAccountProfiles());

  void change(String address) {
    store = MemoryMeStore()..kept['acct_address'] = address;
    notifyListeners();
  }
}

/// Deliberately ignore cancellation to exercise late replies after disposal.
class _Delayed implements MessageWorker {
  _Delayed(this.input, this.native);
  final SearchInput input;
  final bool native;
  final calls = <(MessageQuery, Completer<MessageReply?>)>[];
  bool closed = false;

  @override
  Future<MessageReply?> find(MessageQuery query) {
    final result = Completer<MessageReply?>();
    calls.add((query, result));
    return result.future;
  }

  void answer({int? at, List<int>? slots}) {
    final (q, c) = calls[at ?? calls.length - 1];
    final rows = List.generate(input.length, (i) => PreparedMessage(input.row(i)));
    c.complete(slots == null ? dartMatches(rows, q) : MessageReply(q.snapshot, q.id, slots.length, slots, native: native));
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
    CommandPalette.debugSearchWorker = (input, {required native}) {
      final w = _Delayed(input, native);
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

  testWidgets('a malformed batch retries the complete query on Dart and a timeout retires the handle', (t) async {
    final network = await openSearchPilot(t, {'0': history});
    await type(t, 'beta');
    final native = workers.single;
    native.answer(slots: [0, 0]);
    await t.pump();
    expect(native.closed, isTrue);
    expect(workers.last.native, isFalse);
    expect(workers.last.calls.last.$1.text, 'beta');
    workers.last.answer();
    await t.pump();
    expect(labels(), ['Beta']);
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
        await t.pump();
        workers.last.answer(slots: [999]);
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
