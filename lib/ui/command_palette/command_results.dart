// The rows of the command palette: the app's own, those the core found, and searches that start inside a chat, space or
// folder. Part of lib/ui/command_palette/command_palette.dart. It reads only what is already on this device.
part of 'command_palette.dart';

typedef _Kind = core.SearchKind;

extension on _Kind {
  String get label => switch (this) {
    _Kind.all => 'All'.t,
    _Kind.people => 'People'.t,
    _Kind.spaces => 'Spaces'.t,
    _Kind.messages => 'Messages'.t,
    _Kind.files => 'Files'.t,
    _Kind.plugins => 'Plugins'.t,
    _Kind.actions => 'Actions'.t,
  };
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
      final channels = circle.channels;
      for (final i in core.screenCircleFiles([for (final c in channels) core.SpaceKind.values.byName(c.kind.name)])) {
        final channel = channels[i];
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
      final files = (folder == null ? space.files.values : space.filesUnder(folder)).toList(growable: false);
      final scope = core.paletteFileRows([for (final f in files) f.kind.index], kind?.index);
      for (final i in scope.indices) {
        final f = files[i];
        yield _Hit.storedFile(context, channel, f, channel.name, parent: parent, store: store);
      }
      if (!scope.folders) return;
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
    this.row,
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
    this.found,
  }) : account = network?.account ?? '';

  /// What the core has of it, where that found it: whether it can be kept, and how it was.
  final core.SearchHit? found;
  final String account;
  bool get canKeep => found?.canKeep ?? false;

  final CirclePerson? member;
  final List<String> path;
  final Iterable<_Hit> Function(_Hit parent)? results;
  // Scope-specific results never enter the global contact or file index.
  late final List<_Hit>? local = results?.call(this).toList();

  final PaletteRow row;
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

  late final String _search = fold("$title\n$detail\n${row.command.keywords ?? ''}");
  late final core.SearchRow fields = foundBy(fold(title), about: _search, title: title, group: kind.index, at: date?.millisecondsSinceEpoch ?? 0);

  factory _Hit.storedFile(
    BuildContext context,
    VoiceChannel channel,
    SpaceFile f,
    String source, {
    bool fromChat = false,
    _Hit? parent,
    FilesStore? store,
    core.SearchHit? found,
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
      file: f,
      parent: parent,
      date: f.when,
      found: found,
    );
  }

  /// A message that the core found in [source].
  factory _Hit.message(core.SearchHit it, _Hit source) {
    final id = 'msg:${source.id}:${it.key}', who = it.isDraft ? 'Draft'.t : it.name;
    return _Hit(
      PaletteRow(CommandDescriptor(id: id, label: it.words), () {
        if (it.key == 'latest' || it.isDraft) return source.row.run();
        if (source.jump case final jump?) return jump(it.key);
        if (source.chat == null) {
          final channel = source.row.channel;
          Snoozed.instance.showOnOpen(channel == null ? Snoozed.text(source.row.conversation!.id) : Snoozed.space(channel.room), it.key);
        }
        source.row.run();
      }, icon: Lucide.messageSquare),
      _Kind.messages,
      who.isEmpty || who == source.title ? source.title : '$who · ${source.title}',
      by: who,
      date: DateTime.fromMillisecondsSinceEpoch(it.at),
      parent: source,
      found: it,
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

/// The app's own rows and places, as they are at one time.
class _PaletteIndex {
  _PaletteIndex(this.owner);
  final CommandPaletteState owner;
  final ConversationList? _list = ConversationsScreen.live;

  late final List<_Hit> destinations = [
    for (final row in {for (final row in owner._people(_list, const [], limit: false)) row.id: row}.values) _Hit.destination(row),
    for (final network in Inbox.instance.ready)
      for (final c in network.shownChats) _Hit.inbox(network, c, owner.context),
  ];
  late final _byId = {for (final it in destinations) it.id: it};
  _Hit? at(String? id) => _byId[id];

  late final _plugins = [for (final row in owner._pluginRows()) _Hit(row, _Kind.plugins, row.command.detail ?? '')];
  late final _settings = (owner._pages ??= owner._settingsPages()).map(_Hit.destination).toList();
  late final List<_Hit> _actions = () {
    final places = owner._places(), commands = owner._actions(_list, typed: true), shell = owner._shell;
    final seed = shell.paneShowing == 'circle' ? openCircleSpaceSeed.value : null;
    final current = seed != null
        ? destinations.where((h) => h.row.channel?.seed == seed).firstOrNull
        : shell.thread == null
        ? null
        : at('c:${shell.thread}');
    final files = myFilesHere();
    final order = core.paletteActions(
      commands: commands.length, places: [for (final row in places) row.id], current: current != null, files: files,
    );
    final rows = [
      ...commands, ...places,
      if (current != null)
        PaletteRow(
          CommandDescriptor(id: 'do:search-current', label: seed == null ? 'Search this chat'.t : 'Search this space'.t, detail: current.title),
          () => owner._searchIn?.call(current),
          icon: Lucide.search,
        ),
      if (files)
        PaletteRow(CommandDescriptor(id: 'go:files', label: 'My files'.t), () => openMyFiles(owner.context), icon: Lucide.folder),
    ];
    return [for (final i in order) _Hit.destination(rows[i])];
  }();
  late final List<_Hit> recent = [
    for (final i in core.panelRecent([for (final h in destinations) h.date?.microsecondsSinceEpoch])) destinations[i],
  ];

  /// With nothing typed.
  List<_Hit> home(List<_Hit> extra) => [...recent, ...extra, ..._actions];

  /// All of the app's own rows of a kind.
  List<_Hit> rows(_Kind kind, List<_Hit> extra) {
    final groups = core.paletteGroups(kind);
    final contacts = [if (groups.people || groups.spaces) ...[...destinations, ..._contacts()]];
    final matches = core.paletteMatches(kind, [for (final it in contacts) it.kind]);
    return [
      for (final i in matches) contacts[i],
      if (groups.plugins) ..._plugins,
      if (groups.actions) ...[...extra, ..._actions, ..._settings],
    ];
  }

  Iterable<_Hit> _contacts() sync* {
    if (owner._contacts.isEmpty || owner._contactsFor != owner._query) return;
    final taken = <String>[
      for (final h in destinations) ...[
        if (h.row.person != null) h.row.person!.address,
        for (final p in h.row.conversation?.people ?? const <Person>[]) p.address,
      ],
    ];
    final contacts = [for (final c in owner._contacts.take(CommandPalette.contactsMost)) Person.from(c)];
    final add = core.palettePeople(written: taken, friends: const [], contacts: [for (final p in contacts) p.address], preview: true);
    for (final i in add.contacts) {
      final p = contacts[i];
      yield _Hit.destination(
        PaletteRow(
          CommandDescriptor(id: 'person:${p.address}', label: p.label),
          () => unawaited(owner._write(p)),
          person: p,
        ),
      );
    }
  }

  /// What the core found, as a row. Null where its place is there no more.
  _Hit? found(core.SearchHit it, _Hit? scope) {
    final source = scope != null && scope.id == it.place ? scope : at(it.place);
    if (it.place.isNotEmpty && source == null) return null;
    if (!it.isFile) return _Hit.message(it, source!);
    final key = core.paletteFileKey(it.key);
    if (key == null) return null;
    final channel = source?.row.channel ?? (source == null ? owner._tasks.drive : FileCard.channelOf(key.seed));
    if (channel == null) return null;
    final file = switch (it.file) {
      final file? => HangoutMessage.fileOf(file, by: it.who == 'self' ? Net.instance.id ?? '' : it.who, byName: it.name, at: it.at),
      null => FilesStore.instance.of(channel).files[key.id],
    };
    if (file == null) return null;
    return _Hit.storedFile(owner.context, channel, file, source?.title ?? channel.name, fromChat: it.file != null, parent: source, found: it);
  }

  /// Whether what is said in a place may be shown: who it is of is signed in, and it is neither blocked nor hidden.
  bool isThere(_Hit place) => core.paletteVisibleRows([_access(place)]).isNotEmpty;

  List<_Hit> visiblePlaces() {
    final rows = [for (final it in destinations) if (it.searchable) it];
    return [for (final i in core.paletteVisibleRows(rows.map(_access).toList())) rows[i]];
  }

  bool pinProtected(_Hit place) {
    final c = place.row.conversation, chat = place.chat;
    return (c != null && HiddenChats.instance.hidesText(c.id)) ||
        (chat != null && HiddenChats.instance.hidesChat(chat.network, chat.id));
  }

  core.PaletteAccess _access(_Hit place) {
    final c = place.row.conversation, chat = place.chat, n = place.network;
    final same = (n?.account ?? '') == place.account;
    final list = _list;
    final hidden = list != null && (c != null
        ? list.hiddenSection(list.searchSection(c.id))
        : chat != null && list.hiddenSection(list.chatSection('${chat.network}:${chat.id}')));
    return (
      linked: n != null, current: n?.account, account: place.account,
      blocked: n != null && same && n.isBlocked(chat!.id), hidden: hidden || pinProtected(place),
    );
  }
}
