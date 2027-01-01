import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/plugins/username_registrations.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/people/collectible_names.dart';
import 'package:ghost_messaging/ui/people/username_editor.dart';
import 'package:ghost_messaging/ui/wallet/wallet_usernames.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/username_book.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/wallet/username_purchase.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';
import 'package:uplink_plugin_sdk/username_marketplace.dart';

import '../../support/list_harness.dart';
import '../../support/username_directory.dart';

const _owner = '0x1111111111111111111111111111111111111111';
const _recipient = '0x2222222222222222222222222222222222222222';
final _sponsor = (helper: _recipient, codeHash: '0x${'b' * 64}', linkGasCredit: '50000000000000000');
Finder _key(String key) => find.byKey(ValueKey(key));

class _Local extends Fake implements OwnWallet {
  @override
  String get address => _owner;
}

class _Offline extends Wallet {
  @override
  Future<void> wake() async {}
}

class _Names extends UsernameChain {
  Completer<int>? count;
  Object? quoteError;
  bool reverted = false, receiptMissing = false, offline = false;
  String? identity;
  int refreshes = 0;

  @override
  Future<bool> revertedGift(String hash, String wallet) async => reverted;

  @override
  Future<bool> finalizedReceipt(String hash, String wallet) async {
    if (receiptMissing) throw TimeoutException('receipt');
    owner = _recipient;
    return true;
  }

  String owner = _owner;
  String get reply {
    final address = owner.substring(2).padLeft(64, '0');
    final epoch = '1'.padLeft(64, '0');
    final id = (identity ?? '').padRight(64, '0');
    return '0x$address$id$epoch$epoch${'0' * 256}';
  }

  @override
  Future<int> usernameCount(String address) async {
    refreshes++;
    if (count != null) return count!.future;
    return 2;
  }

  @override
  Future<List<core.CollectibleView>> portfolio(List<String> names) async {
    if (offline) throw StateError('offline');
    return [
      for (final name in names)
        core.collectibleView(network: UsernameChain.network, alias: (name: name, reply: reply), now: DateTime.now().millisecondsSinceEpoch)!,
    ];
  }
  @override
  Future<NameState> snapshot(String name, String wallet, {bool bind = false, String? nonceCall}) async => (
    context: (network: UsernameChain.network, alias: (name: name, reply: reply), wallet: wallet, now: DateTime.now().millisecondsSinceEpoch),
    nonce: '0x${'0' * 64}',
    priorityEnd: 0,
    holder: '',
    accountNonce: 0,
  );
  @override
  Future<NameFees> quote(core.CollectibleReview review) async {
    if (quoteError case final error?) throw error;
    return (nonce: 0, gas: 100000, tip: 2000000000, maxFee: 4000000000);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState app;
  late UsernamePurchase purchase;
  late _Names chain;
  late List<String> lookups;
  late List<core.CollectiblePayment> payments;
  setUp(() {
    ListPhone([]).install();
    final previous = Wallet.instance;
    Wallet.instance = _Offline();
    addTearDown(() => Wallet.instance = previous);
    app = AppState()..setTheme('dark');
    chain = _Names();
    lookups = [];
    payments = [];
    purchase = UsernamePurchase.connected(
      chain: chain,
      identity: KeysSigner(NetKeys.fromScalar(Uint8List(32)..last = 1)),
      address: _owner,
      allowed: () => true,
      send: (payment) async {
        payments.add(payment);
        return '0x${'f' * 64}';
      },
      request: (frame, reply) async {
        final request = jsonDecode(frame) as Map;
        expectSync(request['op'], 'lookup');
        final name = request['name'] as String;
        lookups.add(name);
        if (name == 'offline') throw StateError('offline');
        return jsonEncode({...request, 'status': name == 'takenname' ? 'taken' : 'available', 'ok': true});
      },
    );
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    await pumpScreen(tester, await loadSheet(tester), page, app, theme: 'dark', size: const Size(360, 740), platform: 'mobile');
    await settle(tester);
  }

  UsernameBook book() => UsernameBook(app, purchase.identity.id, purchase.buyer);

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await settle(tester);
    await tester.tap(target);
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  Finder remove(String name) => find.descendant(of: _key('queued-$name'), matching: find.byType(IconTap));

  testWidgets('wallet search stays editable and separate from the queue and a payment', (tester) async {
    book()..queue.add('echo')..save();
    await open(tester, WalletUsernames(source: purchase));
    await tester.enterText(_key('wallet-name-field'), 'nova');
    await settle(tester);
    expect(find.byType(CollectibleNamesPage), findsNothing);
    await tap(tester, find.text('Find a username'));
    final page = tester.widget<CollectibleNamesPage>(find.byType(CollectibleNamesPage));
    expect(page.initialName, 'nova');
    expect(page.walletSearch, isTrue);
    expect(page.queueOwner, isNull);
    expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly, isFalse);
    await back(tester);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'nova');
    expect(book().queue, {'echo'});
    expect(payments, isEmpty);
  });

