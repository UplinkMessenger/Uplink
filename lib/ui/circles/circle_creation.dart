part of 'new_circle.dart';

/// A new circle: its name, colour, icon or picture, previewed; its first spaces (a texting space and a voice space to
/// start, each to rename, retype or drop); and friends to bring, sent it the moment it is made.
class NewCircleScreen extends StatefulWidget implements UsagePage {
  const NewCircleScreen({
    super.key,
    this.buddies,
    this.make,
    this.share,
    this.contacts,
    this.texts,
    this.canText,
    this.device = const CircleDevice(),
    this.pricing,
  });

  /// For a test: friends, and what makes and shares the circle (Circles' own otherwise).
  final Buddies? buddies;
  final Future<List<Someone>> Function()? contacts;
  final TextInvites? texts;
  final bool? canText;
  final CircleDevice device;
  final NewCirclePricing? pricing;
  final Future<Circle?> Function({required String name, String? hue, String icon, String? picture, List<CircleSpace>? spaces})? make;
  final Future<List<Buddy>> Function(Circle circle, List<Buddy> friends)? share;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'new/circle';

  @override
  State<NewCircleScreen> createState() => _NewCircleScreenState();
}

class _NewCircleScreenState extends State<NewCircleScreen> {
  final _name = TextEditingController();
  // The same colour each time the page opens (a random one made the page, and its pictures, differ run to run).
  String _hue = 'indigo';
  String _icon = 'users';
  String? _picture;
  // The picture chosen, with the part of it cut at full size, which goes up once the circle is there to keep it.
  CirclePick? _picked;
  // The two spaces a circle starts with (Circles.make's own): one to text in, one to talk in.
  final _spaces = [for (final d in core.screenCircleStarters()) _Draft(d.name, SpaceKind.values.byName(d.kind.name))];

  /// A drafted space's menu: rename it, make it another kind, or leave it out.
  void _spaceMenu(_Draft d) {
    showChoices(
      context,
      title: '${d.name} · ${spaceKindTitle(d.kind)}',
      choices: [
        Choice(
          'Rename',
          Lucide.pencil,
          () => askCircleWords(context, title: 'Rename ${d.name}', initial: d.name, then: (n) => setState(() => d.name = n)),
        ),
        for (final k in spaceKindsOffered)
          if (k != d.kind)
            Choice('Make it ${spaceKindTitle(k).toLowerCase()}', spaceKindIcon(k), () => setState(() => d.kind = k), hint: spaceKindBlurb(k)),
        Choice('Leave it out', Lucide.x, () => setState(() => _spaces.remove(d)), danger: true),
      ],
    );
  }

  void _addSpace() {
    showChoices(
      context,
      title: 'Add a space',
      choices: [
        for (final k in spaceKindsOffered)
          Choice(spaceKindTitle(k), spaceKindIcon(k), () => setState(() => _spaces.add(_Draft(_firstName(k), k))), hint: spaceKindBlurb(k)),
      ],
    );
  }

  /// The name a space added here starts with, by its kind.
  static String _firstName(SpaceKind k) => switch (k) {
    SpaceKind.voice => 'Voice',
    SpaceKind.text => 'Chat',
    SpaceKind.files => 'Files',
    SpaceKind.open => 'Open',
  };

  late final _invites = CircleInviteDraft(widget.buddies ?? Buddies.instance);
  late final _pricing = widget.pricing ?? NewCirclePricing();
  final _price = TextEditingController();
  final _days = TextEditingController(text: '30');
  final _post = TextEditingController();
  int _step = 0;
  bool _paid = false, _forever = false, _posting = false, _making = false, _startedContacts = false;
  bool _reviewTexts = false, _finished = false;
  Circle? _created;
  CirclePay? _terms;
  String? _wallet, _failure;
  List<core.InviteCandidate> _texts = const [];
  String _words = '', _by = '';

