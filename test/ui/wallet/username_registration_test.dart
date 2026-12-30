import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel, SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/people/collectible_names.dart';
import 'package:ghost_messaging/ui/wallet/wallet_usernames.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/username_book.dart';
import 'package:ghost_messaging/wallet/username_chain.dart';
import 'package:ghost_messaging/wallet/username_purchase.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

import '../../support/list_harness.dart';

const _recipient = '0x2222222222222222222222222222222222222222';
const _pin = UsernameChain.batchPin;
final _issuer = Uint8List(32)..last = 1;
final _network = (
  chain: 143,
  contract: UsernameChain.collection,
  registrar: AccountCrypto.addressOf(AccountCrypto.publicOf(_issuer)),
  usdc: UsernameChain.token,
);

class _Wallet implements OwnWallet {
  final _own = OwnWallet.fromWords('test test test test test test test test test test test junk'.split(' '))!;
  int signatures = 0;
  @override
  String get address => _own.address;
  @override
  Uint8List sign(Uint8List hash) {
    signatures++;
    return _own.sign(hash);
  }

  @override
  void forget() => _own.forget();
}

class _Storage extends AppState {
  bool full = false, unreadable = false;
  @override
  void set(String key, String value) {
    if (full && key.startsWith('username_book_')) throw StateError('No space');
    super.set(key, value);
  }

  @override
  String choice(String key, String fallback) =>
      unreadable && key.endsWith('_registration') ? 'incomplete' : super.choice(key, fallback);
}

class _Directory extends UsernameChain {
  final wallet = _Wallet();
  final identity = KeysSigner(NetKeys.fromScalar(Uint8List(32)..last = 1));
  final expires = DateTime.now().millisecondsSinceEpoch + 300000;
  final nonce = '0x${'7'.padLeft(64, '0')}';
  final requests = <Map>[];
  final app = _Storage()..setTheme('dark');
  int limit = 3, reads = 0, estimates = 0, sends = 0;
  bool active = true, short = false, pending = false, revert = false, drift = false;
  bool refuseHold = false, receiptUnavailable = false;
  String? transaction;
  String get buyer => wallet.address.toLowerCase();
  UsernameBook get book => UsernameBook(app, identity.id, buyer);
  late final purchase = UsernamePurchase(chain: this, identity: identity, wallet: wallet, request: request, allowed: () => active);

  Future<String> request(String frame, String reply) async {
    final input = jsonDecode(frame) as Map;
    requests.add(input);
    if (reply == 'premiumBatchLookup') {
      return jsonEncode({
        'ok': true,
        'dir': reply,
        'limit': limit,
        'rows': [
          for (final name in input['names'])
            {'name': name, 'status': switch (name) {
              'takenname' => 'taken',
              'upgrade' => 'owned',
              'unknown' => 'unknown',
              _ => 'available',
            }},
        ],
      });
    }
    expectSync(reply, 'premiumBatch');
    if (refuseHold) throw const FormatException('Hold refused');
    expectSync(input['payer'], buyer);
    return jsonEncode({
      'ok': true,
      'dir': reply,
      'payer': buyer,
      'helper': _pin.helper,
      'items': [for (final item in input['items']) _proof(item)],
    });
  }

  NameState _batchState(String name) => (
    context: (network: _network, alias: (name: name, reply: '0x${'0' * 512}'), wallet: _pin.helper, now: DateTime.now().millisecondsSinceEpoch),
    nonce: nonce,
    priorityEnd: expires ~/ 1000 - 600,
    holder: '0x${'60'.padLeft(64, '0')}${'0' * 192}',
    accountNonce: 0,
  );
  @override
  Future<List<NameState>> batchStates(UsernameBatchPin pin, List<String> names) async {
    reads++;
    return [for (final name in names) _batchState(name)];
  }

  @override
  Future<NameFees> batchQuote(UsernameBatchPin pin, core.BatchOrder order) async {
    estimates++;
    if (short) throw InsufficientUsernameFunds(BigInt.zero);
    return (nonce: drift && estimates > 1 ? 4 : 3, gas: 100000 + order.rows.length * 540000, tip: 2000000000, maxFee: 4000000000);
  }

  @override
  Future<void> submit(core.CollectibleSent signed) async {
    sends++;
    transaction = signed.hash;
    expectSync(book.readBatch()!.hash, signed.hash);
    if (pending) throw TimeoutException('After submission');
  }

