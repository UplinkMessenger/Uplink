// What the command palette can find, gathered into one index, and searches that start inside a chat, space or folder.
// Part of lib/ui/command_palette/command_palette.dart. It reads only what is already on this device.
part of 'command_palette.dart';

enum _Kind {
  all(label: 'All'),
  people(label: 'People'),
  spaces(label: 'Spaces'),
  messages(label: 'Messages'),
  files(label: 'Files'),
  plugins(label: 'Plugins'),
  actions(label: 'Actions');

  const _Kind({required this.label});
  final String label;
}

/// Explicit search scopes also work for archived chats absent from the palette.
class ChatSearch {
  ChatSearch._(this._source);
  factory ChatSearch.digest() => ChatSearch._(_Hit.destination(PaletteRow._label(CommandDescriptor(id: 'quick:digest', label: 'TL;DR'.t))));
  final _Hit _source;

  static Choice? _choice(BuildContext context, _Hit hit, ValueChanged<String>? jump) {
    final shell = AppShell.maybeOf(context);
    if (shell == null) return null;
    hit.jump = jump;
    return Choice(hit.row.channel == null ? 'Search in this chat' : 'Search this space',
        Lucide.search, () => shell.quickSwitch(search: ChatSearch._(hit)));
  }

  static Choice? text(BuildContext context, Conversation c, VoidCallback open, {ValueChanged<String>? jump}) =>
      _choice(context, _Hit.destination(PaletteRow(CommandDescriptor(id: 'c:${c.id}', label: c.title), open, conversation: c)), jump);

  static Choice? inbox(BuildContext context, InboxNetwork n, InboxChat chat, {ValueChanged<String>? jump}) =>
      _choice(context, _Hit.inbox(n, chat, context), jump);

  static Choice? space(BuildContext context, VoiceChannel channel, ValueChanged<String> jump) =>
      _choice(context, _Hit.destination(PaletteRow._label(CommandDescriptor(id: 'space:${channel.seed}', label: channel.name),
          channel: channel)), jump);

  static ChatSearch members(BuildContext context, Circle circle) {
    final row = PaletteRow._label(CommandDescriptor(id: 'circle:${circle.seed}', label: circle.name), circle: circle);
    return ChatSearch._(_Hit(row, _Kind.people, '', path: [circle.name], results: (parent) sync* {
      for (final person in circlePeople(circle, includeVoice: true)) {
        final roles = circle.manifest.rolesOf(person.id).map((role) => role.name);
        final words = {...memberSearchTerms(person), ...roles};
        final entry = PaletteRow(
          CommandDescriptor(id: 'member:${circle.seed}:${person.id}', label: person.name, keywords: words.join(' ')),
          () { if (context.mounted) circlePersonMenu(context, circle, person); },
          icon: Lucide.userRound,
        );
        final role = person.owner || person.admin ? person.role.t : person.roleName ?? 'Member'.t;
        final presence = person.here ? 'Online'.t : 'Offline'.t;
        yield _Hit(entry, _Kind.people, '$role · $presence', note: person.status, parent: parent, member: person);
      }
    }));
  }

  /// A circle-wide file search uses only its locally available file listings.
  static ChatSearch _circleFiles(BuildContext context, Circle circle) {
    final row = PaletteRow._label(CommandDescriptor(id: 'circle:${circle.seed}', label: circle.name), circle: circle);
    return ChatSearch._(_Hit(row, _Kind.files, '', path: [circle.name], results: (parent) sync* {
      for (final channel in circle.channels.where((c) => c.kind == SpaceKind.files)) {
        for (final f in FilesStore.instance.of(channel).files.values) {
          yield _Hit.storedFile(context, channel, f, channel.name, parent: parent);
        }
      }
    }));
  }

