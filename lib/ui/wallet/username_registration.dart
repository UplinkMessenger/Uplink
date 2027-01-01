import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/username_marketplace.dart';

import '../../app_core.dart';
import '../../art/app_icon.dart';
import '../../files/file_platform.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../plugins/username_checkout.dart';
import '../../sms.dart';
import '../../wallet/chains.dart';
import '../../wallet/username_book.dart';
import '../../wallet/username_chain.dart';
import '../../wallet/username_list.dart';
import '../../wallet/username_purchase.dart';
import '../common/username_spotlight.dart';
import '../market/market_forms.dart' show MarketTextArea;
import '../people/premium_mark.dart';
import '../people/username_steps.dart';

enum _Step { names, availability, payment, receipt }

/// The wallet owns the flow. Checks use the same read-only directory adapter
/// as the SDK. Only an explicit review can reach the native wallet signer.
class UsernameBatchRegistration extends StatefulWidget {
  const UsernameBatchRegistration({super.key, required this.purchase, required this.book, required this.library, required this.open});
  final UsernamePurchase purchase;
  final UsernameBook book;
  final VoidCallback library;
  final ValueChanged<String> open;

  @override
  State<UsernameBatchRegistration> createState() => _UsernameBatchRegistrationState();
}

class _UsernameBatchRegistrationState extends State<UsernameBatchRegistration> {
  final _input = TextEditingController();
  final _address = TextEditingController();
  final _top = GlobalKey();
  _Step _step = _Step.names;
  bool _busy = false;
  int _limit = 0;
  int? _editing;
  String? _error;
  UsernameBatchQuote? _preview;
  PreparedUsernameBatch? _prepared;
  InsufficientUsernameFunds? _funds;
  ({String hash, core.BatchOrder order})? _sent;
  BatchConfirmation? _result;
  Timer? _timer;
  int _polls = 0;

  UsernamePurchase get _purchase => widget.purchase;
  bool get _current => mounted && _purchase.allowed() && (ModalRoute.of(context)?.isCurrent ?? true);
  List<UsernameBatchRow> get _rows => _preview?.rows ?? const [];
  List<UsernameBatchRow> _with(UsernameBatchAvailability state) => _rows.where((r) => r.availability == state).toList();
  List<UsernameBatchRow> get _ready => _with(UsernameBatchAvailability.available);
  List<UsernameBatchRow> get _later => _with(UsernameBatchAvailability.deferred);

  @override
  void initState() {
    super.initState();
    _input.text = UsernameList.format([for (final name in widget.book.queue) UsernameBatchItem(name, recipient: widget.book.destinations[name])]);
    _sent = widget.book.readBatch();
    if (_sent != null) {
      _step = _Step.receipt;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _input.dispose();
    _address.dispose();
    super.dispose();
  }

  void _move(_Step step) {
    FocusScope.of(context).unfocus();
    _timer?.cancel();
    setState(() {
      _error = null;
      _step = step;
      _funds = null;
      _editing = null;
      if (step != _Step.payment) _prepared = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_top.currentContext case final top?) {
        Scrollable.ensureVisible(top, duration: const Duration(milliseconds: 160));
      }
    });
  }

