import 'dart:async';

import 'package:flutter/services.dart' show TextCapitalization, TextInputAction;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../account/account.dart';
import '../../store_build.dart';
import '../../wallet/username_chain.dart';
import '../../wallet/username_purchase.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../common/common.dart';
import 'profile.dart' show ProfileModal;
import 'username_payment.dart';
import 'premium_mark.dart';
import 'free_username.dart';
import 'username_approval_qr.dart';

SettingRow collectibleNamesRow(BuildContext context) {
  final me = Me.instance;
  final current = core.directoryName(me.freeUsername ?? me.username ?? '');
  final suggested = current == null || current.protected ? '' : current.base;
  return SettingRow(
    key: const ValueKey('collectible-names'),
    icon: const PremiumMark(size: 22),
    label: 'Register premium username',
    hint: current?.suffix == null || suggested.isEmpty ? null : Text('Get @{name} without the number'.tf({'name': suggested})),
    onPress: () {
      final navigator = ProfileModal.pagesOf(context) ?? Navigator.of(context);
      pushOn<void>(navigator, context, (_) => CollectibleNamesPage(initialName: suggested));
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

/// A portal or plugin can prefill this field. Only a person pressing the row
/// can send the name, and the plugin gets no result or account data back.
class CollectibleNamesPage extends StatefulWidget {
  const CollectibleNamesPage({super.key, this.initialName = '', this.stillAllowed, this.local});
  final LocalNameCheckout? local;
  final String initialName;
  final bool Function()? stillAllowed;

  @override
  State<CollectibleNamesPage> createState() => _CollectibleNamesPageState();
}

class _CollectibleNamesPageState extends State<CollectibleNamesPage> {
  late final _field = TextEditingController(text: widget.initialName);
  core.CollectibleStatus? _result;
  String? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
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

  String _symbol = 'MON';
  final _minted = <String, String>{};
  Timer? _expiry;
  String? _registered, _transaction, _report;
  bool _linked = false, _mineLinked = false, _submitted = false;
  bool get _native => widget.local == null && !StoreBuild.on && widget.stillAllowed == null;
  bool get _hasToken => _registered != null && _registered == _result?.name;


  @override
  void dispose() {
    _expiry?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _reset() {
    _expiry?.cancel();
    _result = null;
    _registered = _transaction = _report = null;
    _linked = _mineLinked = _submitted = false;
    _error = null;
  }

  bool get _allowed => widget.stillAllowed?.call() ?? true;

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
      if (frame != null) reply = await Me.instance.moneyDirectory(frame, 'collectible');
    } catch (_) {
      // The core maps incomplete replies and directory failures to 'down'.
    }
    if (!mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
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
    // A buyer can return later to finish linking a purchased or gifted alias.
    final seen = _result;
    if (_native && op == 'lookup' && seen != null &&
        const {'taken', 'held', 'owned', 'available', 'priority', 'busy'}.contains(seen.status)) {
      final purchase = UsernamePurchase.current(() => mounted && identical(_result, seen) && _allowed);
      if (purchase == null) return;
      try {
        final owned = await purchase.ownership(seen.name);
        if (!mounted || !identical(_result, seen) || _busy || owned.owner == null) return;
        setState(() {
          _expiry?.cancel();
          _registered = seen.name;
          if (owned.owner!.toLowerCase() == purchase.buyer) {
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
      if (await Me.instance.displayUsername(name: name)) return;
    }
  }

  Future<void> _display(String name) async {
    if (_busy || !_mineLinked || !_native || _registered != name) return;
    setState(() => _busy = true);
    final saved = await Me.instance.displayUsername(name: name, select: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = saved ? null : 'Couldn’t verify this username. Try again.'.t;
      if (saved) _report = 'Now showing @{name}.'.tf({'name': name});
    });
  }

  Future<void> _pay({required bool bind}) async {
    final result = _result;
    if (_busy || !_native || !_allowed || result == null || _submitted ||
        (bind ? !_hasToken || _linked : _hasToken || result.status != 'held')) {
      return;
    }
    final purchase = UsernamePurchase.current(() => mounted && identical(_result, result) && _allowed);
    if (purchase == null) {
      setState(() => _error = 'Select your Uplink wallet to continue.'.t);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final confirmed = await purchase.transact(
        name: result.name,
        expires: bind ? null : result.expires,
        approve: (review, fee) async {
          if (!mounted || !_allowed) return false;
          return approveUsernamePayment(context, (
            name: review.name, wallet: review.wallet, contract: review.contract, token: 'MON',
            amount: bind ? '0' : '1', network: 'Monad', units: BigInt.parse(review.value),
            gas: fee, allowance: false, expires: review.deadline! * 1000,
          ), binding: bind, mainnet: true, accountBound: review.identity != null);
        },
        submitted: (hash) {
          if (mounted) {
            setState(() {
            _transaction = hash;
            _submitted = true;
            _report = 'Waiting for confirmation…'.t;
          });
          }
        },
      );
      if (!mounted || !purchase.allowed() || confirmed == null) return;
      _expiry?.cancel();
      setState(() {
        _registered = result.name;
        _submitted = false;
        _linked = _mineLinked = bind;
        _report = bind ? 'Linked to your account.'.t : 'Your wallet owns this username.'.t;
      });
      if (bind) unawaited(_rememberLinked(result.name, purchase));
    } on InsufficientUsernameFunds {
      if (mounted) setState(() => _error = 'Your Uplink wallet needs more MON to cover the payment and network fee.'.t);
    } catch (_) {
      if (mounted) {
        setState(() => _error = _submitted
        ? 'Check this transaction in your wallet before trying again.'.t
        : 'Couldn’t verify this reservation. Check again.'.t);
      }
    } finally {
      if (mounted) {
        setState(() {
        _busy = false;
        if (!_hasToken && !_submitted && (result.expires ?? 0) <= DateTime.now().millisecondsSinceEpoch) {
          _reset();
          _error = 'The hold expired. Check availability again.'.t;
        }
      });
      }
    }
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
          _expiry = Timer(Duration(milliseconds: expires - DateTime.now().millisecondsSinceEpoch), () {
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
    if (_report != null) return _report!;
    if (result == null) return 'Use 3–20 letters, numbers, dots or underscores.'.t;
    final name = result.name;
    return switch (result.status) {
      'minted' => '@{name} is in your local test wallet.'.tf({'name': name}),
      'available' => widget.local != null ? '@{name} is available.'.tf({'name': name})
          : '@{name} is available as a secondary username. Your current name will still work.'.tf({'name': name}),
      'owned' => 'You already use @{name}. Reserving it keeps your current username.'.tf({'name': name}),
      'taken' => 'Someone already uses @{name}.'.tf({'name': name}),
      'busy' => 'Someone else has a temporary hold on this name.'.t,
      'held' => 'Reserved for you until {time}. No payment was taken.'.tf({'time': _time(result.expires!)}),
      'expired' => 'The hold expired. Check availability again.'.t,
      'protected' || 'unavailable' => 'This username can’t be reserved.'.t,
      'conflict' => 'You already have a hold on another name. Cancel it or wait for it to expire.'.t,
      'priority' => 'Sign in to Uplink to check whether you can reserve this name.'.t,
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
    return GhostPage(
      title: 'Premium username'.t,
      titleLeading: const PremiumMark(size: 24),
      back: widget.local == null,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(padding: const EdgeInsets.all(20), children: [
            if (widget.local != null) ...[
              Text('Local preview'.t, style: pageText(t, 18, weight: 'semibold')),
              const SizedBox(height: 6),
              Text('Test funds only. These names stay on this Mac until the local chain stops.'.t,
                style: pageText(t, 14, color: t.color('app-ink-2'), height: 1.45)),
              Wrap(spacing: 12, children: [
                for (final name in widget.local!.examples)
                  RowAction(onPress: () => _select(name), disabled: _busy, child: Text('@$name')),
              ]),
              const SizedBox(height: 12),
            ],
            GlacierInput(
              key: const ValueKey('reserve-name-field'),
              controller: _field,
              ariaLabel: 'Username'.t,
              placeholder: 'maya.chen',
              autoCorrect: false,
              spellCheck: false,
              autoCapitalize: TextCapitalization.none,
              enterKeyHint: TextInputAction.search,
              readOnly: _busy,
              onChange: (_) => setState(_reset),
              onSubmitted: (_) => _ask('lookup'),
            ),
            if (widget.local != null && widget.local!.examples.any((example) => example.toLowerCase() == core.collectibleName(_field.text)?.name) && core.collectibleName(_field.text)?.protected == true) ...[
              const SizedBox(height: 12),
              Text('Protected on Uplink. Available only in this local preview.'.t,
                style: pageText(t, 14, color: t.color('app-ink-2'), height: 1.45)),
            ],
            const SizedBox(height: 12),
            Semantics(liveRegion: true, child: Text(_message, style: pageText(t, 14, height: 1.45, color: t.color('app-ink-2')))),
            const SizedBox(height: 16),
            PaneSection(children: [
              SettingRow(
                key: const ValueKey('reserve-action'),
                label: _busy ? 'Please wait…'.t : held ? 'Cancel reservation'.t : reserve ? 'Reserve for 10 minutes'.t : 'Check availability'.t,
                disabled: _busy || _field.text.trim().isEmpty,
                onPress: () => _ask(held ? 'cancel' : reserve ? 'reserve' : 'lookup'),
              ),
            ]),
            if (held && widget.local != null) ...[
              const SizedBox(height: 20),
              GlacierSegmentedControl(
                fullWidth: true, value: _symbol, ariaLabel: 'Payment currency'.t,
                disabled: _busy, onValueChange: (value) => setState(() => _symbol = value),
                options: const [
                  GlacierSegmentedOption(value: 'MON', label: Text('MON')),
                  GlacierSegmentedOption(value: 'USDC', label: Text('USDC')),
                ],
              ),
              const SizedBox(height: 12),
              PaneSection(children: [
                SettingRow(
                  key: const ValueKey('mint-action'),
                  label: 'Mint username',
                  value: Text('${core.collectibleMintPrice(_symbol)!.display} $_symbol'),
                  hint: Text('@${_result!.name}'),
                  disabled: _busy,
                  onPress: () => _ask('mint'),
                ),
              ]),
            ],
            if (_native && !_submitted && (held || (_hasToken && !_linked))) ...[
              const SizedBox(height: 16),
              PaneSection(
                footer: Text(_hasToken
                  ? 'Link this username to your Uplink account. You only pay the network fee.'.t
                  : 'Review the exact fee before signing. This hold stays with your wallet until it expires.'.t),
                children: [
                  SettingRow(
                    key: const ValueKey('mainnet-username-action'),
                    label: _hasToken ? 'Link username' : 'Review payment',
                    value: _hasToken ? null : const Text('1 MON'),
                    disabled: _busy,
                    onPress: () => _pay(bind: _hasToken),
                  ),
                ],
              ),
            ],
            if (_native && _mineLinked && _hasToken) ...[
              const SizedBox(height: 16),
              PaneSection(children: [
                SettingRow(
                  key: const ValueKey('display-linked-name'),
                  label: 'Display as',
                  value: Text('@$_registered'),
                  disabled: _busy || Me.instance.displayAs == _registered,
                  onPress: () => _display(_registered!),
                ),
              ]),
            ],
            if (_transaction case final hash?) ...[
              const SizedBox(height: 12),
              Text(hash, textDirection: TextDirection.ltr, style: pageText(t, 12, mono: true)),
            ],
            if (held && _symbol == 'MON') ...[
              const SizedBox(height: 18),
              UsernameApprovalQr(name: _result!.name, expires: _result!.expires!, local: widget.local != null, stillAllowed: () => _allowed),
            ],
            if (_minted.isNotEmpty) ...[
              const SizedBox(height: 20),
              PaneSection(title: 'Local test wallet', children: [
                for (final item in _minted.entries)
                  SettingRow(label: '@${item.key}', hint: Text('${item.value.substring(0, 10)}…${item.value.substring(58)}')),
              ]),
            ],
            if (widget.local == null && widget.stillAllowed == null && Account.instance.address != null && !held) ...[
              const SizedBox(height: 20),
              freeUsernameSection(context, initial: _field.text, disabled: _busy),
            ],
            if (widget.local == null && !_native && (held || reserve)) ...[
              const SizedBox(height: 14),
              Text('Open your profile in Uplink to review payment before the hold expires.'.t,
                style: pageText(t, 13, color: t.color('app-ink-2'), height: 1.45)),
            ],
          ]),
        ),
      ),
    );
  }
}
