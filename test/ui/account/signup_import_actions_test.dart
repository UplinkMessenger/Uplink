// Filling in the sign-up form from a Discord, Signal or Telegram account (lib/ui/account/sign_up_from.dart).
// Covers late, partial and failed answers, and that leaving the form stops the reading.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/account/sign_up_from.dart';

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';
import 'discord_sign_in.dart';

class _PhotoResponse extends Stream<List<int>> implements HttpClientResponse {
  _PhotoResponse(this.statusCode, this.parts);
  @override
  final int statusCode;
  final List<List<int>> parts;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.fromIterable(parts).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PhotoRequest extends Fake implements HttpClientRequest {
  _PhotoRequest(this.response);
  final _PhotoResponse response;
  @override
  Future<HttpClientResponse> close() async => response;
}

class _Photos extends Fake implements HttpClient {
  _Photos(this.response);
  final _PhotoResponse? response;
  @override
  Duration? connectionTimeout;
  final asked = <Uri>[];
  bool closed = false;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    asked.add(url);
    if (response == null) throw const SocketException('offline');
    return _PhotoRequest(response!);
  }

  @override
  void close({bool force = false}) => closed = force;
}

class _Telegram extends Telegram {
  @override
  InboxState state = InboxState.ready;
  @override
  InboxStep step = InboxStep.none;
  @override
  Future<void> begin() async {}
  @override
  Future<String> askLoginLink() async => 'local-telegram-fixture';
  int requests = 0;
  bool fail = false;
  bool disconnect = false;
  InboxProfile? first;
  @override
  Future<InboxProfile?> ownProfile() async {
    requests++;
    if (disconnect) state = InboxState.signingIn;
    if (requests == 1 && first != null) return first;
    if (fail) throw StateError('No profile available yet');
    return const InboxProfile(network: 'telegram', id: '42', name: ' Robin ', username: '@Robin_42', bio: 'In the park');
  }
}

class _Signal extends Signal {
  @override
  InboxState state = InboxState.ready;
  @override
  String? get qr => 'local-signal-fixture';
  @override
  Future<void> begin() async {}
  int requests = 0;
  @override
  Future<InboxProfile?> ownProfile() async {
    if (++requests == 1) return null;
    return const InboxProfile(network: 'signal', id: 'local-id', name: 'Morgan', bio: 'Working', status: '💬');
  }
}

