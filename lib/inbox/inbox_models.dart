// What every other network's chats are told in: chats, messages, media, reactions, cards and contacts, and how far a
// sign-in has come. No Flutter here: Teams' and Google Chat's helper programs (tool/adapters/) are built with it too.
import 'package:meta/meta.dart';

/// Where a network stands.
enum InboxState {
  /// This build cannot run it (Telegram without its app id, or without its library on this computer).
  unavailable,

  /// Not signed in.
  signedOut,

  /// Partway through signing in: [InboxNetwork.step] says what it waits for.
  signingIn,

  /// Signed in, and its chats arriving.
  ready,
}

/// What a sign-in waits for next.
/// [elsewhere]: waiting for another device signed in to the account to approve this one (Telegram's login link).
enum InboxStep { none, phone, code, password, credentials, elsewhere }

/// A conversation on another network.
@immutable
class InboxChat {
  const InboxChat({
    required this.network,
    required this.id,
    required this.title,
    required this.date,
    this.snippet = '',
    this.unread = 0,
    this.group = false,
    this.avatar,
    this.lastFromMe = false,
    this.pinned = false,
    this.service = false,
    this.stranger = false,
    this.cold = false,
    this.flag,
    this.muted = false,
  });

  /// [InboxNetwork.id] of the network it is on.
  final String network;

  /// The network's own name for it.
  final String id;
  final String title;
  final DateTime date;
  final String snippet;
  final int unread;
  final bool group;

  /// The address of its picture, where the network gives one.
  final String? avatar;

  /// The last message was this account's.
  final bool lastFromMe;

  /// Pinned at the top of the network's own list.
  final bool pinned;

  /// The network's own account or a bot, not a person: where sign-in codes come from (Telegram's 777000).
  final bool service;

  /// Someone not in this account's contacts wrote first (Telegram's "Report spam" bar): spam is looked for (scams.dart).
  final bool stranger;

  /// A stranger wrote and this account never answered: Telegram still offers to report them (its action bar).
  final bool cold;

  /// What the network itself says of the account, where it marks it ("Telegram marks this account as a scam").
  final String? flag;

  /// Muted on the network itself (Telegram's own mute): no notification from Uplink either (lib/inbox/alerts.dart).
  final bool muted;

  /// With what a new message or a read changes; the rest (pinned, muted, the stranger marks) as it is.
  InboxChat copyWith({String? title, DateTime? date, String? snippet, int? unread, String? avatar, bool? lastFromMe}) => InboxChat(
    network: network,
    id: id,
    title: title ?? this.title,
    date: date ?? this.date,
    snippet: snippet ?? this.snippet,
    unread: unread ?? this.unread,
    group: group,
    avatar: avatar ?? this.avatar,
    lastFromMe: lastFromMe ?? this.lastFromMe,
    pinned: pinned,
    service: service,
    stranger: stranger,
    cold: cold,
    flag: flag,
    muted: muted,
  );
}

/// A picture, video, sound or file in an [InboxMessage]. [path] is the file on this device once the network has
/// brought it down
/// ([InboxNetwork.fileOf]); [thumbPath] a small picture of a video, where it has one.
@immutable
class InboxMedia {
  const InboxMedia({
    required this.kind,
    required this.fileId,
    this.mime,
    this.path,
    this.name,
    this.size = 0,
    this.width = 0,
    this.height = 0,
    this.duration = 0,
    this.thumbId,
    this.thumbPath,
  });

  /// "photo", "sticker", "video", "audio" or "file". A sticker is a picture drawn on its own, with no bubble round it.
  final String kind;

  /// The kind a file of [mime] is shown as; [sticker] where the network said it is one.
  static String kindOf(String mime, {bool sticker = false}) => mime.startsWith('image/')
      ? (sticker ? 'sticker' : 'photo')
      : mime.startsWith('video/')
      ? 'video'
      : mime.startsWith('audio/')
      ? 'audio'
      : 'file';
  final int fileId;
  final String? mime;
  final String? path;
  final String? name;
  final int size, width, height;

