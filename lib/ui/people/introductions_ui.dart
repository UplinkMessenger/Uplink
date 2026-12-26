// Friends of friends: ask a friend to introduce you to someone they know, and answer when a friend is asked.
// Part of lib/ui/people/username_friends.dart.
part of 'username_friends.dart';

/// The page over [context]'s, and then the chat it was left for.
Future<void> openIntroductions(BuildContext context, Buddies buddies) async {
  final id = await push<String>(context, (_) => IntroductionsPage(buddies: buddies));
  if (id == null || !context.mounted) return;
  final peer = buddies.introductions.chatPeer(id);
  if (peer == null) return;
  await openReach(context, peer.shown, Reach.phone('@${peer.username}'));
}

/// The way to them: first in Contacts while there is an introduction to answer or read, and in the Add a friend drawer
/// to ask for one.
class IntroductionsRow extends StatelessWidget {
  const IntroductionsRow({super.key, required this.buddies, required this.onPress});
  final Buddies buddies;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final flow = buddies.introductions;
    final ready = flow.items.where((i) => i.connected).firstOrNull;
    return _Row(
      key: const ValueKey('introductions'),
      icon: Lucide.messageCircleQuestionMark,
      title: 'Friends of friends'.t,
      sub: flow.waiting > 0
          ? 'Waiting for your answer · ${flow.waiting}'
          : ready != null
          ? 'You can now message @${ready.username}'
          : flow.items.isNotEmpty
          ? 'View your introductions'.t
          : 'Ask friends who they know'.t,
      onPress: onPress,
      trailing: AppIcon(Lucide.chevronRight, size: 18, color: t.color('app-ink-3')),
    );
  }
}

/// Contacts on both phone and desktop. Only this device's accepted Uplink
/// friends appear in either picker. Searching never calls a directory.
class IntroductionsPage extends StatefulWidget {
  const IntroductionsPage({super.key, required this.buddies});
  final Buddies buddies;

  @override
  State<IntroductionsPage> createState() => _IntroductionsPageState();
}

