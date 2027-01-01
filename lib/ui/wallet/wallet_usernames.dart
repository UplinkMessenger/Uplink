import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import 'package:uplink_plugin_sdk/username_marketplace.dart' show UsernameRegistrationState;

import '../../app_state.dart';
import '../../plugins/username_registrations.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../kit/settings_type.dart' show bigText;
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../../wallet/chains.dart';
import '../../wallet/ledger_wallet.dart';
import '../../stardust/stardust_here.dart';
import '../../wallet/username_book.dart';
import '../../wallet/username_chain.dart';
import '../../wallet/username_purchase.dart';
import '../../wallet/wallet.dart';
import '../common/common.dart';
import '../common/username_spotlight.dart';
import '../people/collectible_names.dart';
import '../people/premium_mark.dart';
import 'username_registration.dart';
import 'wallet_username_market.dart';

/// Entries are scoped to the wallet that opened the page, including a hardware
/// account. A payer switch closes access to any checkout already in progress.
class WalletUsernames extends StatefulWidget {
  const WalletUsernames({
    super.key,
    this.ledger,
    this.source,
    this.bulk = false,
    this.registration,
    this.pane = false,
    this.market,
  }) : assert(registration == null || bulk);

  /// Keep a native host’s listings presenter together with its sponsor configuration.
  final ({SponsoredPin pin, Future<void> Function(BuildContext, {required String name, required bool selling}) open})? market;
  final UsernameRegistrationReview? registration;
  final LedgerSession? ledger;
  final UsernamePurchase? source;
  final bool bulk;
  final bool pane;
  @override
  State<WalletUsernames> createState() => _WalletUsernamesState();
}

class _WalletUsernamesState extends State<WalletUsernames> {
  late final UsernamePurchase? _source = widget.source ?? UsernamePurchase.current(() => mounted && _valid, ledger: widget.ledger);
  bool get _valid => widget.registration?.active ?? true;
  late final _requested = widget.registration?.plan.names.toSet();
  Set<String> get _queueNames => _requested ?? _book!.queue;
  void _save() {
    if (_requested == null) _book!.save();
  }