  /// Seconds, for a video or a sound.
  final int duration;
  final int? thumbId;
  final String? thumbPath;

  /// With [path] as where the file [file] is on this device: the media itself or its small picture, whichever has
  /// that id; unchanged where neither does.
  InboxMedia withPath(int file, String path) => InboxMedia(
    kind: kind,
    fileId: fileId,
    mime: mime,
    path: file == fileId ? path : this.path,
    name: name,
    size: size,
    width: width,
    height: height,
    duration: duration,
    thumbId: thumbId,
    thumbPath: file == thumbId ? path : thumbPath,
  );
}

/// One kind of reaction on a message: the emoji, how many gave it, and whether you are one of them.
@immutable
class InboxReaction {
  const InboxReaction({required this.emoji, this.count = 1, this.mine = false, this.loadNames});
  /// Only called after a sustained hover; some services require a separate lookup.
  final Future<List<String>> Function()? loadNames;
  final String emoji;
  final int count;
  final bool mine;
}

/// One "@…" in a message's words that names a person on the network. [start] and [length] are UTF-16 offsets into
/// [InboxMessage.text], as Dart's string indices
/// are; [user] is the network's own id for the person ('' where only a username is known), [username] their username
/// without the '@' ('' where only an id is known).
@immutable
class InboxMention {
  const InboxMention({required this.start, required this.length, this.user = '', this.username = ''});
  final int start;
  final int length;
  final String user;
  final String username;

  @override
  bool operator ==(Object other) =>
      other is InboxMention && other.start == start && other.length == length && other.user == user && other.username == username;

  @override
  int get hashCode => Object.hash(start, length, user, username);

  @override
  String toString() => 'InboxMention($start+$length, user: $user, username: $username)';
}

/// What a network's API says of a person, for the profile card a tapped @mention opens.
@immutable
class InboxProfile {
  const InboxProfile({
    required this.network,
    required this.id,
    this.name = '',
    this.username = '',
    this.bio = '',
    this.status = '',
    this.avatar,
    this.number = '',
    this.bot = false,
    this.seen = '',
  });

  /// [InboxNetwork.id] of the network they are on, and the network's own id for them.
  final String network;
  final String id;
  final String name;

  /// Without the '@'.
  final String username;
  final String bio;

  /// A line of their own beside the name: Signal's about-emoji and about, or a Telegram emoji status; '' where none.
  final String status;

  /// Their picture on this device, as [InboxContact.avatar].
  final String? avatar;
  final String number;
  final bool bot;

  /// Their presence in words where known ("online", "last seen recently"), else ''.
  final String seen;
}

/// One message in an [InboxChat], as every network's messages are shown: its words, who and when, and what the
/// network says besides (files, reactions, the message it answers, edits).
@immutable
class InboxMessage {
  const InboxMessage({
    required this.id,
    this.localId,
    required this.text,
    required this.date,
    required this.mine,
    this.sender = '',
    this.state = 'sent',
    this.media = const [],
    this.reactions = const [],
    this.replyTo,
    this.replyText,
    this.replySender,
    this.event = false,
    this.edited = false,
    this.versions = const [],
    this.mentions = const [],
    this.senderId = '',
    this.thread,
    this.replyCount = 0,
    this.replyUsers = const [],
    this.lastReply,
    this.broadcast = false,
    this.mentioned = false,
    this.unreadReply = false,
    this.replyAuthor,
    this.pinned = false,
    this.cards = const [],
    this.cardsOnly = false,
    this.via,
  });
  final String id;

  /// Stable identity of an optimistic row while its network ID changes.
  final String? localId;
  String get rowId => localId ?? id;

