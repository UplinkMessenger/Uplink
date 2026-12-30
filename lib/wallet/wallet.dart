/// The wallet of this device, as the core has it (native/core/src/money/wallet.rs), and what that needs of the app: the
/// vault, the account's own key, the line to WalletConnect's relay, and the words for what went wrong.
///
/// There are two kinds. One the person has already (MetaMask, Rainbow and the rest) is connected over WalletConnect: it is
/// asked for each transfer, shows it and signs it, and Uplink holds none of its keys. The built-in one is made from the
/// account's recovery words (own_wallet.dart), and pays once the person agreed to what the core read out of the very bytes
/// that are signed. A connected wallet is the one in use, unless the person chose the built-in one ([Wallet.useOwn]).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_core/uplink_core.dart' show MoneyNo;

import '../account/account.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../friends/friends.dart';
import '../me/me.dart' show Me;
import '../net/hub_link.dart';
import '../net/net.dart' show Net;
import '../platform_info.dart';
import '../sms.dart';
import 'chains.dart';
import 'money_host.dart';
import 'own_wallet.dart';
import 'pay_card.dart';
import 'payments.dart';
import 'rpc.dart';

/// Where the connection is kept on this device, as one line of JSON.
abstract interface class WalletVault {
  Future<String?> read();
  Future<void> write(String value);
}

class _DeviceVault implements WalletVault {
  const _DeviceVault();
  @override
  Future<String?> read() => Sms.instance.secretRead(Wallet.keptAs);
  @override
  Future<void> write(String value) => Sms.instance.secretKeep(Wallet.keptAs, value);
}

/// What WalletConnect knows this app by.
class WcRelayConfig {
  const WcRelayConfig({required this.projectId, this.userAgent = '', this.appKind = '', this.app = ''});

  /// The app's project at Reown (dashboard.reown.com): 32 hex digits, and public. Empty where the build was given none.
  final String projectId;

  /// Protocol, client, system and kind of device, for the relay's own counting.
  final String userAgent;

  /// The app's own name for the project's allowlist, and what kind of name it is.
  final String appKind, app;

  bool get ready => core.walletProject(projectId);
}

/// Why something the wallet was asked for didn't happen, in words for the person. [unsure]: it is not known whether
/// coins went, so nothing must be sent again without looking first.
class WalletError implements Exception {
  const WalletError(this.message, {this.unsure = false, this.reconnect = false});
  final String message;
  final bool unsure;

  /// The wallet must be connected again to do this.
  final bool reconnect;
  @override
  String toString() => message;
}

/// What a wallet signed ([Wallet.signMessage]): the chain and address it signed as, and the signature as that chain
/// writes one (0x and 65 bytes in hex, r s v).
@immutable
class WalletSignature {
  const WalletSignature({required this.chain, required this.address, required this.signature});
  final WalletChain chain;
  final String address;
  final String signature;
}

/// A wallet app that opens a pairing from a link of its own: where a phone has it, the pairing opens in it at a press.
class WalletApp {
  const WalletApp(this.name, this.universal);
  final String name;
  final String universal;

  /// The link that hands [uri] (a pairing's `wc:` address) to this wallet.
  String pairLink(String uri) => core.walletPairLink(universal, uri);

  /// The wallets offered by name on a phone. Any other is paired with the QR code or the copied link.
  static final known = List<WalletApp>.unmodifiable([for (final app in walletCatalog.apps) WalletApp(app.name, app.universal)]);

  /// Wallets named on the Wallet page as ones that connect (GMFB-129, tintin: "add option to connect to coinbase wallet,
  /// binance, kraken, ...?"; Matt: name them in the connect sheet): each pairs over WalletConnect, by the QR code or the
  /// copied link, as any other does. Exchange accounts are not wallets and cannot.
  static final worksWith = List<String>.unmodifiable(walletCatalog.worksWith);
}

