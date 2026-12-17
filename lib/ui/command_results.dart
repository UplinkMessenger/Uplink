part of 'command_palette.dart';

enum _Kind {
  all('All'), people('People'), spaces('Spaces'), messages('Messages'), files('Files'), actions('Actions');
  const _Kind(this.label);
  final String label;
}

class _Hit {
  _Hit(this.row, this.kind, this.detail, {this.note = '', this.by = '', this.date, this.parent, this.file, this.network, this.chat});

  final PaletteRow row;
  final _Kind kind;
  final String detail, note, by;
  final DateTime? date;
  final _Hit? parent;
  final SpaceFile? file;
  final InboxNetwork? network;
  final InboxChat? chat;

  String get id => row.id;
  String get title => row.command.label;
  bool get enabled => !row.command.disabled;
  bool get searchable => row.conversation != null || row.channel != null || chat != null;
  String get label => switch (kind) {
    _Kind.people => 'Person'.t,
    _Kind.spaces => row.circle != null && row.channel == null ? 'Circle'.t : 'Space'.t,
    _Kind.messages => 'Message'.t,
    _Kind.files => 'File'.t,
    _ => '',
  };
  String get verb => switch (kind) {
    _Kind.people => 'Open chat'.t,
    _Kind.spaces => row.circle != null && row.channel == null ? 'Open circle'.t : 'Open space'.t,
    _Kind.messages => parent?.chat == null ? 'Jump to message'.t : 'Open chat'.t,
    _Kind.files => 'Open file'.t,
    _ => id.startsWith('go:') || id.startsWith('settings:') ? 'Open'.t : 'Run command'.t,
  };