  /// In a chat of one person's chats put together (lib/inbox/merged_chats.dart), where it came or went: the network's
  /// id ('telegram'), 'uplink' for an Uplink friend's, 'sms' for a text. Null in a network's own chat.
  final String? via;

  /// What an app lays out beside its words (Slack's attachments and blocks: an alert's colour, title, fields and
  /// links), drawn under them as cards (lib/ui/inbox_cards.dart). [cardsOnly] where [text] is only the
  /// cards' own summary, for a list's preview: the cards are shown and not the words again.
  final List<InboxCard> cards;
  final bool cardsOnly;

  /// The words drawn in its bubble: none where the cards say them.
  String get shownText => cardsOnly && cards.isNotEmpty ? '' : text;

  /// The message whose thread this is in, by its [id], where the network keeps a thread's replies apart from the chat
  /// (Slack, Google Chat); null for one in
  /// the chat itself, the message a thread hangs from among them. Shown in that thread, with a line under the message
  /// it hangs from saying how many (lib/inbox/threads.dart).
  final String? thread;
  final int replyCount;
  final List<String> replyUsers;
  final DateTime? lastReply;
  final String? replyAuthor;
  final bool broadcast, mentioned, unreadReply, pinned;

  /// The people its words @mention, in order ([InboxMention]).
  final List<InboxMention> mentions;

  /// Who wrote it, as the network's own id for them (Telegram's user id, Signal's ACI), where known; '' else.
  final String senderId;

  /// Changed by whoever wrote it since it was sent, and what it said before, the first first: [original] is
  /// what was sent. Empty where it was edited before this device saw it: the network keeps no earlier words.
  final bool edited;
  final List<String> versions;
  String? get original => versions.isEmpty ? null : versions.first;

  /// Something that happened in the chat rather than something someone said ("Esther joined the group", a pin, a new
  /// name): drawn as a small line across the middle, not a bubble, as the network's own app does.
  final bool event;

  /// Its reactions, a kind each.
  final List<InboxReaction> reactions;

  /// The message it answers, by [id], and what that one said and who said it, where the network tells.
  final String? replyTo;
  final String? replyText;
  final String? replySender;
  final String text;
  final DateTime date;
  final bool mine;

  /// Its pictures, videos, sounds and files, where it has any.
  final List<InboxMedia> media;

  /// Who wrote it, where that is someone else in a group.
  final String sender;

  /// "sending", "sent" or "failed", for this account's own.
  final String state;
}

/// One of an app's cards under a message ([InboxMessage.cards]), as Slack's attachments and Block Kit lay one out:
/// a colour down its edge, a line above it, who it is from, a title (a link where [link] is given), words, labelled
/// fields (two to a row where [InboxCardField.short]), a footer and its time, and buttons that open an address.
@immutable
class InboxCard {
  const InboxCard({
    this.color,
    this.pretext = '',
    this.author = '',
    this.title = '',
    this.link,
    this.source,
    this.images = const [],
    this.text = '',
    this.fields = const [],
    this.footer = '',
    this.date,
    this.buttons = const [],
  });

  /// As a helper gives one: `{"color": "#rrggbb", "pretext", "author", "title", "link", "text", "fields": [{"title",
  /// "value", "short"}], "footer", "ts" (ms), "buttons": [{"text", "url"}]}`.
  factory InboxCard.of(Map m) {
    final hex = '${m['color'] ?? ''}'.replaceFirst('#', '');
    final rgb = hex.length == 6 ? int.tryParse(hex, radix: 16) : null;
    final ts = (m['ts'] as num?)?.toInt();
    String s(String k) => '${m[k] ?? ''}'.trim();
    return InboxCard(
      color: rgb == null ? null : 0xFF000000 | rgb,
      pretext: s('pretext'),
      author: s('author'),
      title: s('title'),
      link: _web(s('link')),
      source: _web(s('source')),
      images: [
        if (m['images'] case final List images)
          for (final image in images)
            if (image is Map)
              if (_web(image['url']) case final url?) (url: url, alt: '${image['alt'] ?? ''}'.trim()),
      ],
      text: s('text'),
      fields: [
        for (final f in (m['fields'] as List? ?? const []))
          if (f is Map) InboxCardField('${f['title'] ?? ''}'.trim(), '${f['value'] ?? ''}'.trim(), short: f['short'] == true),
      ],
      footer: s('footer'),
      date: ts == null || ts <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(ts),
      buttons: [
        for (final b in (m['buttons'] as List? ?? const []))
          if (b is Map)
            if (_web(b['url']) case final url?) (text: '${b['text'] ?? url}', url: url),
      ],
    );
  }