  bool get _canText => widget.canText ?? Sms.texts;
  bool get _charges => _paid || _posting;
  bool get _allowed => !StoreBuild.on && widget.device.paidCircles;
  String get _nameShown => core.screenCircleDraft(_name.text, 'New circle'.t);
  List<String> get _steps => ['Circle details'.t, 'Membership'.t, 'Invite people'.t, 'Review'.t];

  core.PassDraft get _draft => core.passDraft(
    access: !_paid
        ? core.AccessPrice.free
        : _forever
        ? core.AccessPrice.once
        : core.AccessPrice.period,
    price: _price.text,
    days: _days.text,
    post: _posting ? _post.text : '',
  );

  String? get _problem {
    if (!_charges) return null;
    if (!_allowed) return 'Access changed. Review the current terms.'.t;
    final draft = _draft;
    if (_posting && draft.post == '0') return 'Say a price in Stardust.'.t;
    return switch (draft.no) {
      core.PassProblem.price => 'Say a price in Stardust.'.t,
      core.PassProblem.days => 'Say how many days a payment buys, 1 to 3650.'.t,
      core.PassProblem.post => 'Say what a post costs, or leave it empty.'.t,
      core.PassProblem.free => 'Choose a price for access or for posts, or make it free.'.t,
      core.PassProblem.owner => 'Check the wallet address.'.t,
      null => null,
    };
  }

  String get _summary {
    if (!_charges) return 'Free to read and post'.t;
    if (_problem != null) return 'Check the price and duration.'.t;
    final d = _draft;
    final price = stardustWords(BigInt.parse(d.price));
    return [
      if (!_paid)
        'Free to read'.t
      else if (_forever)
        '{n} Stardust, for life'.tf({'n': price})
      else
        '{days} days for {n} Stardust'.tf({'days': '${d.days}', 'n': price}),
      if (_posting) '{n} Stardust a post'.tf({'n': stardustWords(BigInt.parse(d.post))}) else 'No post charge'.t,
    ].join(' · ');
  }

  @override
  void initState() {
    super.initState();
    for (final controller in [_name, _price, _post, _days]) {
      controller.addListener(() => setState(() => _failure = null));
    }
  }