  /// Use the open browser's store and keep its current folder and type filter.
  static ChatSearch files(BuildContext context, VoiceChannel channel, FilesStore store, {
    String? folder,
    FileKind? kind,
    required ValueChanged<String> openFolder,
  }) {
    final circle = Circles.instance.circleOf(channel);
    final row = PaletteRow._label(CommandDescriptor(id: 'space:${channel.seed}', label: channel.name),
        channel: channel, circle: circle);
    return ChatSearch._(_Hit(row, _Kind.files, '', path: [
      if (circle != null) circle.name,
      if (circle == null || channel.name != 'Files'.t || folder != null) channel.name,
      ...SpaceFile.folderNames(folder),
      if (kind != null) kind.plural.t,
    ], results: (parent) sync* {
      final space = store.of(channel);
      final files = folder == null ? space.files.values : space.filesUnder(folder);
      for (final f in files) {
        if (kind != null && kind != f.kind) continue;
        yield _Hit.storedFile(context, channel, f, channel.name, parent: parent, store: store);
      }
      if (kind != null) return;
      for (final dir in folder == null ? space.folders : space.foldersUnder(folder)) {
        final entry = PaletteRow(
          CommandDescriptor(id: 'folder:${channel.seed}:$dir', label: SpaceFile.folderName(dir), keywords: dir),
          () { if (context.mounted) openFolder(dir); },
          icon: Lucide.folder,
        );
        yield _Hit(entry, _Kind.files, 'Folder'.t, note: dir, parent: parent);
      }
    }));
  }
}

class _Hit {
  _Hit(
    this._row,
    this.kind,
    this.detail, {
    this.note = '',
    this.by = '',
    this.date,
    this.parent,
    this.file,
    this.network,
    this.chat,
    this.path = const [],
    this.results,
    this.member,
    this.authorId = '',
    this.senderId = '',
    this.unread = false,
    this.attachment = false,
    this.image = false,
    this.draft = false,
    this.eligible = true,
    this.stampKey,
  }) : account = network?.account ?? '';

  final String authorId;

  /// Whose message it is, by the id a block goes by: [authorId] is the chat's in a chat of two.
  final String senderId;
  final bool unread, attachment, image, draft, eligible;
  final String? stampKey;
  final String account;
  late final String placeId = paletteId([
    id,
    account,
    if (row.conversation case final c?) ...[c.groupId, for (final p in c.people) p.address],
  ]);
  late final String ref = paletteId([
    parent?.placeId,
    id.startsWith('msg:') ? 'message' : 'file',
    stampKey ?? (file == null ? title : id),
    date?.millisecondsSinceEpoch,
  ]);
  String? get thread => parent?.row.conversation == null ? null : parent!.placeId;
  SearchTarget get target => (ref: ref, at: date!.millisecondsSinceEpoch, thread: thread);
  bool get content => kind == _Kind.messages || file != null;
  late final bool canKeep =
      content &&
      !draft &&
      eligible &&
      parent?.row.conversation?.blocked != true &&
      parent?.chat?.service != true &&
      (parent?.network == null || parent!.account.isNotEmpty) &&
      (file != null || core.signInCode(title) == null && !packMayHoldCode(title));

  final CirclePerson? member;
  final List<String> path;
  final Iterable<_Hit> Function(_Hit parent)? results;
  // Scope-specific results never enter the global contact or file index.
  late final List<_Hit>? local = results?.call(this).toList();

  final PaletteRow? _row;
  PaletteRow get row => _row!;
  ValueChanged<String>? jump;
  final _Kind kind;
  final String detail, note, by;
  final DateTime? date;
  final _Hit? parent;
  final SpaceFile? file;
  final InboxNetwork? network;
  final InboxChat? chat;

  String get id => row.id;
  String get title => row.command.label;
  bool get enabled => row._action != null && !row.command.disabled;
  bool get searchable => row.conversation != null || row.channel != null || row.circle != null || chat != null;
  String get label => switch (kind) {
    _Kind.people => member == null ? 'Person'.t : 'Member'.t,
    _Kind.spaces => row.circle != null && row.channel == null ? 'Circle'.t : 'Space'.t,
    _Kind.messages => 'Message'.t,
    _Kind.files => id.startsWith('folder:') ? 'Folder'.t : 'File'.t,
    _Kind.plugins => 'Plugins'.t,
    _ => '',
  };
  String get verb => id.startsWith('quick:')
      ? 'Select'.t
      : switch (kind) {
          _Kind.people => member == null ? 'Open chat'.t : 'View profile'.t,
          _Kind.spaces => row.circle != null && row.channel == null ? 'Open circle'.t : 'Open space'.t,
          _Kind.messages => parent?.chat == null || parent?.jump != null ? 'Jump to message'.t : 'Open chat'.t,
          _Kind.files => id.startsWith('folder:') ? 'Open folder'.t : 'Open file'.t,
          _Kind.plugins => 'Open'.t,
          _ => id.startsWith('go:') || id.startsWith('settings:') ? 'Open'.t : 'Run command'.t,
        };