class Wallet extends ChangeNotifier {
  /// A test gives it what it stands on, and may give it a core of its own.
  Wallet({AppCore? seat, WcRelayConfig? config, WalletVault? vault, HubDial? dial, Future<bool> Function(String url)? open, RpcPost? post, Future<bool> Function(String address, String words)? write, bool? phone, Future<List<String>?> Function()? words, AppState? app})
    : config = config ?? defaultConfig(),
      _words = words,
      _vault = vault ?? const _DeviceVault(),
      _dial = dial ?? dialHub,
      _open = open ?? ((url) => Sms.instance.openLink(url)),
      _post = post,
      write = write ?? ((address, words) => Friends.instance.sendText(address, words)),
      onPhone = phone ?? _setup.phone,
      _appGiven = app {
    if (seat != null) _sit(seat);
  }

  static Wallet instance = Wallet();

  /// What the vault has it under.
  static const keptAs = 'wallet';

  /// Given to a build as it is made (`--dart-define=WALLETCONNECT_PROJECT_ID=…`, tool/build/telegram-defines.mjs).
  static const projectId = String.fromEnvironment('WALLETCONNECT_PROJECT_ID');

  static core.WalletSetup get _setup => core.walletSetup(PlatformInfo.operatingSystem, projectId);

  static WcRelayConfig defaultConfig() {
    final setup = _setup;
    return WcRelayConfig(projectId: setup.project, userAgent: setup.agent, appKind: setup.kind, app: setup.app);
  }

  final WcRelayConfig config;
  final WalletVault _vault;
  final HubDial _dial;
  final Future<bool> Function(String url) _open;
  final RpcPost? _post;
  final AppState? _appGiven;
  AppState? get _app => _appGiven ?? Net.instance.app;

  /// Puts words into the conversation with [address]: true where they went.
  final Future<bool> Function(String address, String words) write;

  /// Whether a wallet is another app on this device, opened by a link; a computer shows a code.
  final bool onPhone;

  /// Where the built-in wallet's words come from: a test's, or the account's ([Account.walletWords]).
  final Future<List<String>?> Function()? _words;

  // The core.

  core.CorePart? _part;
  String? _kept;
  Future<void>? _beginning, _loading;
  final _heard = <StreamSubscription<Object?>>[];

  /// The core that it runs in: the device's, where the app runs.
  AppCore get seat => _seat ?? _sit(_app == null ? _made = AppCore() : AppCore.of(_app!));
  AppCore? _seat, _made;
  AppCore _sit(AppCore seat) {
    if (_post case final post?) seat.chainPost = post;
    return _seat = seat..wallet = this;
  }

  /// What the core says of it. None of it is so before it has begun.
  core.WalletNow? _is;

  late final payments = Payments(this);
  late final book = WalletBook(this);
  late final line = WalletLine(_dial, tell);

  /// Whether the core has it: enough for what cards say.
  bool get isBegun => _part != null;
  Future<void> begin() => _beginning ??= _begin();

  Future<void> _begin() async {
    try {
      _kept = await _vault.read() ?? '';
    } catch (_) {
      // Nothing is written over what can't be read.
    }
    seat.running.add(
      _part = core.CorePart(
        kept: {for (final name in core.walletPreferences()) name: _app?.choice(name, '') ?? ''},
        keep: (name, value) => _app?.keep(name, value),
        begin: (it) {
          line.lost();
          tell((it) => it.walletBegin(kept: _kept, project: config.projectId, agent: config.userAgent, appKind: config.appKind, app: config.app));
          tell((it) => it.walletRestoreView(own?.address, _holders));
          payments.begin();
        },
      ),
    );
    _heard.addAll([
      seat.running.wallet().listen((it) {
        _is = it;
        notifyListeners();
      }),
      seat.running.walletNews().listen((it) {
        payments.take(it.cards);
        book.take(it.friends);
      }),
    ]);
    await seat.running.settled;
  }

  /// Has the core do [turn], once it has the wallet. A core that fails begins again by itself.
  Future<void> tell(Future<void> Function(core.Core it) turn) async {
    if (!isBegun) await begin();
    await turn(seat.running).catchError((_) {});
  }