  @override
  void dispose() {
    for (final controller in [_name, _price, _post, _days]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _go(int step) {
    if (_making || _created != null || step < 0 || step > 3) return;
    if (step > 0 && _name.text.trim().isEmpty) return;
    if (step > 1 && (_problem != null || (_charges && _pricing.wallet == null))) return;
    FocusScope.of(context).unfocus();
    if (!_startedContacts && step == 2) {
      _startedContacts = true;
      unawaited(
        _invites.load(widget.contacts ?? appInviteContacts).then((_) {
          if (mounted) setState(() {});
        }),
      );
    }
    setState(() {
      _step = step;
      _failure = null;
    });
  }

  Future<void> _make() async {
    if (_making || _finished || _problem != null || _step != 3) return;
    final picks = _invites.selected;
    final delivery = core.inviteDelivery(chosen: picks, inside: const [], confirmed: false, canText: _canText);
    setState(() {
      _making = true;
      _failure = null;
    });
    try {
      if (_charges && _terms == null) {
        final d = _draft;
        final address = _pricing.wallet;
        if (address == null) throw WalletError('Check the wallet address.'.t);
        _wallet = address;
        final raw = core.passMake(owner: address, price: d.price, days: d.days, post: d.post);
        _terms = raw == null ? null : CirclePay.read(raw);
        if (_terms == null) throw WalletError('Check the price and duration.'.t);
      }
      // Creating the circle provides the signed owner record the pass needs.
      // Never repeat creation, or share the initial free record on a paid retry.
      if (_created == null) {
        final c = await (widget.make ?? Circles.instance.make)(
          name: _name.text.trim(),
          hue: _hue,
          icon: _icon,
          picture: _picture,
          spaces: [
            for (final (i, d) in _spaces.indexed) CircleSpace.make(core.screenCircleDraft(d.name, spaceKindTitle(d.kind)), kind: d.kind, order: i),
          ],
        );
        if (!mounted) return;
        if (c == null) {
          _terms = null;
          toast(context, 'Couldn\'t make the circle: the relay server isn\'t connected yet.', tone: GlacierToastTone.danger);
          return;
        }
        _created = c;
        final picked = _picked;
        if (picked != null && picked.cut != null && widget.make == null) unawaited(sendCirclePicture(context, c, picked, quiet: true));
      }

      var c = _created!;
      if (_terms case final terms?) {
        if (!_allowed) throw WalletError('Access changed. Review the current terms.'.t);
        c = await _pricing.confirm(context, c, terms, _wallet!);
        if (!mounted) return;
        _created = c;
      }

      final rooms = _invites.buddies.roomFriends;
      final indexes = core.screenSelected([for (final b in rooms) b.id], delivery.friends);
      final friends = [for (final i in indexes) rooms[i]];
      _texts = delivery.texts;
      if (_texts.isNotEmpty) {
        _by = inviterName();
        _words = inviteText(me: _by, name: c.name, link: c.link);
      }
      _finished = true;
      final missed = friends.isEmpty ? const <Buddy>[] : await (widget.share ?? Circles.instance.share)(c, friends);
      if (!mounted) return;
      if (_texts.isEmpty) {
        toast(
          context,
          friends.isEmpty
              ? '${c.name} made'
              : '${c.name} made and shared with ${friends.length - missed.length}${missed.isEmpty ? '' : '; couldn\'t reach ${missed.map((f) => f.shown).join(', ')}'}',
        );
        return _open();
      }
      if (missed.isNotEmpty) {
        _failure = 'Couldn\'t reach {name}. Try again in a moment, or send a link.'.tf({'name': missed.map((f) => f.shown).join(', ')});
      }
      _reviewTexts = true;
    } on WalletError catch (e) {
      _failure = e.message;
    } catch (_) {
      _failure = _finished ? 'Couldn\'t make an invite'.t : 'Couldn\'t change the circle'.t;
    } finally {
      if (mounted) setState(() => _making = false);
    }
  }

  Future<void> _sendTexts(bool reviewedTexting) async {
    if (!_reviewTexts || _making || _texts.isEmpty) return;
    final c = _created!;
    // A phone can pair or disconnect while the review is open. A tap on
    // Share must never authorize an SMS, or the other way around.
    final canText = _canText;
    if (canText != reviewedTexting || _by != inviterName()) {
      setState(() => _failure = 'Access changed. Review the current terms.'.t);
      return;
    }
    final plan = core.inviteDelivery(chosen: _texts, inside: const [], confirmed: true, canText: canText);
    setState(() => _making = true);
    try {
      if (plan.action == 'send') {
        final invitation = WaitingInvite(kind: 'circle', link: c.link, name: c.name, by: _by);
        final missed = await (widget.texts ?? TextInvites()).send(
          [for (final p in plan.texts) TextInvitee(p.name, p.number!, onGhost: p.onApp)],
          invitation,
          _words,
        );
        if (!mounted) return;
        if (missed.isNotEmpty) {
          _texts = [
            for (final p in plan.texts)
              if (missed.any((m) => m.number == p.number)) p,
          ];
          _failure = 'Couldn\'t reach {name}. Try again in a moment, or send a link.'.tf({'name': missed.map((f) => f.name).join(', ')});
          return;
        }
      } else if (plan.action == 'share') {
        await Sms.instance.shareText(c.name, _words);
      }
      if (mounted) {
        _texts = const [];
        _reviewTexts = false;
        _open();
      }
    } catch (_) {
      _failure = 'Couldn\'t make an invite'.t;
    } finally {
      if (mounted) setState(() => _making = false);
    }
  }

  void _open() {
    final c = _created!;
    final shell = AppShell.maybeOf(context);
    sendOver(context, from: Places.sending, to: Places.circle(c.seed), hue: c.hue, child: CircleFace.of(c, size: 76, selected: true, ringed: false));
    if (shell != null) {
      shell.close();
      shell.openCircle(c);
    } else {
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }

  Widget _details(BuildContext context, bool wide) {
    final t = context.tokens;
    final name = _nameShown;
    final gap = SizedBox(height: t.space(5));
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (!wide) ...[
          Center(
            child: Leaving(
              id: Places.sending,
              child: CircleFace(
                key: const ValueKey('new-circle-face'),
                hue: _hue,
                icon: _icon,
                picture: _picture,
                size: 76,
                selected: _picture == null,
              ).controlMotion(context, ControlEffect.identity, value: (_hue, _icon)),
            ),
          ),
          SizedBox(height: t.space(2)),
          Text(
            name,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: pageText(t, t.fontSize('xl'), weight: 'bold'),
          ),
          gap,
        ],
        PaneSection(
          title: 'Name',
          children: [
            SettingRowBox(
              child: GlacierInput(
                controller: _name,
                placeholder: 'Circle name'.t,
                ariaLabel: 'Circle name',
                autoFocus: true,
                autoCapitalize: TextCapitalization.words,
                size: GlacierFieldSize.md,
              ),
            ),
          ],
        ),
        gap,
        PaneSection(
          title: 'Colour',
          children: [
            SettingRowBox(
              child: CircleHuePicker(value: _hue, onChanged: (h) => setState(() => _hue = h)),
            ),
          ],
        ),
        gap,
        PaneSection(
          title: 'Icon',
          children: [
            SettingRowBox(
              child: CircleIconPicker(hue: _hue, value: _icon, onChanged: (i) => setState(() => _icon = i)),
            ),
          ],
        ),
        gap,
        if (Sms.filesHere) ...[
          _hued(
            'purple',
            PaneSection(
              title: 'Picture',
              children: _pictureRows(
                context,
                picture: _picture,
                onPicked: (p) => setState(() {
                  _picked = p;
                  _picture = p.small;
                }),
                onCleared: () => setState(() {
                  _picked = null;
                  _picture = null;
                }),
              ),
            ),
          ),
          gap,
        ],
        PaneSection(
          title: 'First spaces',
          children: [
            for (final (i, d) in _spaces.indexed)
              SettingRow(
                key: ValueKey('new-circle-space-$i'),
                icon: SpaceKindBadge(kind: d.kind, size: 26),
                label: d.name,
                hint: Text(spaceKindTitle(d.kind)),
                onPress: () => _spaceMenu(d),
              ),
            _hued(
              'green',
              SettingRow(key: const ValueKey('new-circle-add-space'), icon: AppIcon(Lucide.plus, size: 18), label: 'Add a space', onPress: _addSpace),
            ),
          ],
        ),
        gap,
      ],
    );
  }

