import 'dart:async';

import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../account/account.dart';
import '../../app_core.dart';
import '../../app_state.dart';
import '../../stardust/stardust_v2.dart' show StardustSpendError;
import '../../stardust/stardust_here.dart';
import '../wallet/wallet_username_market.dart';
import '../../wallet/chains.dart' show coinsWords;
import '../../wallet/username_book.dart';
import '../../store_build.dart';
import '../../wallet/username_chain.dart';
import '../../wallet/wallet.dart';
import '../../wallet/ledger_wallet.dart';
import '../../wallet/username_purchase.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../common/common.dart';
import '../common/username_spotlight.dart';
import 'username_editor.dart' show RegisteredUsernames;
import 'premium_username_badge.dart' show originalShownUsername;
import 'profile.dart' show ProfileModal;
import 'username_payment.dart';
import 'username_steps.dart';
import '../wallet/wallet_usernames.dart';
import '../../art/app_icon.dart';
import 'premium_mark.dart';
import 'free_username.dart';
import 'username_approval_qr.dart';

SettingRow collectibleNamesRow(BuildContext context, {LedgerSession? ledger}) {
  final me = Me.instance;
  final current = core.directoryName(me.freeUsername ?? me.username ?? '');
  final suggested = current == null || current.protected ? '' : current.base;
  return SettingRow(
    key: const ValueKey('collectible-names'),
    icon: PremiumMark(size: 22, color: context.tokens.usernameAccent),
    label: 'Register premium username',
    hint: current?.suffix == null || suggested.isEmpty ? null : Text('Get @{name} without the number'.tf({'name': suggested})),
    onPress: () {
      final navigator = ProfileModal.pagesOf(context) ?? Navigator.of(context);
      pushOn<void>(navigator, context, (_) => CollectibleNamesPage(initialName: suggested, ledger: ledger));
    },
  );
}

/// Only supplied by the offline developer entry point. No plugin or URL
/// selects the backend, wallet or beneficiary of a checkout.
abstract interface class LocalNameCheckout {
  List<String> get examples;
  Future<core.CollectibleStatus> ask(String typed, String op);
  Future<String?> mint(String typed, String symbol, ApproveUsernamePayment approve);
  Future<String?> receiptFor(String typed);
}

/// Resolve the active wallet afresh at each step. Sponsor availability is a
/// property of the native build, never of a directory reply or plugin.
class NativeNameCheckout {
  const NativeNameCheckout({this.current = UsernamePurchase.current, this.offer = SponsoredUsername.available});

  final UsernamePurchase? Function(bool Function() allowed, {LedgerSession? ledger}) current;
  final Future<SponsoredUsername?> Function(UsernamePurchase, String, int, {void Function()? onDifferentAllowance}) offer;

  Me get profile => Me.instance;
  bool get sponsored => UsernameChain.validSponsor(UsernameChain.sponsoredPin);
}

/// A portal or plugin can prefill this field. Only a person pressing the row
/// can send the name, and the plugin gets no result or account data back.
class CollectibleNamesPage extends StatefulWidget {
  const CollectibleNamesPage({
    super.key,
    this.initialName = '',
    this.walletSearch = false,
    this.stillAllowed,
    this.local,
    this.ledger,
    this.queueOwner,
    this.onMint,
    this.checkout = const NativeNameCheckout(),
  });
  final NativeNameCheckout checkout;
  final void Function(String name, bool confirmed)? onMint;
  /// Only the signed-in Wallet queue may fix a spelling and payer.
  final UsernamePurchase? queueOwner;
  final LedgerSession? ledger;
  final LocalNameCheckout? local;
  final String initialName;

  /// Set only by the explicit search action in Wallet. Links and plugin
  /// prefills always wait for the user to request a lookup.
  final bool walletSearch;
  final bool Function()? stillAllowed;

  @override
  State<CollectibleNamesPage> createState() => _CollectibleNamesPageState();
}