  /// 0xAARRGGBB, where the app gave one.
  final int? color;
  final String pretext, author, title, text, footer;
  final String? link, source;
  final List<({String url, String alt})> images;

  // Helper-supplied buttons may open web pages only. Local app actions are
  // created directly by the app and never decoded from a bridge.
  static String? _web(Object? value) {
    if (value is! String) return null;
    final uri = Uri.tryParse(value.trim());
    return uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty && uri.userInfo.isEmpty
        ? value.trim()
        : null;
  }

  final List<InboxCardField> fields;
  final DateTime? date;
  final List<({String text, String url})> buttons;

  /// Every card in [list], a helper's `cards`.
  static List<InboxCard> listOf(Object? list) => [
    for (final c in (list as List? ?? const []))
      if (c is Map) InboxCard.of(c),
  ];
}

/// One labelled value on an [InboxCard].
@immutable
class InboxCardField {
  const InboxCardField(this.title, this.value, {this.short = false});
  final String title, value;
  final bool short;
}

/// Someone in a network's own contacts. lib/inbox/people.dart puts them together with the phone's contacts, by number
/// or name.
@immutable
class InboxContact {
  const InboxContact({
    required this.network,
    required this.id,
    required this.name,
    this.number,
    this.avatar,
    this.handle,
    this.workspace,
    this.workspaceName,
    this.fromLookup = false,
  });

  /// [InboxNetwork.id] of the network they are on.
  final String network;

  /// The network's own name for them: Telegram's user id, Signal's ACI.
  final String id;
  final String name;

  /// Their phone number as the network has it (+1…), where it shares one.
  final String? number;

  /// Their picture on this device, once brought down.
  final String? avatar;

  /// A username, where they have one (Telegram's @name).
  final String? handle;

  /// Slack DMs belong to a specific workspace. The same member can be in several.
  final String? workspace;
  final String? workspaceName;

  /// A person returned by an explicit service lookup, outside local chats.
  final bool fromLookup;

  (String, String?, String) get key => (network, workspace, id);
}

class LookupPermission implements Exception {
  const LookupPermission(this.message);
  final String message;
}

/// One complete international number, never a prefix or a list.
String? lookupNumber(String query) {
  final phone = query.trim().replaceAll(RegExp(r'[\s().-]'), '');
  return RegExp(r'^\+[1-9][0-9]{6,14}$').hasMatch(phone) ? phone : null;
}

/// Whether [c] answers [query]: by name, by handle (with its '@' or without), or by three or more digits of a number.
/// Nobody answers nothing.
bool contactAnswers(InboxContact c, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return false;
  if (c.name.toLowerCase().contains(q)) return true;
  final h = c.handle?.toLowerCase();
  final bare = q.startsWith('@') ? q.substring(1) : q;
  if (h != null && bare.isNotEmpty && h.contains(bare)) return true;
  final digits = q.replaceAll(RegExp(r'\D'), '');
  return digits.length >= 3 && (c.number ?? '').replaceAll(RegExp(r'\D'), '').contains(digits);
}

/// A code to type on Microsoft's page ([page]) to sign in, good until [until].
class TeamsCode {
  const TeamsCode({required this.user, required this.page, required this.until});
  final String user;
  final String page;
  final DateTime until;
}