  final _pending = <String>{};
  final _input = TextEditingController();
  final _lookup = TextEditingController();
  final _states = <String, core.CollectibleStatus>{};
  final _owned = <String, core.CollectibleView>{};
  UsernameBook? _book;
  String? _feedback;
  int? _count;
  bool _busy = false;
  late bool _bulk = widget.bulk;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _source == null) return;
      _reload();
      if (!_bulk) unawaited(_refresh());
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _lookup.dispose();
    super.dispose();
  }

  void _reload() {
    final source = _source!;
    setState(() {
      _book = UsernameBook(AppState.of(context), source.identity.id, source.buyer);
      _states.removeWhere((name, _) => !_queueNames.contains(name));
    });
  }

  Future<void> _refresh() async {
    final purchase = _source;
    final book = _book;
    if (_busy || book == null || purchase == null || !purchase.allowed()) return;
    setState(() {
      _busy = true;
      _feedback = null;
      _count = null;
      _owned.clear();
    });
    try {
      await Me.instance.displayUsername();
      if (!mounted || !purchase.allowed()) return;
      final me = Me.instance;
      final names = book.candidates([...me.linkedNames, ?me.displayAs, ?me.username]);
      // Keep the verified list usable even if a node cannot return the count.
      try {
        _count = await purchase.chain.usernameCount(purchase.buyer);
      } catch (_) {}
      for (var i = 0; i < names.length && mounted && purchase.allowed(); i += 6) {
        final views = await purchase.chain.portfolio(names.skip(i).take(6).toList());
        if (!mounted || !purchase.allowed()) return;
        for (final view in views) {
          if (view.owner?.toLowerCase() == purchase.buyer) {
            if (book.pending[view.name] case final hash?) {
              try {
                if (await purchase.chain.revertedGift(hash, purchase.buyer) && purchase.allowed()) {
                  book.pending.remove(view.name);
                  book.save();
                }
              } catch (_) {
                // Unknown outcome. Leave the name locked against repeat sends.
              }
              if (!mounted || !purchase.allowed()) return;
            }
            _owned[view.name] = view;
            // A link may have finalized just after the registration page closed.
            if (view.identity == purchase.identity.id && !me.linkedNames.contains(view.name) && me.linkedNames.length < 32) {
              await me.displayUsername(name: view.name);
              if (!mounted || !purchase.allowed()) return;
            }
          } else if (view.owner != null) {
            book.transferred(view.name);
          }
        }
        setState(() {});
      }
    } catch (_) {
      _feedback = 'Some names could not be verified. Refresh to try again.'.t;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check() async {
    final book = _book!;
    final purchase = _source!;
    if (_busy || !purchase.allowed()) return;
    if (!_valid) return;
    final batch = core.collectibleBatch([..._queueNames, _input.text].join('\n'));
    if (batch == null || batch.names.isEmpty && batch.rejected.isEmpty) {
      setState(() => _feedback = 'Enter up to 32 usernames.'.t);
      return;
    }
    if (batch.rejected.isNotEmpty) {
      setState(() => _feedback = 'Remove invalid or protected names before continuing.'.t);
      _input.text = batch.rejected.join(', ');
    } else {
      _input.clear();
      _feedback = batch.duplicates == 0 ? null : 'Duplicates were removed.'.t;
    }
    _queueNames.addAll(batch.names);
    _save();
    setState(() {
      _states.clear();
      _busy = true;
    });
    try {
      for (final name in _queueNames.toList()) {
        if (!mounted || !_valid || !purchase.allowed()) return;
        if (_pending.contains(name)) continue;
        final status = await book.check(purchase, name);
        if (!mounted || !purchase.allowed()) return;
        if (!_valid) return;
        setState(() => _states[name] = status);
        widget.registration?.update(
          name,
          _ready(name)
              ? UsernameRegistrationState.ready
              : status.status == 'limit' || status.status == 'down'
              ? UsernameRegistrationState.paused
              : UsernameRegistrationState.unavailable,
        );
        if (status.status == 'limit' || status.status == 'down') {
          _feedback = _requested == null ? 'Checks paused. Your list is saved on this device.'.t : 'Check again'.t;
          break;
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String name, {bool search = false}) async {
    if (_busy || !_valid || !_source!.allowed()) return;
    if (_requested != null && (!_queueNames.contains(name) || !_ready(name))) return;
    await push<void>(
      context,
      (_) => CollectibleNamesPage(
        initialName: name,
        ledger: widget.ledger,
        walletSearch: search && name.isNotEmpty,
        queueOwner: name.isEmpty || search ? null : _source,
        onMint: (minted, confirmed) {
          if (minted != name || !_valid) return;
          widget.registration?.update(name, confirmed ? UsernameRegistrationState.registered : UsernameRegistrationState.pending);
          if (confirmed) {
            _requested?.remove(name);
            _pending.remove(name);
          } else {
            _pending.add(name);
          }
        },
      ),
    );
    if (!mounted || !_source.allowed()) return;
    _reload();
    if (!_bulk) {
      await _refresh();
    } else {
      setState(() {
        _states.remove(name);
        _feedback = _pending.contains(name)
            ? 'Waiting for confirmation…'.t
            : _queueNames.contains(name)
            ? 'Check availability to resume this name.'.t
            : 'Registered @{name}.'.tf({'name': name});
      });
    }
  }

  bool get _hasMarket =>
      widget.registration == null &&
      _source?.external == false &&
      StardustHere.spends &&
      UsernameChain.validSponsor(widget.market?.pin ?? UsernameChain.sponsoredPin);

  Future<void> _sale(String name) async {
    if (_busy || !_valid || !_source!.allowed() || !_hasMarket || _book!.pending.containsKey(name)) return;
    await (widget.market?.open ?? showStardustMarket)(context, name: name, selling: name.isNotEmpty);
    if (!mounted || !_source.allowed()) return;
    _reload();
    await _refresh();
  }

  Future<void> _transfer(String name) async {
    if (_busy || !_source!.allowed()) return;
    await push<void>(context, (_) => UsernameTransferPage(name: name, purchase: _source, book: _book!));
    if (!mounted || !_source.allowed()) return;
    _reload();
    await _refresh();
  }

  bool _ready(String name) {
    if (_pending.contains(name)) return false;
    final state = _states[name];
    return state != null && (state.canReserve || state.status == 'held' && (state.expires ?? 0) > DateTime.now().millisecondsSinceEpoch);
  }

  String _status(String name) => switch (_states[name]?.status) {
    'available' => 'Available'.t,
    'owned' => 'Ready to upgrade'.t,
    'held' => _ready(name) ? 'Reserved for you'.t : 'Hold expired'.t,
    'busy' => 'Reserved by someone else'.t,
    'taken' => 'Already registered'.t,
    'protected' || 'priority' => 'Protected'.t,
    null => 'Not checked'.t,
    _ => 'Check again'.t,
  };

  List<Widget> _queue(Tokens t) {
    final ready = _queueNames.where(_ready).toList();
    final quote = core.collectibleBatch(ready.join(' '));
    return [
      if (_requested != null) ...[
        Text('An app requested these usernames. Checking shares the status of each name with that app.'.t, style: pageText(t, 14, height: 1.45)),
        const SizedBox(height: 10),
        Text('Each registration costs 1 MON plus gas.'.t, style: pageText(t, 14, weight: 'semibold')),
      ] else ...[
        Text(
          'Paste up to 32 usernames separated by spaces, commas or new lines. Checks are free. Each registration costs 1 MON plus gas.'.t,
          style: pageText(t, 14, height: 1.45),
        ),
        const SizedBox(height: 14),
        GlacierInput(
          key: const ValueKey('bulk-usernames'),
          controller: _input,
          ariaLabel: 'Usernames'.t,
          placeholder: '@maya, @maya.studio',
          autoCapitalize: TextCapitalization.none,
          autoCorrect: false,
          spellCheck: false,
          readOnly: _busy,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[^\r\n]'), replacementString: ' ')],
          onChange: (_) => setState(() => _feedback = null),
        ),
        RowAction(
          onPress: () async {
            final clip = await Clipboard.getData(Clipboard.kTextPlain);
            if (!mounted || _busy || clip?.text == null) return;
            setState(() => _input.text = clip!.text!.replaceAll(RegExp(r'[\r\n]+'), ' '));
          },
          disabled: _busy,
          child: Text('Paste list'.t, style: pageText(t, 14, weight: 'semibold')),
        ),
      ],
      const SizedBox(height: 10),
      if (ready.isNotEmpty && quote != null) ...[
        Text(
          '{count} ready · {total} MON plus gas'.tf({'count': '${ready.length}', 'total': quote.total.display}),
          key: const ValueKey('bulk-total'),
          style: pageText(t, 18, weight: 'semibold'),
        ),
        const SizedBox(height: 6),
        Text(
          'Review each name separately. Linking is a second transaction. No payment is automatic.'.t,
          style: pageText(t, 13, color: t.color('app-ink-2'), height: 1.45),
        ),
        const SizedBox(height: 14),
      ],
      if (_requested != null && _queueNames.isEmpty)
        UsernameButton(label: 'Done'.t, icon: Lucide.check, onPressed: () => Navigator.of(context).pop())
      else if (ready.isNotEmpty && _input.text.trim().isEmpty && !_busy)
        UsernameButton(
          key: const ValueKey('review-next-name'),
          label: 'Review @{name}'.tf({'name': ready.first}),
          icon: Lucide.arrowRight,
          onPressed: () => _open(ready.first),
        )
      else
        UsernameButton(
          key: const ValueKey('bulk-check'),
          label: _busy ? 'Checking…'.t : 'Check availability'.t,
          icon: Lucide.search,
          onPressed: _busy ? null : _check,
        ),
      if (_queueNames.isNotEmpty) ...[
        const SizedBox(height: 20),
        PaneSection(
          title: 'Registration queue',
          description: _requested == null ? const Tr('Saved on this device. A check does not reserve a name.') : null,
          children: [
            for (final name in _queueNames)
              SettingRow(
                key: ValueKey('queued-$name'),
                label: '@$name',
                icon: AppIcon(_ready(name) ? Lucide.circleCheck : Lucide.atSign, color: _ready(name) ? t.usernameReady : t.usernameAccent, wash: false, size: 18),
                hint: Text(_pending.contains(name) ? 'Waiting for confirmation…'.t : _status(name)),
                onPress: _busy || !_ready(name) ? null : () => _open(name),
                control: IconTap(
                  icon: Lucide.x,
                  label: 'Remove @{name}'.tf({'name': name}),
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _queueNames.remove(name);
                          widget.registration?.update(name, UsernameRegistrationState.skipped);
                          _save();
                          _states.remove(name);
                        }),
                ),
              ),
          ],
        ),
        if (ready.isNotEmpty)
          RowAction(
            disabled: _busy,
            onPress: _check,
            child: Text('Check again'.t, style: pageText(t, 14, weight: 'semibold')),
          ),
      ],
    ];
  }

  void _find() {
    FocusScope.of(context).unfocus();
    _open(_lookup.text.trim(), search: true);
  }

  Widget _ownedName(Tokens t, UsernameBook book, core.CollectibleView view) {
    final linked = view.identity == _source!.identity.id;
    final current = linked && Me.instance.publicUsername == view.name;
    final pending = book.pending.containsKey(view.name);
    return UsernameTile(
      key: ValueKey('registered-${view.name}'),
      label: '@${view.name}',
      linked: linked,
      current: current,
      mark: linked ? PremiumMark(size: 15, color: t.usernameAccent) : null,
      status: !linked ? 'Link to your account'.t : current ? 'Currently displayed'.t : 'Linked to your account'.t,
      onPressed: _busy ? null : () => _open(view.name),
      trailing: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (_hasMarket && !pending)
            IconTap(
              key: ValueKey('username-sell-${view.name}'),
              icon: Lucide.tag,
              label: 'Manage listing'.t,
              onPressed: _busy ? null : () => _sale(view.name),
            ),
          RowAction(
            disabled: _busy || pending,
            onPress: () => _transfer(view.name),
            child: Text(pending ? 'Pending'.t : 'Transfer'.t, style: pageText(t, 13, weight: 'medium')),
          ),
        ],
      ),
    );
  }

  List<Widget> _library(Tokens t, UsernameBook book) => [
    UsernameField(
      key: const ValueKey('wallet-name-field'),
      controller: _lookup,
      label: 'Register premium username'.t,
      action: TextInputAction.search,
      readOnly: _busy,
      onSubmitted: (_) => _find(),
    ),
    const SizedBox(height: 14),
    Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 8,
      spacing: 8,
      children: [
        Text('1 MON plus gas'.t, style: pageText(t, 13, color: t.color('app-ink-2'))),
        UsernameButton(label: 'Find a username'.t, onPressed: _busy ? null : _find),
      ],
    ),
    const SizedBox(height: 20),
    if (_busy)
      Text('Checking ownership…'.t, style: pageText(t, 14))
    else if (_owned.isEmpty && (_count ?? 0) == 0)
      Text(_count == null ? 'No verified names to show yet.'.t : 'No registered usernames in this wallet yet.'.t, style: pageText(t, 15)),
    for (final entry in book.pending.entries) ...[
      Text('Transfer pending for @{name}'.tf({'name': entry.key}), style: pageText(t, 14, weight: 'semibold')),
      Text(entry.value, textDirection: TextDirection.ltr, style: pageText(t, 12, mono: true)),
      const SizedBox(height: 10),
    ],
    if (_owned.isNotEmpty) ...[
      Row(children: [
        Expanded(child: Text('Registered usernames'.t, style: pageText(t, 15, weight: 'semibold'))),
        Text('${_owned.length}', style: pageText(t, 13, color: t.color('app-ink-2'))),
      ]),
      const SizedBox(height: 6),
      for (final view in _owned.values) _ownedName(t, book, view),
    ],
    if (!_busy && (_count ?? 0) > _owned.length) ...[
      const SizedBox(height: 10),
      Text(
        'This wallet owns {count} usernames. Use Find a username to look up missing names by their spelling.'.tf({'count': '$_count'}),
        style: pageText(t, 14, height: 1.45),
      ),
    ],
    const SizedBox(height: 18),
    PaneSection(
      children: [
        if (_hasMarket)
          SettingRow(
            key: const ValueKey('username-listings'),
            label: 'Stardust listings',
            icon: const AppIcon(Lucide.tag, size: 20),
            onPress: _busy ? null : () => _sale(''),
          ),
        SettingRow(
          key: const ValueKey('username-bulk'),
          label: 'Register multiple usernames',
          icon: const AppIcon(Lucide.plus, size: 20),
          hint: book.batchPending ? Text('Waiting for confirmation…'.t) : book.queue.isEmpty ? null : Text('{count} queued'.tf({'count': '${book.queue.length}'})),
          onPress: _busy
              ? null
              : () => setState(() {
                  _feedback = null;
                  _bulk = true;
                }),
        ),
        SettingRow(label: 'Refresh', icon: const AppIcon(Lucide.refreshCw, size: 20), onPress: _busy ? null : _refresh),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final book = _book, source = _source;
    final batches = _bulk && source != null && !source.external && _requested == null;
    final rows=<Widget>[
              if (source == null || !_valid || !source.allowed())
                Text('Connect to Uplink and choose a wallet on Monad Mainnet.'.t, style: pageText(t, 15))
              else if (book != null && batches)
                UsernameBatchRegistration(
                  purchase: source,
                  book: book,
                  open: _open,
                  library: () {
                    setState(() {
                      _bulk = false;
                      _feedback = null;
                    });
                    _reload();
                    unawaited(_refresh());
                  },
                )
              else if (book != null) ...[
                Text('Monad Mainnet'.t, style: pageText(t, 14, weight: 'semibold')),
                const SizedBox(height: 4),
                Text(
                  source.buyer,
                  textDirection: TextDirection.ltr,
                  style: pageText(t, 12, mono: true, color: t.color('app-ink-2')),
                ),
                const SizedBox(height: 18),
                if (_feedback case final text?) ...[
                  Semantics(liveRegion: true, child: Text(text, style: pageText(t, 14, height: 1.4))),
                  const SizedBox(height: 12),
                ],
                if (_bulk && source.external && _requested == null) ...[
                  Text('This wallet reviews each name separately. Use your Uplink wallet to pay for multiple names together.'.t, style: pageText(t, 14, height: 1.4)),
                  const SizedBox(height: 12),
                ],
                if (_bulk) ..._queue(t) else ..._library(t, book),
                if (_bulk && (!widget.bulk || widget.pane && widget.registration == null))
                  RowAction(
                    disabled: _busy,
                    onPress: () {
                      setState(() {
                        _bulk = false;
                        _feedback = null;
                      });
                      unawaited(_refresh());
                    },
                    child: Text('My usernames'.t, style: pageText(t, 14, weight: 'semibold')),
                  ),
              ],
            ];
    if(widget.pane) return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:rows);
    return GhostPage(
      title: _bulk ? 'Register multiple usernames'.t : 'My usernames'.t,
      titleLeading: AppIcon(Lucide.atSign, size: 22, color: t.usernameAccent, wash: false),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: rows,
          ),
        ),
      ),
    );
  }
}