  Future<void> _import(bool file) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final text = file ? await UsernameList.pick() : (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!mounted || text == null) return;
      final items = UsernameList.parse(text);
      final before = _input.text.trim().isEmpty ? <UsernameBatchItem>[] : UsernameList.parse(_input.text);
      if (before.length + items.length > 32) throw const FormatException();
      _input.text = UsernameList.format([...before, ...items]);
    } catch (_) {
      _error = 'Use up to 32 names or a CSV with username and recipient columns.'.t;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _saveQueue() {
    final book = widget.book;
    book.queue.clear();
    book.destinations.clear();
    for (final r in _rows) {
      if (const {
        UsernameBatchAvailability.invalid,
        UsernameBatchAvailability.invalidRecipient,
        UsernameBatchAvailability.duplicate,
        UsernameBatchAvailability.protected,
      }.contains(r.availability)) {
        continue;
      }
      book.queue.add(r.item.name);
      if (r.item.recipient case final recipient?) book.destinations[r.item.name] = recipient;
    }
    book.save();
  }

  Future<void> _check() async {
    if (_busy || !_current || widget.book.batchPending) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = UsernameList.parse(_input.text);
      _limit = 0;
      final quote = await previewUsernameBatch(
        purchase: _purchase,
        items: items,
        current: () => _current,
        onLimit: (limit) => _limit = limit,
      );
      if (!_current) return;
      if (quote == null) {
        _error = 'Couldn’t check these names. Try again.'.t;
        return;
      }
      _preview = quote;
      _saveQueue();
      _move(_Step.availability);
    } on FormatException {
      _error = 'Use up to 32 names or a CSV with username and recipient columns.'.t;
    } catch (_) {
      _error = 'Couldn’t check these names. Try again.'.t;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setRecipient(int index, String? address) {
    final rows = [..._rows];
    final old = rows[index];
    final recipient = address == null ? null : core.walletAddress(address.trim());
    if (address != null &&
        (recipient == null ||
            recipient.toLowerCase() == _purchase.buyer ||
            UsernameChain.isBatchHelper(recipient) ||
            [UsernameChain.collection, UsernameChain.directory, UsernameChain.token, UsernameChain.issuer].contains(recipient.toLowerCase()))) {
      setState(() => _error = 'Enter a different Monad wallet address.'.t);
      return;
    }
    rows[index] = (item: UsernameBatchItem(old.item.name, recipient: recipient), availability: old.availability);
    setState(() {
      _preview = UsernameBatchQuote(rows: rows, expiresAt: _preview!.expiresAt, prepaidWei: _preview!.prepaidWei);
      _input.text = UsernameList.format(rows.map((row) => row.item));
      _editing = null;
      _error = null;
    });
    _saveQueue();
  }

  Future<void> _hold() async {
    if (_busy || !_current || _editing != null || _limit < 1 || _ready.isEmpty || widget.book.batchPending) return;
    final preview = _preview;
    bool current() => _current && identical(_preview, preview) && !widget.book.batchPending;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final prepared = await _purchase.prepareBatch(
        [for (final row in _ready) (name: row.item.name, recipient: (row.item.recipient ?? _purchase.buyer).toLowerCase())],
        UsernameChain.batchPin,
        current,
      );
      if (!current()) return;
      _prepared = prepared;
      _move(_Step.payment);
      final ms = prepared.approval.order.deadline * 1000 - AppCore.clock().millisecondsSinceEpoch - 4000;
      _timer = Timer(Duration(milliseconds: ms), () {
        if (mounted && !_busy && _prepared == prepared) setState(() {});
      });
    } on InsufficientUsernameFunds catch (funds) {
      if (current()) {
        _move(_Step.payment);
        _funds = funds;
      }
    } catch (_) {
      if (!current()) return;
      _move(_Step.availability);
      _error = 'Couldn’t confirm the hold or fees. Check again.'.t;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _expired => _prepared!.approval.order.deadline * 1000 <= AppCore.clock().millisecondsSinceEpoch + 4000;

  Future<void> _pay() async {
    final prepared = _prepared;
    if (_busy || prepared == null || !_current || _expired || widget.book.batchPending) return;
    final book = widget.book;
    setState(() {
      _busy = true;
      _error = null;
    });
    _timer?.cancel();
    try {
      await prepared.submit(
        approved: () => _current && _prepared == prepared && !_expired,
        submitted: (hash) => book.trackBatch(prepared.approval.order, hash),
      );
    } catch (_) {
      // A transport failure is ambiguous once a signed hash exists.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    _sent = book.readBatch();
    if (_sent == null) {
      _move(_Step.availability);
      _error = 'Payment wasn’t submitted. Review the names and fees again.'.t;
      return;
    }
    _polls = 0;
    _result = null;
    _move(_Step.receipt);
    await _refresh();
  }

  Future<void> _refresh() async {
    final sent = _sent;
    if (_busy || !_current || sent == null || _result != null) return;
    _timer?.cancel();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final confirmed = await _purchase.chain.batchReceipt(UsernameChain.batchPin, sent.order, sent.hash);
      if (!_current || confirmed == null) return;
      widget.book.finishBatch(sent.hash, confirmed);
      _result = confirmed;
    } catch (_) {
      _error = 'Waiting for both network confirmations.'.t;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_result == null && ++_polls < 12) _timer = Timer(const Duration(seconds: 5), _refresh);
      }
    }
  }

  Future<void> _next() async {
    _input.text = UsernameList.format(_later.map((r) => r.item));
    _sent = null;
    _result = null;
    _preview = null;
    _move(_Step.names);
    await _check();
  }

  Widget _note(Tokens t, String text) => Text(text, style: pageText(t, 14, height: 1.45, color: t.color('app-ink-2')));
  Widget _id(Tokens t, String value) => Text(value, textDirection: TextDirection.ltr, style: pageText(t, 12, mono: true, height: 1.4));
  Widget _action(String key, String label, LucideIcon icon, VoidCallback? run) =>
      UsernameButton(key: ValueKey(key), label: _busy ? 'Please wait…'.t : label, icon: icon, onPressed: _busy ? null : run);
  Widget _link(String label, VoidCallback run) => RowAction(
    disabled: _busy,
    onPress: run,
    child: Text(label, style: pageText(context.tokens, 14, weight: 'semibold')),
  );
  Widget _gap(Tokens t) => SizedBox(height: t.space(4));
  String _mon(BigInt amount) => '${coinsWords(amount)} MON';

  List<Widget> _names(Tokens t) => [
    _note(t, 'Check up to 32 names for free. Register up to three at a time for 1 MON each plus gas.'.t),
    _gap(t),
    MarketTextArea(
      key: const ValueKey('batch-list'),
      controller: _input,
      label: 'Usernames'.t,
      placeholder: '@maya\n@maya.studio\n@luna'.t,
      most: UsernameList.maxBytes + 1,
      verbatim: true,
      minLines: 4,
      maxLines: 8,
      readOnly: _busy,
      onChanged: (_) => setState(() => _error = null),
    ),
    SizedBox(height: t.space(2)),
    Wrap(
      alignment: WrapAlignment.spaceBetween,
      children: [_link('Paste list'.t, () => _import(false)), if (FilePlatform.canPick) _link('Import CSV or text'.t, () => _import(true))],
    ),
    _gap(t),
    _note(t, 'For gifts, add a Monad address after a comma or choose a recipient on the next screen.'.t),
    _gap(t),
    _action('bulk-check', 'Check availability'.t, Lucide.search, _input.text.trim().isEmpty ? null : _check),
  ];

  String _status(UsernameBatchAvailability value) => switch (value) {
    UsernameBatchAvailability.available => 'Available'.t,
    UsernameBatchAvailability.deferred => 'Next batch'.t,
    UsernameBatchAvailability.reserved => 'Reserved'.t,
    UsernameBatchAvailability.taken => 'Already registered'.t,
    UsernameBatchAvailability.protected => 'Protected'.t,
    UsernameBatchAvailability.invalid => 'Invalid username'.t,
    UsernameBatchAvailability.invalidRecipient => 'Invalid wallet address'.t,
    UsernameBatchAvailability.duplicate => 'Duplicate name'.t,
    UsernameBatchAvailability.upgrade => 'Upgrade separately'.t,
    UsernameBatchAvailability.unavailable => 'Unavailable'.t,
  };

  Widget _candidate(Tokens t, int index) {
    final row = _rows[index], item = row.item;
    final valid = [UsernameBatchAvailability.available, UsernameBatchAvailability.deferred].contains(row.availability);
    final gift = valid && item.recipient != null && item.recipient!.toLowerCase() != _purchase.buyer;
    final status = _status(row.availability);
    final upgrade = row.availability == UsernameBatchAvailability.upgrade;
    final individual = valid && _limit == 0 && !gift;
    return SettingRow(
      key: ValueKey('batch-item-$index'),
      icon: AppIcon(
        gift ? Lucide.send : valid ? Lucide.circleCheck : upgrade ? Lucide.atSign : Lucide.circleAlert,
        color: valid ? t.usernameReady : upgrade ? t.usernameAccent : t.usernameAttention,
        wash: false, size: 18,
      ),
      label: item.name.startsWith('@') ? item.name : '@${item.name}',
      hint: gift
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('{status} · Gift'.tf({'status': status})),
                _id(t, item.recipient!),
              ],
            )
          : Text(status),
      value: individual
          ? Text('Register'.t)
          : valid
          ? Text(gift ? 'Edit'.t : 'Gift'.t)
          : null,
      disabled: _busy || _editing != null,
      onPress: individual || upgrade
          ? () => widget.open(item.name)
          : valid
          ? () => setState(() {
              _error = null;
              _editing = index;
              _address.text = gift ? item.recipient! : '';
            })
          : null,
    );
  }

  List<Widget> _gift(Tokens t, int index) => [
    _note(t, 'Enter the recipient’s Monad Mainnet address. This wallet will own the name.'.t),
    _gap(t),
    GlacierInput(
      key: const ValueKey('batch-recipient'),
      controller: _address,
      ariaLabel: 'Recipient address'.t,
      placeholder: '0x…',
      autoCorrect: false,
      spellCheck: false,
      autoCapitalize: TextCapitalization.none,
      onChange: (_) => setState(() => _error = null),
    ),
    _gap(t),
    _action('batch-save-gift', 'Use this address'.t, Lucide.check, _address.text.trim().isEmpty ? null : () => _setRecipient(index, _address.text)),
    if (_rows[index].item.recipient != null) _link('Keep for myself'.t, () => _setRecipient(index, null)),
    _link(
      'Cancel'.t,
      () => setState(() {
        _editing = null;
        _error = null;
      }),
    ),
  ];

  List<Widget> _availability(Tokens t) {
    final ready = _ready, later = _later;
    final all = [...ready, ...later];
    final total = core.collectibleRegistration([for (final row in all) row.item.name]);
    final enabled = _limit > 0 && ready.isNotEmpty;
    return [
      if (total != null && all.isNotEmpty) ...[
        Text('{count} ready · {total} MON plus gas'.tf({'count': '${all.length}', 'total': total.total.display}), style: pageText(t, 17, weight: 'semibold')),
        SizedBox(height: t.space(2)),
      ],
      if (later.isNotEmpty) _note(t, 'Approve each batch separately. Limit of 12 names per hour.'.t),
      if (all.isNotEmpty && !enabled) _note(t, 'Batch payments are unavailable. You can still register one name at a time.'.t),
      _gap(t),
      PaneSection(children: [for (var i = 0; i < _rows.length; i++) _candidate(t, i)]),
      _gap(t),
      if (enabled) ...[
        _note(t, 'Uplink will receive your wallet and gift addresses to hold these names for 10 minutes. You’ll review fees before paying.'.t),
        _gap(t),
        _action('batch-reserve', ready.length == 1 ? 'Reserve 1 name'.t : 'Reserve {count} names'.tf({'count': '${ready.length}'}), Lucide.clock, _hold),
      ] else
        _action('batch-edit', 'Edit list'.t, Lucide.pencil, () => _move(_Step.names)),
      Wrap(alignment: WrapAlignment.spaceBetween, children: [if (enabled) _link('Edit list'.t, () => _move(_Step.names)), _link('Check again'.t, _check)]),
    ];
  }

  Widget _amount(Tokens t, String label, BigInt units) => SettingRow(
    label: label,
    value: Text(
      _mon(units),
      textDirection: TextDirection.ltr,
      style: pageText(t, 14, weight: 'semibold'),
    ),
  );

  List<Widget> _payment(Tokens t) {
    final pending = _prepared;
    if (_funds case final funds?) {
      return [
        UsernameFunding(address: _purchase.buyer, binding: false, batchPrice: _preview!.prepaidWei, funds: funds, refresh: _busy ? null : _hold),
        _link('Back to names'.t, () => _move(_Step.availability)),
      ];
    }
    final approval = pending!.approval;
    final order = approval.order;
    return [
      PaneSection(
        children: [
          for (final row in order.rows)
            SettingRow(
              label: '@${row.name}',
              labelColor: t.usernameAccent,
              value: const Text('1 MON'),
              hint: row.recipient.toLowerCase() == _purchase.buyer
                  ? Text('Your wallet'.t)
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Gift to'.t), _id(t, row.recipient)]),
            ),
        ],
      ),
      _gap(t),
      PaneSection(
        children: [
          SettingRow(label: 'Pay from'.t, hint: _id(t, order.payer), value: Text('Monad Mainnet'.t)),
          SettingRow(label: 'Batch registrar', hint: _id(t, order.helper)),
          _amount(t, 'Registration fees'.t, BigInt.parse(order.value)),
          _amount(t, 'Maximum network fee'.t, BigInt.parse(approval.maximumFee)),
        ],
      ),
      _gap(t),
      _note(t, 'Skipped names are refunded. Network fees still apply. Linking a name to your account is a separate transaction.'.t),
      _gap(t),
      if (_expired) ...[
        _note(t, 'Quote expired. Check names and fees again.'.t),
        _action('batch-recheck', 'Check again'.t, Lucide.refreshCw, _check),
      ] else ...[
        Text('Maximum total'.t, style: pageText(t, 13, color: t.color('app-ink-2'))),
        Text(
          _mon(BigInt.parse(approval.maximumTotal)),
          key: const ValueKey('batch-total'),
          textDirection: TextDirection.ltr,
          style: pageText(t, 22, weight: 'bold'),
        ),
        SizedBox(height: t.space(3)),
        _action('batch-pay', 'Sign and pay'.t, LucideMore.wallet, _pay),
      ],
      _link('Back to names'.t, () => _move(_Step.availability)),
    ];
  }

  List<Widget> _receipt(Tokens t) {
    final sent = _sent!;
    final result = _result;
    final settlement = result?.settlement;
    final hash = sent.hash;
    final rows = sent.order.rows;
    Widget entry(int i) {
      final row = rows[i];
      final status = settlement?.outcomes[i];
      final title = switch (status) {
        'minted' => 'Registered'.t,
        'gifted' => 'Gifted'.t,
        'skipped' => 'Skipped and refunded'.t,
        _ => result == null ? 'Pending'.t : 'Not registered'.t,
      };
      return SettingRow(
        label: '@${row.name}',
        icon: status == 'minted' ? const PremiumMark(size: 20) : null,
        hint: row.recipient.toLowerCase() == _purchase.buyer
            ? Text(title)
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title), _id(t, row.recipient)]),
        value: status == 'minted' ? Text('Link'.t) : null,
        onPress: status == 'minted' ? () => widget.open(row.name) : null,
      );
    }

    return [
      if (result == null)
        _note(t, 'You can leave and reopen this page to check the transaction. Don’t pay again.'.t)
      else if (result.reverted)
        _note(t, 'The transaction reverted. No names were registered. Network fees may still apply.'.t)
      else if (settlement!.outcomes.contains('minted'))
        _note(t, 'Link a registered name to your account to use it as your display name.'.t),
      _gap(t),
      PaneSection(children: [for (var i = 0; i < rows.length; i++) entry(i)]),
      _gap(t),
      PaneSection(
        children: [
          if (settlement != null) ...[
            _amount(t, 'Registration fees'.t, BigInt.parse(sent.order.value) - BigInt.parse(settlement.refunded)),
            _amount(t, 'Refunded'.t, BigInt.parse(settlement.refunded)),
          ],
          SettingRow(
            label: 'View on MonadScan',
            hint: _id(t, hash),
            value: const AppIcon(Lucide.externalLink, size: 16),
            onPress: () => Sms.instance.openLink(WalletChain.monad.txPage(hash)),
          ),
        ],
      ),
      _gap(t),
      if (result == null)
        _action('batch-refresh', 'Check transaction'.t, Lucide.refreshCw, _refresh)
      else if (_later.isNotEmpty && !result.reverted)
        _action('batch-next', 'Check next batch'.t, Lucide.arrowRight, _next)
      else
        _action('batch-done', 'My usernames'.t, Lucide.check, widget.library),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final title = switch (_step) {
      _Step.names => 'Add usernames'.t,
      _Step.availability => _editing == null ? 'Review names'.t : 'Gift @{name}'.tf({'name': _rows[_editing!].item.name}),
      _Step.payment => _funds == null ? 'Review payment'.t : 'Fund your wallet'.t,
      _Step.receipt => _result == null ? 'Waiting for confirmation…'.t : 'Registration receipt'.t,
    };
    return Column(
      key: _top,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UsernameStepBar(current: _step.index, count: _Step.values.length, expires: _prepared == null ? null : _prepared!.approval.order.deadline * 1000),
        Text(title, style: pageText(t, t.fontSize('2xl'), weight: 'bold', height: 1.22)),
        _gap(t),
        if (_error case final text?) ...[Semantics(liveRegion: true, child: Text(text, style: pageText(t, 14, height: 1.45))), _gap(t)],
        if (widget.book.batchPending && _sent == null)
          _note(t, 'Payment pending. Reopen your wallet to check it before paying again.'.t)
        else
          ...switch (_step) {
            _Step.names => _names(t),
            _Step.availability => _editing == null ? _availability(t) : _gift(t, _editing!),
            _Step.payment => _payment(t),
            _Step.receipt => _receipt(t),
          },
        if (_step != _Step.receipt || _result == null || _later.isNotEmpty && !_result!.reverted) _link('My usernames'.t, widget.library),
      ],
    );
  }
}
