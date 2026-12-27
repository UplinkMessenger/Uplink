part of 'command_palette.dart';

/// What the search is made from, telling as it changes. Of the networks that is who is signed in, what they say has
/// changed ([InboxNetwork.changeCount]) and what Uplink keeps out of them, with the day, which the date filters go by:
/// not someone typing, which they tell of as well and no row shows.
class _Sources extends ChangeNotifier {
  _Sources() {
    _rest.addListener(notifyListeners);
    _networks = Look(Inbox.instance.changes, _there, notifyListeners);
  }

  late final Look _networks;
  final _rest = Listenable.merge([
    ConversationsScreen.searchChanges,
    Inbox.instance.switches,
    Voice.instance.messageChanges,
    Voice.instance.shape,
    // Not how far a file has got on its way: the list of files is all that is searched.
    FilesStore.instance.changes,
    Circles.instance,
  ]);

  static List<Object?> _there() => [
    for (final n in Inbox.instance.ready) ...[
      n,
      n.account,
      n.changeCount,
      n.heldIds,
      for (final kept in const ['archived', 'deleted', 'blocked']) n.localList(kept),
    ],
    DateTime.now().day,
  ];

  @override
  void dispose() {
    _networks.dispose();
    _rest.removeListener(notifyListeners);
    super.dispose();
  }
}

/// Gives the core what it searches: where there is anything to find, and the messages and files that it has not itself. It
/// follows what changes while the palette is open, or a saved search runs on its own.
class _PaletteTasks with WidgetsBindingObserver implements SearchSource {
  _PaletteTasks(this.owner);
  final CommandPaletteState owner;
  Searches? _searches;
  Searches get searches => _searches!;
  String _profile = '';
  _Sources? _sources;
  bool _paused = false;

  /// Told as well when what is searched is another.
  VoidCallback? onNews;

  /// The app's own rows and places, made anew once something is another.
  _PaletteIndex get index => _index ??= _PaletteIndex(owner);
  _PaletteIndex? _index;

  /// The place the palette looks in, which may be a chat that is in no list, as one that was put away.
  _Hit? scope;

  /// What was handed over of each place, as far as it tells whether there is anything new.
  final _handed = <String, Object>{};
  Future<VoiceChannel?>? _driving;

  /// The person's own files, once they are there.
  VoiceChannel? drive;

  void bind(AppState app) {
    final to = Searches.of(app);
    if (to == _searches) return;
    _searches == null ? WidgetsBinding.instance.addObserver(this) : _leave();
    _searches = to..addListener(_isOther);
    to.seat.searched = this;
    _profile = to.profile;
    follow();
  }

  void _leave() {
    searches.removeListener(_isOther);
    if (searches.seat.searched == this) searches.seat.searched = null;
  }

  void dispose() {
    if (_searches == null) return;
    WidgetsBinding.instance.removeObserver(this);
    _leave();
    _sources?.dispose();
    _sources = null;
  }

