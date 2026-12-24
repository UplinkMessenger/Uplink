// What a member sees of a paid circle: the price on an invite, their pass, the My access page and the composer.
// Part of lib/ui/circles/circle_paid.dart, where the owner sets the price.
part of 'circle_paid.dart';

String _passPrice(CirclePay p) => !p.sellsAccess
    ? 'Free to read'.t
    : p.periodDays == 1
    ? '{n} Stardust a day'.tf({'n': stardustWords(p.price)})
    : p.forever
    ? '{n} Stardust, for life'.tf({'n': stardustWords(p.price)})
    : '{days} days for {n} Stardust'.tf({'days': '${p.periodDays}', 'n': stardustWords(p.price)});

String _postPrice(CirclePay p) => '{n} Stardust a post'.tf({'n': stardustWords(p.postPrice)});

/// Use only the signed terms included with the invite. Opening an unsolicited
/// invite must never query a wallet or send a member identifier to a relay.
class CircleInviteTerms extends StatelessWidget {
  const CircleInviteTerms({super.key, required this.invite, this.compact = false});
  final CircleInvite invite;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = invite.circle;
    if (StoreBuild.on || (c.manifest.extra['pay'] == null && !c.awaitingManifest)) return const SizedBox.shrink();
    final t = context.tokens;
    final cs = Circles.instance;
    final me = cs.signer?.id;
    final pay = c.manifest.pay;
    final exempt = me != null && cs.paidExempt(c.manifest, me);
    final known = pay != null && !c.awaitingManifest;
    final price = c.awaitingManifest
        ? 'Access terms will appear after you join.'.t
        : exempt
        ? 'You have free access'.t
        : pay == null
        ? 'Access terms could not be verified.'.t
        : [_passPrice(pay), if (pay.billsPosts) _postPrice(pay)].join(' · ');
    return Padding(
      padding: EdgeInsets.only(top: t.space(compact ? 1 : 3)),
      child: _TermsBox(
        title: price,
        compact: compact,
        jewel: known && !exempt,
        detail: !compact && known && !exempt ? ['Joining does not spend Stardust.'.t, if (pay.billsPosts) 'Announcement replies are free.'.t].join(' ') : null,
      ),
    );
  }
}