  @override
  Future<BatchConfirmation?> batchReceipt(UsernameBatchPin pin, core.BatchOrder order, String hash) async {
    expectSync(hash, transaction);
    if (receiptUnavailable) throw TimeoutException('Receipt unavailable');
    expectSync(order.payer, core.walletAddress(buyer));
    expectSync(order.collection, core.walletAddress(UsernameChain.collection));
    expectSync(order.helper, core.walletAddress(_pin.helper));
    if (pending) return null;
    if (revert) return (reverted: true, settlement: null);
    final outcomes = [
      for (final r in order.rows)
        r.name == 'skipname'
            ? 'skipped'
            : r.recipient.toLowerCase() == buyer
            ? 'minted'
            : 'gifted',
    ];
    return (reverted: false, settlement: (outcomes: outcomes, refunded: outcomes.contains('skipped') ? '1000000000000000000' : '0'));
  }

  // Build delivery authorizations independently of the Rust decoder.
  Map _proof(Map row) {
    final state = _batchState(row['name'] as String);
    final checkout = (
      context: state.context,
      directory: UsernameChain.directory,
      priorityEndsAt: state.priorityEnd,
      nonce: nonce,
      deadline: expires ~/ 1000,
      mode: 'mint',
      signature: '',
      legacy: (holder: state.holder, nonce: 0),
    );
    final digest = core.collectibleCheckoutDigest(checkout, identity.publicKey)!;
    Uint8List hash(List<int> bytes) => core.keccak256(Uint8List.fromList(bytes));
    Uint8List word(String hex) => NetCrypto.unhex(hex.substring(2).padLeft(64, '0'));
    final domain = hash([
      ...hash(utf8.encode('EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)')),
      ...hash(utf8.encode('Uplink Batch Registrar')),
      ...hash(utf8.encode('1')),
      ...word('0x8f'),
      ...word(_pin.helper),
    ]);
    final delivery = hash([
      0x19,
      0x01,
      ...domain,
      ...hash([
        ...hash(utf8.encode('Delivery(bytes32 checkout,address payer,address recipient)')),
        ...digest,
        ...word(buyer),
        ...word(row['recipient'] as String),
      ]),
    ]);
    return {
      ...row,
      'nonce': nonce,
      'deadline': checkout.deadline,
      'mode': 'mint',
      'signature': '0x${NetCrypto.hex(AccountCrypto.signHash(_issuer, digest))}',
      'delivery': '0x${NetCrypto.hex(AccountCrypto.signHash(_issuer, delivery))}',
    };
  }
}

