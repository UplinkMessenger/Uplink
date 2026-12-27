// Local services only. The relay knows the cost of a first message and whether
// a hold exists. No purchase, payout, or assistant execution takes place here.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/souls/souls_send.dart' show SoulsApi;
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:uplink_crypto/crypto.dart';

import 'calls_device.dart' show closePhone;
import 'calls_peer.dart';
import 'extras_device.dart';
import 'friends.dart' show FriendInstall;
import 'peer.dart';

Future<void> extras(Peer p) async {
  await _tasks(p);
  await _scheduled(p);
}

Future<void> _firstMessages(Peer p, FriendInstall phone, String name, NetKeys other) async {
  final first = p.role == 'a';
  final mine = first ? 25 : 50, theirs = first ? 50 : 25;
  final ticket = '9' * 32, held = '8' * 32;
  final requests = <String>[];
  final api = StardustBridgeApi(
    hubUrl: p.url,
    signer: phone.hub.signer,
    transport: (method, url, headers, body, {required most}) async {
      if (url.scheme != 'http' || url.authority != Uri.parse(p.url).authority) throw ArgumentError('Loopback required');
      final answer = await SoulsApi.http(method, url, headers, body, most: most);
      final path = url.pathSegments;
      if (path.last == 'dm') {
        final data = jsonDecode(utf8.decode(body)) as Map;
        expect(data['op'], 'look');
        expect(data['id'], answer.status == 404 ? ticket : held);
      }
      requests.add('$method ${path[1]} ${answer.status}');
      return answer;
    },
  );
  final book = prices(api), request = Buddy(username: name, id: other.id, key: base64Encode(other.public), state: 'invited', pay: ticket);
  try {
    await p.barrier('price-start');
    await book.pay.setPrice(mine);
    await book.pay.readPrice();
    await waitForSignal('my price', () => book.pay.priceRead && book.pay.price == mine);
    await p.barrier('price-set');
    final seen = await book.pay.priceOf(other.id);
    expect(seen, theirs);
    p.record('prices', [book.pay.price, seen]);

    // A request without a corresponding hold stays in requests. Check the
    // relay's response too, so a network failure cannot count as "unpaid".
    expect(book.pay.paidFor(request), isNull);
    await waitForSignal('missing receipt lookup', () => requests.contains('POST dm 404'));
    await p.barrier('price-seen');

    // Use the paid request itself as the beginning of the conversation the
    // scheduler will send to. The recipient learns the id through the invite.
    if (first) {
      final sent = await phone.buddies.add(name, pay: held);
      expect(sent.pay, held);
      expect(sent.id, other.id);
      p.record('first-message', [sent.username, sent.state, sent.pay]);
    } else {
      await waitForSignal('paid request', () => phone.buddies.requests.isNotEmpty);
      final received = phone.buddies.requests.single;
      expect(received.pay, held);
      expect(received.id, other.id);
      expect(book.pay.paidFor(received), isNull);
      await waitForSignal('held receipt lookup', () => requests.contains('POST dm 200'));
      await waitForSignal('paid request shown', () => heldAmount(book.pay, received) != null);
      final receipt = book.pay.paidFor(received)!;
      expect(receipt.from, other.id);
      expect(receipt.to, phone.keys.id);
      expect(receipt.state, 'held');
      expect(heldAmount(book.pay, received), mine);
      p.record('first-message', [received.username, received.state, received.pay, receipt.state, heldAmount(book.pay, received)]);
      await phone.buddies.accept(received);
    }
    await waitForSignal('paid request accepted', () => phone.buddies.friends.isNotEmpty);
    final friend = phone.buddies.friends.single;
    expect(friend.id, other.id);
    expect(friend.username, name);
    p.record('accepted', [friend.username, friend.state]);
    await p.barrier('accepted');

    await book.pay.setPrice(0);
    await waitForSignal('my price cleared', () => book.pay.price == 0);
    await p.barrier('price-cleared');
    expect(await book.pay.priceOf(other.id), 0);
    expect(requests, [
      'POST dm-price 200',
      'GET dm-price 200',
      'GET dm-price 200',
      'POST dm 404',
      if (!first) 'POST dm 200',
      'POST dm-price 200',
      'GET dm-price 200',
    ]);
    p.record('requests', requests);
  } finally {
    await book.close();
  }
}