class _TermsBox extends StatelessWidget {
  const _TermsBox({required this.title, this.detail, this.compact = false, this.jewel = true});
  final String title;
  final String? detail;
  final bool compact, jewel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    final accent = t.color('app-accent');
    return Container(
      padding: compact ? EdgeInsets.zero : EdgeInsets.all(t.space(3)),
      decoration: compact
          ? null
          : BoxDecoration(
              color: Color.alphaBlend(accent.withValues(alpha: .075), t.color('app-paper-2')),
              borderRadius: BorderRadius.circular(t.radius('lg')),
              border: Border.all(color: accent.withValues(alpha: .18)),
            ),
      child: Row(
        children: [
          if (jewel) StardustIcon(size: compact ? 16 : 32) else AppIcon(Lucide.ticket, size: compact ? 15 : 22, color: ink),
          SizedBox(width: t.space(2)),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: pageText(t, t.fontSize(compact ? 'xs' : 'sm'), weight: 'semibold', color: ink),
                ),
                if (detail != null) ...[SizedBox(height: t.space(1)), Text(detail!, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2')))],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A snapshot of the existing pass and posting policy. A missing network
/// answer stays unknown. Only confirmed zeroes are shown as zero.
class _MemberPass {
  _MemberPass(this.circle, this.circles, this.me, {VoiceChannel? channel}) {
    final p = pay;
    if (p == null || exempt) return;
    final access = PaidAccess.instance;
    if (p.sellsAccess) {
      final other = circles.sameAs(me);
      final ids = [me, if (other != me) other];
      var missing = false;
      for (final id in ids) {
        final allowed = access.reads(p, id);
        final end = access.heldUntil(p, id);
        if (allowed == null || end == null) {
          missing = true;
        } else if (end == -1 || end > (until ?? 0)) {
          until = end;
        }
        if (until == -1) break;
      }
      checking = missing && !active;
    }
    if (p.billsPosts && (channel == null || circles.billsIn(channel, me) != null)) {
      billed = true;
      final own = Wallet.instance.own;
      if (own == null || !paidCirclesHere) return;
      final a = access.heldAccount(p, me, own.address);
      if (a == null) return;
      leaving = a.leavingAt != 0;
      refund = takeBackOf(a, now);
      final posts = PaidPosts.instance;
      left = posts.left(p, me, own.address);
      if (channel != null) {
        final confirmed = access.heldTerms(p);
        checkingPrice = confirmed == null;
        priceChanged = confirmed != null && confirmed.postPrice != p.postPrice;
        canPost = posts.mayPost(p, me, own.address);
      }
    }
  }

  final Circle circle;
  final Circles circles;
  final String me;
  late final pay = circle.manifest.pay;
  late final exempt = circles.paidExempt(circle.manifest, me);
  final now = PaidAccess.instance.clock() ~/ 1000;
  int? until;
  BigInt? left;
  TakeBack? refund;
  bool checkingPrice = false, priceChanged = false;
  bool checking = false, billed = false, leaving = false, canPost = false;

  bool get active => until == -1 || (until ?? 0) > now;
  bool get reads => exempt || (pay != null && (!pay!.sellsAccess || active));
  int get days => (((until ?? 0) - now) / 86400).ceil();
  bool get expiring => active && until != -1 && days <= 7;
  BigInt? get posts => billed
      ? left == null
            ? null
            : left! ~/ pay!.postPrice
      : null;
  bool get needsAttention =>
      !reads || expiring || (refund?.ready ?? false) || (billed && !leaving && (Wallet.instance.own == null || (posts != null && posts! < BigInt.from(3))));

  String get reading {
    if (exempt) return 'Free access'.t;
    if (pay == null) return 'Access terms could not be verified.'.t;
    if (!pay!.sellsAccess) return 'Free to read'.t;
    if (checking) return 'Checking pass…'.t;
    if (until == -1) return 'Lifetime pass'.t;
    if (!active) return (until ?? 0) == 0 ? 'Pass required'.t : 'Pass expired'.t;
    if (days == 1) return 'Less than a day left'.t;
    return '{days} days left'.tf({'days': '$days'});
  }

  String get posting {
    if (leaving) return refund?.ready == true ? 'Ready to reclaim'.t : 'Posting paused'.t;
    if (!paidCirclesHere) return 'Posting unavailable'.t;
    if (Wallet.instance.own == null) return 'Wallet needed'.t;
    if (checkingPrice) return 'Checking price…'.t;
    if (priceChanged) return 'Price changed'.t;
    if (posts == null) return 'Checking balance…'.t;
    return posts == BigInt.one ? '1 post left'.t : '{n} posts left'.tf({'n': '$posts'});
  }

  String get summary => [reading, if (billed && reads) posting].join(' · ');
}

/// The pass can expire without a new message. Only paid views watch the clock
/// and local receipts. The chain cache coalesces concurrent reads.
class _WatchAccess extends StatefulWidget {
  const _WatchAccess({required this.builder, required this.circles});
  final WidgetBuilder builder;
  final Circles circles;

  @override
  State<_WatchAccess> createState() => _WatchAccessState();
}

class _WatchAccessState extends State<_WatchAccess> {
  late final Timer _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.circles, Wallet.instance, PaidAccess.instance, PaidPosts.instance.balanceChanges]),
    builder: (context, _) => widget.builder(context),
  );
}

/// Wrap the actual composer, including thread replies. History stays available
/// when a pass lapses. An exhausted balance isn't a role or permission error.
class CircleChatAccess extends StatelessWidget {
  const CircleChatAccess({super.key, required this.circles, required this.channel, required this.composer});
  final Circles circles;
  final VoiceChannel channel;
  final WidgetBuilder composer;

  @override
  Widget build(BuildContext context) => _WatchAccess(
    circles: circles,
    builder: (context) {
      final circle = circles.circleOf(channel), me = circles.signer?.id;
      if (circle == null || me == null || channel.blend || circle.manifest.extra['pay'] == null) return composer(context);
      final t = context.tokens;
      final pass = _MemberPass(circle, circles, me, channel: channel);
      final pay = pass.pay;
      if (pass.exempt) return composer(context);
      final locked = !pass.reads || (pass.billed && !pass.canPost);
      if (StoreBuild.on) {
        if (!locked) return composer(context);
        return Tr(pass.reads ? 'You do not have permission to post here.' : 'You do not have access to this circle.', style: pageText(t, t.fontSize('sm')));
      }
      final text = [
        if (pay == null || pay.sellsAccess) pass.reading,
        if (pay != null && pass.reads && pay.billsPosts)
          if (pass.billed) ...[if (!pass.priceChanged && !pass.checkingPrice) _postPrice(pay), pass.posting] else 'Announcement replies are free.'.t,
      ].join(' · ');
      final action = pay == null || pass.checking || pass.checkingPrice || pass.priceChanged || !paidCirclesHere
          ? 'Details'.t
          : !pass.reads
          ? 'View pass'.t
          : pass.billed && (Wallet.instance.own == null || pass.leaving || pass.posts == null)
          ? 'Manage'.t
          : pass.billed && !pass.canPost
          ? 'Add posts'.t
          : pass.expiring
          ? 'Extend pass'.t
          : pass.billed
          ? 'Add posts'.t
          : 'Manage'.t;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlacierPressable(
            key: const ValueKey('circle-access-indicator'),
            semanticLabel: '$text. $action',
            onPressed: () => openMemberPass(context, circle),
            builder: (context, state) => Container(
              constraints: const BoxConstraints(minHeight: 40),
              padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(t.radius('md')),
                color: state.focused ? t.color('app-paper-3') : t.color('app-paper-2'),
              ),
              child: Row(
                children: [
                  if (locked) AppIcon(Lucide.lock, size: 17) else const StardustIcon(size: 20),
                  SizedBox(width: t.space(2)),
                  Expanded(
                    flex: 3,
                    child: Text(
                      text,
                      style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink')),
                    ),
                  ),
                  SizedBox(width: t.space(2)),
                  Flexible(
                    child: Text(
                      action,
                      textAlign: TextAlign.end,
                      style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-accent')),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!locked) composer(context),
        ],
      );
    },
  );
}

bool get hasCirclePasses =>
    !StoreBuild.on &&
    (Circles.instance.all.any((c) => c.manifest.extra['pay'] != null) || Circles.instance.invites.any((i) => i.circle.manifest.extra['pay'] != null));

/// Avoid polling the entire roster on the conversations screen. We only load
/// the details when the member opens this destination.
class MyAccessLink extends StatelessWidget {
  const MyAccessLink({super.key, this.circle});
  final Circle? circle;

  @override
  Widget build(BuildContext context) {
    if (StoreBuild.on) return const SizedBox.shrink();
    final c = circle;
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
      child: GlacierPressable(
        key: ValueKey(c == null ? 'my-access' : 'circle-pass-link'),
        semanticLabel: 'My access'.t,
        onPressed: () => c == null ? push<void>(context, (_) => const MyAccessPage()) : openMemberPass(context, c),
        builder: (context, state) => Container(
          padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
          constraints: const BoxConstraints(minHeight: 42),
          decoration: BoxDecoration(
            color: t.color(state.focused ? 'app-paper-3' : 'app-paper-2'),
            borderRadius: BorderRadius.circular(t.radius('lg')),
          ),
          child: Row(
            children: [
              const StardustIcon(size: 22),
              SizedBox(width: t.space(2)),
              Expanded(
                child: Text('My access'.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
              ),
              AppIcon(Lucide.chevronRight, size: 16, color: t.color('app-ink-3')),
            ],
          ),
        ),
      ),
    );
  }
}

enum _Filter { all, attention, invites }

class MyAccessPage extends StatefulWidget {
  const MyAccessPage({super.key});

  @override
  State<MyAccessPage> createState() => _MyAccessPageState();
}

class _MyAccessPageState extends State<MyAccessPage> {
  _Filter filter = _Filter.all;
  @override
  Widget build(BuildContext context) {
    final cs = Circles.instance;
    final t = context.tokens;
    return GhostPage(
      key: const ValueKey('my-access-page'),
      title: 'My access',
      body: _WatchAccess(
        circles: cs,
        builder: (context) {
          final me = cs.signer?.id;
          if (StoreBuild.on || me == null) return const SizedBox.shrink();
          final all = [
            for (final c in cs.all)
              if (c.manifest.extra['pay'] != null) _MemberPass(c, cs, me),
          ];
          final due = all.where((p) => p.needsAttention).toList();
          final invites = cs.invites;
          void join(CircleInvite invite) {
            Navigator.of(context).pop();
            joinCircleInvite(context, invite);
          }

          final visible = switch (filter) {
            _Filter.all => all,
            _Filter.attention => due,
            _Filter.invites => const <_MemberPass>[],
          };
          final offered = filter == _Filter.attention ? const <CircleInvite>[] : invites;
          return _AccessList(
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (id, title, count) in [
                    (_Filter.all, 'All'.t, all.length + invites.length),
                    (_Filter.attention, 'Needs attention'.t, due.length),
                    (_Filter.invites, 'Invites'.t, invites.length),
                  ])
                    GlacierPressable(
                      key: ValueKey('access-filter-${id.name}'),
                      semanticLabel: '$title · $count',
                      onPressed: () => setState(() => filter = id),
                      builder: (context, state) => Container(
                        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(t.radius('md')),
                          color: filter == id
                              ? t.color('app-accent').withValues(alpha: .15)
                              : t.color(state.focused ? 'app-paper-3' : 'app-paper-2'),
                        ),
                        child: Text(
                          '$title · $count',
                          style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color(filter == id ? 'app-accent' : 'app-ink-2')),
                        ),
                      ),
                    ),
                ],
              ),
              if (visible.isNotEmpty)
                PaneSection(
                  title: 'Circle passes',
                  children: [
                    for (final p in visible)
                      SettingRow(
                        key: ValueKey('member-pass-${p.circle.seed}'),
                        icon: CircleRowFace(circle: p.circle, size: 34),
                        label: p.circle.name,
                        hint: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.summary,
                              style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color(p.needsAttention ? 'app-accent' : 'app-ink-2')),
                            ),
                            if (p.pay != null && !p.exempt) Text(payWords(p.pay!)),
                          ],
                        ),
                        onPress: () => push<void>(context, (_) => MemberPassPage(seed: p.circle.seed, fromHub: true)),
                      ),
                  ],
                ),
              if (offered.isNotEmpty) ...[
                Text('Invites'.t, style: pageText(t, t.fontSize('lg'), weight: 'semibold')),
                for (final i in offered)
                  if (i.later)
                    CircleInviteRow(invite: i, onJoin: () => join(i), onDismiss: () => cs.dismissInvite(i.seed))
                  else
                    CircleInviteCard(invite: i, onJoin: () => join(i), onLater: () => cs.laterInvite(i.seed)),
              ],
              if (visible.isEmpty && offered.isEmpty)
                SettingsCallout(
                  child: Text(switch (filter) {
                    _Filter.attention => 'No passes need attention.'.t,
                    _Filter.invites => 'No pending invites.'.t,
                    _Filter.all => 'No Circle passes yet.'.t,
                  }),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _AccessList extends StatelessWidget {
  const _AccessList({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 710),
        child: ListView.separated(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(3), t.space(4), t.space(6) + MediaQuery.paddingOf(context).bottom),
          itemCount: children.length,
          itemBuilder: (context, index) => children[index],
          separatorBuilder: (context, index) => SizedBox(height: t.space(4)),
        ),
      ),
    );
  }
}

