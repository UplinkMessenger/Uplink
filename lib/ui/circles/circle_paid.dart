/// Circle settings › Pricing, the owner preview, and the member's pass and post balance.
///
/// Every payment goes from the built-in wallet through its approval sheet (lib/ui/wallet/own_approve.dart): letting the
/// circle's pass take the price, then paying. None of it is offered on an iPhone or iPad: the App Store has content
/// bought in an app paid through Apple. A member who paid elsewhere reads there as
/// anywhere.
library;

import 'dart:async';

import 'package:flutter/services.dart' show FilteringTextInputFormatter, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../circles/paid_circle.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../store_build.dart';
import '../../wallet/chains.dart';
import '../../wallet/own_wallet.dart' show OwnSendQuote;
import '../../wallet/wallet.dart';
import '../../voice/channels.dart' show Voice;
import '../../voice/voice.dart' show VoiceChannel;
import '../common/common.dart';
import '../calls/watched.dart';
import '../wallet/own_approve.dart';
import '../wallet/wallet_screen.dart' show WalletScreen;
import 'circle_device.dart';
import 'circle_invite_card.dart' show CircleInviteCard, CircleInviteRow, joinCircleInvite;
import 'circle_screen.dart' show CircleRowFace;
import 'circle_settings.dart' show CircleSettingsSection, openCircleSettingsFull;
import '../account/computers.dart' show PairButton;
import 'new_circle.dart' show circlePeople;

part 'circle_pass_ui.dart';

/// Whether paid circles are offered on this device: not on iOS, and only once the CirclePass is on the chain.
bool get paidCirclesHere => !StoreBuild.on && !const CircleDevice().restrictPayments && OwnChain.circlePass != null && WalletAsset.stardust != null;

/// Tells as whether this person can pay for a post may have changed (HangoutRoom.mayPay): their wallet, what the chain
/// says, or a post of theirs, in any space and from any of their devices. No space tells of it.
Listenable get payChanges => Listenable.merge([Wallet.instance, PaidAccess.instance, PaidPosts.instance.balanceChanges]);

/// Getting a quote and reviewing it both take time. Check the same circle and wallet before showing
/// the sheet and again before the wallet can submit the approved call.
Future<bool> _approveCircleCall(BuildContext? context, OwnSendQuote quote, String name, bool Function() current) async {
  void check() {
    if (context == null || !context.mounted || !paidCirclesHere || !current()) {
      throw WalletError('Access changed. Review the current terms.'.t);
    }
  }

  check();
  final approved = await approveOwnSend(context!, quote, name: name);
  if (approved) check();
  return approved;
}

/// Stardust written for a person: "10", "0.25".
String stardustWords(BigInt units) => coinsWords(units, places: 18);

/// What [pay] costs, in a line: "10 Stardust, for life", "10 Stardust every 30 days", and what a post costs.
String payWords(CirclePay pay) {
  final parts = [
    if (pay.sellsAccess)
      pay.forever
          ? '{n} Stardust, for life'.tf({'n': stardustWords(pay.price)})
          : (pay.periodDays == 1
                ? '{n} Stardust a day'.tf({'n': stardustWords(pay.price)})
                : '{n} Stardust every {days} days'.tf({'n': stardustWords(pay.price), 'days': '${pay.periodDays}'})),
    if (pay.billsPosts) '{n} Stardust a post'.tf({'n': stardustWords(pay.postPrice)}),
  ];
  return parts.join(' · ');
}

/// How access is sold, as the section chooses it.
enum _Access { none, once, period }

/// Circle settings › Paid.
class CirclePaidSection extends StatefulWidget {
  const CirclePaidSection({super.key, required this.circle, this.device = const CircleDevice()});
  final CircleDevice device;
  final Circle circle;

  @override
  State<CirclePaidSection> createState() => _CirclePaidSectionState();
}

class _CirclePaidSectionState extends State<CirclePaidSection> {
  CirclePay? _was;
  late _Access _access;
  final _price = TextEditingController();
  final _days = TextEditingController();
  final _post = TextEditingController();

