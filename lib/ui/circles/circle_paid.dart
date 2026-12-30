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
import 'package:uplink_core/uplink_core.dart' as core;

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
part 'new_circle_pricing.dart';

/// Whether paid circles are offered on this device: not on iOS.
bool get paidCirclesHere => const CircleDevice().paidCircles;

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
  late core.AccessPrice _access;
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
    _paidPosts = Look(Listenable.merge([Voice.instance.messageChanges, Circles.instance.paid.receipts]), () {
      final pay = (Circles.instance.bySeed(widget.circle.seed) ?? widget.circle).manifest.pay;
      return pay == null ? const [] : Circles.instance.paid.toCollect(pay);
    }, () => setState(() {}));
  }

  bool _busy = false;
  String? _said;
  final _search = TextEditingController();

  void _reset(CirclePay? pay) {
    _was = pay;
    final fields = core.passEditor(pay?.text);
    _access = fields.access;
    _price.text = fields.price;
    _days.text = fields.days;
    _post.text = fields.post;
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

  core.PassDraft get _draft => core.passDraft(
    access: _access,
    price: _price.text,
    days: _days.text,
    post: _post.text,
  );

  CirclePay? _terms(String wallet) {
    final draft = _draft;
    _said = switch (draft.no) {
      core.PassProblem.price => 'Say a price in Stardust.'.t,
      core.PassProblem.days => 'Say how many days a payment buys, 1 to 3650.'.t,
      core.PassProblem.post => 'Say what a post costs, or leave it empty.'.t,
      core.PassProblem.free => 'Choose a price for access or for posts, or make it free.'.t,
      core.PassProblem.owner => 'Check the wallet address.'.t,
      null => null,
    };
    if (_said != null) return null;
    final terms = core.passMake(owner: wallet, previous: _was?.text, price: draft.price, days: draft.days, post: draft.post);
    if (terms == null) {
      _said = 'Check the price and duration.'.t;
      return null;
    }
    return CirclePay.read(terms);
  }

  /// Keep the same preview on a narrow phone and beside the form on desktop.
  Widget _preview(Circle c) => ListenableBuilder(
    listenable: Listenable.merge([_price, _post, _days]),
    builder: (context, _) {
      final t = context.tokens;
      final draft = _draft;
      final price = BigInt.parse(draft.price), days = draft.days, post = BigInt.parse(draft.post);
      final valid = draft.no == null || draft.no == core.PassProblem.free;
      final reading = !valid
          ? 'Check the price and duration.'.t
          : switch (_access) {
              core.AccessPrice.free => 'Free to read'.t,
              core.AccessPrice.once => '{n} Stardust, for life'.tf({'n': stardustWords(price)}),
              core.AccessPrice.period when days == 1 => '{n} Stardust a day'.tf({'n': stardustWords(price)}),
              core.AccessPrice.period => '{days} days for {n} Stardust'.tf({'days': '$days', 'n': stardustWords(price)}),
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
    if (current == null || !core.passGuest(
      owner: current.manifest.ownerId, member: cs.signer?.id,
      free: current.manifest.comped.contains(id), remove: remove,
      shown: c.manifest.pay?.text, current: current.manifest.pay?.text,
    )) {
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
          widget.device.paidCircles &&
          current == _was &&
          core.passCurrent(
            member: latest.manifest.ownerId, wallet: own.address, pay: current?.text,
            nowMember: Circles.instance.signer?.id, nowWallet: wallet.own?.address, nowPay: latest.manifest.pay?.text,
          );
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
      // Clearing archived prices only updates the signed manifest. Never turn that into a mainnet transaction.
      if (!free || pay.here) {
        await Circles.instance.paid.setTerms(pay, free: free, (q) => _approveCircleCall(mounted ? context : null, q, c.name, unchanged));
      }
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

  String _nameOf(Circle c, String id) {
    final people = circlePeople(c);
    final i = core.screenPersonIndex([for (final p in people) p.id], id);
    return i != null ? people[i].name : (id.length > 8 ? '${id.substring(0, 8)}…' : id);
  }

  /// Brings the newest receipt of someone's posts to the CirclePass: its payee (this wallet) is paid what it adds.
  Future<void> _collect(CirclePay pay, core.PassReceipt receipt) async {
    final wallet = Wallet.instance, c = widget.circle;
    final own = wallet.own;
    if (own == null || _busy) return;
    bool current() => core.passCurrent(
      member: c.manifest.ownerId, wallet: own.address, pay: pay.text,
      nowMember: Circles.instance.signer?.id, nowWallet: wallet.own?.address, nowPay: Circles.instance.bySeed(c.seed)?.manifest.pay?.text,
    );
    setState(() {
      _busy = true;
      _said = null;
    });
    try {
      await Circles.instance.paid.collect(c.seed, receipt, (q) => _approveCircleCall(mounted ? context : null, q, c.name, current));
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
    final edit = core.passOwner(c.manifest.ownerId, Circles.instance.signer?.id);
    final pay = c.manifest.pay;
    final collect = pay == null || !pay.billsPosts ? const <core.PassReceipt>[] : Circles.instance.paid.toCollect(pay);
    if (StoreBuild.on) return const SizedBox.shrink();
    if (!widget.device.paidCircles) {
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
    final people = circlePeople(c);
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
              (core.AccessPrice.free, 'Free to read'.t, null),
              (core.AccessPrice.once, 'Pay once, for life'.t, null),
              (core.AccessPrice.period, 'Pay for a number of days'.t, 'Paying again adds on from when it would run out'.t),
            ])
              SettingRow(
                key: ValueKey(a == core.AccessPrice.free ? 'circle-paid-none' : 'circle-paid-${a.name}'),
                icon: AppIcon(_access == a ? Lucide.check : Lucide.circle, size: 18),
                label: label,
                hint: hint == null ? null : Text(hint),
                onPress: _busy || !edit ? null : () => setState(() => _access = a),
              ),
            if (_access != core.AccessPrice.free) field(_price, 'circle-paid-price', 'Price in Stardust'.t),
            if (_access == core.AccessPrice.period) field(_days, 'circle-paid-days', 'Days a payment buys'.t, whole: true),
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
          if (!pay.here)
            SettingsCallout(child: const Tr('These prices are archived. Review and save them on Monad mainnet before accepting payments.'))
          else
            SettingsCallout(child: Text('Now: {terms}'.tf({'terms': payWords(pay)}))),
          SizedBox(height: t.space(4)),
        ] else if (c.manifest.asksPay) ...[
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
                  key: ValueKey('circle-paid-collect-${x.id}-${x.wallet}'),
                  icon: AppIcon(Lucide.arrowDownToLine, size: 18),
                  label: _nameOf(c, x.id),
                  hint: Text('Up to {n} Stardust in all'.tf({'n': stardustWords(BigInt.parse(x.total))})),
                  disabled: _busy,
                  onPress: _busy ? null : () => unawaited(_collect(pay, x)),
                ),
            ],
          ),
        ],
        if (pay != null) ...[
          gap,
          ValueListenableBuilder(
            valueListenable: _search,
            builder: (context, value, _) {
              final found = core.passPeople([for (final p in people) (owner: p.owner, admin: p.admin, guest: p.guest, name: p.name)], value.text);
              final matches = [for (final i in found.matches) people[i]];
              return PaneSection(
                title: 'Free access',
                description: const Tr('These members read and post without paying. Each change is reviewed separately.'),
                children: [
                  if (found.any)
                    SettingRowBox(
                      child: GlacierInput(
                        key: const ValueKey('circle-paid-search'),
                        controller: _search,
                        placeholder: 'Search members'.t,
                        ariaLabel: 'Search members'.t,
                      ),
                    ),
                  if (!found.any) const SettingRowBox(child: Tr('No members yet.')) else if (matches.isEmpty) const SettingRowBox(child: Tr('No matches')),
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

  /// Buys [n] times what the circle sells, or puts in for so many posts.
  Future<void> _pay(CirclePay pay, int n, {required bool buy}) async {
    final wallet = Wallet.instance, own = wallet.own;
    final cs = Circles.instance, member = cs.signer?.id;
    if (own == null || _busy || member == null || !widget.device.paidCircles) return;
    if (!buy && cs.paid.account(pay, member, own.address) == null) {
      setState(() => _said = 'Checking balance…'.t);
      return;
    }
    final seed = widget.circle.seed, name = widget.circle.name;
    bool current() => mounted && core.passCurrent(
      member: member, wallet: own.address, pay: pay.text,
      nowMember: cs.signer?.id, nowWallet: wallet.own?.address, nowPay: cs.bySeed(seed)?.manifest.pay?.text,
    );
    if (!current()) return;
    setState(() {
      _busy = true;
      _said = null;
    });
    void say(String words) {
      if (mounted) setState(() => _said = words);
    }

    Future<bool> approve(OwnSendQuote quote) => _approveCircleCall(mounted ? context : null, quote, name, current);
    void sent() => say('Payment submitted. Waiting for confirmation…'.t);
    try {
      final there = buy
          ? await cs.paid.buy(seed, n, approve, sent, shown: pay, wallet: own.address)
          : await cs.paid.deposit(seed, n, approve, sent, shown: pay, wallet: own.address);
      say(there ? 'Access updated.'.t : 'Still waiting for confirmation. Check your wallet before paying again.'.t);
    } on WalletError catch (e) {
      say(e.message);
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
    if (!pay.here) return const SettingsCallout(child: Tr('Ask the owner to update the access terms.'));
    final plan = core.passOptions(pay.text, widget.reading)!;
    final buy = plan.buy;
    if (StoreBuild.on) {
      return SettingsCallout(child: Text(buy ? 'You do not have access to this circle.'.t : 'You do not have permission to post here.'.t));
    }
    final style = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'));
    final choices = <Widget>[];
    if (!widget.device.paidCircles) {
      choices.add(
        Text(widget.device.restrictPayments ? 'Pay for this circle from Uplink on Android or a computer.'.t : 'Paying isn\'t open on this network yet.'.t, style: style),
      );
    } else if (Wallet.instance.own == null) {
      choices.add(Text('Make an Uplink wallet in Settings › Wallet to pay.'.t, style: style));
    } else if (buy) {
      for (final option in plan.offers) {
        final n = option.count;
        final cost = BigInt.parse(option.cost);
        choices.add(
          PairButton(
            key: ValueKey('paid-buy-$n'),
            quiet: option.quiet,
            icon: Lucide.ticket,
            onPressed: _busy ? null : () => unawaited(_pay(pay, n, buy: plan.buy)),
            label: pay.forever
                ? 'Pay {n} Stardust'.tf({'n': stardustWords(cost)})
                : option.days == 1
                ? '1 day for {n} Stardust'.tf({'n': stardustWords(cost)})
                : '{days} days for {n} Stardust'.tf({'days': '${option.days}', 'n': stardustWords(cost)}),
          ),
        );
      }
    } else {
      for (final option in plan.offers) {
        final n = option.count;
        final cost = BigInt.parse(option.cost);
        choices.add(
          PairButton(
            key: ValueKey('paid-deposit-$n'),
            quiet: option.quiet,
            icon: Lucide.ticket,
            onPressed: _busy ? null : () => unawaited(_pay(pay, n, buy: plan.buy)),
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
    Circles.instance.addListener(_changed);
    Circles.instance.paid.balances.addListener(_changed);
  }

  @override
  void dispose() {
    Circles.instance.removeListener(_changed);
    Circles.instance.paid.balances.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Asks for what is left in [c]; or [take], once it may be had, takes it.
  Future<void> _run(Circle c, CirclePay pay, String done, {required bool take}) async {
    final wallet = Wallet.instance, own = wallet.own, cs = Circles.instance, me = cs.signer?.id;
    if (own == null || me == null || _busy) return;
    setState(() {
      _busy = true;
      _said = null;
    });
    bool current() => core.passCurrent(
      member: me, wallet: own.address, pay: pay.text,
      nowMember: cs.signer?.id, nowWallet: wallet.own?.address, nowPay: cs.bySeed(c.seed)?.manifest.pay?.text,
    );
    try {
      await cs.paid.takeOut(c.seed, take: take, (q) => _approveCircleCall(mounted ? context : null, q, c.name, current), () {
        if (mounted) setState(() => _said = done);
      });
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
    final paid = Circles.instance.paid;
    final rows = <Widget>[];
    for (final c in Circles.instance.all) {
      if (widget.seed != null && widget.seed != c.seed) continue;
      final pay = c.manifest.pay;
      if (pay == null || !pay.billsPosts) continue;
      final a = paid.account(pay, me, own.address);
      final b = a == null ? null : paid.takeBack(a);
      if (b == null) continue;
      final rest = BigInt.parse(b.rest);
      final key = 'wallet-post-balance-${c.seed.substring(0, 8)}';
      if (b.open) {
        rows.add(
          SettingRow(
            key: ValueKey(key),
            icon: AppIcon(Lucide.ticket, size: 18),
            label: c.name,
            hint: Text('{n} Stardust left for posts'.tf({'n': stardustWords(BigInt.parse(a!.left))})),
            value: const Tr('Take back'),
            disabled: _busy,
            onPress: _busy ? null : () => unawaited(_run(c, pay, take: false, 'Asked. The rest is yours to take back in a week.'.t)),
          ),
        );
      } else if (!b.ready) {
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
            onPress: _busy ? null : () => unawaited(_run(c, pay, take: true, 'Taken back. It reaches your wallet in a few seconds.'.t)),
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