  testWidgets('paste, pause, remove and return keep the external wallet queue in sync', (tester) async {
    await open(tester, WalletUsernames(source: purchase));
    await tap(tester, _key('username-bulk'));
    await tap(tester, _key('bulk-check'));
    expect(find.textContaining('Enter up to 32'), findsOneWidget);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': 'offline\r\nmaya'};
      return null;
    });
    await tap(tester, find.text('Paste list'));
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'offline maya');
    await tap(tester, _key('bulk-check'));
    expect(lookups, ['offline']);
    expect(find.textContaining('Checks paused'), findsOneWidget);
    expect(find.text('Check again'), findsOneWidget);
    await tap(tester, remove('offline'));
    expect(book().queue, ['maya']);
    await tap(tester, find.text('My usernames'));
    expect(find.text('1 queued'), findsOneWidget);
    expect(payments, isEmpty);
  });

  testWidgets('leaving an individual checkout requires a recheck and an unconfirmed mint stays locked', (tester) async {
    await open(tester, WalletUsernames(source: purchase, bulk: true));
    await tester.enterText(find.byType(EditableText), 'maya');
    await tap(tester, _key('bulk-check'));
    await tap(tester, _key('review-next-name'));
    CollectibleNamesPage checkout() => tester.widget<CollectibleNamesPage>(find.byType(CollectibleNamesPage));
    expect(checkout().queueOwner, same(purchase));
    expect(checkout().initialName, 'maya');
    await back(tester);
    expect(find.textContaining('Check availability to resume'), findsOneWidget);
    await tap(tester, _key('bulk-check'));
    await tap(tester, _key('review-next-name'));
    checkout().onMint!('maya', false);
    await back(tester);
    expect(find.text('Waiting for confirmation…'), findsWidgets);
    expect(_key('review-next-name'), findsNothing);
    expect(book().queue, ['maya']);
    expect(payments, isEmpty);
  });

  testWidgets('only verified ownership unlocks the library and only a reverted gift unlocks a second transfer', (tester) async {
    final hash = '0x${'a' * 64}';
    book().sent('maya', hash);
    chain.count = Completer<int>();
    await open(tester, WalletUsernames(source: purchase));
    expect(find.text('Checking ownership…'), findsOneWidget);
    expect(find.text('Transfer pending for @maya'), findsOneWidget);
    expect(find.text(hash), findsOneWidget);
    chain.count!.complete(1);
    await settle(tester);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Transfer'), findsNothing);
    chain.offline = true;
    await tap(tester, find.text('Refresh'));
    expect(find.textContaining('Some names could not be verified'), findsOneWidget);
    expect(book().pending, {'maya': hash});
    chain..offline = false..reverted = true;
    await tap(tester, find.text('Refresh'));
    expect(find.text('Transfer'), findsOneWidget);
    expect(book().pending, isEmpty);
    await tap(tester, find.text('Find a username'));
    expect(tester.widget<CollectibleNamesPage>(find.byType(CollectibleNamesPage)).queueOwner, isNull);
    await back(tester);
    expect(chain.refreshes, 4);
  });

  testWidgets('native listings recheck ownership on return and exclude pending gifts', (tester) async {
    final native = UsernamePurchase(
      chain: chain, wallet: _Local(), identity: purchase.identity, allowed: () => true, request: purchase.request,
    );
    final opened = <(String, bool)>[];
    book().remember('maya');
    await open(tester, WalletUsernames(source: native, market: (
      pin: _sponsor,
      open: (_, {required name, required selling}) async {
        opened.add((name, selling));
        if (selling) book().sent(name, '0x${'a' * 64}');
      },
    )));
    await tap(tester, _key('username-listings'));
    await tap(tester, _key('username-sell-maya'));
    expect(opened, [('', false), ('maya', true)]);
    expect(_key('username-sell-maya'), findsNothing);
    expect(chain.refreshes, 3);
    expect(payments, isEmpty);
  });

  testWidgets('listing actions stay hidden for an invalid sponsor or an external payer', (tester) async {
    final native = UsernamePurchase(
      chain: chain, wallet: _Local(), identity: purchase.identity, allowed: () => true, request: purchase.request,
    );
    const invalid = (helper: _recipient, codeHash: '', linkGasCredit: '50000000000000000');
    book().remember('maya');
    for (final (source, pin) in [(native, invalid), (purchase, _sponsor)]) {
      await open(tester, WalletUsernames(key: UniqueKey(), source: source, market: (
        pin: pin,
        open: (_, {required name, required selling}) async => fail('Listings unavailable'),
      )));
      expect(_key('registered-maya'), findsOneWidget);
      expect(_key('username-listings'), findsNothing);
      expect(_key('username-sell-maya'), findsNothing);
    }
  });

  testWidgets('bulk checks distinct names only and restores the wallet queue without authorizing payment', (tester) async {
    await open(tester, WalletUsernames(source: purchase, bulk: true));
    await tester.enterText(find.byType(EditableText), '@Maya, maya Luna takenname admin');
    await tester.tap(_key('bulk-check'));
    await settle(tester);
    expect(lookups, ['maya', 'luna', 'takenname']);
    expect(payments, isEmpty);
    expect(book().queue.toList(), lookups);
    expect(UsernameBook(app, 'other', _owner).queue, isEmpty);
    expect(UsernameBook(app, purchase.identity.id, _recipient).queue, isEmpty);
    expect(find.textContaining('2 ready · 2 MON'), findsOneWidget);
    expect(find.textContaining('Remove invalid'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '');
    await settle(tester);
    expect(_key('review-next-name'), findsOneWidget);
    book().remember('maya');
    expect(book().queue, ['luna', 'takenname']);
    expect(book().known, contains('maya'));
  });

  testWidgets('a script review has no automatic lookups or access to the saved queue', (tester) async {
    final room = book()..queue.add('privatealias');
    room.save();
    final done = Completer<void>();
    late UsernameRegistrationReview review;
    final client = UsernameRegistrationHost(
      bind: () =>
          () => true,
      present: (value) {
        review = value;
        return done.future;
      },
    );
    final job = (await client.register(['maya', 'takenname']))!;
    await open(tester, WalletUsernames(source: purchase, bulk: true, registration: review));
    expect(lookups, isEmpty);
    expect(find.textContaining('privatealias'), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(find.textContaining('An app requested'), findsOneWidget);
    await tester.tap(_key('bulk-check'));
    await settle(tester);
    expect(lookups, ['maya', 'takenname']);
    expect(payments, isEmpty);
    expect((await client.progress(job.ticket))!.states, {
      'maya': UsernameRegistrationState.ready,
      'takenname': UsernameRegistrationState.unavailable,
    });
    expect(book().queue, ['privatealias']);
    await tap(tester, remove('takenname'));
    await tap(tester, _key('review-next-name'));
    final checkout = tester.widget<CollectibleNamesPage>(find.byType(CollectibleNamesPage));
    checkout.onMint!('other', true);
    expect((await client.progress(job.ticket))!.states['maya'], UsernameRegistrationState.ready);
    checkout.onMint!('maya', true);
    await back(tester);
    expect(find.text('Registered @maya.'), findsOneWidget);
    expect((await client.progress(job.ticket))!.states, {
      'maya': UsernameRegistrationState.registered,
      'takenname': UsernameRegistrationState.skipped,
    });
    expect(book().queue, ['privatealias']);
    await tap(tester, find.text('Done'));
    done.complete();
    await tester.pump();
    expect((await client.progress(job.ticket))!.closed, isTrue);
  });

  testWidgets('a remembered name needs new proof and a gift shows the fee and exact recipient before signing', (tester) async {
    book().remember('maya');
    await open(tester, WalletUsernames(source: purchase));
    expect(_key('registered-maya'), findsOneWidget);
    expect(find.textContaining('owns 2 usernames'), findsOneWidget);
    await tester.tap(find.text('Transfer'));
    await settle(tester);
    await tester.enterText(find.byType(EditableText), _owner);
    await tester.tap(_key('review-gift'));
    await settle(tester);
    expect(find.textContaining('different Monad'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), _recipient);
    await tester.tap(_key('review-gift'));
    await settle(tester);
    expect(find.text('Transfer @maya?'), findsOneWidget);
    expect(find.textContaining('0.0004 MON'), findsOneWidget);
    expect(find.text('Confirm transfer'), findsOneWidget);
    expect(find.text(_recipient), findsWidgets);
    await tester.ensureVisible(find.text('Cancel').last);
    await tester.tap(find.text('Cancel').last);
    await settle(tester);
    expect(payments, isEmpty);
    expect(book().known, contains('maya'));
  });

  for (final pending in [false, true]) {
    testWidgets('a submitted gift cannot be sent twice while returning to the library (pending: $pending)', (tester) async {
      chain.receiptMissing = pending;
      book().remember('maya');
      await open(tester, WalletUsernames(source: purchase));
      await tap(tester, find.text('Transfer'));
      await tester.enterText(find.byType(EditableText), _recipient);
      await tap(tester, _key('review-gift'));
      await tap(tester, find.text('Confirm transfer'));
      expect(payments, hasLength(1));
      expect(payments.single.gift!.recipient, _recipient);
      expect(book().pending, {'maya': '0x${'f' * 64}'});
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.textContaining(pending ? 'Check this transaction' : 'Transferred @maya'), findsOneWidget);
      await tap(tester, _key('review-gift'));
      expect(find.byType(UsernameTransferPage), findsNothing);
      expect(book().pending.isNotEmpty, pending);
      expect(book().known.contains('maya'), pending);
      expect(payments, hasLength(1));
    });
  }

  testWidgets('a gift can retry fee and ownership errors but locks an uncertain wallet response', (tester) async {
    book().remember('maya');
    await open(tester, WalletUsernames(source: purchase));
    await tap(tester, find.text('Transfer'));
    await tester.enterText(find.byType(EditableText), _recipient);
    for (final (error, message) in [
      (InsufficientUsernameFunds(BigInt.zero), 'Add MON'),
      (const FormatException('response'), 'Check the recipient'),
      (const WalletError('Review refused'), 'Review refused'),
      (const WalletError('Unknown', unsure: true), 'payment may have been sent'),
    ]) {
      chain.quoteError = error;
      await tap(tester, _key('review-gift'));
      expect(find.textContaining(message), findsOneWidget);
    }
    expect(find.text('Done'), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly, isTrue);
    expect(payments, isEmpty);
  });

  testWidgets('a transferred name disappears when this wallet no longer owns it', (tester) async {
    book().remember('maya');
    chain.owner = _recipient;
    await open(tester, WalletUsernames(source: purchase));
    expect(_key('registered-maya'), findsNothing);
    expect(book().known, isEmpty);
    expect(payments, isEmpty);
  });

  testWidgets('a newly linked name reaches the authenticated display picker without changing the login', (tester) async {
    final me = Me.instance;
    await withUsernameDirectory(tester, (directory) async {
      chain.identity = purchase.identity.id;
      book().remember('luna');
      await open(tester, WalletUsernames(source: purchase));
      await directory.until(tester, () => me.linkedNames.contains('luna'));
      await settle(tester);
      expect(find.text('Currently displayed'), findsOneWidget);
      expect(find.text('Linked to your account'), findsWidgets);
      expect(directory.changes, contains('add'));
      await tester.pumpWidget(const SizedBox());
      await open(tester, Builder(builder: displayUsernameRow));
      await tap(tester, _key('display-username'));
      await tap(tester, find.text('@luna'));
      await directory.until(tester, () => me.displayAs == 'luna');
      expect(directory.selected, 'luna');
      expect(me.username, 'robin');
      expect(payments, isEmpty);
    }, identity: purchase.identity);
  });

  testWidgets('profile displays linked aliases and directly switches back to the original', (tester) async {
    String? selected = 'luna';
    final calls = <String>[];
    await open(
      tester,
      StatefulBuilder(
        builder: (context, change) => RegisteredUsernames(
          original: 'maya#0123',
          selected: selected,
          names: const ['luna', 'luna', 'sunrise'],
          save: (name) async {
            calls.add(name);
            change(() => selected = name.isEmpty ? null : name);
            return true;
          },
        ),
      ),
    );
    expect(find.text('@luna'), findsOneWidget);
    expect(find.text('Currently displayed'), findsOneWidget);
    await tester.tap(_key('display-as-sunrise'));
    await settle(tester);
    await tester.tap(_key('display-as-'));
    await settle(tester);
    expect(calls, ['sunrise', '']);
    expect(find.text('@maya#0123'), findsOneWidget);
  });
}