  Widget _membership(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(height: t.space(4));
    final blocked = !_allowed;
    final needsWallet = _charges && !blocked && _pricing.wallet == null;
    Widget field(TextEditingController controller, String label, String key, {bool whole = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
        SizedBox(height: t.space(2)),
        GlacierInput(
          controller: controller,
          key: ValueKey('new-circle-$key'),
          ariaLabel: label,
          inputMode: TextInputType.numberWithOptions(decimal: !whole),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(whole ? r'[0-9]' : r'[0-9.]'))],
          maxLength: whole ? 4 : 32,
        ),
      ],
    );
    Widget period(bool lifetime) {
      final on = _forever == lifetime;
      final label = lifetime ? 'Lifetime'.t : 'Fixed duration'.t;
      return GlacierPressable(
        key: ValueKey(lifetime ? 'new-circle-lifetime' : 'new-circle-period'),
        semanticLabel: label,
        onPressed: () => setState(() => _forever = lifetime),
        builder: (_, state) => Container(
          padding: EdgeInsets.all(t.space(3)),
          decoration: BoxDecoration(
            color: on || state.pressed ? t.color('app-paper-3') : t.color('app-paper-2'),
            border: Border.all(color: on ? t.color('app-ink') : t.color('app-paper-2')),
            borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : t.radius('lg')),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(label, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
              ),
              Container(
                width: 21,
                height: 21,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: on ? t.color('app-ink') : null,
                  shape: BoxShape.circle,
                  border: Border.all(color: t.color(on ? 'app-ink' : 'app-ink-3'), width: 1.5),
                ),
                child: on ? AppIcon(Lucide.check, size: 16, strokeWidth: 2.4, color: t.color('app-paper'), wash: false) : null,
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (!blocked) ...[
          GlacierSegmentedControl(
            key: const ValueKey('new-circle-membership'),
            ariaLabel: 'Reading'.t,
            fullWidth: true,
            value: _paid ? 'paid' : 'free',
            options: [
              GlacierSegmentedOption(value: 'free', label: Text('Free'.t)),
              GlacierSegmentedOption(value: 'paid', label: Text('Paid'.t)),
            ],
            onValueChange: (choice) => setState(() => _paid = choice == 'paid'),
          ),
          gap,
          if (_paid) ...[
            Row(
              children: [
                Expanded(child: period(false)),
                SizedBox(width: t.space(2)),
                Expanded(child: period(true)),
              ],
            ),
            gap,
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: field(_price, 'Price in Stardust'.t, 'price')),
                if (!_forever) ...[SizedBox(width: t.space(3)), Expanded(child: field(_days, 'Duration in days'.t, 'days', whole: true))],
              ],
            ),
            gap,
          ],
          PaneSection(
            title: 'Posting',
            children: [
              SettingRow(
                key: const ValueKey('new-circle-posting'),
                icon: AppIcon(Lucide.messageSquare, size: 18),
                label: 'Charge per post'.t,
                control: GlacierSwitch(
                  checked: _posting,
                  ariaLabel: 'Charge per post'.t,
                  onCheckedChange: (value) => setState(() => _posting = value),
                ),
              ),
              if (_posting) SettingRowBox(child: field(_post, 'Stardust a post'.t, 'post')),
            ],
          ),
          gap,
        ],
        PaneSection(
          title: 'Member preview',
          children: [
            SettingRowBox(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _problem ?? _summary,
                    key: const ValueKey('new-circle-summary'),
                    style: pageText(t, t.fontSize('md'), weight: 'semibold'),
                  ),
                  if (_posting) Tr('Announcement replies are free.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
                ],
              ),
            ),
          ],
        ),
        if (needsWallet) ...[
          gap,
          SettingsCallout(child: const Tr('Payments go to your Uplink wallet. Make one in Settings › Wallet first.')),
          gap,
          PairButton(
            key: const ValueKey('new-circle-wallet'),
            label: 'Set up your Uplink wallet'.t,
            icon: LucideMore.wallet,
            onPressed: () async {
              await push<void>(context, (_) => const WalletScreen());
              if (mounted) setState(() {});
            },
          ),
        ] else if (_charges) ...[
          gap,
          SettingsCallout(child: const Tr('Confirm pricing in your wallet before invites go out.')),
        ] else if (blocked && !StoreBuild.on && widget.device.restrictPayments) ...[
          gap,
          SettingsCallout(child: const Tr('Make a circle paid from Uplink on Android or a computer.')),
        ],
      ],
    );
  }

  Widget _review(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(height: t.space(4));
    final picks = _reviewTexts ? _texts : _invites.selected;
    final texts = picks.where((p) => p.number != null).toList();
    final users = picks.where((p) => p.id != null).toList();
    final edit = _created == null;
    Widget group(String title, List<core.InviteCandidate> recipients) => PaneSection(
      title: title,
      children: [
        for (final p in recipients)
          SettingRow(
            label: p.name,
            hint: p.number == null ? null : Text(p.number!),
            icon: AppIcon(p.number == null ? Lucide.userRound : Lucide.messageSquare, size: 18),
            control: edit ? IconTap(icon: Lucide.x, label: 'Remove'.t, onPressed: () => setState(() => _invites.remove(p.key))) : null,
          ),
      ],
    );
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (!_reviewTexts) ...[
          PaneSection(
            children: [
              SettingRow(
                icon: CircleFace(hue: _hue, icon: _icon, picture: _picture, size: 40),
                label: _nameShown,
                hint: Text(_spaces.map((d) => d.name).join(' · ')),
                onPress: edit ? () => _go(0) : null,
              ),
              SettingRow(icon: AppIcon(Lucide.users, size: 18), label: 'Membership'.t, hint: Text(_summary), onPress: edit ? () => _go(1) : null),
              SettingRow(
                icon: AppIcon(Lucide.userPlus, size: 18),
                label: 'Invite people'.t,
                hint: Text('{n} selected'.tf({'n': '${picks.length}'})),
                onPress: edit ? () => _go(2) : null,
              ),
            ],
          ),
          gap,
          if (_charges) ...[SettingsCallout(child: const Tr('Confirm pricing in your wallet before invites go out.')), gap],
          if (users.isNotEmpty) ...[group('Uplink', users), gap],
        ],
        if (texts.isNotEmpty) ...[
          if (_reviewTexts) ...[
            SettingsCallout(child: Text(_words)),
            gap,
            if (_canText) ...[
              Tr('Each person gets a separate text from your number.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
              gap,
            ],
          ] else ...[
            Tr('You can review texts separately after creating the circle.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
            gap,
          ],
          group(_canText ? 'Invite by text'.t : 'Share'.t, texts),
          gap,
        ],
        if (_failure != null) ...[
          if (!edit && !_finished) Tr('Circle created. No invitations sent.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
          Text(_failure!, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
          gap,
        ],
      ],
    );
  }

  Widget _side(BuildContext context) {
    final t = context.tokens;
    final steps = _steps;
    final hints = [
      _spaces.map((d) => d.name).join(' · '),
      _summary,
      '{n} selected'.tf({'n': '${_invites.count}'}),
      '',
    ];
    return SizedBox(
      width: 252,
      child: ListView(
        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(5)),
        children: [
          Center(
            child: Leaving(
              id: Places.sending,
              child: CircleFace(
                key: const ValueKey('new-circle-face'),
                hue: _hue,
                icon: _icon,
                picture: _picture,
                size: 76,
                selected: _picture == null,
              ),
            ),
          ),
          SizedBox(height: t.space(3)),
          Text(
            _nameShown,
            textAlign: TextAlign.center,
            style: pageText(t, t.fontSize('lg'), weight: 'bold'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          SizedBox(height: t.space(6)),
          for (final (i, label) in steps.indexed)
            Padding(
              padding: EdgeInsets.only(bottom: t.space(1)),
              child: GlacierPressable(
                key: ValueKey('circle-step-$i'),
                onPressed: _created == null && i <= _step ? () => _go(i) : null,
                builder: (context, state) => Container(
                  padding: EdgeInsets.all(t.space(3)),
                  decoration: BoxDecoration(
                    color: _step == i || state.pressed ? t.color('app-paper-2') : null,
                    borderRadius: BorderRadius.circular(t.radius('lg')),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 29,
                        height: 29,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: t.color(i == _step ? 'app-ink' : 'app-paper-3'), shape: BoxShape.circle),
                        child: i < _step
                            ? AppIcon(Lucide.check, color: t.online, size: 16)
                            : Text('${i + 1}', style: pageText(t, t.fontSize('sm'), color: t.color(i == _step ? 'app-paper' : 'app-ink'))),
                      ),
                      SizedBox(width: t.space(3)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(label, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
                            if (hints[i].isNotEmpty)
                              Text(
                                hints[i],
                                style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2')),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final t = context.tokens;
    final reviewByText = _reviewTexts && _canText;
    final canContinue =
        _reviewTexts ||
        _finished ||
        (_step == 0 ? _name.text.trim().isNotEmpty : _step == 2 || (_problem == null && (!_charges || _pricing.wallet != null)));
    final label = switch (_step) {
      0 => 'Membership'.t,
      1 => 'Invite people'.t,
      2 => 'Review circle'.t,
      _ when _reviewTexts => reviewByText ? 'Send texts'.t : 'Share'.t,
      _ when _finished => 'Open circle'.t,
      _ when _making => 'Making…'.t,
      _ when _failure != null => 'Try again'.t,
      _ when _charges => 'Review in wallet'.t,
      _ => 'Make the circle'.t,
    };
    return Padding(
      padding: EdgeInsets.symmetric(vertical: t.space(3)),
      child: Row(
        children: [
          if (_reviewTexts) ...[
            Flexible(
              child: PairButton(
                key: const ValueKey('circle-skip-texts'),
                label: 'Skip'.t,
                quiet: true,
                icon: Lucide.x,
                onPressed: _making
                    ? null
                    : () {
                        setState(() {
                          _texts = const [];
                          _reviewTexts = false;
                          _failure = null;
                        });
                        _open();
                      },
              ),
            ),
            SizedBox(width: t.space(2)),
          ],
          Expanded(
            flex: 2,
            child: PairButton(
              key: ValueKey(_reviewTexts ? 'circle-send-texts' : 'circle-make'),
              label: label,
              icon: _step < 3
                  ? Lucide.arrowRight
                  : _reviewTexts
                  ? Lucide.send
                  : Lucide.check,
              onPressed: _making || !canContinue
                  ? null
                  : _step < 3
                  ? () => _go(_step + 1)
                  : _reviewTexts
                  ? () => _sendTexts(reviewByText)
                  : _finished
                  ? _open
                  : _make,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final canGoBack = _step > 0 && _created == null;
    return PopScope(
      canPop: !_making && !canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && canGoBack && !_making) _go(_step - 1);
      },
      child: GhostPage(
        title: _reviewTexts
            ? 'Review texts'.t
            : _step == 0
            ? 'New circle'.t
            : _steps[_step],
        onBack: _making
            ? () {}
            : canGoBack
            ? () => _go(_step - 1)
            : null,
        body: ListenableBuilder(
          listenable: _invites.buddies,
          builder: (context, _) => LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 830;
              final page = switch (_step) {
                0 => _details(context, wide),
                1 => _membership(context),
                2 => CircleInvitePicker(draft: _invites, canText: _canText, onChanged: () => setState(() {})),
                _ => _review(context),
              };
              return AbsorbPointer(
                absorbing: _making,
                child: Row(
                  children: [
                    if (wide) ...[_side(context), Container(width: t.len('glacier-hairline'), color: t.color('app-rule'))],
                    Expanded(
                      child: Center(
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 690),
                          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), MediaQuery.paddingOf(context).bottom),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!wide && !_reviewTexts && box.maxHeight > 230) ...[
                                Row(
                                  children: [
                                    for (var i = 0; i < 4; i++)
                                      Expanded(
                                        child: Container(
                                          height: 5,
                                          margin: EdgeInsetsDirectional.only(end: t.space(1)),
                                          decoration: BoxDecoration(
                                            color: t.color(i <= _step ? 'app-ink' : 'app-paper-3'),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                        ),
                                      ),
                                    SizedBox(width: t.space(2)),
                                    Text('${_step + 1} / 4', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'))),
                                  ],
                                ),
                                SizedBox(height: t.space(4)),
                              ],
                              Expanded(
                                child: KeyedSubtree(key: ValueKey((_step, _reviewTexts)), child: page),
                              ),
                              _footer(context),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