  /// What may be collected comes with a post, shown in its space or held back, and the settings are not drawn again for
  /// what is written in the spaces.
  late final Look _paidPosts;

  @override
  void initState() {
    super.initState();
    _reset(widget.circle.manifest.pay);
    _paidPosts = Look(Listenable.merge([Voice.instance.messageChanges, PaidPosts.instance.receiptChanges]), () {
      final pay = (Circles.instance.bySeed(widget.circle.seed) ?? widget.circle).manifest.pay;
      return pay == null ? const [] : PaidPosts.instance.toCollect(pay);
    }, () => setState(() {}));
  }

  bool _busy = false;
  String? _said;
  final _search = TextEditingController();

  void _reset(CirclePay? pay) {
    _was = pay;
    _access = pay == null || !pay.sellsAccess
        ? _Access.none
        : pay.forever
        ? _Access.once
        : _Access.period;
    _price.text = pay != null && pay.sellsAccess ? stardustWords(pay.price) : '';
    _days.text = pay != null && !pay.forever ? '${pay.periodDays}' : '30';
    _post.text = pay != null && pay.billsPosts ? stardustWords(pay.postPrice) : '';
    _said = null;
  }

  @override
  void dispose() {
    _paidPosts.dispose();
    _search.dispose();
    _price.dispose();
    _days.dispose();
    _post.dispose();
    super.dispose();
  }

  /// The terms the fields say, for this owner's wallet; null with a reason in [_said] where they don't add up.
  CirclePay? _terms(String wallet) {
    final price = _access == _Access.none ? BigInt.zero : parseCoins(_price.text.trim(), places: 18);
    final days = _access == _Access.period ? int.tryParse(_days.text.trim()) : 0;
    final post = _post.text.trim().isEmpty ? BigInt.zero : parseCoins(_post.text.trim(), places: 18);
    if (price == null || (_access != _Access.none && price <= BigInt.zero)) {
      _said = 'Say a price in Stardust.'.t;
      return null;
    }
    if (days == null || (_access == _Access.period && (days < 1 || days > 3650))) {
      _said = 'Say how many days a payment buys, 1 to 3650.'.t;
      return null;
    }
    if (post == null) {
      _said = 'Say what a post costs, or leave it empty.'.t;
      return null;
    }
    if (price == BigInt.zero && post == BigInt.zero) {
      _said = 'Choose a price for access or for posts, or make it free.'.t;
      return null;
    }
    final was = _was;
    return CirclePay(
      owner: wallet,
      // The same tag where the same wallet set it before: time bought stays bought.
      tag: was != null && was.owner.toLowerCase() == wallet.toLowerCase() ? was.tag : CirclePay.newTag(),
      chain: OwnChain.chain.id,
      contract: OwnChain.circlePass!,
      price: price,
      periodDays: days,
      postPrice: post,
    );
  }