// Two devices of one account. A task and its status changes are made and
// interpreted by each app's chat, with a scripted answer in place of a model.
Future<void> _tasks(Peer p) async {
  final first = p.role == 'a';
  final phone = SignalPhone(p, account: 51, friend: 61);
  final sent = <String>[], received = <String>[];
  final port = TaskPort((packet) async {
    final d = await phone.board.send(phone.self, packet, only: const {'hub'});
    if (d.sent) sent.add(packet.body.keys.single);
    return d.sent;
  });
  final chat = ClaudeDm(port);
  final input = phone.board.received.listen((message) async {
    final packet = message.envelope;
    if (packet.kind != 'claude-dm') return;
    expect(message.sealed, isTrue);
    expect(message.peer.id, phone.keys.id);
    expect(message.via, 'hub');
    await Future<void>.sync(() => chat.heard(packet.body));
    received.add(packet.body.keys.single);
  });
  const question = 'Count the files in the example.', answer = 'There are three files.';
  try {
    await phone.start();
    await p.barrier('task-devices');
    if (first) await Future<String>.sync(() => chat.write(question));
    await waitForSignal('new task', () => chat.tasks.isNotEmpty);
    final task = chat.tasks.single;
    expect(task.text, question);
    expect(chat.stateOf(task.id).status, ClaudeTaskStatus.waiting);
    await p.barrier('task-waiting');
    Future<void> say(ClaudeTaskStatus status) async {
      if (!first) await Future<void>.sync(() => chat.say(chat.stateOf(task.id).copyWith(status: status, runner: 'Desk')));
      await waitForSignal('task ${status.name}', () => chat.stateOf(task.id).status == status);
      expect(chat.stateOf(task.id).runner, 'Desk');
      await p.barrier('task-${status.name}');
    }

    await say(ClaudeTaskStatus.running);
    if (!first) await Future<String>.sync(() => chat.write(answer, root: task.id, by: ClaudeBy.claude));
    await waitForSignal('task answer', () => chat.threadOf(task.id).isNotEmpty);
    expect(chat.threadOf(task.id).single.text, answer);
    await p.barrier('task-reply');
    await say(ClaudeTaskStatus.done);
    if (first) await Future<void>.sync(() => chat.archive(task.id));
    await waitForSignal('archived task', () => chat.archived(task.id));
    const fromA = ['m', 'a'], fromB = ['s', 'm', 's'];
    await waitForSignal('task deliveries', () => sent.length + received.length >= 5);
    expect(sent, first ? fromA : fromB);
    expect(received, first ? fromB : fromA);
    expect(chat.owed, 0);
    expect(chat.messages.map((m) => m.text), [question, answer]);
    expect(chat.messages.map((m) => m.by), [ClaudeBy.me, ClaudeBy.claude]);
    p.record('task', [
      for (final m in chat.messages) [m.by.name, m.text, m.isTask],
      chat.stateOf(task.id).status.name,
      chat.archived(task.id),
      sent,
      received,
    ]);
    await p.barrier('task-observed');
  } finally {
    await input.cancel();
    chat.dispose();
    await closePhone(phone);
  }
}

// Keep preferences in this install only. Use the same production queue on
// reopening it, and the real friend's sender in place of the global account.
class _Choices extends AppState {
  final _choices = <String, String>{};

  @override
  String choice(String key, String fallback) => _choices[key] ?? fallback;
  @override
  void set(String key, String value) => _choices[key] = value;
  @override
  void keep(String key, String value) => _choices[key] = value;
}

Future<void> _scheduled(Peer p) async {
  final first = p.role == 'a';
  final name = first ? 'amelia' : 'brian', other = first ? 'brian' : 'amelia';
  final address = '@$other';
  NetKeys keys(int n) => NetKeys.fromScalar(List.generate(32, (i) => n + i));
  final phone = FriendInstall(p, name: name, keys: keys(first ? 71 : 81), device: p.role * 32);
  final choices = _Choices();
  final schedule = Scheduled.instance;
  final original = Scheduled.sender;
  final attempts = <String>[];
  final to = (kind: 'text', target: address, who: other);
  const words = ['Meet me at the library', 'I will bring the books'];
  Scheduled.sender = (m) async {
    expect(m.kind, to.kind);
    expect(m.target, address);
    attempts.add(m.text);
    return phone.contact.sendText(m.target, m.text);
  };

  Future<void> received(int count) async {
    final clock = Stopwatch()..start();
    while (true) {
      final rows = await phone.rows(address);
      final expected = [
        for (var i = 0; i < count; i++) [words[i], first == (i == 0), first == (i == 0) ? 'delivered' : 'received'],
      ];
      final actual = [
        for (final row in rows) [row['body'], row['outgoing'], row['state']],
      ];
      final settled = rows.length >= count && rows.every((row) => row['state'] == (row['outgoing'] == true ? 'delivered' : 'received'));
      if (settled || clock.elapsed > const Duration(seconds: 20)) {
        expect(actual, expected);
        p.record('scheduled-$count', actual);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }

  try {
    await phone.start();
    await _firstMessages(p, phone, other, keys(first ? 81 : 71));
    await phone.contact.look();
    await waitForSignal('friend', () => phone.contact.isFriend(address));
    schedule.start(choices);
    await p.barrier('scheduled-start');

    if (first) {
      // The queue is opened again after the earlier message falls due.
      final at = DateTime.now().add(const Duration(seconds: 3));
      await Future<Object>.sync(() => schedule.add(to, 'Cancelled', at.add(const Duration(days: 1))));
      await Future<Object>.sync(() => schedule.add(to, words.first, at));
      await waitForSignal('queue', () => schedule.all.length == 2);
      expect(schedule.all.map((m) => m.text), [words.first, 'Cancelled']);
      await Future<void>.sync(() => schedule.cancel(schedule.all.last.id));
      await waitForSignal('cancel', () => schedule.all.length == 1);
      expect(attempts, isEmpty);
      schedule.reset();
      expect(jsonDecode(choices.choice(Scheduled.storeKey, '[]')), hasLength(1));
      await Future<void>.delayed(at.difference(DateTime.now()) + const Duration(milliseconds: 100));
      schedule.start(choices);
    }
    await received(1);
    await p.barrier('scheduled-first');

    if (!first) {
      final later = DateTime.now().add(const Duration(days: 1));
      await Future<Object>.sync(() => schedule.add(to, words.last, later));
      await waitForSignal('reply queued', () => schedule.all.length == 1);
      expect(attempts, isEmpty);
      expect(await schedule.sendNow(schedule.all.single.id), isTrue);
    }
    await received(2);
    await waitForSignal('empty queue', () => schedule.all.isEmpty);
    expect(attempts, [first ? words.first : words.last]);
    expect(jsonDecode(choices.choice(Scheduled.storeKey, '[]')), isEmpty);
    p.record('scheduled-attempts', attempts);
    await p.barrier('scheduled-end');
  } finally {
    schedule.reset();
    Scheduled.sender = original;
    await phone.stop();
  }
}