bool sameInboxChats(List<InboxChat> a, List<InboxChat> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final x = a[i], y = b[i];
    if (x.id != y.id ||
        x.title != y.title ||
        x.snippet != y.snippet ||
        x.unread != y.unread ||
        x.date != y.date ||
        x.avatar != y.avatar ||
        x.lastFromMe != y.lastFromMe ||
        x.group != y.group ||
        x.pinned != y.pinned ||
        x.muted != y.muted) {
      return false;
    }
  }
  return true;
}

/// Whether [a] and [b] say the same in every field, drawn or not: most networks make a chat's messages anew at each
/// event, and a line whose message says what it said is drawn as it was (InboxSaid, lib/ui/inbox_ui.dart). A field
/// added to a message, or to what is in one, has to be added here, or a line goes stale when it changes
/// (test/perf_audit6_inbox3_test.dart reads the fields from this file). Of a reaction's names only whether there are
/// any is looked at: who gave it is asked of the message as it is then.
bool sameInboxMessage(InboxMessage a, InboxMessage b) =>
    identical(a, b) ||
    a.id == b.id &&
        a.localId == b.localId &&
        a.via == b.via &&
        a.text == b.text &&
        a.date == b.date &&
        a.mine == b.mine &&
        a.sender == b.sender &&
        a.senderId == b.senderId &&
        a.state == b.state &&
        a.event == b.event &&
        a.edited == b.edited &&
        a.pinned == b.pinned &&
        a.mentioned == b.mentioned &&
        a.broadcast == b.broadcast &&
        a.unreadReply == b.unreadReply &&
        a.thread == b.thread &&
        a.replyCount == b.replyCount &&
        a.lastReply == b.lastReply &&
        a.replyAuthor == b.replyAuthor &&
        a.replyTo == b.replyTo &&
        a.replyText == b.replyText &&
        a.replySender == b.replySender &&
        a.cardsOnly == b.cardsOnly &&
        _each(a.replyUsers, b.replyUsers, _equal) &&
        _each(a.versions, b.versions, _equal) &&
        _each(a.mentions, b.mentions, _equal) &&
        _each(a.reactions, b.reactions, _sameReaction) &&
        _each(a.media, b.media, _sameMedia) &&
        _each(a.cards, b.cards, _sameCard);

bool _equal(Object? a, Object? b) => a == b;

bool _each<T>(List<T> a, List<T> b, bool Function(T a, T b) same) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!same(a[i], b[i])) return false;
  }
  return true;
}

bool _sameReaction(InboxReaction a, InboxReaction b) =>
    a.emoji == b.emoji && a.count == b.count && a.mine == b.mine && (a.loadNames == null) == (b.loadNames == null);

bool _sameMedia(InboxMedia a, InboxMedia b) =>
    a.kind == b.kind &&
    a.fileId == b.fileId &&
    a.mime == b.mime &&
    a.path == b.path &&
    a.name == b.name &&
    a.size == b.size &&
    a.width == b.width &&
    a.height == b.height &&
    a.duration == b.duration &&
    a.thumbId == b.thumbId &&
    a.thumbPath == b.thumbPath;

/// The kind of card counts too: only the app's own task cards may act (AssistantTaskCard), and what such a one has of
/// its own, the network it acts for, is the one its message is from.
bool _sameCard(InboxCard a, InboxCard b) =>
    a.runtimeType == b.runtimeType &&
    a.color == b.color &&
    a.pretext == b.pretext &&
    a.author == b.author &&
    a.title == b.title &&
    a.text == b.text &&
    a.footer == b.footer &&
    a.link == b.link &&
    a.source == b.source &&
    a.date == b.date &&
    _each(a.images, b.images, _equal) &&
    _each(a.buttons, b.buttons, _equal) &&
    _each(a.fields, b.fields, (x, y) => x.title == y.title && x.value == y.value && x.short == y.short);
