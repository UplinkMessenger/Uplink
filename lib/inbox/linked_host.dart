part of 'linked_account.dart';

/// The accounts at other apps that run in this core: what it asks of the app for each goes to its [LinkedAccount].
mixin LinkedHost implements Host {
  Core get running;

  final _accounts = <LinkedService, LinkedAccount>{};

  /// The device's database was opened, and the core has let go of them: they are taken up again from there.
  void accountsAgain() {
    for (final it in _accounts.values) {
      it._begin(running);
    }
  }

  @override
  void linkedSay(LinkedService network, String line) => _accounts[network]?._helper?.say(line.trimRight());
  @override
  void linkedSaid({required LinkedService network, required String ev, required String line}) => _accounts[network]?.said(ev, line);
  @override
  void linkedUp(LinkedService network, bool up) {
    if (_accounts[network] case final it?) ConnectionCheck.instance.said(it, up);
  }

  @override
  void linkedPinged({required LinkedService network, required int number, LinkedAnswer? answer}) =>
      _accounts[network]?._pingedBack(number, answer);
  @override
  void linkedBlocks({required LinkedService network, required String who, required String name, required bool on}) {
    final it = _accounts[network];
    if (it == null || it.isBlocked(who) == on) return;
    it.keepBlocked(who, name: name, on: on);
    it.notifyListeners();
  }

  @override
  void linkedAnswered({required LinkedService network, required int number, String? said, required String words}) =>
      _accounts[network]?._answered(number, said, words);
  @override
  void linkedDid(LinkedService network, LinkedEnd end) {
    final account = _accounts[network];
    if (account == null) return;
    // A request refused before it reached the helper has no helper reply.
    if (account._asked.containsKey(end.ticket)) return account._answered(end.ticket, null, end.words);
    account._doing.remove(end.ticket)?.complete(end);
  }
}

/// What the core gives, as the screens have it.
abstract final class _Drawn {
  /// A username has an `@` before it; an id on Matrix has its server after it besides.
  static InboxMention _mentionOf(LinkedMention a) => switch (linkedMentionName(a.user)) {
    final username? => InboxMention(start: a.start, length: a.length, username: username),
    null => InboxMention(start: a.start, length: a.length, user: a.user),
  };

  static InboxMedia _mediaOf(LinkedMedia a) => InboxMedia(
    kind: a.kind.name,
    fileId: a.file,
    mime: orNull(a.mime),
    path: a.path,
    name: a.name,
    size: a.size,
    width: a.width,
    height: a.height,
    duration: a.seconds,
    thumbId: a.still,
    thumbPath: a.stillPath,
  );

  static InboxCard _cardOf(LinkedCard c) => InboxCard(
    color: c.color == null ? null : 0xFF000000 | c.color!,
    pretext: c.pretext,
    author: c.author,
    title: c.title,
    link: c.link,
    source: c.source,
    images: [for (final i in c.images) (url: i.url, alt: i.text)],
    text: c.text,
    fields: [for (final f in c.fields) InboxCardField(f.title, f.value, short: f.short)],
    footer: c.footer,
    date: maybeTimeAt(c.at),
    buttons: [for (final b in c.buttons) (text: b.text, url: b.url)],
  );

  /// A message as one line: its words, or what kind of thing it has instead.
  static String _line(String said, MediaKind? kind) => said.isNotEmpty
      ? said
      : switch (kind) {
          null => '',
          .photo || .sticker => 'Photo',
          .video => 'Video',
          .audio => 'Voice message',
          .file => 'File',
          .locked => 'Encrypted message',
        };
}

DateTime timeAt(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
DateTime? maybeTimeAt(int? ms) => ms == null ? null : timeAt(ms);
String? orNull(String said) => said.isEmpty ? null : said;