  /// Keeps the core's text for the vault. Whether it is there.
  Future<bool> keep(String text) async {
    _kept = text;
    try {
      await _vault.write(text);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Reads what is kept, and makes the built-in wallet, once.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    await begin();
    // Followed before the words are read: an account left while they are is heard of.
    if (_words == null) {
      try {
        _account = Account.instance..addListener(_accountChanged);
      } catch (_) {}
    }
    await _loadOwn();
    _loaded = true;
    notifyListeners();
  }

  bool get loaded => _loaded;
  bool _loaded = false;

  // Which wallet it is.

  Account? _account;
  String? _ownFor;

  /// The built-in wallet, where the account has one here; null in a browser, and with no account.
  OwnWallet? get own => _own;
  OwnWallet? _own;

  /// Counted up each time the built-in wallet is made again, or let go of: one still being made then is not kept.
  int _ownReads = 0;

  Future<void> _loadOwn() async {
    final read = ++_ownReads;
    // Whose words are read, said before they are: an account left in the meantime is another.
    _ownFor = _words == null ? _accountAddress() : null;
    List<String>? words;
    try {
      words = await (_words ?? () => Account.instance.walletWords())();
    } catch (_) {}
    final made = words == null ? null : OwnWallet.fromWords(words);
    if (!core.walletAcceptKey(read: read, latest: _ownReads, made: made?.address, kept: _own?.address)) return made?.forget();
    _own?.forget();
    _own = made;
    await tell((it) => it.walletOwn(made?.address));
    notifyListeners();
  }

  /// Reads the account's words again, as a change of accounts does.
  @visibleForTesting
  Future<void> refreshOwn() => _loadOwn();

  static String? _accountAddress() {
    try {
      return Account.instance.address;
    } catch (_) {
      return null;
    }
  }

  /// The account was signed in to, or out of: the built-in wallet follows it.
  void _accountChanged() {
    if (core.walletReload(_accountAddress(), _ownFor)) unawaited(_loadOwn());
  }

  /// Whether this build can connect a wallet at all: it was given a project id, and is not a page in a browser.
  bool get setUp => core.walletCanConnect(config.projectId, PlatformInfo.isWeb);

  /// The wallet that is connected; null with none.
  core.WalletPeer? get session => _is?.peer;

  core.WalletAccess get _access => core.walletAccess(
    key: _own != null, selected: _is?.usesOwn ?? false, connected: session != null, phone: onPhone, opens: _is?.opens,
  );

  /// Whether the built-in wallet is the one in use: there is one, and no wallet is connected or the person chose it.
  bool get usingOwn => _access.own;

  /// Whether there is a wallet to use, built in or connected.
  bool get ready => _access.ready;

  /// What the wallet in use is called: the connected wallet's own name, or "Uplink wallet".
  String get walletName => usingOwn ? 'Uplink wallet' : (session?.name ?? 'your wallet');

  /// Chooses the built-in wallet over the connected one ([yes]), or the connected one back.
  Future<void> useOwn(bool yes) => tell((it) => it.walletUseOwn(yes));

  /// The chains that the wallet in use has an account on, and this account's address on each.
  List<WalletChain> get chains => [?WalletChain.of(_is?.chain ?? 0)];
  String? addressOn(WalletChain chain) => core.walletAddressOn(selected: _is?.chain, address: _is?.address, chain: chain.id);

  /// What can be sent and asked for on [chain] with the wallet in use.
  List<WalletAsset> assetsOn(WalletChain chain) => [for (final id in core.walletAssets(usingOwn, chain.id)) WalletAsset.ofId(id)!];

  /// The address to tell a friend; null with no wallet.
  WalletAddress? get shareable => switch (core.walletSharing(_is?.chain, _is?.address)) {
    final card? => WalletAddress(address: card.address, chains: card.chains),
    _ => null,
  };

  // The line to WalletConnect.

  int _holders = 0;

  /// A page that shows or uses the wallet opened, or closed: the line is there for as long as one is open.
  void hold() => _hold(true);
  void release() => _hold(false);
  void _hold(bool on) {
    final holds = core.walletHolds(count: _holders, on: on, begun: isBegun);
    _holders = holds.count;
    if (holds.show case final show?) tell((it) => it.walletShown(show));
  }

  /// Hears what the wallet said meanwhile: asked as a page opens and as the app comes back to the front.
  Future<void> wake() async {
    await load();
    await tell((it) => it.walletWake());
  }

  /// Offers this device to a wallet: [connectUri] is there to show then, and [session] once the person's wallet approves.
  /// Where nothing comes of it, [connectProblem] says why.
  Future<void> startConnecting() async {
    await load();
    await tell((it) => it.walletConnect());
  }

  void cancelConnecting() => unawaited(tell((it) => it.walletStopConnecting()));

  /// The link that a wallet connects by, while one is awaited: shown as a QR code and a link.
  String? get connectUri => _is?.link;
  bool get connecting => connectUri != null;

  /// Why the last try at connecting came to nothing, until the next.
  String? get connectProblem => switch (_is?.problem) {
    null => null,
    MoneyNo.turnedAway when PlatformInfo.isWeb => 'A wallet can\'t be connected from a browser yet. Use the app on a phone or a computer.',
    MoneyNo.declined => 'The wallet said no. Nothing was connected.',
    MoneyNo.noAnswer => 'No wallet answered within five minutes. Try again.',
    MoneyNo.noAccount => 'That wallet shared no account on Monad.',
    MoneyNo.refused when _is!.problemSaid.isNotEmpty => _is!.problemSaid,
    final no => _relayWords(no) ?? 'That didn\'t work. Try again.',
  };

  /// Why WalletConnect's relay didn't take something, where that is why.
  String? _relayWords(MoneyNo no) => switch (no) {
    MoneyNo.silent => 'Couldn\'t reach WalletConnect\'s relay. Check your connection and try again.',
    MoneyNo.turnedAway when !config.ready => 'Wallet connections aren\'t set up in this build of Uplink.',
    MoneyNo.turnedAway => 'WalletConnect\'s relay turned this build of Uplink away. Its project id may be wrong, or not allowed for this app.',
    _ => null,
  };

  /// Opens [uri], a pairing's address, in the wallet app [app]; true where something took the link.
  Future<bool> openIn(WalletApp app, String uri) => _open(app.pairLink(uri));

  /// Ends the connection, here and (where it can be told) in the wallet.
  Future<void> disconnect() => tell((it) => it.walletDisconnect());

  /// The number of what the connected wallet is asked now; null with nothing.
  int? get asking => _is?.asking;

  /// Stops waiting for the wallet's answer. The request can't be taken back: approved there afterwards, it still sends,
  /// and its card is still written.
  void stopWaiting() => unawaited(tell((it) => it.walletStopWaiting()));

  /// The link that brings the connected wallet to the front for what is being asked, on a phone, where the wallet gave one.
  String? get walletLink => _access.opens;

  /// Opens the connected wallet ([walletLink]); false where there is no link or nothing took it.
  Future<bool> openWallet() async {
    final link = walletLink;
    try {
      return link != null && await _open(link);
    } catch (_) {
      return false;
    }
  }

  // Coins.

  // Display reads never modify the count available for shop purchases.
  // A different link or a new relay balance supersedes an earlier read.
  int _tokenRead = 0;
  ({int generation, int count, int source})? _ownToken;

  int? get ownStardust {
    final token = _ownToken;
    if (!usingOwn || token == null || token.generation != _ownReads || token.source != Me.instance.stardustRevision) return null;
    return token.count;
  }

  /// Wallet, the title bar and the Stardust sheet share one display total.
  /// A separately linked address always keeps its own account balance.
  int get displayStardust {
    final me = Me.instance;
    final linked = me.chain?.wallet;
    final here = own?.address;
    if ((linked == null && me.souls == 0) || (linked != null && here != null && sameAddress(linked, here))) {
      return ownStardust ?? me.walletStardust;
    }
    return me.walletStardust;
  }

  /// What this account's address holds of [chain]'s own coin, or of [asset] where it is given; null where there is no
  /// address there, or the chain couldn't be asked.
  Future<BigInt?> balance(WalletChain chain, {WalletAsset? asset}) async {
    final coin = core.walletBalanceCoin(selected: _is?.chain, address: _is?.address, chain: chain.id, coin: asset?.id);
    if (coin == null) return null;
    final local = asset == WalletAsset.stardust && chain == WalletChain.monad && usingOwn && own != null;
    final request = local ? ++_tokenRead : null;
    final source = local ? Me.instance.stardustRevision : null;
    final generation = _ownReads;
    BigInt? value;
    try {
      value = BigInt.parse(await seat.money<String>((it, number) => it.walletAskHeld(number, coin)));
    } on MoneyFault {
      value = null;
    }
    if (source != null && request == _tokenRead && generation == _ownReads && usingOwn && source == Me.instance.stardustRevision) {
      final before = ownStardust;
      final count = value == null ? null : wholeStardust(value);
      _ownToken = count == null ? null : (generation: generation, count: count, source: source);
      if (before != count) {
        final linked = Me.instance.chain;
        if (count != null && linked?.wallet?.toLowerCase() == own?.address.toLowerCase() && count != linked?.balance) {
          Me.instance.askSouls();
        }
        notifyListeners();
      }
    }
    return value;
  }

  /// The core reconstructs this mint/link from proofs before requesting
  /// eth_sendTransaction. Never fall back to a native transfer or retry.
  Future<String> payUsername(String topic, core.CollectiblePayment payment) async {
    return _reviewMonad(topic, payment.reviewed.wallet, WalletAsset.mon, () => seat.money<String>(
      (it, number) => it.walletUsername(number: number, topic: topic, payment: payment),
    ));
  }

  /// Only the Rust-verified Stardust sale can produce this WalletConnect request.
  Future<String> payStardustSale(String topic, core.StardustSaleSnapshot snapshot, core.StardustSaleReview review) {
    return _reviewMonad(topic, snapshot.buyer, WalletAsset.usdcMonad, () => seat.money<String>(
      (it, number) => it.walletStardustSale(number: number, topic: topic, snapshot: snapshot, review: review, approved: true),
    ));
  }

  Future<String> _reviewMonad(String topic, String buyer, WalletAsset asset, Future<String> Function() request) async {
    if (usingOwn || session?.topic != topic || asking != null ||
        addressOn(WalletChain.monad)?.toLowerCase() != buyer.toLowerCase()) {
      throw const WalletError('Check your connected Monad account.');
    }
    int? opened;
    void prompt() {
      final number = asking;
      if (number == null || opened != null || session?.topic != topic) return;
      opened = number;
      if (onPhone) unawaited(openWallet());
    }
    hold();
    addListener(prompt);
    try {
      return await request();
    } on MoneyFault catch (error) {
      throw _peerError(error, asset);
    } finally {
      removeListener(prompt);
      release();
    }
  }

  /// Direct MON transfers use the selected built-in wallet. A
  /// changed account, recipient, amount or network invalidates the review.
  Future<({String hash, bool written})> sendMainnetMon({required String from, required String to, required BigInt value, required Approve approve}) async {
    await load();
    bool selected() => usingOwn && own?.address == from;
    if (!selected()) throw const WalletError('Check your selected wallet.');
    try {
      final hash = await seat.money<String>(
        (it, number) => it.walletMainnetMon(number: number, from: from, to: to, amount: '$value'),
        approve: (q) async => selected() && q.asset == WalletAsset.mon && q.action.isEmpty &&
            q.to == to && q.value == value && q.mostFee >= q.fee && q.fee > BigInt.zero &&
            await approve(q) && selected(),
      );
      return (hash: hash, written: false);
    } on MoneyFault catch (it) {
      throw _ownError(it, WalletAsset.mon, value);
    }
  }

  /// Sends [value] of [asset] to [to], and waits for the person to agree: in the connected wallet, or to [approve] with
  /// what the built-in one will sign. Its card is put into the conversation with [address] ('' for none), also where the
  /// yes is heard only later. Gives the transfer's hash, and whether the card is there. Throws a [WalletError].
  Future<({String hash, bool written})> send({required WalletAsset asset, required String to, required BigInt value, required String address, String note = '', String? request, Approve? approve}) async {
    await load();
    final own = usingOwn;
    if (!core.walletCanPay(own, approve != null)) throw const WalletError('Nothing was sent: it wasn\'t approved.');
    try {
      final from = own && asset == WalletAsset.mon ? this.own?.address : null;
      bool selected() => usingOwn && this.own?.address == from;
      final hash = await seat.money<String>(
        (it, number) => it.walletPay(number, (from: from, coin: asset.id, to: to, amount: '$value', chat: address, note: note, request: request)),
        approve: from == null ? approve : (quote) async => selected() && quote.asset == asset && quote.action.isEmpty &&
            sameAddress(quote.to, to) && quote.value == value && quote.mostFee >= quote.fee && quote.fee > BigInt.zero &&
            await approve!(quote) && selected(),
      );
      return core.walletReceipt(hash: hash, chat: address, fault: null)!;
    } on MoneyFault catch (it) {
      if (core.walletReceipt(hash: it.said, chat: address, fault: it.no) case final receipt?) return receipt;
      throw own ? _ownError(it, asset, value) : _peerError(it, asset);
    }
  }

  /// Does [what], which the built-in wallet pays for, with its words for what went wrong. What the relay said no to is
  /// for whoever asked it.
  static Future<T> paying<T>(Future<T> Function() what) async {
    try {
      return await what();
    } on MoneyFault catch (it) {
      if (core.walletRelayFault(it.no)) rethrow;
      throw _ownError(it, WalletAsset.stardust, null);
    }
  }

  static String? _orderWords(MoneyNo no, WalletAsset asset) => switch (no) {
    MoneyNo.notAnAddress => 'That isn\'t an address coins can be sent to.',
    MoneyNo.ownAddress => 'That is your own address.',
    MoneyNo.theContract => 'That is the ${asset.label} contract itself, not a person\'s address.',
    MoneyNo.noAmount || MoneyNo.notAnAmount => 'Say how much to send.',
    _ => null,
  };

  static WalletError _ownError(MoneyFault it, WalletAsset asset, BigInt? value) {
    final chain = asset.chain, said = it.said;
    return WalletError(
      switch (it.no) {
        MoneyNo.declined => 'You said no. Nothing was sent.',
        MoneyNo.busy => 'Your Uplink wallet is already sending something. Wait for it, then try again.',
        MoneyNo.noWallet => 'There is no Uplink wallet on this device.',
        MoneyNo.notItsCoin => 'Your Uplink wallet sends only MON and Stardust, on ${OwnChain.chain.name}.',
        MoneyNo.silent => 'Couldn\'t reach ${chain.name}. Nothing was sent.',
        MoneyNo.refused => '${chain.name} refused it ($said). Nothing was sent.',
        MoneyNo.tooMuch when asset.native && value != null => 'Your Uplink wallet holds ${coinsAbout(BigInt.parse(said))} ${chain.symbol}: not enough for ${coinsWords(value)} ${chain.symbol} and the network\'s fee. Nothing was sent.',
        MoneyNo.tooMuch => 'Your Uplink wallet doesn\'t hold ${value == null ? 'that much' : asset.amount(value)}. Nothing was sent.',
        MoneyNo.noFee => 'Your Uplink wallet needs a little ${chain.symbol} for the network\'s fee (up to ${coinsAbout(BigInt.parse(said), most: 6)}). Nothing was sent.',
        MoneyNo.unsure when said.isNotEmpty => '${chain.name} didn\'t answer. Look up $said on ${chain.explorerName} before sending again.',
        final no => _orderWords(no, asset) ?? _unsure,
      },
      unsure: core.walletFailure(core.WalletOperation.own, it.no).unsure,
    );
  }

  static const _unsure = 'That didn\'t work. Look in your wallet before sending again.';

  /// What the connected wallet is asked, or asked of WalletConnect, and didn't do.
  WalletError _peerError(MoneyFault it, WalletAsset? asset) {
    final peer = session?.name ?? 'Your wallet', signs = asset == null, nothing = signs ? '' : ' Nothing was sent.';
    final flags = core.walletFailure(signs ? core.WalletOperation.sign : core.WalletOperation.peer, it.no);
    final text = switch (it.no) {
      MoneyNo.noWallet => 'Connect a wallet first.',
      MoneyNo.noAccount || MoneyNo.notItsCoin => '$peer shared no account on ${(asset?.chain ?? WalletChain.monad).name}. Connect it again with ${(asset?.chain ?? WalletChain.monad).name} switched on.',
      MoneyNo.reconnect when signs => '$peer was connected before Uplink asked wallets to sign. Disconnect it and connect it again.',
      MoneyNo.declined => 'You said no in your wallet.$nothing',
      MoneyNo.ended when flags.unsure => 'The wallet isn\'t connected any more. Look in your wallet before sending again.',
      MoneyNo.ended => 'The wallet isn\'t connected any more.',
      MoneyNo.noAnswer when signs => 'Your wallet didn\'t answer. Try again.',
      MoneyNo.noAnswer => 'Your wallet hasn\'t answered. If you approve it there, the card is still put in the chat. Look in your wallet before sending again.',
      MoneyNo.refused when signs && it.said.isEmpty => 'Your wallet answered, but not with a signature. Try again.',
      MoneyNo.refused || MoneyNo.reconnect => '$peer couldn\'t ${signs ? 'sign' : 'send'} it: ${it.said.isEmpty ? 'The wallet refused.' : it.said}',
      MoneyNo.unsure when signs => 'That didn\'t work. Try again.',
      MoneyNo.unsure => 'Your wallet answered, but not with a transfer. Look in your wallet before sending again.',
      final no => switch (_relayWords(no)) {
        final words? => '$words$nothing',
        _ => (asset == null ? null : _orderWords(no, asset)) ?? _unsure,
      },
    };
    return WalletError(text, unsure: flags.unsure, reconnect: flags.reconnect);
  }

  /// Has the wallet in use sign [text] as words (EIP-191): a connected one shows it to the person first, the built-in one
  /// signs at once. Nothing is sent or spent. Throws a [WalletError].
  Future<WalletSignature> signMessage(String text) async {
    await load();
    try {
      return await seat.money<WalletSignature>((it, number) => it.walletSignText(number, text));
    } on MoneyFault catch (it) {
      throw _peerError(it, null);
    }
  }

  /// Lets go of everything (a test's, and as the app signs out).
  Future<void> shut() async {
    _account?.removeListener(_accountChanged);
    _account = null;
    _ownReads++;
    _own?.forget();
    _own = null;
    line.lost();
    for (final it in _heard) {
      await it.cancel();
    }
    if (_part case final part?) seat.running.remove(part);
    await _made?.running.end();
  }
}

/// The line to WalletConnect's relay, of which the core has one at a time.
class WalletLine {
  WalletLine(this._dial, this._tell);
  final HubDial _dial;
  final Future<void> Function(Future<void> Function(core.Core it) turn) _tell;