  /// Keep the same preview on a narrow phone and beside the form on desktop.
  Widget _preview(Circle c) => ListenableBuilder(
    listenable: Listenable.merge([_price, _post, _days]),
    builder: (context, _) {
      final t = context.tokens;
      final price = _access == _Access.none ? BigInt.zero : parseCoins(_price.text.trim(), places: 18);
      final days = _access == _Access.period ? int.tryParse(_days.text.trim()) : 0;
      final post = _post.text.trim().isEmpty ? BigInt.zero : parseCoins(_post.text.trim(), places: 18);
      final valid =
          price != null &&
          (_access == _Access.none || price > BigInt.zero) &&
          days != null &&
          (_access != _Access.period || (days > 0 && days <= 3650)) &&
          post != null;
      final reading = !valid
          ? 'Check the price and duration.'.t
          : switch (_access) {
              _Access.none => 'Free to read'.t,
              _Access.once => '{n} Stardust, for life'.tf({'n': stardustWords(price)}),
              _Access.period when days == 1 => '{n} Stardust a day'.tf({'n': stardustWords(price)}),
              _Access.period => '{days} days for {n} Stardust'.tf({'days': '$days', 'n': stardustWords(price)}),
            };
      final sending = !valid
          ? null
          : post > BigInt.zero
          ? '{n} Stardust a post'.tf({'n': stardustWords(post)})
          : 'No post charge'.t;
      return Column(
        key: const ValueKey('circle-member-preview'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Member preview'.t, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
          SizedBox(height: t.space(2)),
          _TermsBox(title: c.name, detail: [reading, ?sending].join(' · ')),
          if (valid && post > BigInt.zero) ...[
            SizedBox(height: t.space(2)),
            Text('Announcement replies are free.'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
          ],
        ],
      );
    },
  );

  Future<bool> _review(Circle c, String title, String detail, String action) async {
    var confirmed = false;
    await showChoices(
      context,
      title: title,
      header: Padding(
        padding: EdgeInsets.all(context.tokens.space(3)),
        child: _TermsBox(title: c.name, detail: detail),
      ),
      choices: [Choice(action, Lucide.check, () => confirmed = true), Choice('Cancel', Lucide.x, () {})],
    );
    return confirmed && mounted;
  }

  Future<void> _guest(Circle c, String id, String name) async {
    if (_busy) return;
    final cs = Circles.instance;
    final remove = c.manifest.comped.contains(id);
    final action = remove ? 'Remove free access'.t : 'Give free access'.t;
    final detail = remove ? 'Circle prices will apply to {name}.'.tf({'name': name}) : '{name} will read and post without paying.'.tf({'name': name});
    if (!await _review(c, action, detail, action)) return;
    final current = cs.bySeed(c.seed);
    if (current == null ||
        current.manifest.ownerId != cs.signer?.id ||
        current.manifest.comped.contains(id) != remove ||
        current.manifest.pay != c.manifest.pay) {
      setState(() => _said = 'Access changed. Review the current terms.'.t);
      return;
    }
    setState(() => _busy = true);
    try {
      final ok = await cs.setComped(current, id, off: remove);
      if (mounted) setState(() => _said = ok ? 'Access updated.'.t : 'Couldn\'t change the circle'.t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save({bool free = false}) async {
    final wallet = Wallet.instance;
    final own = wallet.own;
    if (own == null || _busy) return;
    final c = Circles.instance.bySeed(widget.circle.seed) ?? widget.circle;
    final pay = free ? c.manifest.pay : _terms(own.address);
    if (pay == null) {
      setState(() {});
      return;
    }
    final current = c.manifest.pay;
    final detail = [
      if (current != null) 'Now: {terms}'.tf({'terms': payWords(current)}),
      free ? 'Free to read and post'.t : 'New terms · {terms}'.tf({'terms': payWords(pay)}),
      if (!free && pay.sellsAccess) 'Members without a pass or free access keep their history but stop getting new messages.'.t,
      if (!free && pay.billsPosts) 'Announcement replies are free.'.t,
    ].join('\n');
    if (!await _review(c, 'Review changes'.t, detail, free ? 'Make it free again'.t : 'Save prices'.t)) return;
    bool unchanged() {
      final latest = Circles.instance.bySeed(c.seed);
      return latest != null &&
          latest.manifest.isSigned &&
          paidCirclesHere &&
          latest.manifest.ownerId == Circles.instance.signer?.id &&
          current == _was &&
          latest.manifest.pay == current &&
          wallet.own?.address == own.address;
    }

    if (!unchanged()) {
      setState(() => _said = 'Access changed. Review the current terms.'.t);
      return;
    }
    setState(() {
      _busy = true;
      _said = null;
    });
    try {
      // On the chain first, from the owner's wallet: payments go by what it says there. Free again: its terms taken
      // away there (no payee), so nothing more can be paid.
      await wallet.callOwn(
        asset: WalletAsset.stardust!,
        contract: pay.contract,
        data: PassCalls.setTermsCall(pay, free ? '0x0000000000000000000000000000000000000000' : own.address),
        to: pay.contract,
        value: BigInt.zero,
        call: 'terms',
        approve: (q) => _approveCircleCall(mounted ? context : null, q, c.name, unchanged),
      );
      final ok = await Circles.instance.setPay(c, free ? null : pay);
      if (mounted) {
        setState(() {
          if (ok) _reset(Circles.instance.bySeed(c.seed)?.manifest.pay);
          _said = ok ? (free ? 'It is free again.'.t : 'Access updated.'.t) : 'Couldn\'t change the circle'.t;
        });
      }
    } on WalletError catch (e) {
      if (mounted) setState(() => _said = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _nameOf(Circle c, String id) => circlePeople(c).where((p) => p.id == id).firstOrNull?.name ?? (id.length > 8 ? '${id.substring(0, 8)}…' : id);

  /// Brings [r], [id]'s newest receipt, to the CirclePass: its payee (this wallet) is paid what it adds.
  Future<void> _collect(CirclePay pay, String id, SpendReceipt r) async {
    final wallet = Wallet.instance, c = widget.circle;
    final own = wallet.own;
    if (own == null || _busy) return;
    bool current() =>
        wallet.own?.address == own.address &&
        Circles.instance.signer?.id == c.manifest.ownerId &&
        Circles.instance.bySeed(c.seed)?.manifest.pay == pay;
    setState(() {
      _busy = true;
      _said = null;
    });
    try {
      await wallet.callOwn(
        asset: WalletAsset.stardust!,
        contract: pay.contract,
        data: PassCalls.collectCall(pay, id, r),
        to: pay.contract,
        value: BigInt.zero,
        call: 'collect',
        approve: (q) => _approveCircleCall(mounted ? context : null, q, c.name, current),
      );
      PaidPosts.instance.collected(pay, id, r.wallet, receipt: r);
      if (mounted) setState(() => _said = 'Collected. It reaches your wallet in a few seconds.'.t);
    } on WalletError catch (e) {
      if (mounted) setState(() => _said = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = Circles.instance.bySeed(widget.circle.seed) ?? widget.circle;
    final gap = SizedBox(height: t.space(6));
    // The owner alone: they name where payments go, and sign the terms (review M-3).
    final edit = Circles.instance.signer?.id == c.manifest.ownerId;
    final pay = c.manifest.pay;
    final collect = pay == null || !pay.billsPosts ? const <({String id, SpendReceipt r})>[] : PaidPosts.instance.toCollect(pay);
    if (StoreBuild.on) return const SizedBox.shrink();
    if (!paidCirclesHere || widget.device.restrictPayments) {
      return SettingsCallout(
        child: Text(
          widget.device.restrictPayments
              ? 'Make a circle paid from Uplink on Android or a computer.'.t
              : 'Paid circles open once their contract is on {network}.'.tf({'network': OwnChain.chain.name}),
        ),
      );
    }
    if (Wallet.instance.own == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCallout(child: const Tr('Payments go to your Uplink wallet. Make one in Settings › Wallet first.')),
          if (edit) ...[
            SizedBox(height: t.space(3)),
            PairButton(
              label: 'Set up your Uplink wallet'.t,
              icon: LucideMore.wallet,
              onPressed: () async {
                await push<void>(context, (_) => const WalletScreen());
                if (mounted) setState(() {});
              },
            ),
          ],
        ],
      );
    }
    Widget field(TextEditingController ctl, String key, String placeholder, {bool whole = false}) => SettingRowBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(placeholder, style: pageText(t, t.fontSize('sm'), weight: 'medium')),
          SizedBox(height: t.space(1)),
          GlacierInput(
            key: ValueKey(key),
            controller: ctl,
            placeholder: placeholder,
            ariaLabel: placeholder,
            inputMode: TextInputType.numberWithOptions(decimal: !whole),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(whole ? r'[0-9]' : r'[0-9.]'))],
            maxLength: 12,
            disabled: _busy || !edit,
          ),
        ],
      ),
    );
    final people = [
      for (final p in circlePeople(c))
        if (!p.owner && !p.admin && !p.guest) p,
    ];
    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaneSection(
          title: 'Reading',
          description: const Tr(
            'Only members who paid, and those you let in free, get new messages. The owner and admins always do. Members whose time runs out keep what they already read.',
          ),
          children: [
            for (final (a, label, hint) in [
              (_Access.none, 'Free to read'.t, null),
              (_Access.once, 'Pay once, for life'.t, null),
              (_Access.period, 'Pay for a number of days'.t, 'Paying again adds on from when it would run out'.t),
            ])
              SettingRow(
                key: ValueKey('circle-paid-${a.name}'),
                icon: AppIcon(_access == a ? Lucide.check : Lucide.circle, size: 18),
                label: label,
                hint: hint == null ? null : Text(hint),
                onPress: _busy || !edit ? null : () => setState(() => _access = a),
              ),
            if (_access != _Access.none) field(_price, 'circle-paid-price', 'Price in Stardust'.t),
            if (_access == _Access.period) field(_days, 'circle-paid-days', 'Days a payment buys'.t, whole: true),
          ],
        ),
        gap,
        PaneSection(
          title: 'Posting',
          description: const Tr(
            'Members put Stardust aside and each post they make takes this much of it. Announcement spaces, where only admins post, are never billed. Leave it empty for posts to cost nothing.',
          ),
          children: [field(_post, 'circle-paid-post', 'Stardust a post'.t)],
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pay != null) ...[
          SettingsCallout(child: Text('Now: {terms}'.tf({'terms': payWords(pay)}))),
          SizedBox(height: t.space(4)),
        ] else if (c.manifest.extra['pay'] != null) ...[
          SettingsCallout(child: const Tr('Access terms could not be verified.')),
          SizedBox(height: t.space(4)),
        ],
        LayoutBuilder(
          builder: (context, box) => box.maxWidth >= 620
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: form),
                    SizedBox(width: t.space(5)),
                    Expanded(flex: 2, child: _preview(c)),
                  ],
                )
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [form, gap, _preview(c)]),
        ),
        gap,
        PaneSection(
          description: const Tr('Payments go to your Uplink wallet. Uplink keeps 5% of each one.'),
          children: [
            SettingRow(
              key: const ValueKey('circle-paid-save'),
              icon: AppIcon(Lucide.ticket, size: 18),
              label: _busy ? 'Working…'.t : 'Review changes'.t,
              hint: _said == null ? null : Text(_said!, key: const ValueKey('circle-paid-said')),
              disabled: _busy || !edit,
              onPress: _busy || !edit ? null : () => unawaited(_save()),
            ),
            if (edit)
              SettingRow(
                key: const ValueKey('circle-paid-discard'),
                icon: AppIcon(Lucide.rotateCcw, size: 18),
                label: 'Discard changes',
                disabled: _busy,
                onPress: _busy ? null : () => setState(() => _reset(pay)),
              ),
            if (pay != null)
              SettingRow(
                key: const ValueKey('circle-paid-free'),
                icon: AppIcon(Lucide.x, size: 18),
                label: 'Make it free again',
                disabled: _busy || !edit,
                onPress: _busy || !edit ? null : () => unawaited(_save(free: true)),
              ),
          ],
        ),
        if (!edit) ...[gap, SettingsCallout(child: const Tr('Only the circle\'s owner sets its prices.'))],
        if (pay != null && pay.billsPosts && edit) ...[
          gap,
          PaneSection(
            title: 'Collect for posts',
            description: const Tr(
              'Each member\'s newest receipt, as their posts came here. Collect before they leave: a week after they ask for the rest back, it is theirs again.',
            ),
            children: [
              if (collect.isEmpty) const SettingRowBox(child: Tr('Nothing to collect yet.')),
              for (final x in collect)
                SettingRow(
                  key: ValueKey('circle-paid-collect-${x.id}-${x.r.wallet}'),
                  icon: AppIcon(Lucide.arrowDownToLine, size: 18),
                  label: _nameOf(c, x.id),
                  hint: Text('Up to {n} Stardust in all'.tf({'n': stardustWords(x.r.total)})),
                  disabled: _busy,
                  onPress: _busy ? null : () => unawaited(_collect(pay, x.id, x.r)),
                ),
            ],
          ),
        ],
        if (pay != null) ...[
          gap,
          ValueListenableBuilder(
            valueListenable: _search,
            builder: (context, value, _) {
              final query = value.text.trim().toLowerCase();
              final matches = people.where((p) => p.name.toLowerCase().contains(query)).toList();
              return PaneSection(
                title: 'Free access',
                description: const Tr('These members read and post without paying. Each change is reviewed separately.'),
                children: [
                  if (people.isNotEmpty)
                    SettingRowBox(
                      child: GlacierInput(
                        key: const ValueKey('circle-paid-search'),
                        controller: _search,
                        placeholder: 'Search members'.t,
                        ariaLabel: 'Search members'.t,
                      ),
                    ),
                  if (people.isEmpty) const SettingRowBox(child: Tr('No members yet.')) else if (matches.isEmpty) const SettingRowBox(child: Tr('No matches')),
                  for (final p in matches)
                    SettingRow(
                      key: ValueKey('circle-paid-comp-${p.id}'),
                      icon: AppIcon(c.manifest.comped.contains(p.id) ? Lucide.check : Lucide.circle, size: 18),
                      label: p.name,
                      disabled: !edit || _busy,
                      onPress: !edit || _busy ? null : () => unawaited(_guest(c, p.id, p.name)),
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

/// Offers a pass purchase or extension, or a deposit for posts. Active members
/// can do both from the same page. The wallet approves each operation.
class PaidCircleCard extends StatefulWidget {
  const PaidCircleCard({super.key, required this.circle, required this.reading, this.renew = false, this.add = false, this.leaving = false, this.device = const CircleDevice()});
  final CircleDevice device;
  final bool renew, add, leaving;
  final Circle circle;

  /// True for the posting balance, false for a reading pass.
  final bool reading;

  @override
  State<PaidCircleCard> createState() => _PaidCircleCardState();
}

class _PaidCircleCardState extends State<PaidCircleCard> {
  bool _busy = false;
  String? _said;

  /// Lets the pass take [cost] where it may not already, then runs [call] (the payment) for [cost].
  Future<void> _pay(CirclePay pay, BigInt cost, String data) async {
    final wallet = Wallet.instance, own = wallet.own;
    final cs = Circles.instance, member = Circles.instance.signer?.id;
    if (own == null || _busy || member == null || !paidCirclesHere) return;
    final circle = widget.circle, reading = widget.reading;
    final before = PaidAccess.instance.heldUntil(pay, member) ?? 0;
    final deposit = reading ? PaidAccess.instance.heldAccount(pay, member, own.address)?.deposited : null;
    if (reading && deposit == null) {
      setState(() => _said = 'Checking balance…'.t);
      return;
    }
    bool current() => mounted && wallet.own?.address == own.address && cs.signer?.id == member && cs.bySeed(widget.circle.seed)?.manifest.pay == pay;
    if (!current()) return;
    setState(() {
      _busy = true;
      _said = null;
    });
    final name = widget.circle.name;
    try {
      final asset = WalletAsset.stardust!;
      await wallet.callOwn(
        asset: asset,
        contract: OwnChain.stardustToken!,
        data: PassCalls.approveCall(pay.contract, cost),
        to: pay.contract,
        value: cost,
        call: 'allow',
        approve: (q) => _approveCircleCall(mounted ? context : null, q, name, current),
      );
      if (!current()) {
        if (mounted) setState(() => _said = 'Access changed. Review the current terms.'.t);
        return;
      }
      await wallet.callOwn(
        asset: asset,
        contract: pay.contract,
        data: data,
        to: pay.contract,
        value: cost,
        call: 'pay',
        approve: (q) => _approveCircleCall(mounted ? context : null, q, name, current),
      );
      if (mounted) setState(() => _said = 'Payment submitted. Waiting for confirmation…'.t);
      final me = member;
      // Read again until the chain has it, then the circle's key asked for at once.
      var confirmed = false;
      for (var i = 0; i < 10 && !confirmed; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (reading) {
          final account = await PaidAccess.instance.account(pay, me, own.address, fresh: true).catchError((_) => PassAccount.none);
          confirmed = account.open && account.deposited >= deposit! + cost;
        } else {
          final until = await PaidAccess.instance.until(pay, me, fresh: true).catchError((_) => 0);
          confirmed = until == -1 || (until > before && until * 1000 > PaidAccess.instance.clock());
        }
      }
      if (confirmed) cs.askKeyAgain(circle);
      if (mounted) setState(() => _said = confirmed ? 'Access updated.'.t : 'Still waiting for confirmation. Check your wallet before paying again.'.t);
    } on WalletError catch (e) {
      if (mounted) setState(() => _said = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pay = widget.circle.manifest.pay;
    final me = Circles.instance.signer?.id;
    if (pay == null || me == null) return const SizedBox.shrink();
    final buy = !widget.reading && pay.sellsAccess;
    if (StoreBuild.on) {
      return SettingsCallout(child: Text(buy ? 'You do not have access to this circle.'.t : 'You do not have permission to post here.'.t));
    }
    final style = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'));
    final choices = <Widget>[];
    if (!paidCirclesHere || widget.device.restrictPayments) {
      choices.add(
        Text(widget.device.restrictPayments ? 'Pay for this circle from Uplink on Android or a computer.'.t : 'Paying isn\'t open on this network yet.'.t, style: style),
      );
    } else if (Wallet.instance.own == null) {
      choices.add(Text('Make an Uplink wallet in Settings › Wallet to pay.'.t, style: style));
    } else if (buy) {
      final periods = pay.forever ? const [1] : const [1, 3, 12];
      for (final n in periods) {
        final cost = pay.price * BigInt.from(n);
        choices.add(
          PairButton(
            key: ValueKey('paid-buy-$n'),
            quiet: n != 1,
            icon: Lucide.ticket,
            onPressed: _busy ? null : () => unawaited(_pay(pay, cost, PassCalls.buyCall(pay, me, n, cost))),
            label: pay.forever
                ? 'Pay {n} Stardust'.tf({'n': stardustWords(cost)})
                : pay.periodDays * n == 1
                ? '1 day for {n} Stardust'.tf({'n': stardustWords(cost)})
                : '{days} days for {n} Stardust'.tf({'days': '${pay.periodDays * n}', 'n': stardustWords(cost)}),
          ),
        );
      }
    } else {
      for (final n in const [10, 50, 200]) {
        final cost = pay.postPrice * BigInt.from(n);
        choices.add(
          PairButton(
            key: ValueKey('paid-deposit-$n'),
            quiet: n != 10,
            icon: Lucide.ticket,
            onPressed: _busy ? null : () => unawaited(_pay(pay, cost, PassCalls.depositCall(pay, me, cost))),
            label: '{posts} posts for {n} Stardust'.tf({'posts': '$n', 'n': stardustWords(cost)}),
          ),
        );
      }
    }
    final caption = buy
        ? (widget.renew ? 'Extend pass'.t : 'Choose a pass'.t)
        : widget.leaving
        ? 'Adding posts cancels your balance return.'.t
        : widget.add
        ? 'Add posts'.t
        : 'Add posts to start posting here'.t;
    return Padding(
      key: const ValueKey('paid-circle-card'),
      padding: EdgeInsets.zero,
      child: SettingsCallout(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              caption,
              style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink')),
            ),
            SizedBox(height: t.space(2)),
            Wrap(spacing: t.space(2), runSpacing: t.space(2), children: choices),
            if (_said != null) ...[SizedBox(height: t.space(2)), Text(_said!, key: const ValueKey('paid-circle-said'), style: style)],
          ],
        ),
      ),
    );
  }
}

/// The Stardust this wallet has put aside for posts in paid circles, on the Uplink wallet's page, and the way to take
/// back what is left: ask (`leave`, which stops posting there at once), wait the week's notice, then take it
/// (`withdraw`). Nothing where there is none.
class PostBalancesSection extends StatefulWidget {
  const PostBalancesSection({super.key, this.seed});
  final String? seed;

  @override
  State<PostBalancesSection> createState() => _PostBalancesSectionState();
}

class _PostBalancesSectionState extends State<PostBalancesSection> {
  bool _busy = false;
  String? _said;

  @override
  void initState() {
    super.initState();
    PaidAccess.instance.addListener(_changed);
    Circles.instance.addListener(_changed);
  }

  @override
  void dispose() {
    PaidAccess.instance.removeListener(_changed);
    Circles.instance.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _run(Circle c, CirclePay pay, String data, String call, String done) async {
    final wallet = Wallet.instance, own = wallet.own, me = Circles.instance.signer?.id;
    if (own == null || me == null || _busy) return;
    setState(() {
      _busy = true;
      _said = null;
    });
    try {
      await wallet.callOwn(
        asset: WalletAsset.stardust!,
        contract: pay.contract,
        data: data,
        to: pay.contract,
        value: BigInt.zero,
        call: call,
        approve: (q) => _approveCircleCall(mounted ? context : null, q, c.name,
            () => wallet.own?.address == own.address && Circles.instance.signer?.id == me && Circles.instance.bySeed(c.seed)?.manifest.pay == pay),
      );
      if (mounted) setState(() => _said = done);
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        final was = PaidAccess.instance.heldAccount(pay, me, own.address);
        final now = await PaidAccess.instance.account(pay, me, own.address, fresh: true).catchError((_) => PassAccount.none);
        if (was == null || was.leavingAt != now.leavingAt || was.epoch != now.epoch) break;
      }
    } on WalletError catch (e) {
      if (mounted) setState(() => _said = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final own = Wallet.instance.own, me = Circles.instance.signer?.id;
    if (!paidCirclesHere || own == null || me == null) return const SizedBox.shrink();
    final now = PaidAccess.instance.clock() ~/ 1000;
    final rows = <Widget>[];
    for (final c in Circles.instance.all) {
      if (widget.seed != null && widget.seed != c.seed) continue;
      final pay = c.manifest.pay;
      if (pay == null || !pay.billsPosts) continue;
      final a = PaidAccess.instance.heldAccount(pay, me, own.address);
      final b = a == null ? null : takeBackOf(a, now);
      if (b == null) continue;
      final rest = b.rest;
      final key = 'wallet-post-balance-${c.seed.substring(0, 8)}';
      if (b.open) {
        final left = PaidPosts.instance.left(pay, me, own.address) ?? rest;
        rows.add(
          SettingRow(
            key: ValueKey(key),
            icon: AppIcon(Lucide.ticket, size: 18),
            label: c.name,
            hint: Text('{n} Stardust left for posts'.tf({'n': stardustWords(left)})),
            value: const Tr('Take back'),
            disabled: _busy,
            onPress: _busy ? null : () => unawaited(_run(c, pay, PassCalls.leaveCall(pay, me), 'leave', 'Asked. The rest is yours to take back in a week.'.t)),
          ),
        );
      } else if (b.waiting) {
        final days = b.days;
        rows.add(
          SettingRow(
            key: ValueKey(key),
            icon: AppIcon(Lucide.clock, size: 18),
            label: c.name,
            hint: Text(
              days == 1
                  ? 'Up to {n} Stardust comes back tomorrow. Putting more aside there calls it off.'.tf({'n': stardustWords(rest)})
                  : 'Up to {n} Stardust comes back in {days} days. Putting more aside there calls it off.'.tf({'n': stardustWords(rest), 'days': '$days'}),
            ),
          ),
        );
      } else {
        rows.add(
          SettingRow(
            key: ValueKey(key),
            icon: AppIcon(Lucide.arrowDownToLine, size: 18),
            label: c.name,
            hint: Text('{n} Stardust is ready to come back'.tf({'n': stardustWords(rest)})),
            value: const Tr('Take it'),
            disabled: _busy,
            onPress: _busy
                ? null
                : () => unawaited(_run(c, pay, PassCalls.withdrawCall(pay, me), 'takeback', 'Taken back. It reaches your wallet in a few seconds.'.t)),
          ),
        );
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: context.tokens.space(5)),
      child: PaneSection(
        key: const ValueKey('wallet-post-balances'),
        title: 'Put aside for posts',
        description: const Tr(
          'Stardust you put aside in paid circles, for the posts you make there. Taking it back stops your posting there; the owner has a week to collect for posts already made.',
        ),
        footer: _said == null ? null : Text(_said!, key: const ValueKey('wallet-post-balances-said')),
        children: rows,
      ),
    );
  }
}