  String get keywords => row.command.keywords ?? '';
  late final String _messageKeywords = '$title ';
  String get _search => fold('$title\n$detail\n$keywords');
  core.SearchRow get fields => foundBy(fold(title), about: _search, title: title, group: kind.index, at: date?.millisecondsSinceEpoch ?? 0);

  core.SearchMessage get message => (at: date?.millisecondsSinceEpoch ?? 0, title: title, about: '$detail\n$keywords');

  factory _Hit.storedFile(
    BuildContext context,
    VoiceChannel channel,
    SpaceFile f,
    String source, {
    bool fromChat = false,
    _Hit? parent,
    FilesStore? store,
  }) {
    final row = PaletteRow(
      CommandDescriptor(id: 'file:${channel.seed}:${f.id}', label: f.name, keywords: '$source ${f.folder ?? ''} ${f.byName} ${f.mime}'),
      () {
        if (context.mounted) openSpaceFile(context, channel, f, store: store, chat: fromChat);
      },
      icon: Lucide.file,
    );
    return _Hit(
      row,
      _Kind.files,
      '$source · ${fileSize(f.size)}',
      note: f.folder ?? '',
      by: f.byName,
      authorId: f.by,
      file: f,
      attachment: true,
      image: f.kind == FileKind.image,
      parent: parent,
      date: f.when,
    );
  }

  factory _Hit.destination(PaletteRow row) {
    final c = row.conversation, channel = row.channel, circle = row.circle;
    if (c != null) {
      final who = c.people.map((p) => c.group ? p.label : p.address).join(', ');
      return _Hit(row, c.group ? _Kind.spaces : _Kind.people, who, date: c.date, note: FileCard.preview(c.snippet));
    }
    if (row.person != null) return _Hit(row, _Kind.people, row.person!.address);
    if (channel != null) {
      final location = [if (circle != null) circle.name, channel.kind.label.t].join(' · ');
      return _Hit(row, _Kind.spaces, location);
    }
    if (circle != null) return _Hit(row, _Kind.spaces, 'Circle'.t, note: circle.channels.map((v) => v.name).take(6).join(' · '));
    return _Hit(row, _Kind.actions, row.command.detail ?? '');
  }

  static _Hit inbox(InboxNetwork network, InboxChat c, BuildContext context) {
    final row = PaletteRow(
      CommandDescriptor(id: 'inbox:${network.id}:${c.id}', label: c.title, keywords: network.name),
      () => openInboxChat(context, network, c),
      person: Person(address: '${network.id}:${c.id}', name: c.title, photo: c.avatar),
    );
    return _Hit(row, c.group ? _Kind.spaces : _Kind.people, network.name, chat: c, network: network, date: c.date, note: c.snippet);
  }
}

/// Most messages never reach the visible top 60. Keep their data without a
/// command, closure or palette row until Flutter needs to present one.
class _MessageHit extends _Hit {
  _MessageHit(
    this.id,
    this.title,
    this.key,
    this.filenames,
    _Hit source,
    String who, {
    required super.date,
    required super.authorId,
    required super.senderId,
    required super.unread,
    required super.attachment,
    required super.image,
    required super.draft,
    required super.eligible,
    required super.stampKey,
  }) : super(
         null,
         _Kind.messages,
         who.isEmpty || who == source.title ? source.title : '$who · ${source.title}',
         by: who,
         parent: source,
       );

  @override
  final String id;
  @override
  final String title;
  final String? key;
  final String filenames;

  @override
  String get keywords => filenames.isEmpty ? parent!._messageKeywords : '${parent!.title} $filenames';

  @override
  late final PaletteRow row = PaletteRow(
    CommandDescriptor(id: id, label: title, keywords: keywords),
    _open,
    icon: Lucide.messageSquare,
  );

  void _open() {
    final source = parent!, target = source.row;
    final message = key;
    if (message != null && source.jump != null) return source.jump!(message);
    if (message != null && source.chat == null) {
      final channel = target.channel;
      final chat = channel == null ? Snoozed.text(target.conversation!.id) : Snoozed.space(channel.room);
      Snoozed.instance.showOnOpen(chat, message);
    }
    target.run();
  }
}

/// A session lives for one opening. Enumerate existing local data only, never
/// subscribe to a space, download a file or fetch a chat just to rank a name.
class _PaletteIndex {
  _PaletteIndex(this.owner, {this.after});
  final int? after;
  final CommandPaletteState owner;
  final List<_Hit> destinations = [];
  final List<_Hit> actions = [];
  late final plugins = [for (final row in owner._pluginRows()) _Hit(row, _Kind.plugins, row.command.detail ?? '')];
  final List<_Hit> recent = [];
  final Map<String, _Hit> _files = {};
  final Map<String, _Hit> _messages = {};
  final Set<String> _indexed = {};
  bool _scanned = false;
  bool deep = false;