/// One wallet address, one exact token, no sale or token allowance.
class UsernameTransferPage extends StatefulWidget {
  const UsernameTransferPage({super.key, required this.name, required this.purchase, required this.book});
  final String name;
  final UsernamePurchase purchase;
  final UsernameBook book;
  @override
  State<UsernameTransferPage> createState() => _UsernameTransferPageState();
}

class _UsernameTransferPageState extends State<UsernameTransferPage> {
  final _to = TextEditingController();
  String? _status, _hash;
  bool _busy = false, _done = false, _uncertain = false;
  @override
  void dispose() {
    _to.dispose();
    super.dispose();
  }

  Future<void> _gift() async {
    final purchase = widget.purchase;
    if (_busy || _done || _hash != null || _uncertain || !purchase.allowed()) return;
    final recipient = _to.text.trim();
    if (!RegExp(r'^0x[0-9a-fA-F]{40}$').hasMatch(recipient) ||
        recipient.toLowerCase() == purchase.buyer ||
        recipient.toLowerCase() == UsernameChain.collection ||
        BigInt.parse(recipient) == BigInt.zero) {
      setState(() => _status = 'Enter a different Monad wallet address.'.t);
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Checking ownership and fees…'.t;
    });
    try {
      final confirmed = await purchase.gift(
        name: widget.name,
        recipient: recipient,
        approve: (review, fee) async {
          if (!mounted || !purchase.allowed()) return false;
          var yes = false;
          final t = context.tokens;
          await showChoices(
            context,
            title: 'Transfer @{name}?'.tf({'name': widget.name}),
            header: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'This gift cannot be reversed. It removes the profile link and any sale listing. Only the username moves.'.t,
                    style: pageText(t, 14, height: 1.45),
                  ),
                  for (final row in [('From wallet'.t, review.wallet), ('Recipient'.t, review.other!), ('Username contract'.t, review.contract)]) ...[
                    const SizedBox(height: 10),
                    Text(row.$1, style: pageText(t, 12, color: t.color('app-ink-2'))),
                    Text(row.$2, textDirection: TextDirection.ltr, style: pageText(t, 13, mono: true)),
                  ],
                  const SizedBox(height: 12),
                  Text('Monad Mainnet · 0 MON'.t, style: pageText(t, 15, weight: 'semibold')),
                  Text('${'Maximum network fee'.t} · ${coinsWords(fee)} MON', style: pageText(t, 14)),
                  if (purchase.external) Text('Check the name, amount and network fee in your wallet before signing.'.t, style: pageText(t, 13)),
                ],
              ),
            ),
            choices: [Choice('Confirm transfer'.t, Lucide.send, () => yes = true), Choice('Cancel'.t, Lucide.x, () {})],
          );
          if (!mounted || !yes || !purchase.allowed()) return false;
          setState(() => _status = 'Waiting for confirmation…'.t);
          return true;
        },
        submitted: (hash) {
          widget.book.sent(widget.name, hash);
          if (mounted) setState(() => _hash = hash);
        },
      );
      if (confirmed != null) {
        widget.book.transferred(widget.name);
        if (purchase.allowed()) unawaited(Me.instance.displayUsername());
      }
      if (mounted) {
        setState(() {
          _done = confirmed != null;
          _status = _done ? 'Transferred @{name}.'.tf({'name': widget.name}) : 'Nothing was sent.'.t;
        });
      }
    } on InsufficientUsernameFunds {
      if (mounted) setState(() => _status = 'Add MON to cover the network fee.'.t);
    } on WalletError catch (error) {
      if (mounted) {
        setState(() {
          _uncertain = error.unsure;
          _status = error.unsure ? 'Check your wallet before trying again. The payment may have been sent.'.t : error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _status = _hash == null
              ? 'Check the recipient, ownership and network fee before trying again.'.t
              : 'Check this transaction in your wallet before trying again.'.t,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final locked = _hash != null || _done || _uncertain;
    return GhostPage(
      title: 'Transfer username'.t,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('@${widget.name}', style: bigText(t, 30, 640, t.usernameAccent, height: 1.25)),
              const SizedBox(height: 10),
              Text('Send as a gift on Monad Mainnet. You pay only the network fee.'.t, style: pageText(t, 14, height: 1.45)),
              const SizedBox(height: 20),
              Text('Recipient'.t, style: pageText(t, 14, weight: 'semibold')),
              const SizedBox(height: 8),
              GlacierInput(
                key: const ValueKey('gift-address'),
                controller: _to,
                ariaLabel: 'Recipient'.t,
                placeholder: '0x…',
                autoCorrect: false,
                spellCheck: false,
                autoCapitalize: TextCapitalization.none,
                readOnly: _busy || locked,
              ),
              const SizedBox(height: 16),
              if (_status case final message?) Semantics(liveRegion: true, child: Text(message, style: pageText(t, 14, height: 1.45))),
              if (_hash case final hash?) Text(hash, textDirection: TextDirection.ltr, style: pageText(t, 12, mono: true)),
              const SizedBox(height: 16),
              UsernameButton(
                key: const ValueKey('review-gift'),
                label: locked ? 'Done'.t : 'Review transfer'.t,
                icon: locked ? Lucide.check : Lucide.arrowRight,
                onPressed: _busy
                    ? null
                    : locked
                    ? () => Navigator.of(context).maybePop()
                    : _gift,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