void openMemberPass(BuildContext context, Circle c) {
  if (StoreBuild.on) return;
  push<void>(context, (_) => MemberPassPage(seed: c.seed));
}

class MemberPassPage extends StatelessWidget {
  const MemberPassPage({super.key, required this.seed, this.fromHub = false});
  final bool fromHub;
  final String seed;

  @override
  Widget build(BuildContext context) {
    final cs = Circles.instance;
    final t = context.tokens;
    return GhostPage(
      title: 'My access',
      body: _WatchAccess(
        circles: cs,
        builder: (context) {
          final c = cs.bySeed(seed), me = cs.signer?.id;
          if (c == null || me == null || StoreBuild.on) return const SizedBox.shrink();
          final status = _MemberPass(c, cs, me);
          final p = status.pay;
          final owner = me == c.manifest.ownerId;
          final own = Wallet.instance.own;
          final verify =
              p != null && !status.exempt && paidCirclesHere && own != null && (p.billsPosts || (status.until != -1 && (!status.active || !p.forever)));
          final confirmed = verify ? PaidAccess.instance.heldTerms(p) : null;
          final changed =
              confirmed != null &&
              (confirmed.payee.toLowerCase() != p!.owner.toLowerCase() ||
                  confirmed.price != p.price ||
                  confirmed.postPrice != p.postPrice ||
                  confirmed.periodDays != p.periodDays);
          final canPay = !verify || (confirmed != null && !changed);
          return _AccessList(
            children: [
              Row(
                children: [
                  CircleRowFace(circle: c, size: 48),
                  SizedBox(width: t.space(3)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.name, style: pageText(t, t.fontSize('xl'), weight: 'bold')),
                        Text(status.summary, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
                      ],
                    ),
                  ),
                ],
              ),
              if (p != null && !status.exempt) ...[
                _TermsBox(
                  title: payWords(p),
                  detail: [
                    if (!p.sellsAccess) 'Free to read'.t,
                    if (p.sellsAccess && !p.forever && status.active) 'Extensions start when your current pass ends.'.t,
                    if (p.billsPosts) 'Announcement replies are free.'.t,
                  ].join(' '),
                ),
                if (paidCirclesHere && own == null)
                  PairButton(label: 'Set up your Uplink wallet'.t, icon: LucideMore.wallet, onPressed: () => push<void>(context, (_) => const WalletScreen())),
                if (verify && Wallet.instance.usingOwn) _PassBalance(key: ValueKey((own.address, status.until, status.left))),
                if (!canPay) SettingsCallout(child: Text(changed ? 'The price has changed. Refresh access before paying.'.t : 'Checking price…'.t)),
                if (!canPay || status.checking || (status.billed && status.left == null && own != null && paidCirclesHere))
                  _RefreshPass(pass: status, verify: verify),
                if (canPay && (own != null || !paidCirclesHere) && p.sellsAccess && !status.checking && status.until != -1 && (!status.active || !p.forever))
                  PaidCircleCard(key: ValueKey(('read', p, me)), circle: c, reading: false, renew: status.active),
                if (canPay && status.reads && status.billed && (status.left != null || !paidCirclesHere))
                  PaidCircleCard(key: ValueKey(('post', p, me)), circle: c, reading: true, add: status.left != BigInt.zero, leaving: status.leaving),
              ],
              if (p == null && c.manifest.extra['pay'] != null) const SettingsCallout(child: Tr('Ask the owner to update the access terms.')),
              if (p != null && p.billsPosts) PostBalancesSection(seed: seed),
              if (owner && paidCirclesHere)
                SettingRow(
                  key: const ValueKey('member-pass-owner'),
                  label: 'Manage pricing',
                  icon: AppIcon(Lucide.settings, size: 18),
                  onPress: () => openCircleSettingsFull(context, c.seed, section: CircleSettingsSection.paid),
                ),
              if (c.spaces.isNotEmpty && p != null)
                PaneSection(
                  title: 'Spaces',
                  children: [
                    for (final space in c.spaces)
                      SettingRow(
                        label: space.name,
                        icon: AppIcon(status.reads || c.channelOf(space).blend ? Lucide.hash : Lucide.lock, size: 17),
                        hint: Text(
                          c.channelOf(space).blend
                              ? 'Separate blend access'.t
                              : !status.reads
                              ? status.reading
                              : status.billed && !cs.isReadOnly(c.channelOf(space))
                              ? _postPrice(p)
                              : cs.isReadOnly(c.channelOf(space))
                              ? 'Announcement replies are free.'.t
                              : 'No post charge'.t,
                        ),
                      ),
                  ],
                ),
              if (!fromHub)
                SettingRow(
                  label: 'All passes and invites',
                  icon: AppIcon(Lucide.ticket, size: 18),
                  onPress: () => push<void>(context, (_) => const MyAccessPage()),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _PassBalance extends StatefulWidget {
  const _PassBalance({super.key});
  @override
  State<_PassBalance> createState() => _PassBalanceState();
}

class _PassBalanceState extends State<_PassBalance> {
  late final _balance = Wallet.instance.balance(OwnChain.chain, asset: WalletAsset.stardust);
  @override
  Widget build(BuildContext context) => FutureBuilder<BigInt?>(
    future: _balance,
    builder: (context, snapshot) => SettingRow(
      label: 'Uplink wallet',
      icon: const StardustIcon(size: 22),
      hint: snapshot.data == null ? null : Text('{n} Stardust available'.tf({'n': stardustWords(snapshot.data!)})),
      onPress: () => push<void>(context, (_) => const WalletScreen()),
    ),
  );
}

class _RefreshPass extends StatefulWidget {
  const _RefreshPass({required this.pass, required this.verify});
  final bool verify;
  final _MemberPass pass;
  @override
  State<_RefreshPass> createState() => _RefreshPassState();
}

class _RefreshPassState extends State<_RefreshPass> {
  bool busy = false, failed = false;

  Future<void> _refresh() async {
    final s = widget.pass, a = PaidAccess.instance, own = Wallet.instance.own;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      if (widget.verify) await a.terms(s.pay!, fresh: true);
      if (s.checking) {
        await a.until(s.pay!, s.me, fresh: true);
        final alias = s.circles.sameAs(s.me);
        if (alias != s.me) await a.until(s.pay!, alias, fresh: true);
      }
      if (s.billed && own != null) await a.account(s.pay!, s.me, own.address, fresh: true);
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SettingRow(
    icon: AppIcon(Lucide.refreshCw, size: 18),
    label: busy ? 'Checking…'.t : 'Refresh access'.t,
    hint: failed ? const Tr('Could not check access. Please try again.') : null,
    onPress: busy ? null : _refresh,
  );
}