  /// Whether messages and files were asked of it ([prepare]) since this was last put back.
  bool asked = false;
  int total = 0;
  final _marks = Voice.instance.readMarks;
  final _senders = <(String, String?, String), String>{};
  final _resolved = <String>{};
  int generation = 0;

  // generation belongs to the scan timers. A worker also needs to distinguish
  // overlapping indexes and same-sized replacements within the same scan.
  static int _nextRevision = 0;
  int? _revision;
  int get revision => _revision ??= ++_nextRevision;
  bool resolving = false, resolved = false;
  Iterable<_Hit> missingThreads(Set<String> refs) sync* {
    final missing = {
      for (final ref in refs)
        if (library.threads.containsKey(ref)) ref,
    };
    if (missing.isEmpty) return;
    for (final h in content) {
      if (h.thread != null) missing.remove(h.ref);
    }
    final places = missing.map((ref) => library.threads[ref]).toSet();
    for (final h in destinations) {
      if (h.row.conversation != null && places.contains(h.placeId) && _resolved.add(h.placeId)) yield h;
    }
  }

  // Pull back only items the user has kept. Other scoped messages must
  // never leak into global results, filters, or automatic rules.
  void restoreKept(_Hit source, List<Message> messages) {
    final local = _PaletteIndex(owner)..addThread(source, messages);
    for (final h in local.content) {
      if (library.threads[h.ref] != source.placeId || !available(h)) continue;
      if (h.file == null) {
        if (_messages['msg:${source.id}:latest']?.ref != h.ref) _messages[h.id] = h;
      } else {
        _files[h.id] = h;
      }
    }
    invalidate();
  }

  FacetIndex<_Hit>? _facets;
  SearchLibrary get library => owner._tasks.library;
  List<_Hit>? _backlog;
  int _cursor = 0;
  DateTime _day = DateTime.now();

  void invalidate() {
    _revision = null;
    _facets = null;
    _backlog = null;
    _cursor = 0;
  }

  // Materialize filter metadata on demand. A plain-text search may already
  // have visited thousands of items before the user opens their first picker.
  void ensureFacets() {
    if (_facets != null) return;
    _day = DateTime.now();
    _facets = FacetIndex<_Hit>();
    _backlog = content.toList(growable: false);
    _drain();
  }

  void _drain() {
    final rows = _backlog;
    if (rows == null) return;
    final watch = owner.scanStopwatch()..start();
    while (_cursor < rows.length) {
      _record(rows[_cursor++]);
      if (watch.elapsedMicroseconds >= 2600) return;
    }
    _backlog = null;
    _cursor = 0;
  }

  void _record(_Hit h) {
    if (_facets != null && visible(h)) _facets!.add(h, metadata(h, _day));
  }

  void load([Future<void> Function(_Hit)? searchIn]) {
    final list = ConversationsScreen.live;
    final ids = <String>{};
    for (final row in owner._people(list, const [], limit: false, after: after)) {
      if (searchIn == null && row.conversation == null && row.channel == null) continue;
      if (ids.add(row.id)) destinations.add(_Hit.destination(row));
    }
    for (final network in Inbox.instance.ready) {
      for (final c in network.shownChats) {
        if (after != null && c.date.millisecondsSinceEpoch <= after!) continue;
        destinations.add(_Hit.inbox(network, c, owner.context));
      }
    }
    if (searchIn == null) return;
    final places = owner._places();
    final commands = owner._actions(list, typed: true);
    final settings = places.firstWhere((r) => r.id == 'go:settings');
    final all = [
      ...commands.take(1),
      settings,
      ...commands.skip(1),
      ...places.where((r) => r != settings),
      if (myFilesHere())
        PaletteRow(
          CommandDescriptor(id: 'go:files', label: 'My files'.t),
          () => openMyFiles(owner.context),
          icon: Lucide.folder,
        ),
    ];
    actions.addAll(all.map(_Hit.destination));
    final shell = owner._shell;
    final seed = shell.paneShowing == 'circle' ? openCircleSpaceSeed.value : null;
    final current = destinations
        .where((h) => seed != null ? h.row.channel?.seed == seed : shell.thread != null && h.row.conversation?.id == shell.thread)
        .firstOrNull;
    if (current != null) {
      final row = PaletteRow(
        CommandDescriptor(
          id: 'do:search-current',
          label: seed == null ? 'Search this chat'.t : 'Search this space'.t,
          detail: current.title,
        ),
        () => unawaited(searchIn(current)),
        icon: Lucide.search,
      );
      actions.insert(2, _Hit.destination(row));
    }
    recent.addAll(select(destinations.where((h) => h.date != null), Matching.ranked, '', (h) => foundBy('', at: h.date!.microsecondsSinceEpoch), limit: 4).items);
    if (recent.length < 4) {
      recent.addAll(destinations.where((h) => h.date == null).take(4 - recent.length));
    }
  }