  /// The searches are others, or someone else's.
  void _isOther() {
    if (_profile != searches.profile) {
      _profile = searches.profile;
      _index = null;
      _handed.clear();
      _driving = drive = null;
      if (owner.widget.open) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (owner.mounted && owner.widget.open) owner.widget.onOpenChange(false);
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
    follow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state == AppLifecycleState.paused || state == AppLifecycleState.detached || state == AppLifecycleState.hidden;
    searches.core.searchRest(_paused).ignore();
    follow();
  }

  void follow() {
    if (owner.widget.open || searches.library.runs && !_paused) {
      _sources ??= _Sources()..addListener(_news);
    } else {
      _sources?.dispose();
      _sources = null;
      _index = null;
      _handed.clear();
      _driving = drive = null;
    }
  }

  void _news() {
    _index = null;
    searches.core.searchNews().ignore();
    onNews?.call();
  }

  @override
  void due(int count) {
    if (owner.mounted) toast(owner.context, '{n} reminders due in Saved searches'.tf({'n': count}));
  }

  /// It goes on for no longer than this without a frame's time for other things.
  static const _some = 2600;

  @override
  Future<bool> fill({required bool anew, required bool deep, required String? scope, required bool files}) async {
    if (!owner.mounted) return false;
    if (anew) _handed.clear();
    final index = this.index, running = searches.core, profile = _profile;
    bool isOver() => !owner.mounted || _sources == null || profile != _profile;
    final aside = this.scope;
    final places = [
      for (final it in index.destinations)
        if (it.searchable && index.isThere(it)) (it, _place(it)),
      if (aside != null && aside.id == scope && index.at(aside.id) == null) (aside, _place(aside, isAside: true)),
    ];
    final there = {for (final (it, _) in places) it.id}, mine = files && myFilesHere();
    _handed.removeWhere((name, _) => !there.contains(name));
    await running.searchPlaces(
      you: 'You'.t,
      blocked: [for (final n in Inbox.instance.ready) (network: n.id, who: n.localList('blocked').toList())],
      places: [for (final (_, it) in places) it, if (mine) _myFiles],
    );
    var watch = owner.scanStopwatch()..start();
    final some = <core.SearchContent>[], linked = <core.SearchLinked>[];
    Future<void> give() async {
      if (some.isNotEmpty) await running.searchHand(some);
      if (linked.isNotEmpty && !isOver()) await running.searchLinked(linked, 'This message is encrypted and this device has no key for it yet.');
      some.clear();
      linked.clear();
    }

    for (final (it, _) in places) {
      if (isOver()) return false;
      final more = deep || it.id == scope, chat = it.chat, n = it.network;
      final network = n is LinkedAccount ? n.inCore(running) : null;
      if (network != null && n != null && chat != null) {
        final deleted = n.localList('deleted_msg_${chat.id}');
        final stamp = (it.account, n.stampFor(chat.id), chat.date, chat.unread, chat.title, more, deleted);
        if (_handed[it.id] == stamp) continue;
        _handed[it.id] = stamp;
        linked.add((
          place: it.id, network: network, chat: chat.id, deep: more, unread: chat.unread,
          deleted: deleted.toList(), latest: _preview(chat),
        ));
      } else if (n != null && chat != null && !n.holds(chat.id)) {
        final history = await n.shownOnceHeld(chat.id, newest: more ? 200 : 30);
        if (isOver()) return false;
        some.add((place: it.id, messages: _network(history, chat, deep: more)));
      } else if (_said(it, deep: more) case final said?) {
        some.add((place: it.id, messages: said));
      }
      if (linked.length < 12 && watch.elapsedMicroseconds < _some) continue;
      await give();
      await Future<void>.delayed(const Duration(milliseconds: 4));
      watch = owner.scanStopwatch()..start();
    }
    await give();
    if (isOver()) return false;
    if (mine) {
      // It can't be had while the device is offline.
      final found = await (_driving ??= Drive.mine()).catchError((_) => _driving = null);
      if (isOver()) return false;
      if ((drive = found) case final drive?) await running.searchHand([(place: _myFiles.name, messages: _files(drive))]);
    }
    return ConversationsScreen.live?.searchReady ?? false;
  }

  @override
  Future<List<core.SearchMessage>> thread(String place, {required bool near}) async {
    final it = index.at(place) ?? (scope?.id == place ? scope : null), chat = it?.row.conversation;
    if (chat == null) return const [];
    final messages = await Sms.instance.messages(chat.id, localOnly: near);
    return [
      for (final m in messages)
        if (m.body.trim().isNotEmpty || m.attachments.isNotEmpty) _sms(chat, m),
    ];
  }

  static core.SearchMessage _sms(Conversation chat, Message m) {
    final person = chat.group ? chat.people.where((p) => p.address == m.address).firstOrNull : chat.people.firstOrNull;
    return _message(
      m.key,
      m.date,
      m.body,
      who: m.outgoing ? 'self' : person?.address ?? m.address,
      name: m.outgoing ? '' : person?.label ?? m.address,
      files: [for (final a in m.attachments) a.name ?? ''],
      hasImage: m.attachments.any((a) => a.isImage),
      unread: !m.read && !m.outgoing,
      isApart: m.notice != null || m.missing != null,
    );
  }

  static core.SearchMessage _message(
    String key,
    DateTime at,
    String text, {
    String who = '',
    String name = '',
    List<String> files = const [],
    bool hasImage = false,
    bool unread = false,
    bool isApart = false,
  }) {
    final names = files.join(' ').trim();
    return (
      key: key,
      at: at.millisecondsSinceEpoch,
      who: who,
      name: name,
      text: text.trim().isNotEmpty ? text : names.isEmpty ? 'File'.t : names,
      files: files,
      hasImage: hasImage,
      unread: unread,
      isApart: isApart,
      isFile: false,
    );
  }

  static const _uplink = 'uplink';
  static final core.SearchPlace _myFiles = (
    name: '', title: '', chat: null, room: null, me: '', seed: '', network: _uplink, networkName: 'Uplink', account: '',
    isConversation: false, isGroup: false, group: null, people: const [], tag: null, readTo: 0, unread: false, isApart: false, isAside: false,
  );

  static core.SearchPlace _place(_Hit it, {bool isAside = false}) {
    final c = it.row.conversation, space = it.row.channel, chat = it.chat, n = it.network, list = ConversationsScreen.live;
    final section = c != null ? list?.searchSection(c.id) : chat != null ? list?.chatSection('${n!.id}:${chat.id}') : null;
    final sms = c != null && c.groupId == null && !c.people.any((p) => p.address.startsWith('@'));
    return (
      name: it.id,
      title: it.title,
      chat: c != null && _isKept(c) ? c.id : null,
      room: space != null && space.hangout && space.kind != SpaceKind.files ? space.chatRoom : null,
      me: space == null ? '' : Voice.instance.heldHangout(space)?.me ?? Net.instance.id ?? '',
      seed: space?.seed ?? '',
      network: n?.id ?? (sms ? 'sms' : _uplink),
      networkName: n?.name ?? (sms ? 'SMS' : 'Uplink'),
      account: it.account,
      isConversation: c != null,
      isGroup: c?.group ?? chat?.group ?? false,
      group: c?.groupId,
      people: [
        for (final p in c?.people ?? const <Person>[]) (address: p.address, name: p.label),
        if (chat != null && !chat.group) (address: chat.id, name: chat.title),
      ],
      tag: section == null ? null : (field: core.SearchField.tag, id: 'auto:${section.id}', label: section.section.label.t),
      readTo: space == null ? 0 : Voice.instance.readMarks[space.seed] ?? 0,
      unread: c?.unread ?? false,
      isApart: (c?.blocked ?? false) || (chat?.service ?? false) || n != null && it.account.isEmpty,
      isAside: isAside,
    );
  }

  /// Whether it is of the core's own conversations, whose messages that has.
  static bool _isKept(Conversation c) => UsernameChats.app?.ownsThread(c.id) ?? false;

  /// What the core has not of a place. Null where that is nothing, or nothing new.
  List<core.SearchMessage>? _said(_Hit it, {required bool deep}) {
    final c = it.row.conversation, space = it.row.channel, chat = it.chat, n = it.network;
    if (space?.kind == SpaceKind.files) return _files(space!);
    // The core takes in what an earlier version kept of a space once it is asked for.
    if (space != null) Voice.instance.messagesIn(space);
    if (c != null) {
      final said = _isKept(c) ? null : c.snippet;
      return _new(it.id, (said, c.date, c.unread, c.draft), () {
        final from = c.unread && !c.group ? c.people.firstOrNull : null;
        return [
          if (said != null && said.trim().isNotEmpty)
            _message('latest', c.date, said, who: from?.address ?? '', name: from?.label ?? '', unread: c.unread),
          if (c.draft case final draft? when draft.trim().isNotEmpty) _message('draft', c.date, draft),
        ];
      });
    }
    if (chat == null || n == null) return null;
    return _new(it.id, (it.account, n.stampFor(chat.id), chat.date, chat.unread, chat.title, deep), () => _network(n.shownMessages(chat.id), chat, deep: deep));
  }

  List<core.SearchMessage>? _new(String place, Object stamp, List<core.SearchMessage> Function() read) {
    final had = _handed[place];
    if (had == stamp) return null;
    final all = read();
    if (all.isEmpty && had == null) return null;
    _handed[place] = stamp;
    return all;
  }

  static core.SearchMessage? _preview(InboxChat chat) {
    if (chat.snippet.trim().isEmpty) return null;
    final (who, by) = chat.lastFromMe ? ('self', '') : chat.group ? ('', '') : (chat.id, chat.title);
    return _message('latest', chat.date, chat.snippet, who: who, name: by, unread: chat.unread > 0);
  }

  static List<core.SearchMessage> _network(List<InboxMessage> history, InboxChat chat, {required bool deep}) {
    if (history.isEmpty) return [?_preview(chat)];
    final (them, name) = chat.group ? ('', '') : (chat.id, chat.title);
    var unread = chat.unread;
    return [
      for (final m in history.reversed.take(deep ? 200 : 30))
        if (m.shownText.trim().isNotEmpty || m.media.isNotEmpty)
          _message(
            m.id,
            m.date,
            m.shownText,
            who: m.mine ? 'self' : m.senderId.isNotEmpty ? m.senderId : them,
            name: m.mine ? '' : m.sender.isNotEmpty ? m.sender : name,
            files: [for (final a in m.media) a.name ?? ''],
            hasImage: m.media.any((a) => a.kind == 'photo' || a.kind == 'sticker'),
            unread: !m.mine && unread-- > 0,
            isApart: m.event || m.state == 'failed' || m.state == 'sending',
          ),
    ];
  }

  static List<core.SearchMessage> _files(VoiceChannel space) => [
    for (final f in FilesStore.instance.of(space).files.values)
      (
        key: 'file:${space.seed}:${f.id}',
        at: f.when.millisecondsSinceEpoch,
        who: f.by,
        name: f.byName,
        text: f.name,
        files: ['${f.folder ?? ''} ${f.mime}'],
        hasImage: f.kind == FileKind.image,
        unread: false,
        isApart: false,
        isFile: true,
      ),
  ];
}

/// The digest is a list of current source references. Opening it uses the
/// same access checks and result navigation as a normal palette search.
class SearchDigestStrip extends StatelessWidget {
  const SearchDigestStrip({super.key});
  @override
  Widget build(BuildContext context) {
    final searches = Searches.of(AppState.of(context));
    return ListenableBuilder(
      listenable: searches,
      builder: (context, _) {
        final shell = AppShell.maybeOf(context), digest = searches.library.digest;
        if (digest == 0 || shell == null) return const SizedBox.shrink();
        final label = 'Saved searches · {n} items'.tf({'n': digest});
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: GlacierPressable(
            semanticLabel: label,
            onPressed: () => shell.quickSwitch(search: ChatSearch.digest()),
            builder: (context, state) => Row(
              children: [
                const AppIcon(Lucide.bookmark, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(label, style: pageText(context.tokens, 14, weight: 'medium')),
                ),
                const AppIcon(Lucide.chevronRight, size: 16),
              ],
            ),
          ),
        );
      },
    );
  }
}