  HubLink? _link;
  StreamSubscription<Object>? _heard;

  // A restarted core may reuse a line number while a dial from the previous run is still pending.
  Object? _attempt;
  int _line = 0;

  Future<void> dial(int line, String url) async {
    lost();
    final attempt = _attempt = Object();
    _line = line;
    final HubLink link;
    try {
      link = await _dial(url);
    } catch (e) {
      if (attempt != _attempt) return;
      lost();
      return _tell((it) => it.walletClosed(line: line, turnedAway: core.walletDialRefused(dialProblem(e))));
    }
    if (attempt != _attempt) return link.close().catchError((_) {});
    _link = link;
    _heard = link.said.listen((words) {
      if (identical(link, _link) && words is String) unawaited(_tell((it) => it.walletHeard(line, words)));
    }, onError: (_) => _dropped(link), onDone: () => _dropped(link), cancelOnError: true);
    await _tell((it) => it.walletOpened(line));
  }

  void _dropped(HubLink link) {
    if (!identical(_link, link)) return;
    final line = _line, code = link is HubLinkEnd ? (link as HubLinkEnd).closeCode : null;
    lost();
    unawaited(_tell((it) => it.walletClosed(line: line, code: code, turnedAway: false)));
  }

  void say(int line, String words) {
    final link = _link;
    if (line != _line || link == null) return;
    try {
      link.say(words);
    } catch (_) {
      _dropped(link);
    }
  }

  void hangUp(int line) {
    if (line == _line) lost();
  }

  void lost() {
    _line = 0;
    _attempt = null;
    final link = _link;
    _link = null;
    unawaited(_heard?.cancel().catchError((_) {}));
    _heard = null;
    unawaited(link?.close().catchError((_) {}));
  }
}