  void _file(VoiceChannel channel, SpaceFile f, String source, {required bool fromChat, _Hit? parent}) {
    final id = 'file:${channel.seed}:${f.id}';
    if (_files.containsKey(id) || after != null && f.when.millisecondsSinceEpoch <= after!) return;
    final hit = _Hit.storedFile(owner.context, channel, f, source, fromChat: fromChat, parent: parent);
    _files[id] = hit;
    _record(hit);
  }

  void _message(
    _Hit source,
    String body,
    DateTime date, {
    String? key,
    String by = '',
    bool draft = false,
    String authorId = '',
    String senderId = '',
    bool unread = false,
    bool attachment = false,
    bool image = false,
    String filenames = '',
    bool eligible = true,
  }) {
    assert(() {
      CommandPalette.debugMessagesRead++;
      return true;
    }());
    if (after != null && date.millisecondsSinceEpoch <= after!) return;
    if (body.trim().isEmpty && !attachment) return;
    final row = source.row;
    final id = 'msg:${row.id}:${key ?? (draft ? 'draft' : 'latest')}';
    final card = row.conversation == null ? null : FileCard.of(body, at: date.millisecondsSinceEpoch);
    if (card != null) {
      for (final f in card.files) {
        _file(FileCard.channelOf(card.seed), f, source.title, fromChat: true, parent: source);
      }
    }
    final text = body.trim().isEmpty ? (filenames.isEmpty ? 'File'.t : filenames) : FileCard.preview(body);
    final hit = _MessageHit(
      id,
      text,
      key,
      filenames,
      source,
      draft ? 'Draft'.t : by,
      date: date,
      authorId: authorId,
      senderId: senderId,
      unread: unread,
      attachment: attachment || card != null,
      image: image || (card?.files.any((f) => f.kind == FileKind.image) ?? false),
      // Phone previews have no message key. Use the same text and timestamp
      // identity in a scoped thread, even after the next message arrives.
      draft: draft,
      eligible: eligible,
      stampKey: row.conversation == null ? key : null,
    );
    if (_messages.containsKey(id)) invalidate();
    _revision = null;
    _messages[id] = hit;
    _record(hit);
  }

  void addThread(_Hit source, List<Message> messages) {
    if (messages.isEmpty) return;
    invalidate();
    _messages.remove('msg:${source.id}:latest');
    for (final m in messages) {
      final chat = source.row.conversation!;
      final person = chat.group ? chat.people.where((p) => p.address == m.address).firstOrNull : chat.people.firstOrNull;
      _message(
        source,
        m.body,
        m.date,
        key: m.key,
        by: m.outgoing ? 'You'.t : person?.label ?? m.address,
        authorId: m.outgoing ? 'self' : person?.address ?? m.address,
        unread: !m.read && !m.outgoing,
        attachment: m.attachments.isNotEmpty,
        image: m.attachments.any((a) => a.isImage),
        filenames: m.attachments.map((a) => a.name ?? '').join(' '),
        eligible: m.notice == null && m.missing == null,
      );
    }
  }

  void _folder(VoiceChannel channel, [_Hit? parent]) {
    for (final f in FilesStore.instance.of(channel).files.values) {
      _file(channel, f, channel.name, fromChat: false, parent: parent);
    }
  }