class _IntroductionsPageState extends State<IntroductionsPage> {
  Introductions get flow => widget.buddies.introductions;
  bool _busy = false;
  final _text = TextEditingController();
  final _search = TextEditingController();
  final _chosen = <String>{};
  // null for the inbox, empty for a new question, otherwise the request id.
  String? _editing;
  bool _review = false;
  String? _problem;
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    _text.dispose();
    _search.dispose();
    super.dispose();
  }

  void _edit(String? id) {
    _chosen.clear();
    _text.clear();
    _search.clear();
    setState(() {
      _review = false;
      _problem = null;
      _editing = id;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await action();
      if (mounted) _edit(null);
    } catch (e) {
      if (mounted) setState(() => _problem = e is MeError ? e.message : 'Couldn’t check this introduction. Try again when connected.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _button(String label, VoidCallback? onPress, {bool primary = false}) =>
      _Pill(label: label.t, onPress: _busy ? null : onPress, filled: primary);

  Widget _title(String words) {
    final t = context.tokens;
    return Text(words, style: pageText(t, t.fontSize('md'), weight: 'semibold', height: 1.35));
  }

  Widget _line(String words) {
    final t = context.tokens;
    return Text(words, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45));
  }

  Widget _panel(List<Widget> children) {
    final t = context.tokens;
    return Container(
      decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg'))),
      padding: EdgeInsets.all(t.space(4)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: t.space(2), children: children),
    );
  }

  Widget _item(Introduction i) {
    final via = '@${i.friendName}';
    final mutual = i.role == IntroRole.mutual;
    final heading = switch (i.role) {
      IntroRole.mutual => i.offered ? 'You offered to introduce $via and @${i.candidateName}' : '$via asked you',
      IntroRole.asker => i.offered ? 'Introduction from $via' : 'You asked $via',
      IntroRole.guest => '$via wants to introduce you',
    };
    final expiry = DateTime.fromMillisecondsSinceEpoch(i.until).toLocal();
    final me = Me.instance;
    final sharedLinks = [
      if (me.shareLinks)
        for (final e in me.links.entries) '${e.key} · ${e.value}',
      for (final l in me.ownLinks) l.address,
    ];
    return _panel([
      _line(heading),
      _title(i.question),
      if (i.offered) _line(i.note),
      if (i.connected)
        _title('You and @${i.username} are now friends.')
      else if (i.needsAnswer && !mutual) ...[
        _line(
          'If you both accept, you’ll share @${flow.myName} and your public messaging key and become Uplink friends. Your usual friend profile settings will apply.',
        ),
        if (sharedLinks.isNotEmpty) ...[_line('Your profile shares these details with friends'.t), _line(sharedLinks.join('\n'))],
      ] else if (i.approved)
        _line('You accepted. You can withdraw until you’re connected.'.t)
      else if (i.offered)
        _line('Each person decides privately.'.t),
      if (!i.connected)
        _line('Expires ${expiry.month}/${expiry.day} · ${expiry.hour.toString().padLeft(2, '0')}:${expiry.minute.toString().padLeft(2, '0')}'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (i.connected)
            _button('Open chat', () => Navigator.of(context).pop(i.id), primary: true)
          else if (i.needsAnswer)
            if (mutual)
              _button('Offer an introduction', () => _edit(i.id), primary: true)
            else
              _button('Accept introduction', () => _run(() => flow.accept(i.id)), primary: true),
          _button(
            i.connected
                ? 'Dismiss'
                : i.needsAnswer
                ? 'Decline'
                : 'Withdraw',
            () => _run(() => flow.close(i.id)),
          ),
        ],
      ),
    ]);
  }

  List<Widget> _inbox(List<Introduction> items) => [
    _line('Ask selected friends privately. Each can suggest one person. Usernames stay hidden until both people accept. Declines are silent.'.t),
    Align(alignment: AlignmentDirectional.centerStart, child: _button('Ask friends', () => _edit(''), primary: true)),
    for (final i in items.where((i) => i.needsAnswer)) _item(i),
    for (final i in items.where((i) => i.connected)) _item(i),
    for (final i in items.where((i) => !i.needsAnswer && !i.connected)) _item(i),
  ];

  List<Widget> _editor(Introduction? request) {
    final asking = request == null;
    final choices = flow.choices.where((b) => b.id != request?.friend).toList();
    final selected = choices.where((b) => _chosen.contains(b.id)).toList();
    final q = _search.text.trim().toLowerCase();
    final t = context.tokens;
    final ready = selected.isNotEmpty && selected.length == _chosen.length && _text.text.trim().isNotEmpty;
    if (_review) {
      final names = selected.map((b) => '@${b.username}').join(', ');
      return [
        _title('Review before sending'.t),
        _panel([
          if (asking)
            _line('From @${flow.myName} to $names, separately.')
          else
            _line('From @${flow.myName} to @${request.friendName} and $names, separately.'),
          _title(request?.question ?? _text.text.trim()),
          if (!asking) _line(_text.text.trim()),
        ]),
        _line(
          asking
              ? 'Each friend can share your question with one friend of their own. Nobody sees who else you asked. You’ll approve each introduction separately. Requests expire after 7 days.'
                    .t
              : 'They’ll both see your note and the question. Their usernames stay private until both accept. You won’t be in their chat.'.t,
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _button(
              asking ? 'Send question' : 'Send offer',
              ready ? () => _run(() => asking ? flow.ask(_text.text, _chosen) : flow.offer(request.id, _chosen.single, _text.text)) : null,
              primary: true,
            ),
            _button('Edit', () => setState(() => _review = false)),
          ],
        ),
      ];
    }
    return [
      if (asking) _title('Who are you looking for?'.t) else ...[_line('@${request.friendName} asked'), _title(request.question)],
      GlacierInput(
        key: const ValueKey('intro-text'),
        controller: _text,
        maxLength: asking ? Introductions.maxQuestion : Introductions.maxNote,
        placeholder: asking ? 'Does anyone know a drummer?'.t : 'Why might they get along?'.t,
        ariaLabel: asking ? 'Question' : 'Note for both people',
        onChange: (_) => setState(() {}),
      ),
      _line(
        asking
            ? 'Choose up to ${Introductions.maxFriends} Uplink friends. Leave out private details.'
            : 'Choose one friend. Keep names and contact details out of the note.'.t,
      ),
      if (choices.length > 5)
        GlacierInput(controller: _search, placeholder: 'Search friends'.t, ariaLabel: 'Search friends', onChange: (_) => setState(() {})),
      if (choices.isEmpty) _line('There are no other friends on this network to choose from.'.t),
      if (selected.isNotEmpty) _line(selected.map((b) => '@${b.username}').join(', ')),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _button(
            'Review',
            ready
                ? () {
                    FocusScope.of(context).unfocus();
                    setState(() => _review = true);
                  }
                : null,
            primary: true,
          ),
          _button('Cancel', () => _edit(null)),
        ],
      ),
      for (final b in choices)
        if (q.isEmpty || '${b.shown} @${b.username}'.toLowerCase().contains(q))
          _Row(
            key: ValueKey('intro-friend-${b.id}'),
            name: b.shown,
            title: b.shown,
            sub: '@${b.username}',
            trailing: AppIcon(
              _chosen.contains(b.id) ? Lucide.circleCheck : Lucide.circle,
              size: 22,
              color: t.color(_chosen.contains(b.id) ? 'app-ink' : 'app-ink-3'),
            ),
            onPress: () => setState(() {
              if (_chosen.remove(b.id)) return;
              if (!asking) _chosen.clear();
              if (_chosen.length < Introductions.maxFriends) _chosen.add(b.id);
            }),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.buddies, Me.instance]),
    builder: (context, _) {
      final t = context.tokens;
      final items = flow.items;
      final request = items.where((i) => i.id == _editing && i.role == IntroRole.mutual && !i.offered).firstOrNull;
      return GhostPage(
        title: 'Friends of friends',
        actions: [
          if (_busy)
            Padding(
              padding: EdgeInsetsDirectional.only(end: t.space(3)),
              child: const GhostSpinner(size: 18),
            ),
        ],
        onBack: _editing == null || _busy ? null : () => _edit(null),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: t.lenOf('38rem')),
            child: ListView(
              key: ValueKey((_editing, _review)),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.all(t.space(4)),
              children:
                  [
                        if (_problem != null) _line(_problem!),
                        if (!flow.available || (_editing != null && _editing!.isNotEmpty && request == null))
                          _line('This introduction is no longer available.'.t)
                        else if (_editing == null)
                          ..._inbox(items)
                        else
                          ..._editor(request),
                      ]
                      .map(
                        (w) => Padding(
                          padding: EdgeInsets.only(bottom: t.space(3)),
                          child: w,
                        ),
                      )
                      .toList(),
            ),
          ),
        ),
      );
    },
  );
}