class _CollectibleNamesPageState extends State<CollectibleNamesPage> with WidgetsBindingObserver {
  late final _field = TextEditingController(text: widget.initialName);
  core.CollectibleStatus? _result;
  String? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    if (_native) {
      WidgetsBinding.instance.addObserver(this);
      _wallet = Wallet.instance..hold();
      unawaited(_wakeWallet());
      if (widget.queueOwner != null || widget.walletSearch) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _allowed) unawaited(_ask('lookup'));
        });
      }
    }
    final local = widget.local;
    if (local != null) unawaited(_recover(local));
  }

  Future<void> _recover(LocalNameCheckout local) async {
    try {
      for (final example in local.examples) {
        final receipt = await local.receiptFor(example);
        if (receipt != null && mounted) {
          final result = await local.ask(example, 'lookup');
          if (result.status != 'minted' || !mounted) continue;
          setState(() {
            _minted[result.name] = receipt;
            if (!_busy && _field.text == example) _result = result;
          });
        }
      }
    } catch (_) {
      // A later lookup rechecks ownership after the local process reconnects.
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    if (widget.local != null && !_busy) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          debugPrint('Local checkout refreshed.');
          _ask('lookup');
        }
      });
    }
  }

  Wallet? _wallet;
  ({String address, String label})? _payer;
  bool _showQr = false;

  InsufficientUsernameFunds? _funds;
  UsernameStage? _extraStep;
  bool _lockedPayer = false;
  SponsoredUsername? _offer;
  bool _stardust = false;
  bool _checkingSponsor = false;

  String? get _credit => _stardust && _offer != null ? coinsWords(BigInt.parse(_offer!.pin.linkGasCredit)) : null;

  // Never ask a plugin, a hardware wallet, or a bulk order for a token
  // signature. A missing, paused, or unverified sponsor leaves MON alone.
  Future<void> _checkSponsor() async {
    final held = _result;
    if (!mounted || !_native || held == null || held.status != 'held' || held.expires == null ||
        widget.ledger != null || widget.queueOwner != null || _payer != null || _checkingSponsor ||
        !widget.checkout.sponsored) {
      return;
    }
    final purchase = widget.checkout.current(() => mounted && identical(_result, held) && _allowed);
    if (purchase == null || purchase.external) return;
    setState(() => _checkingSponsor = true);
    var mismatch = false;
    final offer = await widget.checkout.offer(purchase, held.name, held.expires!, onDifferentAllowance: () => mismatch = true);
    if (mounted && identical(_result, held)) {
      setState(() {
        _checkingSponsor = false;
        if (_payer == null && !_stardust) {
          _offer = offer;
          if (mismatch) _error = 'This wallet already approved a different SDUST amount. Use or revoke that approval before setting a new one.'.t;
        }
      });
    }
  }

  void _walletSelected() {
    setState(() {
      _offer = null;
      _stardust = false;
      _error = null;
    });
    unawaited(_checkSponsor());
  }

  void _changeWallet() => setState(() {
    _payer = null;
    _funds = null;
    _extraStep = null;
    _error = null;
  });

  Future<void> _choosePayer() async {
    final result = _result;
    if (_busy || result == null || !_allowed || (!_hasToken && result.status != 'held')) return;
    final purchase = widget.checkout.current(() => mounted && identical(_result, result) && _allowed, ledger: widget.ledger);
    if (purchase == null) {
      setState(() => _error = 'Connect to Uplink and choose a wallet on Monad Mainnet.'.t);
      return;
    }
    if (_payer != null && purchase.buyer != _payer!.address) {
      setState(() => _error = 'Connect to Uplink and choose a wallet on Monad Mainnet.'.t);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_stardust && !_hasToken) {
        final offer = _offer;
        if (offer == null || !offer.eligible || purchase.buyer != offer.buyer || purchase.external) {
          setState(() => _error = 'Stardust registration is unavailable. Choose another payment method.'.t);
          return;
        }
        setState(() => _payer = (address: offer.buyer, label: _wallet!.walletName));
        return;
      }
      final balance = await UsernameChain.mainnetBalance(purchase.buyer, chain: purchase.chain);
      if (!purchase.allowed()) throw const FormatException();
      setState(() {
        _payer = (address: purchase.buyer, label: widget.ledger == null ? _wallet!.walletName : 'Ledger');
        _funds = InsufficientUsernameFunds.check(balance, binding: _hasToken, total: _funds?.total);
        if (_funds != null) _extraStep ??= _hasToken ? UsernameStage.link : UsernameStage.mint;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Couldn’t check your balance. Try again.'.t);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          if (!_hasToken && (result.expires ?? 0) <= AppCore.clock().millisecondsSinceEpoch) {
            _reset();
            _error = 'The hold expired. Check availability again.'.t;
          }
        });
      }
    }
  }

  String? _progress;
  Future<void> _wakeWallet() async {
    try {
      await _wallet?.wake();
      if (mounted) unawaited(_checkSponsor());
    } catch (_) {
      if (mounted) setState(() => _error = 'Open Wallet in Settings to finish setup.'.t);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_wakeWallet());
  }

  static const _symbol = 'MON';
  final _minted = <String, String>{};
  Timer? _expiry;
  String? _registered, _transaction, _report;
  bool _linked = false, _mineLinked = false, _submitted = false;
  bool get _native => widget.local == null && !StoreBuild.on && widget.stillAllowed == null;
  bool get _hasToken => _registered != null && _registered == _result?.name;

  @override
  void dispose() {
    _expiry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _wallet?.release();
    _field.dispose();
    super.dispose();
  }

  void _reset() {
    _expiry?.cancel();
    _result = null;
    _registered = _transaction = _report = _progress = null;
    _payer = null;
    _funds = null;
    _extraStep = null;
    _lockedPayer = false;
    _offer = null;
    _stardust = _checkingSponsor = false;
    _showQr = false;
    _linked = _mineLinked = _submitted = false;
    _error = null;
  }

  bool get _allowed => (widget.queueOwner?.allowed() ?? true) && (widget.stillAllowed?.call() ?? true) && (widget.ledger?.active() ?? true);

  Future<void> _ask(String op) async {
    if (_busy) return;
    final text = _field.text;
    final local = widget.local;
    if (local != null) {
      await _local(local, text, op);
      return;
    }
    if (!_allowed || (op != 'lookup' && Account.instance.address == null)) {
      setState(() {
        _reset();
        _error = !_allowed ? 'Plugin access has been removed.'.t : 'Sign in to reserve a username.'.t;
      });
      return;
    }
    if (op == 'reserve' && _result?.canReserve != true) return;
    if (op == 'cancel' && _result?.status != 'held') return;
    final frame = core.collectibleRequest(text, op);
    setState(() {
      _busy = true;
      _error = null;
      _expiry?.cancel();
    });
    final account = Account.instance.address;
    String reply = '';
    try {
      if (frame != null) reply = await widget.checkout.profile.moneyDirectory(frame, 'collectible');
    } catch (_) {
      // The core maps incomplete replies and directory failures to 'down'.
    }
    if (!mounted) return;
    final now = AppCore.clock().millisecondsSinceEpoch;
    setState(() {
      _busy = false;
      _reset();
      if (!_allowed || account != Account.instance.address) {
        _error = 'Check access and try again.'.t;
        return;
      }
      final result = core.collectibleStatus(typed: text, op: op, reply: reply, now: now);
      _result = result;
      final expires = result.expires;
      if (expires != null) {
        _expiry = Timer(Duration(milliseconds: expires - now), () {
          if (mounted && !_busy && !_hasToken && !_submitted) {
            setState(() => _result = core.collectibleStatus(typed: text, op: op, reply: reply, now: expires));
          }
        });
      }
    });
    if (_result?.status == 'held') unawaited(_checkSponsor());
    // A buyer can return later to finish linking a purchased or gifted alias.
    final seen = _result;
    if (_native && op == 'lookup' && seen != null && const {'taken', 'held', 'owned', 'available', 'priority', 'busy'}.contains(seen.status)) {
      final purchase = widget.checkout.current(() => mounted && identical(_result, seen) && _allowed, ledger: widget.ledger);
      if (purchase == null) return;
      try {
        final owned = await purchase.ownership(seen.name);
        if (!mounted || !identical(_result, seen) || _busy || owned.owner == null) return;
        setState(() {
          _expiry?.cancel();
          _registered = seen.name;
          if (owned.owner!.toLowerCase() == purchase.buyer) {
            if (AppState.maybeOf(context) case final app?) {
              UsernameBook(app, purchase.identity.id, purchase.buyer).remember(seen.name);
            }
            _payer = (address: purchase.buyer, label: widget.ledger == null ? _wallet!.walletName : 'Ledger');
            _linked = _mineLinked = owned.identity == purchase.identity.id;
            _report = _linked ? 'Linked to your account.'.t : 'Your wallet owns this username.'.t;
          } else {
            _linked = true;
            _report = 'Someone already uses @{name}.'.tf({'name': seen.name});
          }
        });
      } catch (_) {
        // Never show a paid mark or infer ownership from an unavailable read.
      }
    }
  }

  // Finalized bindings can take one index poll to reach the directory.
  Future<void> _rememberLinked(String name, UsernamePurchase purchase) async {
    for (final seconds in [0, 3, 8, 12]) {
      if (seconds != 0) await Future<void>.delayed(Duration(seconds: seconds));
      if (!mounted || !purchase.allowed() || !_mineLinked || _registered != name) return;
      if (await widget.checkout.profile.displayUsername(name: name)) return;
    }
  }

  Future<void> _display(String name) async {
    if (_busy || !_mineLinked || !_native || _registered != name) return;
    setState(() => _busy = true);
    final saved = await widget.checkout.profile.displayUsername(name: name, select: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = saved ? null : 'Couldn’t verify this username. Try again.'.t;
      if (saved) _report = 'Now showing @{name}.'.tf({'name': name});
    });
  }

  Future<String?> _payStardust(UsernamePurchase purchase, core.CollectibleStatus result) async {
    final offer = _offer;
    if (offer == null || !offer.eligible || offer.name != result.name || offer.account != purchase.identity.id ||
        offer.buyer != purchase.buyer || offer.expires != result.expires || purchase.external) {
      throw WalletError('Stardust registration is unavailable. Choose another payment method.'.t);
    }
    setState(() => _lockedPayer = true);
    final paid = await offer.pay(
      allow: (approval, fees) async {
        if (!mounted || !offer.eligible || !purchase.allowed()) return false;
        final accepted = await approveUsernamePayment(
          context,
          (
            name: approval.name, wallet: approval.owner, contract: approval.helper, token: 'SDUST',
            amount: '5,000', network: 'Monad Mainnet', units: BigInt.parse(approval.amount), gas: fees,
            allowance: true, expires: offer.expires,
          ),
          mainnet: true,
          sponsoredAllowance: true,
        );
        if (!accepted || !mounted || !offer.eligible || !purchase.allowed()) return false;
        setState(() => _progress = 'Waiting for confirmation…'.t);
        return true;
      },
      allowanceSent: (hash) {
        if (mounted && purchase.allowed()) setState(() => _transaction = hash);
      },
      approve: (review) async {
        if (!mounted || !offer.eligible || !purchase.allowed()) return false;
        final accepted = await approveUsernamePayment(
          context,
          (
            name: review.name,
            wallet: review.buyer,
            contract: review.helper,
            token: 'SDUST',
            amount: '5,000',
            network: 'Monad Mainnet',
            units: UsernameChain.stardustUnits,
            gas: BigInt.zero,
            allowance: false,
            expires: review.deadline * 1000,
          ),
          mainnet: true,
          accountBound: review.mode != 'mint',
          linkGasCredit: _credit,
        );
        return accepted && mounted && offer.eligible && purchase.allowed();
      },
      submitted: () {
        if (!mounted || !purchase.allowed()) return;
        if (AppState.maybeOf(context) case final app?) {
          UsernameBook(app, purchase.identity.id, purchase.buyer).remember(result.name, confirmed: false);
        }
        setState(() {
          _submitted = true;
          _transaction = null;
          _progress = null;
          _report = 'Waiting for confirmation…'.t;
        });
      },
    );
    if (!paid || !purchase.allowed()) return null;
    return _pollStardust(offer, purchase);
  }

  Future<String?> _pollStardust(SponsoredUsername offer, UsernamePurchase purchase, {int tries = 12}) async {
    for (var i = 0; i < tries && purchase.allowed(); i++) {
      if (i > 0) await Future<void>.delayed(const Duration(seconds: 2));
      if (!purchase.allowed()) return null;
      final success = await offer.confirmation();
      if (!mounted || !purchase.allowed()) return null;
      if (offer.hash != _transaction) setState(() => _transaction = offer.hash);
      if (success == null) continue;
      if (!success) {
        setState(() {
          _reset();
          _error = StardustSpendError.of('failed').message;
        });
        return null;
      }
      widget.checkout.profile.askSouls();
      return offer.hash;
    }
    return null;
  }

  Future<void> _pay({required bool bind, bool checkOnly = false}) async {
    final result = _result;
    if (_busy || !_native || !_allowed || result == null || _submitted != checkOnly ||
        checkOnly && (bind || !_stardust || _offer?.submitted != true) ||
        (bind ? !_hasToken || _linked : _hasToken || result.status != 'held')) {
      return;
    }
    final purchase = widget.checkout.current(() => mounted && identical(_result, result) && _allowed, ledger: widget.ledger);
    if (purchase == null || purchase.buyer != _payer?.address || widget.queueOwner != null && widget.queueOwner!.buyer != purchase.buyer) {
      setState(() {
        if (!bind && !_lockedPayer) _payer = null;
        _error = 'Connect to Uplink and choose a wallet on Monad Mainnet.'.t;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _progress = checkOnly ? 'Waiting for confirmation…'.t : _stardust && !bind ? 'Checking Stardust…'.t : 'Checking balance and network fee…'.t;
    });
    try {
      final String? confirmed;
      if (!bind && _stardust) {
        confirmed = checkOnly ? await _pollStardust(_offer!, purchase, tries: 1) : await _payStardust(purchase, result);
      } else {
        confirmed = await _payMon(purchase, result, bind);
      }
      if (!mounted || !purchase.allowed() || confirmed == null) return;
      _expiry?.cancel();
      if (!bind) widget.onMint?.call(result.name, true);
      if (AppState.maybeOf(context) case final app?) {
        UsernameBook(app, purchase.identity.id, purchase.buyer).remember(result.name);
      }
      setState(() {
        _registered = result.name;
        _submitted = false;
        _linked = _mineLinked = bind;
        _report = bind ? 'Linked to your account.'.t : 'Your wallet owns this username.'.t;
      });
      if (bind) unawaited(_rememberLinked(result.name, purchase));
    } on DifferentStardustAllowance {
      if (mounted) setState(() => _error = 'This wallet already approved a different SDUST amount. Use or revoke that approval before setting a new one.'.t);
    } on StardustSpendError catch (error) {
      if (mounted) {
        setState(() => _error = _submitted ? 'Check this transaction in your wallet before trying again.'.t : error.message);
      }
    } on InsufficientUsernameFunds catch (short) {
      if (mounted) {
        setState(() {
          if (_stardust && bind) {
            _error = 'The network fee exceeds the linking credit. Try again later.'.t;
          } else {
            _funds = short;
            _extraStep ??= bind ? UsernameStage.link : UsernameStage.mint;
          }
        });
      }
    } on WalletError catch (error) {
      if (mounted) {
        setState(() {
          if (!bind && error.unsure) widget.onMint?.call(result.name, false);
          _submitted = error.unsure;
          _error = error.unsure ? 'Check your wallet before trying again. The payment may have been sent.'.t : error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _submitted
              ? 'Check this transaction in your wallet before trying again.'.t
              : 'Couldn’t verify this reservation. Check again.'.t,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
          if (identical(result, _result) && !_hasToken && !_submitted && (result.expires ?? 0) <= AppCore.clock().millisecondsSinceEpoch) {
            _reset();
            _error = 'The hold expired. Check availability again.'.t;
          }
        });
      }
    }
  }

  Future<String?> _payMon(UsernamePurchase purchase, core.CollectibleStatus result, bool bind) async {
    final balance = await UsernameChain.mainnetBalance(purchase.buyer, chain: purchase.chain);
    if (InsufficientUsernameFunds.check(balance, binding: bind) case final short?) throw short;
    if (!mounted || !purchase.allowed()) return null;
    // The issuer binds this hold to its buyer. Do not offer another
    // payer once an authorization might have been issued.
    if (!bind) setState(() => _lockedPayer = true);
    return purchase.transact(
      name: result.name,
      expires: bind ? null : result.expires,
      approve: (review, fee) async {
        if (!mounted || !_allowed) return false;
        if (_stardust && bind && fee > BigInt.parse(_offer!.pin.linkGasCredit)) {
          throw WalletError('The network fee exceeds the linking credit. Try again later.'.t);
        }
        final accepted = await approveUsernamePayment(
          context,
          (
            name: review.name,
            wallet: review.wallet,
            contract: review.contract,
            token: 'MON',
            amount: bind ? '0' : '1',
            network: 'Monad Mainnet',
            units: BigInt.parse(review.value),
            gas: fee,
            allowance: false,
            expires: review.deadline! * 1000,
          ),
          binding: bind,
          mainnet: true,
          accountBound: review.identity != null,
          external: purchase.external,
        );
        if (!accepted || !mounted || !purchase.allowed()) return false;
        setState(() => _progress = purchase.external ? 'Confirm in your connected wallet.'.t : 'Confirming payment…'.t);
        return true;
      },
      submitted: (hash) {
        if (mounted && purchase.allowed() && !bind) {
          widget.onMint?.call(result.name, false);
          if (AppState.maybeOf(context) case final app?) {
            UsernameBook(app, purchase.identity.id, purchase.buyer).remember(result.name, confirmed: false);
          }
        }
        if (mounted) {
          setState(() {
            _progress = null;
            _transaction = hash;
            _submitted = true;
            _report = 'Waiting for confirmation…'.t;
          });
        }
      },
    );
  }

  Future<void> _local(LocalNameCheckout local, String text, String op) async {
    setState(() {
      _busy = true;
      _error = null;
      _expiry?.cancel();
    });
    try {
      if (op == 'mint') {
        if (_result?.status != 'held') return;
        final hash = await local.mint(text, _symbol, (payment) async {
          if (!mounted || !_allowed || _result?.name != payment.name) return false;
          final accepted = await approveUsernamePayment(context, payment);
          return accepted && mounted && _allowed && _result?.name == payment.name;
        });
        if (hash != null) _minted[_result!.name] = hash;
      }
      final result = await local.ask(text, op == 'mint' ? 'lookup' : op);
      if (result.status == 'minted' && !_minted.containsKey(result.name)) {
        final receipt = await local.receiptFor(result.name);
        if (receipt != null) _minted[result.name] = receipt;
      }
      if (!mounted) return;
      setState(() {
        _result = result;
        if (result.expires case final expires?) {
          _expiry = Timer(Duration(milliseconds: expires - AppCore.clock().millisecondsSinceEpoch), () {
            if (mounted) _ask('lookup');
          });
        }
      });
    } catch (error) {
      debugPrint('Local username checkout failed: $error');
      if (mounted) {
        setState(() {
          _reset();
          _error = 'Check the local chain and try again.'.t;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _select(String name) {
    _field.text = name;
    setState(_reset);
    _ask('lookup');
  }

  String get _message {
    final result = _result;
    if (_error != null) return _error!;
    if (_progress != null) return _progress!;
    if (_report != null) return _report!;
    if (result == null) return 'Use 3–20 letters, numbers, dots or underscores.'.t;
    final name = result.name;
    return switch (result.status) {
      'minted' => '@{name} is in your local test wallet.'.tf({'name': name}),
      'available' =>
        widget.local != null
            ? '@{name} is available.'.tf({'name': name})
            : '@{name} is available as a secondary username. Your current name will still work.'.tf({'name': name}),
      'owned' => 'You already use @{name}. Reserving it keeps your current username.'.tf({'name': name}),
      'taken' => 'Someone already uses @{name}.'.tf({'name': name}),
      'busy' => 'Someone else has a temporary hold on this name.'.t,
      'held' => 'Reserved for you until {time}. No payment was taken.'.tf({'time': _time(result.expires!)}),
      'expired' => 'The hold expired. Check availability again.'.t,
      'protected' || 'unavailable' => 'This username can’t be reserved.'.t,
      'conflict' => 'You already have a hold on another name. Cancel it or wait for it to expire.'.t,
      'priority' => 'Reconnect to Uplink and check again. Wallet-only registration opens March 29, 2027.'.t,
      'limit' => 'Too many requests. Try again later.'.t,
      'invalid' => 'Start with a letter or number. Use 3–20 characters and no consecutive dots.'.t,
      'disabled' => 'Reservations aren’t available on this relay yet.'.t,
      _ => 'Couldn’t reach the username directory. Try again.'.t,
    };
  }

  String _time(int ms) {
    final local = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}:${local.second.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final reserve = !_hasToken && !_submitted && _result?.canReserve == true;
    final held = !_hasToken && !_submitted && _result?.status == 'held';
    final stage = !_native
        ? UsernameStage.name
        : _hasToken && _mineLinked
        ? UsernameStage.display
        : _hasToken && !_linked
        ? UsernameStage.link
        : _submitted || held && _payer != null
        ? UsernameStage.mint
        : held
        ? UsernameStage.wallet
        : UsernameStage.name;
    final search = stage == UsernameStage.name;
    final name = _result?.name;
    final payer = _payer;
    final showNames = _native && widget.queueOwner == null && widget.ledger == null && search && !held;
    final available = reserve && !_busy && _error == null;
    final unavailable = !_busy && (_error != null || _hasToken ||
        const {'invalid', 'taken', 'protected', 'busy', 'unavailable', 'conflict', 'expired'}.contains(_result?.status));
    return GhostPage(
      title: 'Premium username'.t,
      titleLeading: AppIcon(Lucide.atSign, size: 23, color: t.usernameAccent, wash: false),
      back: widget.local == null,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            key: ValueKey(stage),
            padding: const EdgeInsets.all(20),
            children: [
              if (_native)
                UsernameProgress(
                  stage: stage,
                  funding: !search && _funds != null,
                  extraStep: search ? null : _extraStep,
                  name: search ? null : name,
                  expires: held ? _result?.expires : null,
                  cancel: held && !_busy ? () => _ask('cancel') : null,
                ),
              if (search) ...[
                if (widget.local != null) ...[
                  Text('Local preview'.t, style: pageText(t, 18, weight: 'semibold')),
                  const SizedBox(height: 6),
                  Text(
                    'Test funds only. These names stay on this Mac until the local chain stops.'.t,
                    style: pageText(t, 14, color: t.color('app-ink-2'), height: 1.45),
                  ),
                  Wrap(
                    spacing: 12,
                    children: [
                      for (final name in widget.local!.examples) RowAction(onPress: () => _select(name), disabled: _busy, child: Text('@$name')),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                UsernameField(
                  key: const ValueKey('reserve-name-field'),
                  controller: _field,
                  label: 'Register premium username'.t,
                  placeholder: 'maya.chen'.t,
                  action: TextInputAction.search,
                  available: available,
                  invalid: unavailable,
                  readOnly: _busy || widget.queueOwner != null,
                  onChanged: (_) => setState(_reset),
                  onSubmitted: (_) => _ask('lookup'),
                ),
                if (widget.local != null &&
                    widget.local!.examples.any((example) => example.toLowerCase() == core.collectibleName(_field.text)?.name) &&
                    core.collectibleName(_field.text)?.protected == true) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Protected on Uplink. Available only in this local preview.'.t,
                    style: pageText(t, 14, color: t.color('app-ink-2'), height: 1.45),
                  ),
                ],
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: AnimatedSize(
                    duration: t.reducedMotion || MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    alignment: AlignmentDirectional.topStart,
                    child: Text(
                      _message,
                      style: pageText(t, 13, height: 1.4, color: available ? t.usernameReady : unavailable ? t.usernameAttention : t.color('app-ink-2')),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (_native) ...[
                  if (_hasToken && _payer == null && name != null && widget.ledger == null && widget.queueOwner == null &&
                      _wallet?.usingOwn == true && StardustHere.spends && widget.checkout.sponsored) ...[
                    PaneSection(children: [
                      SettingRow(
                        key: const ValueKey('username-buy-stardust'),
                        label: 'Check Stardust listing'.t,
                        icon: const AppIcon(Lucide.tag, size: 20),
                        disabled: _busy,
                        onPress: () async {
                          await showStardustMarket(context, name: name, selling: false);
                          if (mounted && core.collectibleName(_field.text)?.name == name && _allowed) await _ask('lookup');
                        },
                      ),
                    ]),
                    const SizedBox(height: 16),
                  ],
                  LayoutBuilder(builder: (context, constraints) {
                    final sponsored = widget.checkout.sponsored && widget.ledger == null && widget.queueOwner == null;
                    final price = Text(
                      sponsored
                          ? '1 MON or 5,000 SDUST on Monad Mainnet. Checking and reserving are free.'.t
                          : '1 MON plus gas on Monad Mainnet. Checking and reserving are free.'.t,
                      style: pageText(t, 13, color: t.color('app-ink-2'), height: 1.4),
                    );
                    final action = UsernameButton(
                      key: const ValueKey('reserve-action'),
                      label: _busy ? 'Please wait…'.t : reserve ? 'Reserve for 10 minutes'.t : 'Check availability'.t,
                      icon: reserve ? Lucide.clock : Lucide.arrowRight,
                      onPressed: _busy || _field.text.trim().isEmpty ? null : () {
                        FocusScope.of(context).unfocus();
                        _ask(reserve ? 'reserve' : 'lookup');
                      },
                    );
                    if (!sponsored && constraints.maxWidth >= 315 && MediaQuery.textScalerOf(context).scale(14) <= 16) {
                      return Row(children: [
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('1 MON plus gas'.t, style: pageText(t, 13, weight: 'semibold')),
                          const SizedBox(height: 2),
                          Text('Monad Mainnet'.t, style: pageText(t, 12, color: t.color('app-ink-2'))),
                        ])),
                        const SizedBox(width: 8),
                        ConstrainedBox(constraints: BoxConstraints(maxWidth: constraints.maxWidth * .62), child: action),
                      ]);
                    }
                    if (constraints.maxWidth < 420 || MediaQuery.textScalerOf(context).scale(14) > 16) {
                      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [price, const SizedBox(height: 14), action]);
                    }
                    return Row(children: [
                      Expanded(child: price), const SizedBox(width: 16),
                      ConstrainedBox(constraints: BoxConstraints(maxWidth: constraints.maxWidth * .5), child: action),
                    ]);
                  }),
                  if (showNames) ...[
                    const SizedBox(height: 20),
                    ListenableBuilder(listenable: widget.checkout.profile, builder: (context, _) {
                      final me = widget.checkout.profile;
                      if (me.linkedNames.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: RegisteredUsernames(
                          inline: true,
                          original: originalShownUsername(me),
                          selected: me.displayAs,
                          names: me.linkedNames,
                          save: (name) => me.displayUsername(name: name, select: true),
                        ),
                      );
                    }),
                    PaneSection(children: [
                      SettingRow(
                        key: const ValueKey('profile-batch-usernames'),
                        icon: AppIcon(Lucide.listChecks, size: 20, color: t.usernameAccent, wash: false),
                        label: 'Register multiple usernames',
                        disabled: _busy,
                        onPress: () => push<void>(context, (_) => const WalletUsernames(bulk: true)),
                      ),
                    ]),
                  ],
                ] else
                  UsernameButton(
                    key: const ValueKey('reserve-action'),
                    label: _busy ? 'Please wait…'.t : held ? 'Cancel reservation'.t : reserve ? 'Reserve for 10 minutes'.t : 'Check availability'.t,
                    icon: held ? Lucide.x : reserve ? Lucide.clock : Lucide.arrowRight,
                    onPressed: _busy || _field.text.trim().isEmpty ? null : () => _ask(held ? 'cancel' : reserve ? 'reserve' : 'lookup'),
                  ),
              ],
              if (held && widget.local != null) ...[
                const SizedBox(height: 20),
                PaneSection(
                  children: [
                    SettingRow(
                      key: const ValueKey('mint-action'),
                      label: 'Mint username',
                      value: Text('${core.collectibleMintPrice(_symbol)!.display} $_symbol'),
                      hint: Text('@${_result!.name}'),
                      disabled: _busy,
                      onPress: () => _ask('mint'),
                    ),
                  ],
                ),
              ],
              if (stage == UsernameStage.wallet) ...[
                if (widget.ledger case final device?) ...[
                  PaneSection(
                    children: [SettingRow(label: 'Ledger', icon: const AppIcon(Lucide.usb, size: 20), value: Text('Monad Mainnet'.t))],
                  ),
                  const SizedBox(height: 12),
                  MainnetFunds(address: device.address),
                ] else
                  UsernamePayer(
                    wallet: _wallet!,
                    binding: false,
                    stardust: _stardust,
                    selectStardust: _offer == null ? null : (use) => setState(() {
                      _stardust = use;
                      _error = null;
                    }),
                    useWallet: _walletSelected,
                    allowed: () => mounted && !_busy && _allowed && (_result?.expires ?? 0) > AppCore.clock().millisecondsSinceEpoch,
                  ),
                const SizedBox(height: 16),
                if (_error != null) ...[
                  Semantics(liveRegion: true, child: Text(_error!, style: pageText(t, 14, height: 1.45))),
                  const SizedBox(height: 12),
                ],
                UsernameButton(
                  key: const ValueKey('username-review-step'),
                  label: _busy || _checkingSponsor ? 'Checking…'.t : 'Continue to payment'.t,
                  icon: Lucide.arrowRight,
                  onPressed: _busy || _checkingSponsor ? null : _choosePayer,
                ),
                const SizedBox(height: 12),
                if (widget.ledger == null)
                  RowAction(onPress: () => setState(() => _showQr = !_showQr), child: Text(_showQr ? 'Hide QR code'.t : 'Continue on your phone'.t)),
              ],
              if (_submitted) ...[
                Semantics(liveRegion: true, child: Text(_message, style: pageText(t, 15, height: 1.45))),
                const SizedBox(height: 16),
                if (!_busy) UsernameButton(
                  label: 'Check status'.t,
                  icon: Lucide.search,
                  onPressed: () => _stardust && !_hasToken ? _pay(bind: false, checkOnly: true) : _ask('lookup'),
                ),
              ] else if (!search && _funds != null && payer != null)
                UsernameFunding(
                  address: payer.address,
                  binding: _hasToken,
                  funds: _funds!,
                  error: _error,
                  change: _busy || _hasToken || _lockedPayer || widget.ledger != null ? null : _changeWallet,
                  refresh: _busy ? null : _choosePayer,
                )
              else if ((stage == UsernameStage.mint || stage == UsernameStage.link) && payer != null)
                UsernameOrder(
                  address: payer.address,
                  wallet: payer.label,
                  binding: _hasToken,
                  feedback: _error ?? _progress,
                  linkGasCredit: _credit,
                  change: _busy || _hasToken || _lockedPayer || widget.ledger != null ? null : _changeWallet,
                  review: _busy ? null : () => _pay(bind: _hasToken),
                ),
              if (stage == UsernameStage.display) ...[
                Text(
                  'Your original username will still work. Change your display name anytime in Profile.'.t,
                  style: pageText(t, 15, height: 1.45, color: t.color('app-ink-2')),
                ),
                const SizedBox(height: 16),
                Semantics(liveRegion: true, child: Text(_message, style: pageText(t, 14, height: 1.45))),
                const SizedBox(height: 16),
                if (widget.checkout.profile.displayAs != name)
                  UsernameButton(
                    key: const ValueKey('display-linked-name'),
                    label: 'Display as @{name}'.tf({'name': name!}),
                    icon: Lucide.eye,
                    onPressed: _busy ? null : () => _display(name),
                  ),
                const SizedBox(height: 12),
                UsernameButton(
                  quiet: widget.checkout.profile.displayAs != name,
                  label: widget.checkout.profile.displayAs == name ? 'Done'.t : 'Keep current username'.t,
                  icon: Lucide.check,
                  onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
                ),
              ],
              if (_transaction case final hash?) ...[
                const SizedBox(height: 12),
                Text(hash, textDirection: TextDirection.ltr, style: pageText(t, 12, mono: true)),
              ],
              if (held && (!_native || stage == UsernameStage.wallet && _showQr)) ...[
                const SizedBox(height: 18),
                UsernameApprovalQr(
                  includeWallet: !_native,
                  name: _result!.name,
                  expires: _result!.expires!,
                  local: widget.local != null,
                  stillAllowed: () => _allowed,
                ),
              ],
              if (_minted.isNotEmpty) ...[
                const SizedBox(height: 20),
                PaneSection(
                  title: 'Local test wallet',
                  children: [
                    for (final item in _minted.entries)
                      SettingRow(label: '@${item.key}', hint: Text('${item.value.substring(0, 10)}…${item.value.substring(58)}')),
                  ],
                ),
              ],
              if (search && widget.local == null && widget.stillAllowed == null && Account.instance.address != null && !held) ...[
                const SizedBox(height: 20),
                freeUsernameSection(context, initial: _field.text, disabled: _busy),
              ],
              if (widget.local == null && !_native && (held || reserve)) ...[
                const SizedBox(height: 14),
                Text(
                  'Open your profile in Uplink to review payment before the hold expires.'.t,
                  style: pageText(t, 13, color: t.color('app-ink-2'), height: 1.45),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