  void _index(_Hit h, {bool scoped = false}) {
    // Keep broad searches cheap. Only expand the local history for a chat
    // once the user has narrowed the search to it.
    if (_indexed.contains(h.id)) return;
    if (scoped) _indexed.add(h.id);
    final c = h.row.conversation, space = h.row.channel, chat = h.chat;
    if (c != null) {
      // A read snippet does not tell us whether it was sent or received.
      final from = c.unread && !c.group ? c.people.firstOrNull : null;
      _message(h, c.snippet, c.date, unread: c.unread, by: from?.label ?? '', authorId: from?.address ?? '');
      if (c.draft != null) _message(h, c.draft!, c.date, draft: true);
    } else if (chat != null) {
      final n = h.network!, newest = scoped || deep ? 200 : 30;
      // The one searched in stays here, so that its rows stand while it changes.
      if (scoped) n.messagesOf(chat.id);
      if (n.holds(chat.id)) return _history(h, n.shownMessages(chat.id), newest);
      final version = generation;
      _awaited++;
      n.shownOnceHeld(chat.id, newest: newest).then((all) {
        if (version == generation && (h == _scope || destinations.contains(h))) _history(h, all, newest);
      }).whenComplete(() => _awaited--).ignore();
    } else if (space != null) {
      if (space.kind == SpaceKind.files) {
        _folder(space, h);
        return;
      }
      final me = Voice.instance.heldHangout(space)?.me ?? Net.instance.id;
      for (final m in Voice.instance.messagesIn(space).reversed.take(scoped || deep ? 300 : 30)) {
        _message(
          h,
          m.summary,
          DateTime.fromMillisecondsSinceEpoch(m.at),
          key: m.id,
          by: m.from == me ? 'You'.t : m.name,
          authorId: m.from == me ? 'self' : m.from,
          senderId: m.from,
          unread: m.from != me && m.at > (_marks[space.seed] ?? 0),
          attachment: m.files.isNotEmpty,
          image: m.files.any((f) => f.kind == FileKind.image),
          filenames: m.files.map((f) => f.name).join(' '),
          eligible: !Buddies.instance.isBlocked(m.from),
        );
        for (final f in m.files) {
          _file(space, f, space.name, fromChat: true, parent: h);
        }
      }
    }
  }

  /// The [newest] of a chat's messages on another network.
  void _history(_Hit h, List<InboxMessage> history, int newest) {
    final chat = h.chat!;
    if (history.isEmpty) {
      _message(
        h,
        chat.snippet,
        chat.date,
        unread: chat.unread > 0,
        by: chat.lastFromMe
            ? 'You'.t
            : chat.group
            ? ''
            : chat.title,
        authorId: chat.lastFromMe
            ? 'self'
            : chat.group
            ? ''
            : chat.id,
      );
    }
    var unread = chat.unread;
    for (final m in history.reversed.take(newest)) {
      _message(
        h,
        m.shownText,
        m.date,
        by: m.mine
            ? 'You'.t
            : m.sender.isNotEmpty
            ? m.sender
            : chat.group
            ? ''
            : chat.title,
        key: m.id,
        authorId: m.mine
            ? 'self'
            : chat.group
            ? m.senderId
            : chat.id,
        senderId: m.senderId,
        unread: !m.mine && unread-- > 0,
        attachment: m.media.isNotEmpty,
        image: m.media.any((a) => a.kind == 'photo' || a.kind == 'sticker'),
        filenames: m.media.map((a) => a.name ?? '').join(' '),
        eligible:
            !m.event &&
            m.state != 'failed' &&
            m.state != 'sending' &&
            !h.network!.isBlocked(chat.id) &&
            (m.senderId.isEmpty || !h.network!.isBlocked(m.senderId)),
      );
    }
  }

  /// My files, once they have been added.
  VoiceChannel? drive;
  void addDrive(VoiceChannel channel) => _folder(drive = channel);

  /// Lets go of all that is from a place [next] has no more (signed out, held back, archived, deleted, blocked, left)
  /// and, where what is shown is [filtered], from a conversation blocked since, which is found by its words alone.
  /// The places gone, each its id and account.
  Set<(String, String)> leave(_PaletteIndex next, {required bool filtered}) {
    (String, String, bool?) key(_Hit h) => (h.id, h.account, filtered ? h.row.conversation?.blocked : null);
    final there = next.destinations.map(key).toSet();
    bool gone(_Hit h) => !there.contains(key(h));
    final left = {for (final h in destinations.where(gone)) (h.id, h.account)};
    if (left.isEmpty) return left;
    invalidate();
    _messages.removeWhere((_, h) => gone(h.parent!));
    _files.removeWhere((_, h) => h.parent != null && gone(h.parent!));
    _at -= destinations.take(_at).where(gone).length;
    destinations.removeWhere(gone);
    recent.removeWhere(gone);
    actions
      ..clear()
      ..addAll(next.actions);
    return left;
  }