  late final String _name = fold(title);
  late final String _search = fold('$title\n$detail\n${row.command.keywords ?? ''}');
  int rank(String query, List<String> terms) {
    if (query.isEmpty) return 0;
    if (_name == query) return 4;
    if (_name.startsWith(query)) return 3;
    if (_name.contains(query)) return 2;
    return terms.every(_search.contains) ? 1 : -1;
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
    final hint = switch (row.id) {
      'do:new-message' => 'Choose a person'.t,
      'go:settings' => 'Uplink preferences'.t,
      'go:files' => 'Files and attachments'.t,
      _ => row.command.detail ?? (row.id.startsWith('go:') ? 'Go to'.t : row.command.keywords ?? 'Quick actions'.t),
    };
    return _Hit(row, _Kind.actions, hint);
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

/// A session lives for one opening. Enumerate existing local data only, never
/// subscribe to a space, download a file or fetch a chat just to rank a name.
class _PaletteIndex {
  _PaletteIndex(this.owner);
  final CommandPaletteState owner;
  final List<_Hit> destinations = [];
  final List<_Hit> actions = [];
  final List<_Hit> recent = [];
  final Map<String, _Hit> _files = {};
  final Map<String, _Hit> _messages = {};
  final Set<String> _indexed = {};
  bool _scanned = false;

  void load(Future<void> Function(_Hit) searchIn) {
    final list = ConversationsScreen.live;
    final places = owner._places();
    final commands = owner._actions(list, typed: true);
    final settings = places.firstWhere((r) => r.id == 'go:settings');
    final all = [
      ...commands.take(1),
      settings,
      ...commands.skip(1),
      ...places.where((r) => r != settings),
      if (myFilesHere()) PaletteRow(CommandDescriptor(id: 'go:files', label: 'My files'.t), () => openMyFiles(owner.context), icon: Lucide.folder),
    ];
    actions.addAll(all.map(_Hit.destination));
    final ids = <String>{};
    for (final row in owner._people(list, const [], limit: false)) {
      if (ids.add(row.id)) destinations.add(_Hit.destination(row));
    }
    for (final network in Inbox.instance.ready) {
      for (final c in network.shownChats) {
        destinations.add(_Hit.inbox(network, c, owner.context));
      }
    }
    final shell = owner._shell;
    final seed = shell.paneShowing == 'circle' ? openCircleSpaceSeed.value : null;
    final current = destinations.where((h) => seed != null
        ? h.row.channel?.seed == seed
        : shell.thread != null && h.row.conversation?.id == shell.thread).firstOrNull;
    if (current != null) {
      final row = PaletteRow(
        CommandDescriptor(id: 'do:search-current', label: seed == null ? 'Search this chat'.t : 'Search this space'.t, detail: current.title),
        () => unawaited(searchIn(current)),
        icon: Lucide.search,
      );
      actions.insert(2, _Hit.destination(row));
    }
    recent.addAll(destinations.where((h) => h.date != null));
    recent.sort((a, b) => b.date!.compareTo(a.date!));
    if (recent.length > 4) recent.length = 4;
    if (recent.length < 4) {
      recent.addAll(destinations.where((h) => h.date == null).take(4 - recent.length));
    }
  }

  void _file(VoiceChannel channel, SpaceFile f, String source, {required bool fromChat, _Hit? parent}) {
    final id = 'file:${channel.seed}:${f.id}';
    _files.putIfAbsent(id, () {
      final row = PaletteRow(
        CommandDescriptor(id: id, label: f.name, keywords: '$source ${f.folder ?? ''} ${f.byName} ${f.mime}'),
        () => openSpaceFile(owner.context, channel, f, chat: fromChat),
        icon: Lucide.file,
      );
      return _Hit(row, _Kind.files, '$source · ${fileSize(f.size)}', note: f.folder ?? '', by: f.byName, file: f, parent: parent, date: f.when);
    });
  }

  void _message(_Hit source, String body, DateTime date, {String? key, String by = '', bool draft = false}) {
    if (body.trim().isEmpty) return;
    final row = source.row;
    final channel = row.channel;
    final id = 'msg:${row.id}:${key ?? (draft ? 'draft' : 'latest')}';
    final card = row.conversation == null ? null : FileCard.of(body, at: date.millisecondsSinceEpoch);
    if (card != null) {
      for (final f in card.files) {
        _file(FileCard.channelOf(card.seed), f, source.title, fromChat: true, parent: source);
      }
    }
    final text = FileCard.preview(body);
    final command = PaletteRow(
      CommandDescriptor(id: id, label: text, keywords: source.title),
      () {
        if (key != null && source.chat == null) {
          final chat = channel == null ? Snoozed.text(row.conversation!.id) : Snoozed.space(channel.room);
          Snoozed.instance.showOnOpen(chat, key);
        }
        row.run();
      },
      icon: Lucide.messageSquare,
    );
    final who = draft ? 'Draft'.t : by;
    _messages[id] = _Hit(command, _Kind.messages, [if (who.isNotEmpty) who, source.title].join(' · '), date: date, by: who, parent: source);
  }

  void addThread(_Hit source, List<Message> messages) {
    if (messages.isEmpty) return;
    _messages.remove('msg:${source.id}:latest');
    for (final m in messages) {
      _message(source, m.body, m.date, key: m.key, by: m.outgoing ? 'You'.t : '');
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
      _message(h, c.snippet, c.date);
      if (c.draft != null) _message(h, c.draft!, c.date, draft: true);
    } else if (chat != null) {
      final history = h.network!.shownMessages(chat.id);
      if (history.isEmpty) _message(h, chat.snippet, chat.date);
      for (final m in history.reversed.take(scoped ? 200 : 30)) {
        _message(h, m.text, m.date, by: m.mine ? 'You'.t : m.sender, key: m.id);
      }
    } else if (space != null) {
      if (space.kind == SpaceKind.files) {
        _folder(space, h);
        return;
      }
      for (final m in Voice.instance.messagesIn(space).reversed.take(scoped ? 300 : 30)) {
        _message(h, m.summary, DateTime.fromMillisecondsSinceEpoch(m.at), key: m.id, by: m.name);
        for (final f in m.files) {
          _file(space, f, space.name, fromChat: true, parent: h);
        }
      }
    }
  }

  void addDrive(VoiceChannel channel) => _folder(channel);

  Iterable<_Hit> _contacts() sync* {
    if (owner._contacts.isEmpty || owner._contactsFor != owner._query) return;
    final taken = <String>{for (final h in destinations) ...[
      if (h.row.person != null) h.row.person!.address,
      for (final p in h.row.conversation?.people ?? const <Person>[]) p.address,
    ]};
    for (final contact in owner._contacts.take(CommandPalette.contactsMost)) {
      final p = Person.from(contact);
      if (p.address.isEmpty || !taken.add(p.address)) continue;
      yield _Hit.destination(PaletteRow(CommandDescriptor(id: 'person:${p.address}', label: p.label), () => unawaited(owner._write(p)), person: p));
    }
  }

  List<_Hit> find(_Kind kind, String typed, _Hit? scope) {
    final query = fold(typed.trim());
    final terms = CommandPaletteState._termsOf(query);
    if (kind == _Kind.all && query.isEmpty && scope == null) return [...recent, ...actions];
    final pool = <_Hit>[];
    if (scope == null) {
      if (kind == _Kind.all || kind == _Kind.people || kind == _Kind.spaces) {
        pool.addAll(destinations);
        pool.addAll(_contacts());
      }
      if (kind == _Kind.actions || kind == _Kind.all) {
        pool.addAll(actions);
        pool.addAll((owner._pages ??= owner._settingsPages()).map(_Hit.destination));
      }
    }
    if (scope != null) {
      _index(scope, scoped: true);
    } else if (!_scanned && (kind == _Kind.messages || kind == _Kind.files || (kind == _Kind.all && query.length >= CommandPalette.messagesFrom))) {
      for (final h in destinations) {
        _index(h);
      }
      _scanned = true;
    }
    if (kind == _Kind.messages || kind == _Kind.all) pool.addAll(_messages.values);
    if (kind == _Kind.files || kind == _Kind.all) pool.addAll(_files.values);

    final ranked = <_Hit, int>{};
    for (final hit in pool) {
      if (kind != _Kind.all && kind != hit.kind || scope != null && hit.parent != scope) continue;
      final rank = hit.rank(query, terms);
      if (rank >= 0) ranked[hit] = rank;
    }
    final result = ranked.keys.toList();
    result.sort((a, b) {
      final rank = ranked[b]!.compareTo(ranked[a]!);
      if (rank != 0) return rank;
      if (a.kind != b.kind) return a.kind.index.compareTo(b.kind.index);
      final time = (b.date?.millisecondsSinceEpoch ?? 0).compareTo(a.date?.millisecondsSinceEpoch ?? 0);
      if (time != 0) return time;
      return a.title.compareTo(b.title);
    });
    return result.take(CommandPalette.peopleMost).toList();
  }
}