void main() {
  final me = Me.instance;
  late _Telegram telegram;
  late _Signal signal;
  final filled = <SignUpProfile>[];
  setUp(() async {
    ListPhone([]).install();
    filled.clear();
    final routes = ChangeNotifier();
    addTearDown(routes.dispose);
    await me.start(MemoryMeStore(), routes, () => null);
    me.ready = true;
    me.ways = {'discord': 'signin'};
    telegram = _Telegram();
    signal = _Signal();
    Inbox.instance = Inbox.of([telegram, signal]);
  });
  tearDown(() {
    Inbox.instance = null;
    me.ways = {};
    me.ready = false;
    me.asking = null;
    telegram.dispose();
    signal.dispose();
  });

  Future<void> show(WidgetTester tester) => drawSettings(tester, SignUpFromSection(onFilled: filled.add));
  Future<void> start(WidgetTester tester, String source) => press(tester, keyed('sign-up-from-$source'));

  test('an imported bio is useful even without a status or display name', () {
    expect(const SignUpProfile(from: 'Telegram', bio: 'On vacation').isEmpty, isFalse);
    expect(const SignUpProfile(from: 'Telegram').isEmpty, isTrue);
  });

  test('imported status truncation keeps emoji intact at the same limit as a saved status', () {
    final full = '🚲' * Me.statusMost;
    expect(statusFrom(full), full);
    expect(statusFrom('$full!'), '${'🚲' * (Me.statusMost - 1)}…');
    final prefix = 'x' * (Me.statusMost - 2);
    expect(statusFrom('$prefix🚲 trailing'), '$prefix🚲…');
    expect(statusFrom('$prefix🚵‍♀️ active'), '$prefix…');
  });

  test('profile pictures require HTTPS and close the transport after success, failure and oversized chunks', () async {
    const url = 'https://images.invalid/profile';
    for (final (response, expected) in <(_PhotoResponse?, List<int>?)>[
      (
        _PhotoResponse(200, [
          [1, 2],
          [3],
        ]),
        [1, 2, 3],
      ),
      (
        _PhotoResponse(404, [
          [1],
        ]),
        null,
      ),
      (
        _PhotoResponse(200, [
          Uint8List(8 * 1024 * 1024),
          [1],
        ]),
        null,
      ),
      (null, null),
    ]) {
      final client = _Photos(response);
      await HttpOverrides.runZoned(() async {
        expect(await fetchPicture('http://images.invalid/test'), isNull);
        expect(client.asked, isEmpty);
        expect(await fetchPicture(url), expected);
      }, createHttpClient: (_) => client);
      expect(client.connectionTimeout, const Duration(seconds: 10));
      expect(client.closed, isTrue);
      expect(client.asked, [Uri.parse(url)]);
    }
  });
  Future<void> waitForProfile(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 500 && !ready(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ready(), isTrue);
  }

  for (final opens in [true, false]) {
    testWidgets('Discord only fills the form after the associated sign-in (browser opened: $opens)', (tester) async {
      final discord = DiscordSignIn('https://fixture.invalid/discord');
      await tester.runAsync(() => discord.connect(me));
      final urls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        if (call.method == 'openLink') {
          urls.add(call.arguments['url'] as String);
          return opens;
        }
        return null;
      });
      await show(tester);
      await start(tester, 'discord');
      await waitForProfile(tester, () => urls.isNotEmpty);
      expect(urls, ['https://fixture.invalid/discord']);
      expect(filled, isEmpty);
      if (!opens) {
        await waitForProfile(tester, () => find.text('No browser could be opened.').evaluate().isNotEmpty);
        expect(find.text('No browser could be opened.'), findsOneWidget);
        await start(tester, 'telegram');
        expect(filled.single.username, 'robin_42');
        expect(find.text('No browser could be opened.'), findsNothing);
        return;
      }
      expect(find.textContaining('Finish signing in'), findsOneWidget);
      discord.completeLink(handle: 'Riley.82', key: 'local', about: {'name': 'Riley'});
      await waitForProfile(tester, () => filled.isNotEmpty);
      expect((filled.single.username, filled.single.name), ('riley.82', 'Riley'));
    });
  }
  testWidgets('Signal waits for a late profile while the other import choices are inactive', (tester) async {
    await show(tester);
    await start(tester, 'signal');
    expect(find.text('Reading your Signal profile…'), findsOneWidget);
    expect(signal.requests, 1);
    await tester.tap(keyed('sign-up-from-telegram'));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(telegram.requests, 0);
    expect((filled.single.name, filled.single.status), ('Morgan', '💬 Working'));
  });
  testWidgets('a disconnected network cannot complete import with a partial reply', (tester) async {
    telegram
      ..first = const InboxProfile(network: 'telegram', id: '42', name: '', username: 'robin_42')
      ..disconnect = true;
    await show(tester);
    await start(tester, 'telegram');
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(telegram.requests, 1);
    expect(filled, isEmpty);
    expect(find.textContaining('Reading your'), findsNothing);
  });
  testWidgets('a transient failure does not discard a partial profile that was already returned', (tester) async {
    telegram
      ..first = const InboxProfile(network: 'telegram', id: '42', name: '', username: 'robin_42', bio: 'Available')
      ..fail = true;
    await show(tester);
    await start(tester, 'telegram');
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    await settle(tester);
    expect(telegram.requests, 4);
    expect((filled.single.username, filled.single.bio), ('robin_42', 'Available'));
  });
  testWidgets('leaving the sign-up form stops pending profile reads', (tester) async {
    await show(tester);
    await start(tester, 'signal');
    expect(signal.requests, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
    expect(signal.requests, 1);
    expect(filled, isEmpty);
  });
  testWidgets('Telegram eventually leaves missing details for manual entry', (tester) async {
    telegram.fail = true;
    await show(tester);
    await start(tester, 'telegram');
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    await settle(tester);
    expect(telegram.requests, 4);
    expect(filled.single.from, 'Telegram');
    expect(filled.single.isEmpty, isTrue);
  });
  for (final isSignal in [true, false]) {
    testWidgets('leaving an incomplete ${isSignal ? "Signal" : "Telegram"} setup does not change the form', (tester) async {
      signal.state = InboxState.signingIn;
      telegram.state = InboxState.signingIn;
      await show(tester);
      await start(tester, isSignal ? 'signal' : 'telegram');
      expect(find.byType(isSignal ? SignalLinkScreen : TelegramSignInScreen), findsOneWidget);
      await popPage(tester);
      expect(filled, isEmpty);
      expect(signal.requests + telegram.requests, 0);
      expect(find.textContaining('Reading your'), findsNothing);
    });
  }
}