  Iterable<_Hit> _contacts() sync* {
    if (owner._contacts.isEmpty || owner._contactsFor != owner._query) return;
    final taken = <String>{
      for (final h in destinations) ...[
        if (h.row.person != null) h.row.person!.address,
        for (final p in h.row.conversation?.people ?? const <Person>[]) p.address,
      ],
    };
    for (final contact in owner._contacts.take(CommandPalette.contactsMost)) {
      final p = Person.from(contact);
      if (p.address.isEmpty || !taken.add(p.address)) continue;
      yield _Hit.destination(
        PaletteRow(
          CommandDescriptor(id: 'person:${p.address}', label: p.label),
          () => unawaited(owner._write(p)),
          person: p,
        ),
      );
    }
  }

  int _at = 0;

  /// How many chats' messages are on their way here.
  int _awaited = 0;
  bool get scanning => _backlog != null || _awaited > 0 || (!_scanned && _at > 0);
  _Hit? _scope;
  void resetContent({bool older = false}) {
    _scope = null;
    _files.clear();
    _messages.clear();
    _indexed.clear();
    _resolved.clear();
    generation++;
    resolving = resolved = false;
    _at = 0;
    _scanned = false;
    deep = older;
    invalidate();
  }

  /// Return control between short batches. Only explicitly opening an SMS
  /// thread may read it. Broad searches stay within the local listings.
  void prepare(_Hit? scope) {
    if (scope?.results != null) return;
    asked = true;
    if (scope != _scope) {
      resetContent(older: deep);
      _scope = scope;
    }
    if (_backlog != null) {
      _drain();
      return;
    }
    if (scope != null) {
      _index(scope, scoped: true);
      return;
    }
    if (_scanned) return;
    final watch = owner.scanStopwatch()..start();
    do {
      if (_at >= destinations.length) {
        _scanned = true;
        break;
      }
      _index(destinations[_at++]);
    } while (watch.elapsedMicroseconds < 2600);
  }

  Iterable<_Hit> get content => _messages.values.followedBy(_files.values);
  static final _link = RegExp(r'(?:https?://|www\.)\S+', caseSensitive: false);

  String networkId(_Hit? source) {
    final c = source?.row.conversation;
    final sms = c != null && c.groupId == null && !c.people.any((p) => p.address.startsWith('@'));
    return source?.network?.id ?? (sms ? 'sms' : 'uplink');
  }

  FilterValue sender(_Hit? source, String address, String label) {
    final network = networkId(source);
    final id = _senders.putIfAbsent((network, source?.account, address), () => paletteId([network, source?.account, address]));
    return FilterValue(Facet.from, id, label);
  }

  Iterable<FilterValue> metadata(_Hit h, DateTime now) sync* {
    final source = h.parent;
    final c = source?.row.conversation, chat = source?.chat, n = source?.network;
    final network = networkId(source);
    final sms = network == 'sms';
    yield FilterValue(Facet.network, network, n?.name ?? (sms ? 'SMS' : 'Uplink'));
    if (source != null) {
      yield FilterValue(Facet.place, source.placeId, source.title);
      final list = ConversationsScreen.live;
      final category = c != null
          ? list?.searchSection(c.id)
          : chat != null
          ? list?.chatSection('$network:${chat.id}')
          : null;
      if (category != null) yield FilterValue(Facet.tag, 'auto:${category.id}', category.section.label.t);
    }
    if (h.by.isNotEmpty && h.authorId.isNotEmpty) {
      yield h.authorId == 'self' ? selfValue : sender(source, h.authorId, h.by);
    }
    if (h.date != null) yield* dateFilters(h.date!, now);
    if (h.attachment) yield withFile;
    if (h.image) yield withImage;
    if (_link.hasMatch(h.title)) yield withLink;
    if (h.file == null) {
      yield h.draft
          ? draftValue
          : h.unread
          ? unreadValue
          : readValue;
    }
    if (library.tags.isNotEmpty) {
      for (final label in library.tags[h.ref] ?? const <String>{}) {
        yield FilterValue.personal(label);
      }
    }
  }

  FacetIndex<_Hit> get facets {
    ensureFacets();
    return _facets!;
  }

  Iterable<FilterValue> options(Facet key) => <FilterValue>{
    ...fixedFilters.where((v) => v.field == key),
    if (key == Facet.tag) ...library.tagNames.map(FilterValue.personal),
    ...facets.options(key),
  };