Finder _key(String name) => find.byKey(ValueKey(name));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Directory f;

  setUp(() {
    ListPhone([]).install();
    f = _Directory();
  });
  Future<void> show(WidgetTester tester, {Size size = const Size(360, 740)}) async {
    await pumpScreen(
      tester,
      await loadSheet(tester),
      WalletUsernames(key: UniqueKey(), source: f.purchase, bulk: true),
      f.app,
      theme: 'dark',
      size: size,
      platform: 'mobile',
    );
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final item = _key(key);
    expect(item, findsOneWidget, reason: key);
    await tester.ensureVisible(item);
    await settle(tester);
    await tester.tap(item);
    await settle(tester);
  }

  Future<void> input(WidgetTester tester, String value) async {
    await show(tester);
    await tester.enterText(find.byType(EditableText), value);
    await settle(tester);
    await tap(tester, 'bulk-check');
  }

  testWidgets('pasting appends rows and refuses an oversized combined list without losing recipients', (tester) async {
    await show(tester);
    var clip = 'username,recipient\nmaya,$_recipient';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': clip};
      return null;
    });
    await tester.enterText(find.byType(EditableText), 'luna');
    await tester.tap(find.text('Paste list'));
    await settle(tester);
    String text() => tester.widget<EditableText>(find.byType(EditableText)).controller.text;
    final saved = text();
    expect(saved, 'username,recipient\nluna,\nmaya,$_recipient');
    clip = 'other\n' * 31;
    await tester.tap(find.text('Paste list'));
    await settle(tester);
    expect(find.textContaining('Use up to 32 names'), findsOneWidget);
    expect(text(), saved);
    expect(f.requests, isEmpty);
  });

  testWidgets('lookup refuses malformed CSV, invalid batch limits and a queue that fails to save', (tester) async {
    await input(tester, 'username,recipient\nmaya,one,two');
    expect(find.textContaining('Use up to 32 names'), findsOneWidget);
    expect(f.requests, isEmpty);
    f.limit = 4;
    await tester.enterText(find.byType(EditableText), 'maya');
    await settle(tester);
    await tap(tester, 'bulk-check');
    expect(find.textContaining('Couldn’t check these names'), findsOneWidget);
    f.limit = 3;
    f.app.full = true;
    await tap(tester, 'bulk-check');
    expect(f.requests, hasLength(2));
    expect(find.textContaining('Couldn’t check these names'), findsOneWidget);
    expect(_key('batch-reserve'), findsNothing);
    expect(f.wallet.signatures, 0);
  });

  testWidgets('an unreadable pending registration blocks a second payment', (tester) async {
    f.app.unreadable = true;
    await show(tester);
    expect(find.textContaining('Payment pending'), findsOneWidget);
    expect(_key('bulk-check'), findsNothing);
    expect(f.requests, isEmpty);
  });

  testWidgets('an owned name opens individually while an unknown answer cannot be reserved', (tester) async {
    await input(tester, 'upgrade unknown');
    expect(find.text('Upgrade separately'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(_key('batch-reserve'), findsNothing);
    await tap(tester, 'batch-item-0');
    final page = tester.widget<CollectibleNamesPage>(find.byType(CollectibleNamesPage));
    expect(page.initialName, 'upgrade');
    expect(page.queueOwner, same(f.purchase));
    expect(f.wallet.signatures, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cancelling a recipient edit and refusing a hold leave the quote unpaid', (tester) async {
    await input(tester, 'maya');
    await tap(tester, 'batch-item-0');
    await tester.enterText(find.byType(EditableText), _recipient);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(f.book.destinations, isEmpty);
    f.refuseHold = true;
    await tap(tester, 'batch-reserve');
    expect(find.textContaining('Couldn’t confirm the hold'), findsOneWidget);
    expect(_key('batch-pay'), findsNothing);
    expect(f.wallet.signatures, 0);
  });

  testWidgets('an expired quote requires a fresh availability check before signing', (tester) async {
    final clock = AppCore.clock;
    addTearDown(() => AppCore.clock = clock);
    await input(tester, 'maya');
    await tap(tester, 'batch-reserve');
    expect(_key('batch-pay'), findsOneWidget);
    AppCore.clock = () => DateTime.fromMillisecondsSinceEpoch(f.expires);
    await tester.pump(const Duration(minutes: 6));
    expect(_key('batch-pay'), findsNothing);
    await tap(tester, 'batch-recheck');
    expect(f.requests.last['dir'], 'premiumBatchLookup');
    expect(f.wallet.signatures, 0);
  });

  testWidgets('receipt errors retain the submitted hash and only retry confirmation', (tester) async {
    f.receiptUnavailable = true;
    await input(tester, 'maya');
    await tap(tester, 'batch-reserve');
    await tap(tester, 'batch-pay');
    expect(find.text('Waiting for both network confirmations.'), findsOneWidget);
    expect(f.book.batchPending, isTrue);
    String? opened;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'openLink') opened = (call.arguments as Map)['url'] as String;
      return true;
    });
    await tester.ensureVisible(find.text('View on MonadScan'));
    await tester.tap(find.text('View on MonadScan'));
    await settle(tester);
    expect(opened, WalletChain.monad.txPage(f.transaction!));
    f.receiptUnavailable = false;
    await tap(tester, 'batch-refresh');
    expect(f.book.known, {'maya'});
    expect(f.sends, 1);
  });

  testWidgets('a native list checks once and keeps every recipient, fee and refund tied to one signature', (tester) async {
    await input(tester, 'username,recipient\n@Maya,\nLuna,$_recipient\nskipname,\nsunlight,\ntakenname,');
    expect(f.requests.single.keys, unorderedEquals(['dir', 'names']));
    expect(find.text('Next batch'), findsOneWidget);
    expect(find.text('Already registered'), findsOneWidget);
    expect(find.text(_recipient), findsOneWidget);
    expect(f.book.destinations, {'luna': _recipient});
    expect(f.wallet.signatures, 0);
    await tap(tester, 'batch-reserve');
    expect(f.requests.last['items'], [
      {'name': 'maya', 'recipient': f.buyer},
      {'name': 'luna', 'recipient': _recipient},
      {'name': 'skipname', 'recipient': f.buyer},
    ]);
    expect(find.text('3.00688 MON'), findsOneWidget);
    expect(find.text(_recipient), findsOneWidget);
    expect(f.wallet.signatures, 0);
    await tap(tester, 'batch-pay');
    expect((f.sends, f.wallet.signatures), (1, 1));
    expect(find.text('Gifted'), findsOneWidget);
    expect(find.text('Skipped and refunded'), findsOneWidget);
    expect(f.book.batchPending, isFalse);
    expect(f.book.known, {'maya'});
    expect(f.book.queue, contains('sunlight'));
    await tap(tester, 'batch-next');
    expect(f.requests.last['names'], ['sunlight']);
    expect(f.wallet.signatures, 1);
  });

  testWidgets('manual gifts require a valid address and review before any hold', (tester) async {
    await input(tester, 'maya luna');
    await tap(tester, 'batch-item-1');
    await tester.enterText(find.byType(EditableText), UsernameChain.collection);
    await settle(tester);
    await tap(tester, 'batch-save-gift');
    expect(find.textContaining('different Monad'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), _recipient);
    await settle(tester);
    await tap(tester, 'batch-save-gift');
    expect(find.text(_recipient), findsOneWidget);
    expect(f.requests, hasLength(1));
    await tap(tester, 'batch-reserve');
    expect(f.requests.last['items'][1]['recipient'], _recipient);
    f.active = false;
    await tap(tester, 'batch-pay');
    expect(f.wallet.signatures, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a timeout resumes from the same transaction after reopening without resubmitting', (tester) async {
    f.pending = true;
    await input(tester, 'maya');
    await tap(tester, 'batch-reserve');
    await tap(tester, 'batch-pay');
    expect(f.book.batchPending, isTrue);
    expect(f.book.readBatch()!.order.data, isEmpty);
    expect(UsernameBook(f.app, 'other', f.buyer).batchPending, isFalse);
    await tester.pumpWidget(const SizedBox());
    f.pending = false;
    await show(tester);
    expect(find.text('Registration receipt'), findsOneWidget);
    expect(f.book.known, contains('maya'));
    expect(f.wallet.signatures, 1);
    expect(f.sends, 1);
    expect(f.requests, hasLength(2));
  });

  testWidgets('a verified revert leaves the names in the queue without claiming ownership', (tester) async {
    f.revert = true;
    await input(tester, 'maya luna');
    await tap(tester, 'batch-reserve');
    await tap(tester, 'batch-pay');
    expect(find.textContaining('transaction reverted'), findsOneWidget);
    expect(find.text('Not registered'), findsNWidgets(2));
    expect(f.book.batchPending, isFalse);
    expect(f.book.known, isEmpty);
    expect(f.book.queue, {'maya', 'luna'});
    expect(f.sends, 1);
    await tap(tester, 'batch-done');
    expect(_key('username-bulk'), findsOneWidget);
    await tap(tester, 'username-bulk');
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'maya\nluna');
    expect(f.wallet.signatures, 1);
  });

  testWidgets('a full list checks together and only holds the first payment group', (tester) async {
    final names = List.generate(32, (i) => 'batchname$i');
    await input(tester, names.join('\n'));
    expect(f.requests.single['names'], names);
    expect(find.text('Next batch'), findsNWidgets(29));
    await tap(tester, 'batch-reserve');
    expect(f.requests.last['items'], [
      for (final name in names.take(3)) {'name': name, 'recipient': f.buyer},
    ]);
    expect(f.wallet.signatures, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a changed nonce stops a reviewed payment before signing', (tester) async {
    f.drift = true;
    await input(tester, 'maya');
    await tap(tester, 'batch-reserve');
    await tap(tester, 'batch-pay');
    expect(f.wallet.signatures, 0);
    expect(f.book.batchPending, isFalse);
    expect(find.textContaining('wasn’t submitted'), findsOneWidget);
  });

  testWidgets('funding shows the payer and QR then checks the fees again', (tester) async {
    f.short = true;
    await input(tester, 'maya luna');
    await tap(tester, 'batch-reserve');
    expect(_key('username-funding-qr'), findsOneWidget);
    expect(find.text(f.buyer), findsOneWidget);
    expect(find.text('2 MON'), findsOneWidget);
    f.short = false;
    await tap(tester, 'username-funding-refresh');
    expect(_key('batch-pay'), findsOneWidget);
    expect(f.wallet.signatures, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('preview-only, duplicate, protected, and invalid rows cannot pay', (tester) async {
    f.limit = 0;
    await input(tester, 'maya\nMAYA\nadmin\nluna\na');
    expect(f.requests.single['names'], ['luna']);
    expect(find.text('Duplicate name'), findsNWidgets(2));
    expect(find.text('Invalid username'), findsOneWidget);
    expect(_key('batch-reserve'), findsNothing);
    expect(_key('batch-pay'), findsNothing);
    expect(f.wallet.signatures, 0);
  });
}