  /// Whether a collection may hold [h] and a rule may take it: not what someone blocked has said, even where they were
  /// blocked after it was read.
  bool available(_Hit h) =>
      h.canKeep && visible(h) && !(h.parent?.network?.isBlocked(h.senderId) ?? Buddies.instance.isBlocked(h.senderId));

  bool visible(_Hit h) {
    final source = h.parent ?? h, list = ConversationsScreen.live;
    if (source.network != null && ((source.network!.account ?? '') != source.account || source.network!.isBlocked(source.chat!.id))) {
      return false;
    }
    final c = source.row.conversation, chat = source.chat;
    if (c != null && list != null && list.hiddenSection(list.searchSection(c.id))) return false;
    if (chat != null && list != null && list.hiddenSection(list.chatSection('${chat.network}:${chat.id}'))) return false;
    return c?.blocked != true;
  }

  Iterable<_Hit> matchingText(Iterable<_Hit> rows, String query) {
    if (query.isEmpty) return rows;
    return select(rows, Matching.every, query, (h) => h.fields).items;
  }

  Iterable<_Hit> matches(SearchSpec spec) {
    final pool = spec.filters.isEmpty ? content : facets.matching(spec.filters);
    final rows = pool.where((h) =>
        (spec.kind == 'all' || spec.kind == h.kind.name) &&
        (spec.scope == null || spec.scope == h.parent?.placeId));
    return matchingText(rows, fold(spec.text.trim())).where(available);
  }

  List<_Hit> rank(Iterable<_Hit> rows, String query, {int hidden = 0}) {
    final result = select(rows, Matching.ranked, query, (h) => h.fields, limit: CommandPalette.peopleMost);
    total = result.total + hidden;
    return result.items;
  }

  late final _settings = (owner._pages ??= owner._settingsPages()).map(_Hit.destination).toList();
  List<_Hit>? find(
    _Kind kind,
    String typed,
    _Hit? scope, {
    Set<FilterValue> filters = const {},
    List<_Hit> extra = const [],
    Set<String>? refs,
    List<_Hit>? Function(List<_Hit>? subset)? rankMessages,
  }) {
    final query = fold(typed.trim());
    final filtered = filters.isNotEmpty || refs != null;
    if (!filtered && kind == _Kind.all && query.isEmpty && scope == null) return [...recent, ...extra, ...actions];
    final pools = <Iterable<_Hit>>[];
    var hidden = 0;
    bool eligible(_Hit h) =>
        (kind == _Kind.all || kind == h.kind) &&
        (scope == null || h.parent?.id == scope.id) &&
        (refs == null || (refs.contains(h.ref) && available(h)));
    if (!filtered && scope == null) {
      if (kind == _Kind.all || kind == _Kind.people || kind == _Kind.spaces) pools.addAll([destinations, _contacts()]);
      if (kind == _Kind.plugins || kind == _Kind.all) pools.add(plugins);
      if (kind == _Kind.actions || kind == _Kind.all) pools.addAll([extra, actions, _settings]);
    }
    if (scope?.local case final local?) {
      pools.add(local);
    } else {
      if (scope != null ||
          filtered ||
          kind == _Kind.messages ||
          kind == _Kind.files ||
          (kind == _Kind.all && query.length >= CommandPalette.messagesFrom)) {
        prepare(scope);
      } else if (_scope != null) {
        resetContent(older: deep);
      }
      final candidates = filters.isEmpty ? null : facets.matching(filters).where(eligible).toList(growable: false);
      if (kind == _Kind.messages || kind == _Kind.all) {
        // A message outside its own top 60 cannot enter a mixed top 60.
        // Rank the stable corpus once per edit, then merge only its winners
        // with changing actions, files, contacts and destinations.
        final subset = candidates?.where((h) => h.kind == _Kind.messages).toList(growable: false) ??
            (refs == null ? null : _messages.values.where(eligible).toList(growable: false));
        if (rankMessages != null && (subset ?? _messages.values).isNotEmpty && !scanning && !resolving) {
          final messages = rankMessages(subset);
          if (messages == null || kind == _Kind.messages) return messages;
          hidden = total - messages.length;
          pools.add(messages);
        } else if (rankMessages == null || (!scanning && !resolving)) {
          pools.add(subset ?? _messages.values);
        }
      }
      if (kind == _Kind.files || kind == _Kind.all) {
        pools.add(candidates?.where((h) => h.kind == _Kind.files) ?? _files.values);
      }
    }
    return rank(pools.expand((p) => p).where(eligible), query, hidden: hidden);
  }
}
