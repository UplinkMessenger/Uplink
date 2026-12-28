import 'chat/hidden_chats.dart';
import 'app/native_client.dart';
import 'platform_info.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'desktop/linux_voice.dart' show LinuxVoice;
import 'files/file_kinds.dart';
import 'chat/kept_lists.dart';
import 'perf/memory_policy.dart';
import 'analytics/analytics.dart';
import 'store_build.dart';
import 'net/required_version.dart';
import 'package:flutter/services.dart';
import 'package:uplink_core/uplink_core.dart' as core;

DateTime? _channelDate(int? millis) => millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);

/// A person in a conversation: their number (or email address, for an MMS) and what the phone's contacts know of them.
class Person {
  const Person({required this.address, this.name, this.photo, this.business, this.gmGroup});

  /// The source conversation, carried with each row because callers open threads with just their people.
  /// An empty ID denotes a group that cannot safely be answered.
  final String? gmGroup;
  final String address;
  final String? name;
  final String? photo;

  /// What Google Messages calls them, for a business that writes by RCS: it has an id where a person has a number,
  /// and its conversation was called by that id (android RcsBusiness). Not a [name]: a business is in nobody's
  /// contacts, so what is sorted and hushed for someone unknown is for it too.
  final String? business;

  /// Whether [other] says everything this does: every field above.
  bool same(Person other) => address == other.address && name == other.name && photo == other.photo && business == other.business && gmGroup == other.gmGroup;

  /// What they are called on the screen: their name in the contacts, else a business's name, else the number.
  String get label => core.smsLabel(address: address, name: name, business: business);

  factory Person.from(Map m) => _rows([m]).single;
  static List<Person> _rows(List? rows) => core.smsPeopleReply(jsonEncode(rows))!.map(_fromReply).toList();
  static Person _fromReply(core.SmsPersonReply r) => Person(
        address: r.address, name: r.name, photo: r.photo, business: r.business, gmGroup: r.gmGroup,
      );
}

/// A group notice can name just its latest writer. Never treat that writer as the recipient.
String? gmGroupOf(List<Person> people) {
  return core.smsGoogleGroup([for (final p in people) (address: p.address, group: p.gmGroup)]);
}

const gmGroupUnavailable = "Can't verify this group. Open the conversation in Google Messages.";

/// One conversation as the list shows it, read from the map the native side (or the link to the phone) answers with.
class Conversation {
  const Conversation({
    required this.id,
    required this.date,
    required this.people,
    required this.snippet,
    required this.unread,
    required this.error,
    required this.archived,
    this.pinned = false,
    this.name,
    this.groupId,
    this.muted = false,
    this.blocked = false,
    this.draft,
    this.encrypted = false,
    this.heard,
  });
  /// Android's thread id.
  final int id;

  /// When the newest message in it was written.
  final DateTime date;
  final List<Person> people;

  /// The line under the title in the list.
  final String snippet;
  final bool unread;

  /// Something in it was not sent.
  final bool error;
  final bool archived;
  final bool pinned;
  final bool muted;

  /// This conversation with its archive or its pin changed, or read: what the list shows at once, before Android
  /// answers.
  Conversation copyWith({bool? archived, bool? pinned, bool? unread}) => Conversation(
        id: id,
        date: date,
        people: people,
        snippet: snippet,
        unread: unread ?? this.unread,
        error: error,
        archived: archived ?? this.archived,
        pinned: pinned ?? this.pinned,
        name: name,
        groupId: groupId,
        muted: muted,
        blocked: blocked,
        draft: draft,
        encrypted: encrypted,
        heard: heard,
      );

  /// What someone not in the contacts last sent here, where it is not the newest message (your reply may be): what
  /// the list sorts the conversation by (lib/plugins). Null for a contact, a group, or where nothing came in.
  final String? heard;

  /// The one person of the conversation is on Android's blocked list.
  final bool blocked;

  /// What was typed here and not sent.
  final String? draft;

  /// Encryption is on with the one person of the conversation.
  final bool encrypted;

  /// A name given to the conversation on this phone (android Store.threadName): a group's. Null where none was.
  final String? name;

  /// The group of friends this conversation is (lib/friends/groups.dart), by its id; null for any other.
  final String? groupId;

  /// Whether [o] is this conversation with nothing in it changed: every field above, and everyone in it. What a list read
  /// again is held against ([sameConversations]), so a field left out here would be one the list never hears change:
  /// test/ui/chat/perf_audit6_list2_test.dart reads the fields from this file.
  bool same(Conversation o) =>
      id == o.id &&
      date == o.date &&
      snippet == o.snippet &&
      unread == o.unread &&
      error == o.error &&
      archived == o.archived &&
      pinned == o.pinned &&
      muted == o.muted &&
      heard == o.heard &&
      blocked == o.blocked &&
      draft == o.draft &&
      encrypted == o.encrypted &&
      name == o.name &&
      groupId == o.groupId &&
      people.length == o.people.length &&
      people.indexed.every((p) => p.$2.same(o.people[p.$1]));

  // A row asks for its title and group status more than once, including on
  // hover. Share the core's answer while the people are the same. Some
  // callers update their list in place, so keep a snapshot of its members.
  static final _captions = Expando<({List<Person> people, core.SmsCaption value})>();
  core.SmsCaption get _shown {
    final had = _captions[this];
    if (had != null && listEquals(had.people, people)) return had.value;
    final value = _caption(people, name, groupId);
    _captions[this] = (people: List.of(people, growable: false), value: value);
    return value;
  }

  /// What the conversation is called: its name where it was given one, else its people.
  String get title => _shown.title;

  static core.SmsCaption _caption(List<Person> people, String? title, String? group) => core.smsCaption(
    people: [for (final p in people) (address: p.address, name: p.name, business: p.business, group: p.gmGroup)],
    title: title,
    grouped: group != null,
  );

  /// A conversation by its people: the one person, or a group's first names.
  static String peopleTitle(List<Person> people) => _caption(people, null, null).people;
  /// More than one other person, or a group of friends (which may have no one else in it yet).
  bool get group => _shown.group;

  factory Conversation.from(Map m) => _rows([m]).single;
  static List<Conversation> _rows(List? rows) => core.smsChatsReply(jsonEncode(rows))!.map(_fromReply).toList();
  static Conversation _fromReply(core.SmsChatReply r) => Conversation(
        id: r.id, date: DateTime.fromMillisecondsSinceEpoch(r.date), people: r.people.map(Person._fromReply).toList(),
        snippet: r.snippet, unread: r.unread, error: r.error, archived: r.archived, pinned: r.pinned, name: r.name,
        groupId: r.groupId, muted: r.muted, blocked: r.blocked, draft: r.draft, encrypted: r.encrypted, heard: r.heard,
      );
}

/// A part of a picture message that is not its words: a picture, a video, a sound, a file.
class Attachment {
  const Attachment({required this.id, required this.type, this.name});

  /// The part's id, which [Sms.part] fetches its bytes by.
  final int id;

  /// Its MIME type.
  final String type;
  final String? name;

  // The same attachment can be shown with a different picture reader.
  static final _withHeic = Expando<core.SmsMedia>();
  static final _withoutHeic = Expando<core.SmsMedia>();

  core.SmsMedia get _media {
    final heic = readsHeic();
    final cache = heic ? _withHeic : _withoutHeic;
    return cache[this] ??= core.smsMedia(mime: type, name: name, heic: heic);
  }

  bool get isImage => _media.image;
  bool get isAudio => _media.audio;
  bool get isVideo => _media.video;
  bool get isSticker => _media.sticker;
  String get ending => _media.ending;

  bool same(Attachment other) => id == other.id && type == other.type && name == other.name;
}

/// A lot of conversations, and the row of Android's list the next lot starts at: null at the end.
class ConversationPage {
  const ConversationPage(this.items, this.next, {this.floor});
  final List<Conversation> items;
  final int? next;

  /// Where more follow: the date every conversation newer than which is in this lot or one before it. A first lot also
  /// holds older ones (the pinned, the newest unread), so the oldest of its conversations does not say. Null at the
  /// end, and from a phone whose build does not say it.
  final DateTime? floor;
}

/// Whether [a] and [b] are the same conversations in the same order, with nothing in any of them changed.
bool sameConversations(List<Conversation> a, List<Conversation> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i]) && !a[i].same(b[i])) return false;
  }
  return true;
}

/// sending, sent, delivered, failed, received, and for a picture message the carrier has announced that is not here:
/// downloading (being brought down now), pending_download (it could not be: the conversation offers to try again).
class Message {
  const Message({
    required this.id,
    required this.kind,
    required this.address,
    required this.body,
    required this.date,
    required this.outgoing,
    required this.state,
    this.attachments = const [],
    this.edited = false,
    this.original,
    this.encrypted = false,
    this.notice,
    this.why,
    this.missing,
    this.via,
    this.read = true,
    this.reactions = const [],
  });

  /// Reactions on it as the network keeps them (Google Messages' connection: each emoji, not who): drawn under it with
  /// those that came as texts, each emoji once.
  final List<String> reactions;

  /// Whether it had been read when it was read from the phone: an incoming one not yet looked at is false. Where the
  /// phone does not say (an older one), it is taken as read, so nothing is marked new that is not.
  final bool read;
  final int id;

  /// Which of the phone's stores it is in: 'sms', 'mms' or 'rcs'. An id is unique only within its kind, see [key].
  final String kind;

  /// Who it is from, or to.
  final String address;
  final String body;
  final DateTime date;
  final bool outgoing;
  final String state;
  final List<Attachment> attachments;

  /// Changed on this phone after it was sent ([Sms.editMessage]); [original] is what it first said.
  final bool edited;
  final String? original;

  /// It travelled sealed by Uplink's own encryption and was opened here.
  final bool encrypted;

  /// Not words to show in a bubble: 'key' (it carried an encryption key) or 'undecryptable' (sealed, and the key to
  /// open it is not here).
  final String? notice;

  /// Why it was not sent, where it was not and the phone knows (a picture message: android/.../MmsWhy.kt).
  final String? why;

  /// What a message of Google Messages' carried that this phone could not get (its notification said "Photo" and
  /// nothing more): "Picture", "Video", "Voice message", "Picture message" or "Attachment"; null for the rest.
  final String? missing;

  /// 'net' where it came or went by the app's routes, between friends, not as a text (lib/friends/friends.dart).
  final String? via;

  /// What the message is known by across the kinds.
  String get key => '$kind:$id';

  /// Whether [other] says everything this does: a conversation read again keeps the messages it had, so that only the
  /// rows of those that changed are drawn (lib/ui/chat/thread.dart). Each field is here, and a new one belongs here too
  /// (test/friends/perf_audit6_dm_test.dart fails until it is).
  bool same(Message other) =>
      id == other.id &&
      kind == other.kind &&
      address == other.address &&
      body == other.body &&
      date == other.date &&
      outgoing == other.outgoing &&
      state == other.state &&
      attachments.length == other.attachments.length &&
      attachments.indexed.every((a) => a.$2.same(other.attachments[a.$1])) &&
      edited == other.edited &&
      original == other.original &&
      encrypted == other.encrypted &&
      notice == other.notice &&
      why == other.why &&
      missing == other.missing &&
      via == other.via &&
      read == other.read &&
      listEquals(reactions, other.reactions);

  factory Message.from(Map m) => _rows([m]).single;
  static List<Message> _rows(List? rows) => core.smsMessagesReply(jsonEncode(rows))!.map(_fromReply).toList();
  static Message _fromReply(core.SmsMessageReply r) => Message(
        id: r.id, kind: r.kind, address: r.address, body: r.body, date: DateTime.fromMillisecondsSinceEpoch(r.date),
        outgoing: r.outgoing, state: r.state,
        attachments: [for (final p in r.parts) Attachment(id: p.id, type: p.mime, name: p.name)], edited: r.edited,
        original: r.original, encrypted: r.encrypted, notice: r.notice, why: r.why, missing: r.missing, via: r.via,
        read: r.read, reactions: r.reactions,
      );
}

/// What stands between this phone and picture messages (android/.../MmsDiag.kt), and how the last ones went.
class MmsStatus {
  const MmsStatus({this.dataOn, this.carrier, this.sim = true, this.allowed, this.maxBytes, this.lastSend, this.lastDownload, this.waiting = 0});

  /// Mobile data is on: picture messages go over it, even on Wi-Fi. Null where Android would not say.
  final bool? dataOn;
  final String? carrier;
  final bool sim;

  /// The carrier's settings on this phone allow picture messages. Null where Android would not say.
  final bool? allowed;
  final int? maxBytes;
  final MmsAttempt? lastSend;
  final MmsAttempt? lastDownload;

  /// Picture messages announced and not yet fetched.
  final int waiting;

  factory MmsStatus.from(Map m) {
    final r = core.smsMmsReply(jsonEncode(m))!;
    return MmsStatus(
      dataOn: r.dataOn, carrier: r.carrier, sim: r.sim, allowed: r.allowed, maxBytes: r.maxBytes,
      lastSend: MmsAttempt._fromReply(r.lastSend), lastDownload: MmsAttempt._fromReply(r.lastDownload), waiting: r.waiting,
    );
  }

  /// Whether [other] says everything this does: each field is here, and a new one belongs here too
  /// (test/friends/perf_audit6_dm_test.dart fails until it is).
  bool same(MmsStatus other) =>
      dataOn == other.dataOn &&
      carrier == other.carrier &&
      sim == other.sim &&
      allowed == other.allowed &&
      maxBytes == other.maxBytes &&
      (lastSend?.same(other.lastSend) ?? other.lastSend == null) &&
      (lastDownload?.same(other.lastDownload) ?? other.lastDownload == null) &&
      waiting == other.waiting;

  /// What would stop one going, in a line; null where nothing is seen to.
  String? get obstacle => switch (core.smsObstacle(sim: sim, allowed: allowed, data: dataOn)) {
    core.SmsObstacle.sim => 'There is no SIM for texts',
    core.SmsObstacle.carrier => 'The carrier has picture messaging switched off for this SIM',
    core.SmsObstacle.data => 'Mobile data is off. Picture messages need it, even on Wi-Fi',
    null => null,
  };

  String report(String version) => [
        'Uplink $version, picture messages',
        'Carrier: ${carrier ?? 'not said'}',
        'SIM for texts: ${sim ? 'yes' : 'none'}',
        'Mobile data: ${dataOn == null ? 'not said' : (dataOn! ? 'on' : 'off')}',
        'Allowed by the carrier\'s settings: ${allowed == null ? 'not said' : (allowed! ? 'yes' : 'no')}',
        'Largest message: ${maxBytes == null ? 'not said' : '${maxBytes! ~/ 1024} KB'}',
        'Last sent: ${lastSend == null ? 'none yet' : lastSend!.line}',
        'Last fetched: ${lastDownload == null ? 'none yet' : lastDownload!.line}',
        'Waiting to be fetched: $waiting',
      ].join('\n');
}

/// How one picture message went: sent or fetched, or why not.
class MmsAttempt {
  const MmsAttempt({required this.at, required this.ok, required this.detail});
  final DateTime at;
  final bool ok;
  final String detail;

  /// Whether [other] says everything this does.
  bool same(MmsAttempt? other) => other != null && at == other.at && ok == other.ok && detail == other.detail;

  factory MmsAttempt.from(Map m) => _fromReply(core.smsAttemptReply(jsonEncode(m)))!;

  static MmsAttempt? _fromReply(core.SmsAttemptReply? r) =>
      r == null ? null : MmsAttempt(at: DateTime.fromMillisecondsSinceEpoch(r.at), ok: r.ok, detail: r.detail);
  /// The attempt in a line, with its time to the minute.
  String get line => '${ok ? 'worked' : 'failed'}: $detail (${at.toIso8601String().substring(0, 16).replaceFirst('T', ' ')})';
}

/// One of Google Messages' notification channels, as it was when a notification last came on it (android GmBridge):
/// its "Incoming messages", or a conversation's own, which overrides that one.
class GmChannel {
  const GmChannel({required this.id, required this.name, required this.loud, required this.popup, this.conversation, this.title});
  final String id;
  final String name;

  /// Makes a sound (importance Default or more); [popup] also shows over the screen (High).
  final bool loud;
  final bool popup;
  final String? conversation;

  /// The conversation's title where the channel is one conversation's.
  final String? title;

  factory GmChannel.from(Map m) => _rows([m]).single;
  static List<GmChannel> _rows(List? rows) => core.smsChannelsReply(jsonEncode(rows))!.map(_fromReply).toList();
  static GmChannel _fromReply(core.SmsChannelReply r) => GmChannel(
        id: r.id, name: r.name, loud: r.loud, popup: r.popup, conversation: r.conversation, title: r.title,
      );

  /// How it reads in a list: a conversation's by the conversation.
  String get label => core.smsChannelLabel(name: name, conversation: conversation != null, title: title);
}

/// What the phone lets the app do: whether it is the default texting app, and the permissions it has been given
/// (the contacts, notifications, the phone).
class SmsStatus {
  const SmsStatus({required this.isDefault, required this.contacts, required this.notifications, required this.phone, this.gmInstalled = false, this.bridge = false, this.sms = false, this.gmDefault = false, this.bubbles, this.battery});

  /// Whether Android lets the app run while the phone sleeps (android Reach.kt, GMFB-28): a friend's call can ring
  /// then. Null where that is not known or not a question (a build from before it, a computer).
  final bool? battery;
  final bool isDefault;
  final bool contacts;
  final bool notifications;
  final bool phone;

  /// Beside Google Messages (android GmBridge.kt): whether it is on the phone, whether Uplink may read its
  /// notifications, and whether Uplink may read the SMS database and send texts without being the default.
  final bool gmInstalled;
  final bool bridge;
  final bool sms;

  /// Google Messages is the default SMS app now (RCS works only there).
  final bool gmDefault;

  /// Android's own setting for the app's conversation bubbles (android Bubbles.kt, GMFB-8): 'all', 'selected' (the
  /// conversations the person chose), 'none', or null where the phone has none (before Android 11, or a computer).
  final String? bubbles;

  /// Uplink beside Google Messages, not the default: its RCS chats come through its notifications.
  core.SmsAccess get _access => core.smsAccess(defaultApp: isDefault, bridge: bridge, sms: sms);
  bool get beside => _access.beside;

  /// The app can run: the default, or beside Google Messages.
  bool get usable => _access.usable;

  /// Whether [other] says everything this does: each field is here, and a new one belongs here too, as in the other
  /// answers that Settings compares with the last ones (test/ui/settings/perf_audit6_settings2_test.dart fails until it is).
  bool same(SmsStatus other) =>
      battery == other.battery &&
      isDefault == other.isDefault &&
      contacts == other.contacts &&
      notifications == other.notifications &&
      phone == other.phone &&
      gmInstalled == other.gmInstalled &&
      bridge == other.bridge &&
      sms == other.sms &&
      gmDefault == other.gmDefault &&
      bubbles == other.bubbles;

  factory SmsStatus.from(Map m) {
    final r = core.smsPermissionReply(jsonEncode(m))!;
    return SmsStatus(
      isDefault: r.isDefault, contacts: r.contacts, notifications: r.notifications, phone: r.phone,
      gmInstalled: r.gmInstalled, bridge: r.bridge, sms: r.sms, gmDefault: r.gmDefault, bubbles: r.bubbles, battery: r.battery,
    );
  }
}

/// Where Uplink's own encryption stands with one person (android/.../E2e.kt): none, offered (your key sent,
/// theirs awaited), pending (theirs here, your yes awaited), on.
class E2eState {
  const E2eState({this.address = '', this.state = 'none', this.verified = false, this.changed = false, this.safety, this.person, this.hasGhost = false, this.declined = false, this.plain = 0, this.friend = '', this.id, this.otherIds = const []});
  final String address;
  final String state;
  final bool verified;

  /// Their install's name: the id the key held for them makes (android E2e.state), 32 hex digits; null where no key
  /// of theirs is held, or the record came from somewhere that does not say. Who is a friend to the direct route, who
  /// sent a friend's words and where they are sent are decided by this, never by an address (lib/net/net.dart,
  /// lib/friends/friends.dart). For a friend by username, the install their username stands for (FriendDirectory.states).
  final String? id;

  /// For a friend by username, their other installs that are friends here too, by name: one that came again with a
  /// new key, kept beside the newest (Buddies.onePerUsername). What comes sealed from one of them is theirs as well;
  /// what is sent goes to [id] alone. Empty for a number.
  final List<String> otherIds;

  /// The same record with [friend] changed, and everything else as it is.
  E2eState withFriend(String friend) => E2eState(address: address, state: state, verified: verified, changed: changed, safety: safety, person: person, hasGhost: hasGhost, declined: declined, plain: plain, friend: friend, id: id, otherIds: otherIds);

  /// Whether [other] says everything this does: each field is here, and a new one belongs here too
  /// (test/ui/chat/perf_audit6_thread_test.dart fails until it is).
  bool same(E2eState other) =>
      address == other.address &&
      state == other.state &&
      verified == other.verified &&
      changed == other.changed &&
      safety == other.safety &&
      (person == null ? other.person == null : other.person != null && person!.same(other.person!)) &&
      hasGhost == other.hasGhost &&
      declined == other.declined &&
      plain == other.plain &&
      friend == other.friend &&
      id == other.id &&
      listEquals(otherIds, other.otherIds);

  /// A different key arrived from someone already exchanged with.
  final bool changed;

  /// Thirty digits, the same on both phones when nobody is in the middle.
  final String? safety;
  final Person? person;

  /// They are known to have Uplink: a text only the app writes has come from them (its invisible hello,
  /// a key, a background).
  final bool hasGhost;

  /// The person here turned encryption off with them: it is not offered again.
  final bool declined;

  /// How many texts have come from them without encryption while it is on, and not been put away (android
  /// E2e.arrived): they may have turned it off or changed phones, and then cannot read what goes to them sealed.
  final int plain;

  /// Their texts are coming plain though encryption is on: the conversation says so, with a way to turn it off.
  bool get plainWarning => _flags.warning;
  core.SmsPeerFlags get _flags => core.smsPeerFlags(state: state, plain: plain, friend: friend, installed: hasGhost, declined: declined);

  bool get on => _flags.on;

  /// Where being friends with them stands (lib/friends/friends.dart): '' (not), 'want' (this phone means to ask
  /// once keys are exchanged), 'asked' (it asked), 'invited' (they asked), 'yes' (both said so).
  final String friend;
  bool get isFriend => _flags.friend;

  /// Both phones have the app and nothing has been exchanged yet: the conversation offers encryption.
  bool get offerable => _flags.offerable;

  factory E2eState.from(Map m) => _rows([m]).single;
  static List<E2eState> _rows(List? rows) => core.smsPeersReply(jsonEncode(rows))!.map(_fromReply).toList();
  static E2eState _fromReply(core.SmsPeerReply r) => E2eState(
        address: r.address, state: r.state, verified: r.verified, changed: r.changed, safety: r.safety,
        person: r.person == null ? null : Person._fromReply(r.person!), hasGhost: r.hasGhost, declined: r.declined,
        plain: r.plain, friend: r.friend, id: r.id, otherIds: r.others,
      );
}

/// Coming from another texting app (android/.../Arriving.kt): what can be seen of the app being left and of Android's
/// own store of texts. Android tells no app whether RCS is on for a number, so that is never among it.
class Arriving {
  const Arriving({this.old, this.oldLabel, this.oldInstalled = false, this.oldHasRcs = false, this.texts, this.recentTexts, this.pictures, this.lastReceived, this.samsungChats, this.sideloaded = false, this.android = 0});

  /// The app being left, by its package and its name; null where none is known.
  final String? old;
  final String? oldLabel;
  final bool oldInstalled;

  /// It is one that keeps RCS chats of its own (Google Messages, Samsung Messages).
  final bool oldHasRcs;

  /// How many texts Android's store holds, how many of them are of the last thirty days, and how many picture
  /// messages; null until this app holds the SMS role.
  final int? texts;
  final int? recentTexts;
  final int? pictures;
  final DateTime? lastReceived;

  /// RCS chats Samsung Messages keeps, where its store will say how many.
  final int? samsungChats;

  /// This copy was installed from a file, not by a store: Android may refuse it the SMS role or a permission until
  /// "Allow restricted settings" is chosen on its page.
  final bool sideloaded;
  final int android;

  String get app => oldLabel ?? 'your old texting app';

  /// RCS is worth talking about: the app being left keeps RCS chats, and is still on the phone.
  bool get rcsLikely => core.smsMayHaveRcs(oldInstalled, oldHasRcs);

  /// Whether [other] says everything this does ([SmsStatus.same]).
  bool same(Arriving other) =>
      old == other.old &&
      oldLabel == other.oldLabel &&
      oldInstalled == other.oldInstalled &&
      oldHasRcs == other.oldHasRcs &&
      texts == other.texts &&
      recentTexts == other.recentTexts &&
      pictures == other.pictures &&
      lastReceived == other.lastReceived &&
      samsungChats == other.samsungChats &&
      sideloaded == other.sideloaded &&
      android == other.android;

  factory Arriving.from(Map m) {
    final r = core.smsArrivalReply(jsonEncode(m))!;
    return Arriving(
      old: r.old, oldLabel: r.oldLabel, oldInstalled: r.oldInstalled, oldHasRcs: r.oldHasRcs,
      texts: r.texts, recentTexts: r.recentTexts, pictures: r.pictures, lastReceived: _channelDate(r.lastReceived),
      samsungChats: r.samsungChats, sideloaded: r.sideloaded, android: r.android,
    );
  }
}

/// Where the app's own update stands: idle, disabled, checking, upToDate, available, downloading, ready, installing,
/// failed.
class UpdateState {
  const UpdateState({this.phase = 'idle', this.current = '', this.available, this.progress, this.error, this.auto = true, this.canInstall = true, this.source = '', this.required});
  final String phase;
  final String current;
  final String? available;
  final double? progress;
  final String? error;
  final bool auto;
  final bool canInstall;
  final String source;

  /// The oldest version still let on, where apk.json names one its own release meets (lib/net/required_version.dart).
  final String? required;

  /// Whether [other] says everything this does ([SmsStatus.same]).
  bool same(UpdateState other) =>
      phase == other.phase &&
      current == other.current &&
      available == other.available &&
      progress == other.progress &&
      error == other.error &&
      auto == other.auto &&
      canInstall == other.canInstall &&
      source == other.source &&
      required == other.required;

  factory UpdateState.from(Map m) => UpdateState._fromReply(core.smsUpdateReply(jsonEncode(m))!);
  factory UpdateState._fromReply(core.SmsUpdateReply r) => UpdateState(
      phase: r.phase, current: r.current, available: r.available, progress: r.progress, error: r.error,
      auto: r.auto, canInstall: r.canInstall, source: r.source, required: r.minimum,
    );
}

/// What a notification or another app asked to open.
class OpenRequest {
  const OpenRequest({this.homeWidget, this.thread, this.addresses = const [], this.body, this.computers = false, this.pairing, this.inbox, this.circle, this.add, this.relay});
  final int? thread;

  final String? homeWidget;

  /// A chat on Signal or Telegram (`network:chat`), from its notification (lib/inbox/alerts.dart).
  final String? inbox;
  final List<String> addresses;
  final String? body;

  /// The "Paired with …" notification was tapped: Settings › Computers.
  final bool computers;

  /// A computer's pairing link was opened (the phone's camera read its QR code): the pairing page, with it.
  final String? pairing;

  /// A circle's invite link was opened (https://satellite.im/join/#c.…): its invite, to Join or put off
  /// (lib/ui/circles/circle_invite_card.dart).
  final String? circle;

  /// Someone's add-me link was opened (https://satellite.im/add/maya; lib/friends/add_link.dart): asked whether to send
  /// them a friend request.
  final String? add;

  /// A relay's link was opened (`ghostmsg://relay?a=…`, from the QR code of a relay hosted from someone's app;
  /// lib/relay_host): asked whether to use it.
  final String? relay;

  /// What was opened, as analytics counts it (UsageEvent.notificationOpened): never whose or which.
  String get kind => core.openRequest(intent, (shell: true, navigator: true, ready: true, due: false, standalone: false, named: true)).kind;

  core.OpenIntent get intent => (
    widget: homeWidget, inbox: inbox, circle: circle, add: add, relay: relay, pair: pairing,
    computers: computers, thread: thread, addressed: addresses.isNotEmpty, body: body != null,
  );

  factory OpenRequest.from(Map m) => OpenRequest._fromReply(core.smsOpenReply(jsonEncode(m))!);
  factory OpenRequest._fromReply(core.SmsOpenReply r) => OpenRequest(
      homeWidget: r.homeWidget, thread: r.thread, addresses: r.addresses, body: r.body, computers: r.computers,
      pairing: r.pairing, inbox: r.inbox, circle: r.circle, add: r.add, relay: r.relay,
    );
}

/// A computer this phone is paired with (android/.../Desk.kt, docs/app/desktop.md).
class Computer {
  const Computer({required this.id, required this.name, this.mode = 'both', this.relay = '', this.since, this.seen, this.via});
  final String id;
  final String name;

  /// How the two connect: both (the local network first, the relay when that fails), local, relay.
  final String mode;
  final String relay;
  final DateTime? since;
  final DateTime? seen;

  /// How it is connected now: local, relay, or null when it is not.
  final String? via;

  /// Whether [other] says everything this does ([SmsStatus.same]).
  bool same(Computer other) => id == other.id && name == other.name && mode == other.mode && relay == other.relay && since == other.since && seen == other.seen && via == other.via;

  factory Computer.from(Map m) {
    final r = core.smsComputerReply(jsonEncode(m))!;
    return Computer(
      id: r.id, name: r.name, mode: r.mode, relay: r.relay, via: r.via,
      since: _channelDate(r.since), seen: _channelDate(r.seen),
    );
  }
}

/// A pairing with a computer while it is being made: none, waiting (for the computer to connect), code (both show
/// six digits to compare), done, failed.
class PairingState {
  const PairingState({this.phase = 'none', this.name = '', this.mode = 'both', this.offered = 'both', this.relay = '', this.code, this.mine = false, this.theirs = false, this.error});
  final String phase;
  final String name;

  /// How the two will connect, chosen here; [offered] is what the computer chose, and how it is reached to pair.
  final String mode;
  final String offered;
  final String relay;
  final String? code;

  /// "They match" was said here, and on the computer.
  final bool mine;
  final bool theirs;
  final String? error;

  factory PairingState.from(Map m) {
    final r = core.smsPairReply(jsonEncode(m))!;
    return PairingState(
      phase: r.phase, name: r.name, mode: r.mode, offered: r.offered, relay: r.relay,
      code: r.code, mine: r.mine, theirs: r.theirs, error: r.error,
    );
  }
}

/// Where the screens' calls go. On the phone, Android's channel. On the Mac (lib/desktop), the link to the phone:
/// the same calls by the same names, answered by the phone, so the conversations are drawn by the same screens.
abstract class SmsCalls {
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]);
}

/// Calls on a paired computer that answer the app's own network here, not on the phone (lib/desktop/own_calls.dart).
abstract class OwnNetworkCalls {}

/// Calls answered on the Android phone itself, though not straight by its channel: what keeps the phone's friends by
/// username in Dart in front of it (lib/standalone/overlay.dart). [Sms.remote] stays false behind one.
abstract class PhoneSide {}

/// Calls that reach the phone from somewhere else (a computer's link) and say what the phone at their other end can
/// do: an older Uplink there does less. [caps] names what it does beyond the first few (android
/// DeskCalls.CAPS), so a screen offers only what will work ([Sms.can]).
abstract class CapableCalls {
  Set<String> get caps;
}

/// The calls on the phone itself: straight to the native side by its method channel.
class _ChannelCalls implements SmsCalls {
  const _ChannelCalls();
  static const _channel = MethodChannel('ghost_messaging/sms');

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => _channel.invokeMethod<T>(method, arguments);
}

/// A video in a message, as the conversation draws it before it is played: a picture of where it starts (null where
/// none can be made of it) and how long it runs.
class VideoPreview {
  const VideoPreview({this.picture, this.length = Duration.zero, this.width = 0, this.height = 0, this.videoWidth = 0, this.videoHeight = 0});
  final Uint8List? picture;
  final Duration length;

  /// The picture's size, in pixels.
  final int width;
  final int height;

  /// The video as it arrived: its own size as it plays, in pixels; 0 where not known.
  final int videoWidth;
  final int videoHeight;

  /// It came small: under 480 pixels the short way, which is what a phone makes of a video to send it as a picture
  /// message (a carrier takes about a megabyte). One filmed and sent whole is 720 or more.
  bool get small => core.smsSmallVideo(videoWidth, videoHeight);

  /// Nothing is known of it: not a picture, not its length.
  bool get empty => core.smsVideoMissing(picture != null, length.inMicroseconds);

  factory VideoPreview.from(Map? m) {
    // Keep thumbnail bytes out of the metadata crossing the bridge.
    final r = core.smsVideoReply(jsonEncode({...?m}..remove('picture')))!;
    return VideoPreview(
      picture: m?['picture'] as Uint8List?, length: Duration(milliseconds: r.millis),
      width: r.width, height: r.height, videoWidth: r.videoWidth, videoHeight: r.videoHeight,
    );
  }
}

/// Where the voice message being played has got to (android/.../Voice.kt): its part, and whether it is playing now.
class VoicePlayback {
  const VoicePlayback({required this.part, required this.position, required this.length, required this.playing});
  /// The attachment's id; -1 where none is.
  final int part;
  final Duration position;
  final Duration length;
  final bool playing;

  factory VoicePlayback.from(Map m) => VoicePlayback._fromReply(core.smsVoiceReply(jsonEncode(m))!);
  factory VoicePlayback._fromReply(core.SmsVoiceReply r) => VoicePlayback(
      part: r.part, position: Duration(milliseconds: r.position), length: Duration(milliseconds: r.length), playing: r.playing,
    );
}

/// The native side (android/.../MainActivity.kt): Android's SMS database, sending, the SMS role.
class Sms {
  Sms._() {
    // This singleton lives for the process. Trim already-loaded attachments
    // on pressure even if the user never opens another message.
    MemoryPolicy.constrained.addListener(_trimParts);
  }
  static final Sms instance = Sms._();

  static SmsCalls _calls = const _ChannelCalls();
  static const _events = EventChannel('ghost_messaging/events');

  /// The Mac sets this to its link to the phone before anything is drawn (lib/desktop/remote.dart).
  static set calls(SmsCalls calls) {
    if (identical(_calls, calls)) return;
    // A part number only identifies a file within its source. Old completions
    // are ignored by part() after the matching future leaves the cache.
    for (final id in core.smsDropHandles(instance._parts.keys.toList(), true)) {
      instance._parts.remove(id);
    }
    instance._partFiles.clear();
    _calls = calls;
  }

  /// These screens are not on the Android phone: no texts here, so what only the phone can do is not offered. True on
  /// a computer and on an iPhone, paired or not.
  static bool get remote => !(_calls is _ChannelCalls || _calls is PhoneSide);

  static core.SmsSource? _source;
  static late core.SmsHost _hostView;
  static core.SmsHost get _host {
    final core.SmsSource source = (
      remote: remote, standalone: standalone, phoneTexts: phoneTexts, own: _calls is OwnNetworkCalls,
      browser: browser, calls: browserCalls, files: browserFiles, wide: browserWide, system: PlatformInfo.operatingSystem,
      nativeAndroid: NativeClient.current == NativeClient.android,
    );
    if (_source != source) {
      _hostView = core.smsHost(source);
      _source = source;
    }
    return _hostView;
  }

  /// The calls as they are answered now: the phone's channel, or what stands in front of it (lib/standalone).
  // ignore: unnecessary_getters_setters
  static SmsCalls get calls => _calls;

  /// An iPhone of its own (lib/standalone):
  /// no phone to ask, so the routes, the relay server's directory, friends by username and calls run here, as they do
  /// on the phone. Set before anything is drawn.
  static bool standalone = false;

  /// A computer of its own ([standalone]) with a phone linked for its texts (lib/desktop/desk_texts.dart): everything
  /// is the computer's, and the phone's texts are laid beside its conversations.
  /// Set before anything is drawn.
  static bool phoneTexts = false;

  /// Whether texts to phone numbers can be had here: on the phone itself, on a computer whose phone gives it them
  /// (linked the old way, or [phoneTexts]); not on a device of its own with none.
  static bool get texts => _host.texts;

  /// An Android phone that passed texts by (lib/app/first_start.dart) and is not (yet) the texting app: Android is asked
  /// for no conversations, which it would refuse without the texting app's permissions; friends' chats, circles and
  /// the networks go on as ever.
  static bool textsOff = false;

  /// What these screens ask of is a paired Android phone (a computer, or an iPhone paired with one): the routes,
  /// the directory and calls are the phone's, asked across the link.
  static bool get paired => _host.paired;

  /// Whether the app's own network (the routes, friends by username, the directory) runs here, under this install's
  /// identity: the phone, an iPhone of its own, a computer of its own, and a computer paired with a phone that has
  /// taken the phone's identity for its friends and circles (lib/desktop/own_calls.dart).
  static bool get ownNetwork => _host.network;

  /// A paired computer whose Settings › Me and friends are the phone's, asked across the link: one that has not taken
  /// on the phone's identity for its own network.
  static bool get followsPhone => _host.follows;

  /// Whether a voice message can be recorded here to go as a file (a network's chat, a space, a friend): the phone
  /// itself, and the computers and the iPhone with a recorder of their own (DeskSound.swift on the Mac and the iPhone,
  /// windows/runner/desk_sound.cpp on Windows; GMFB-32). Linux where the desktop has a program that records
  /// (pw-record, parecord, arecord or ffmpeg: lib/desktop/linux_voice.dart); with none, no microphone is offered.
  static bool get canRecordVoice => core.smsRecordVoice(
    remote: remote, system: PlatformInfo.operatingSystem, linux: remote && PlatformInfo.isLinux && LinuxVoice.instance.available,
  );

  /// A computer's window rather than a phone's screen: the sizes a window is read at (smaller bubbles and dock).
  static bool get computer => _host.computer;

  /// A page in a browser (lib/web): a device of its own ([standalone]) that has no folder
  /// to keep files in, no helper programs, nothing native behind the app's channels and, in this first version, no
  /// calls unless its build has them. Screens leave out what would need one of those ([callsHere], and each place that asks this). Set before
  /// anything is drawn; false on every phone and computer.
  static bool browser = false;

  /// What a page in a browser is called in the account's list of devices (lib/web/browser.dart: "Browser · Safari ·
  /// Mac"), said by lib/web/app.dart as it starts. A page can't learn the computer's name, and is none of the five
  /// platforms.
  static String browserName = 'Browser';

  /// Whether a voice or video call can be made or joined here: on every phone and computer; in a browser where its
  /// build has them ([browserCalls]), through the page's own WebRTC (packages/uplink_voice/lib/call_sound.dart plays what arrives).
  static bool get callsHere => _host.calls;

  /// Calls in a browser (GMFB-30, GMFB-51): lib/web/app.dart sets this as the page starts, on in every build unless it
  /// left them out (`tool/build/build-web.mjs --no-calls`, which says `--dart-define=GHOST_WEB_CALLS=false`). Off, a browser
  /// offers no way into a call.
  static bool browserCalls = false;

  /// Files spaces in a browser (GMFB-30; docs/network/open-network.md part 6): lib/web/app.dart sets this as the page starts,
  /// on in every build unless it left them out (`tool/build/build-web.mjs --no-files`, which says
  /// `--dart-define=GHOST_WEB_FILES=false`). Off, a browser offers no Files space.
  static bool browserFiles = false;

  /// Whether a circle's Files spaces open here: on every phone and computer, and in a browser whose build has them.
  static bool get filesHere => _host.files;

  /// A page in a browser whose window is wide enough to be laid out as a computer's (lib/web/app.dart, which says so as
  /// the window is sized): read at a computer's sizes then, and at a phone's in a narrow one. False everywhere else.
  static bool browserWide = false;

  /// Whether [what] can be done from here: anything on the phone itself; on a computer, what the phone it is paired
  /// with says it does for one (`deleteMessage`, `editMessage`, `sendPictures`, `sendVoice`, `sendSticker`, …).
  static bool can(String what) {
    final calls = _calls;
    // The phone itself, straight by its channel or behind what keeps its friends by username (lib/standalone/overlay.dart):
    // everything. Missing the second hid Add an attachment, Stickers and the microphone on every Android phone from
    // 71d8d197e.
    return core.smsCapabilityCheck(_host, calls is CapableCalls) ?? (calls as CapableCalls).caps.contains(what);
  }

  /// Let the core distinguish optional plugin errors from required calls
  /// that can still have a missing result on older providers.
  Future<T?> _provider<T>(String method, [Object? args]) => _providerAs<T, T>(method, args, (value) => value);

  Future<R?> _providerAs<T, R>(String method, Object? args, R Function(T) read) async {
    final plan = core.smsCall(method: method, host: _host, store: StoreBuild.on);
    if (plan.allowed) {
      if (plan.waitForPrefs) await prefsWritten();
      try {
        final value = await _calls.invokeMethod<T>(method, args);
        if (value != null) return read(value);
      } catch (_) {
        if (!plan.optional) rethrow;
      }
    }
    final fallback = plan.fallback;
    if (fallback == null) return null;
    final value = jsonDecode(fallback);
    if (value is List) return read(List<Object?>.unmodifiable(value) as T);
    if (value is Map) return read(Map<String, Object?>.unmodifiable(value) as T);
    return read(value as T);
  }

  Future<R> _decoded<T, R>(String method, Object? args, R Function(T) read) async => (await _providerAs<T, R>(method, args, read))!;

  Future<bool> _answer(String method, [Object? args]) async => (await _provider<bool>(method, args))!;
  Future<Map> _map(String method, [Object? args]) async => (await _provider<Map>(method, args))!;
  Future<List> _list(String method, [Object? args]) async => (await _provider<List>(method, args))!;
  Future<int> _count(String method, [Object? args]) async => (await _provider<num>(method, args))!.toInt();

  /// The conversation that changed, each time one does (-1: some conversation, which is not known).
  final changes = StreamController<int>.broadcast();

  /// A conversation marked read from here, once the phone has done it: the list reads its row again
  /// (lib/chat/conversation_feed.dart). Not said on [changes], which an open conversation answers by reading itself and
  /// marking itself read again; and beside Google Messages the phone says nothing of a conversation read, since
  /// Android's own database is not written.
  final reads = StreamController<int>.broadcast();

  /// Something outside the app asked for a conversation to be opened, while the app was running.
  final opens = StreamController<OpenRequest>.broadcast();

  /// Where the app's own update stands, each time it moves (android/.../Updater.kt).
  final updates = StreamController<UpdateState>.broadcast();

  /// The call notification's Leave was pressed (android CallService.kt).
  final leaveCall = StreamController<void>.broadcast();

  /// Answer or Decline pressed on a friend's call's notification (android IncomingCall.kt, GMFB-28): "answer", "decline".
  final ringAction = StreamController<String>.broadcast();

  /// A call in a space began or ended: on the phone, its service keeps it going with the screen locked.
  /// [screen]: the screen is being shared (GMFB-27), which Android 14 asks a service of its own kind for.
  Future<void> callStarted(String name, {bool video = false, bool screen = false}) =>
      _provider<Object?>('callStarted', {'name': name, 'video': video, 'screen': screen});

  Future<void> callEnded() => _provider<Object?>('callEnded');

  /// A friend calling (lib/voice/friend_calls.dart, GMFB-28): on the phone, a call's notification, full screen while
  /// the phone is locked or the app is out of sight, until [ringEnded].
  Future<void> ringIncoming(String from, {bool video = false}) =>
      _provider<Object?>('ringIncoming', {'from': from, 'video': video});

  /// The ringing [ringIncoming] began is over, however it ended: the phone is told, so its notification goes.
  Future<void> ringEnded() => _provider<Object?>('ringEnded');

  /// A line in the conversation with a friend by username ([address], `@name`) about a call: missed, declined, no
  /// answer (GMFB-28). [out]: a call this side made.
  Future<void> callNote(String address, String words, int at, {required bool out}) =>
      _calls.invokeMethod('callNote', {'address': address, 'body': words, 'at': at, 'out': out});

  /// A new message on Signal or Telegram (lib/inbox/alerts.dart): a notification that opens the chat.
  Future<void> notifyInbox(String key, {required String network, required String title, required String body, bool group = false, int count = 1}) =>
      _provider<Object?>('notifyInbox', {'key': key, 'network': network, 'title': title, 'body': body, 'group': group, 'count': count});

  /// Takes the notification [notifyInbox] put up under [key] away.
  Future<void> cancelInbox(String key) => _provider<Object?>('cancelInbox', {'key': key});

  /// The networks signed in ([names]), and whether a friend's call is to ring while the app is closed ([calls]): Android
  /// keeps Uplink running while there is either, and stops when there is neither (android NetworksService.kt;
  /// lib/app/keep_running.dart).
  Future<void> keepNetworks(List<String> names, {bool calls = false}) =>
      _provider<Object?>('keepNetworks', {'names': names, 'calls': calls});

  /// Android's own question whether the app may run while the phone sleeps (android Reach.kt, GMFB-28).
  Future<void> askBattery() => _provider<Object?>('askBattery');

  /// Android added, removed or resized a launcher widget.
  final widgetsChanged = StreamController<void>.broadcast();

  /// The person's choices were changed from Android's side (a chat background someone shared): read them again.
  final prefsChanged = StreamController<void>.broadcast();

  /// Something about the computers paired with this phone changed: one connected, a pairing moved on.
  final computersChanged = StreamController<void>.broadcast();

  /// Where the voice message being played has got to, a few times a second while one plays.
  final voice = StreamController<VoicePlayback>.broadcast();

  /// The recording under way is as long as a message may be ([voiceFull]), or was thrown away because the app left
  /// the screen ([voiceStopped]).
  final voiceFull = StreamController<void>.broadcast();
  final voiceStopped = StreamController<void>.broadcast();

  /// A data text for the app's routes came (android/.../NetSms.kt): the number it came from, and its bytes.
  final netSms = StreamController<({String address, Uint8List bytes})>.broadcast();

  /// Files shared into the app from another (their content addresses): added to a Files space the person picks.
  final sharedIn = StreamController<List<String>>.broadcast();

  /// A friend by username's notification's Reply, Mark as read or Mute (android Notifier.chat, GMFB-133): what was
  /// pressed (`reply`, `read`, `mute`), the conversation, and a reply's words. Answered by lib/standalone/overlay.dart.
  final chatActions = StreamController<({String what, int thread, String text})>.broadcast();

  /// The phone's look found something held at the relay while the app, still running, was held back by Android (android
  /// MainActivity.startScreenless): the connection to the relay is made again now (lib/main.dart).
  final wakes = StreamController<void>.broadcast();
  StreamSubscription<dynamic>? _sub;

  /// Starts hearing the native side's events, once, and passes each on by its 'type' to the stream of its kind above.
  void listen() {
    _sub ??= _events.receiveBroadcastStream().listen((e) {
      final m = e as Map;
      final payload = core.smsEventPayload(jsonEncode({
        for (final entry in m.entries)
          if (entry.key is String && entry.key != 'bytes') entry.key: entry.value,
      }), StoreBuild.on);
      if (payload == null) return;
      switch (payload.event) {
        case core.SmsEvent.changed: changes.add(payload.thread);
        case core.SmsEvent.open: opens.add(OpenRequest._fromReply(payload.open!));
        case core.SmsEvent.update: updates.add(_heardUpdate(UpdateState._fromReply(payload.update!)));
        case core.SmsEvent.widgets: widgetsChanged.add(null);
        case core.SmsEvent.prefs: prefsChanged.add(null);
        case core.SmsEvent.leaveCall: leaveCall.add(null);
        case core.SmsEvent.ringAction: ringAction.add(payload.action);
        case core.SmsEvent.desk: computersChanged.add(null);
        case core.SmsEvent.voice: voice.add(VoicePlayback._fromReply(payload.voice!));
        case core.SmsEvent.voiceFull: voiceFull.add(null);
        case core.SmsEvent.voiceStopped: voiceStopped.add(null);
        case core.SmsEvent.netSms: netSms.add((address: m['address'] as String, bytes: m['bytes'] as Uint8List));
        case core.SmsEvent.wake: wakes.add(null);
        case core.SmsEvent.chatAction: chatActions.add((what: payload.action, thread: payload.thread, text: payload.text));
        case core.SmsEvent.sharedFiles: sharedIn.add(payload.uris);
      }
    });
  }

  // --- the app's routes (lib/net; android/.../Net.kt, NetSms.kt) -------------------------------------------------------

  /// Who this phone is to the others: its name and its public key.
  Future<({String id, Uint8List key})> netIdentity() async {
    final m = await _calls.invokeMethod('netIdentity') as Map;
    return (id: m['id'] as String, key: base64Decode(m['key'] as String));
  }

  /// Everyone the routes can reach (the people encryption is on with): their name, their number, and the key
  /// packets to and from them are sealed with.
  Future<List<({String id, String address, Uint8List key})>> netPeers() async {
    final list = await _list('netPeers');
    return [for (final p in list.cast<Map>()) (id: p['id'] as String, address: p['address'] as String, key: p['key'] as Uint8List)];
  }

  /// Friends by username (lib/friends/buddies.dart): the list, kept where the phone works out each one's sealing key
  /// (android Buddies.kt). Nothing on a computer, which speaks through its phone. [quiet]: whoever keeps it has the
  /// routes read again and the screens told itself, so the choices aren't said to have changed ([prefsChanged]) too,
  /// which did both a second time.
  Future<void> buddiesKeep(String json, {bool quiet = false}) async {
    await _provider<Object?>('buddiesKeep', {'json': json, if (quiet) 'quiet': true});
  }

  /// The list [buddiesKeep] kept, as JSON; an empty list on a computer that speaks through its phone.
  Future<String> buddiesKept() async {
    return (await _provider<String>('buddiesKept'))!;
  }

  /// This phone's signature over [message], r then s.
  Future<Uint8List> netSign(List<int> message) async => (await _calls.invokeMethod('netSign', {'message': Uint8List.fromList(message)})) as Uint8List;

  // --- an Uplink account (lib/account)

  /// This install's identity's private key, 32 bytes, for an account's sealed backup: an account made on an install
  /// that had its own key keeps that key, and a new device signing in gets it back. Asked only to seal it.
  Future<Uint8List> identityExport() async => Uint8List.fromList(((await _calls.invokeMethod('identityExport')) as List).cast<int>());

  /// Makes [scalar] (32 bytes, whose public key is [public]) this install's identity, in place of the one it had: a
  /// device signing in to an account. Everything sealed to the old key ends with it (as resetting encryption does);
  /// the app is restarted straight after ([restartApp]) so nothing goes on as the old one.
  Future<void> identityImport(List<int> scalar, List<int> public) => _calls.invokeMethod('identityImport', {'scalar': Uint8List.fromList(scalar), 'public': Uint8List.fromList(public)});

  /// Keeps [value] under [name] where the install keeps its keys (Android's Keystore-sealed vault, the Keychain), never
  /// in the preferences; an empty value forgets it.
  Future<void> secretKeep(String name, String value) => _calls.invokeMethod('secretKeep', {'name': name, 'value': value});

  /// What [secretKeep] kept under [name]; null where nothing is.
  Future<String?> secretRead(String name) => _calls.invokeMethod<String>('secretRead', {'name': name});

  /// Starts the app again from nothing, with every choice written first; false where it cannot (an iPhone), and the
  /// person is asked to.
  Future<bool> restartApp() => _answer('restartApp');

  /// Lets go of this install's identity where it has one to go back to: a computer paired with a phone forgets the
  /// phone's identity it took on, and takes it on again from the phone as it starts (lib/desktop/own_calls.dart), so
  /// signing out of an account there leaves it the same you as the phone. False everywhere else, where signing out
  /// makes a new identity instead; and never asked of the phone across a link.
  Future<bool> identityForget() => _answer('identityForget');

  /// Everything a device of its own keeps deleted (lib/standalone: an iPhone, a computer with no phone, a page in a
  /// browser): its conversations and choices, who it is, every secret; with [note] ('signed-out', 'removed') kept to be
  /// said as it starts again. Asked only where [standalone] (lib/account/account.dart).
  Future<void> wipeHere(String? note) => _calls.invokeMethod('wipeHere', {'note': note});

  // --- groups of friends (lib/friends/groups.dart, android Groups.kt) ------------------------------------------------

  /// The groups this phone is in, each as android Groups.view gives it.
  Future<List<Map>> groups() async => (await _list('groups')).cast<Map>();

  /// A new group of this phone's making, out of people encryption is on with: its state, as JSON, not kept yet.
  Future<String> groupDraft(String id, String name, List<String> addresses) async => (await _calls.invokeMethod('groupDraft', {'id': id, 'name': name, 'addresses': addresses})) as String;

  /// A person encryption is on with, as a member of a group: JSON.
  Future<String> groupMember(String address) async => (await _calls.invokeMethod('groupMember', {'address': address})) as String;

  /// Keeps a group as it now is ([state]: JSON); answers it as [groups] gives one.
  Future<Map> groupSave(String state) async => (await _calls.invokeMethod('groupSave', {'state': state})) as Map;

  /// What is written in a group, kept in its conversation: going (its row), what became of it, come, and a line
  /// about the group itself.
  Future<int> groupTextOut(String id, String body) async => ((await _calls.invokeMethod('groupTextOut', {'id': id, 'body': body})) as num).toInt();
  Future<void> groupTextState(int row, String state) => _calls.invokeMethod('groupTextState', {'row': row, 'state': state});
  Future<void> groupTextIn(String id, String from, String body, int at) => _calls.invokeMethod('groupTextIn', {'id': id, 'from': from, 'body': body, 'at': at});
  Future<void> groupNote(String id, String body) => _calls.invokeMethod('groupNote', {'id': id, 'body': body});

  // --- friends (lib/friends/friends.dart, android Friends.kt) --------------------------------------------------------

  /// Says where being friends with [address] stands, on their encryption record.
  Future<void> friendSet(String address, String state) => _calls.invokeMethod('friendSet', {'address': address, 'state': state});

  /// Keeps [body], on its way to the number [address] by the routes, with the phone's messages; its row, for
  /// [netTextState].
  Future<int> netTextOut(String address, String body, {int? at, String? mid}) async =>
      ((await _calls.invokeMethod('netTextOut', {'address': address, 'body': body, 'at': ?at, 'mid': ?mid})) as num).toInt();

  /// What became of a row from [netTextOut]: 'sent', 'delivered' or 'failed'.
  Future<void> netTextState(int id, String state) => _calls.invokeMethod('netTextState', {'id': id, 'state': state});

  /// Takes a row from [netTextOut] back: no route could take it, and it goes as a text instead.
  Future<void> netTextDrop(int id) => _calls.invokeMethod('netTextDrop', {'id': id});

  /// Keeps [body], which came from the number [address] by the routes, as a text that arrived is kept, and says so as one is.
  Future<void> netTextIn(String address, String body, int at, {String? mid, String? score}) =>
      _calls.invokeMethod('netTextIn', {'address': address, 'body': body, 'at': at, 'mid': ?mid, 'score': ?score});

  /// Data texts (android NetSms.kt): whether this phone can send them, and one sent to [address] carrying [bytes].
  Future<bool> netSmsAvailable() => _answer('netSmsAvailable');
  Future<void> netSmsSend(String address, Uint8List bytes) => _calls.invokeMethod('netSmsSend', {'address': address, 'bytes': bytes});

  /// The data texts that came while the app's screens were not there, oldest first; handed over once.
  Future<List<({String address, Uint8List bytes})>> netSmsDrain() async {
    final list = await _list('netSmsDrain');
    return [for (final m in list.cast<Map>()) (address: m['address'] as String, bytes: m['bytes'] as Uint8List)];
  }

  /// What the phone lets the app do now, and Android asked to make it the default texting app.
  Future<SmsStatus> status() async => SmsStatus.from(await _calls.invokeMethod('status') as Map);

  /// The app was started with no screen (android MainActivity.startScreenless): a closed phone's look found something
  /// held for it at the relay, and the app runs to take it and say who wrote and what. Nobody opened it, so it says
  /// it is put away
  /// (lib/main.dart), asks the person nothing, and counts no opening (lib/analytics). False again once a screen shows it.
  static bool noScreen = false;

  /// Asks the phone whether this start has a screen ([noScreen]); it has wherever that can't be asked.
  Future<bool> hasScreen() => _answer('screen');
  Future<bool> requestDefault() => _answer('requestDefault');

  /// Beside Google Messages: Android's page for notification access, opened at Uplink (android GmBridge.kt).
  Future<void> openBridgeAccess() => _calls.invokeMethod<bool>('bridgeAccess');

  /// Opens Google Messages, or its Play Store page where it is not on the phone.
  Future<void> openGm() => _calls.invokeMethod<bool>('openGm');

  /// Google Messages' notification channels as Uplink last saw them (android GmBridge.channelList), loudest first.
  Future<List<GmChannel>> gmChannels() async =>
      GmChannel._rows(await _calls.invokeMethod<List>('gmChannels'));

  /// The on-phone Google Messages connection (android GmWeb.kt): how it stands, pairing (a QR code to show on another
  /// screen) and unpairing.
  Future<Map<String, Object?>> gmWebState() async => (await _map('gmWebState')).cast<String, Object?>();
  Future<Map<String, Object?>> gmWebPair() async => (await _map('gmWebPair')).cast<String, Object?>();
  /// Pairs the phone's connection by Google account, from a signed-in browser's cookies (lib/gm/google_signin.dart).
  Future<Map<String, Object?>> gmWebPairGoogle(Map<String, String> cookies) async =>
      (await _map('gmWebPairGoogle', {'cookies': cookies})).cast<String, Object?>();
  Future<Map<String, Object?>> gmWebUnpair() async => (await _map('gmWebUnpair')).cast<String, Object?>();

  /// Android's settings for one of Google Messages' channels.
  Future<void> openGmChannel(GmChannel c) => _calls.invokeMethod<bool>('openGmChannel', {'id': c.id, 'conversation': c.conversation});

  /// Android's notification settings for Google Messages, to make them silent (Uplink then shows its own).
  Future<void> openGmNotifications() => _calls.invokeMethod<bool>('openGmNotifications');

  /// Beside Google Messages: reading the SMS database and sending texts, asked for.
  Future<SmsStatus> requestSms() async => SmsStatus.from(await _map('requestSms'));
  Future<SmsStatus> requestPermissions({String from = 'settings'}) async {
    final s = SmsStatus.from(await _calls.invokeMethod('requestPermissions') as Map);
    Analytics.instance.permissions(s.notifications, s.contacts, from);
    return s;
  }

  /// What the app was opened to show (a notification pressed, something shared into it), or null. Requests that
  /// come while it runs arrive on [opens].
  Future<OpenRequest?> openRequest() async {
    final m = await _calls.invokeMethod('openRequest');
    return m == null ? null : OpenRequest.from(m as Map);
  }

  Future<List<Conversation>> conversations() async =>
      Conversation._rows(await _calls.invokeMethod<List>('conversations')).where((c) => !HiddenChats.instance.hidesText(c.id)).toList();

  /// Conversations, the newest first, a lot at a time: [limit] of them from the [offset]th row of Android's list.
  /// [pinned] adds what heads the screen however old it is, for the first lot: the pinned ones, and the newest few
  /// unread ones (android
  /// Store.conversationsPage). [archived]: the archived ones alone, all at once.
  Future<ConversationPage> conversationsPage({int limit = 0, int offset = 0, bool pinned = false, bool archived = false, bool localOnly = false}) async {
    final answer = await _map('conversationsPage', {'limit': limit, 'offset': offset, 'pinned': pinned, 'archived': archived, if (localOnly) 'localOnly': true});
    final page = core.smsPageReply(jsonEncode(answer))!;
    return ConversationPage(page.items.where((c) => !HiddenChats.instance.hidesText(c.id)).map(Conversation._fromReply).toList(), page.next, floor: _channelDate(page.floor));
  }

  /// One conversation as the list has it, or null where it is gone.
  Future<Conversation?> conversation(int thread, {bool localOnly = false, bool includeHidden = false}) async {
    if (!includeHidden && HiddenChats.instance.hidesText(thread)) return null;
    final c = await _calls.invokeMethod<Map>('conversation', {'thread': thread, if (localOnly) 'localOnly': true});
    return c == null ? null : Conversation.from(c);
  }

  /// How many conversations are archived.
  Future<int> archivedCount() => _count('archivedCount');

  /// The newest [limit] messages of a conversation.
  Future<List<Message>> messages(int thread, {int limit = 300, bool localOnly = false}) async =>
      Message._rows(await _calls.invokeMethod<List>('messages', {'thread': thread, 'limit': limit, if (localOnly) 'localOnly': true}));

  Future<List<Person>> people(int thread) async =>
      Person._rows(await _calls.invokeMethod<List>('people', {'thread': thread}));

  /// The conversation with exactly these people, made where there is none.
  Future<int> threadFor(List<String> addresses) async => ((await _calls.invokeMethod('threadFor', {'addresses': addresses})) as num).toInt();

  /// Sends [body] to [addresses], with [attachments] (content addresses) as a picture message; answers the
  /// conversation it went into.
  Future<int> send(List<String> addresses, String body, {List<String> attachments = const [], int? thread}) async {
    if (!core.smsDirect(addresses)) throw PlatformException(code: 'group', message: gmGroupUnavailable);
    return ((await _calls.invokeMethod('send', {'addresses': addresses, 'body': body, 'attachments': attachments, 'thread': ?thread})) as num).toInt();
  }

  /// No recipient list, queued SMS, or fallback to an older phone's address-based send.
  Future<void> sendGmGroup(int thread, String conv, String body, {List<String> attachments = const []}) async {
    if (!core.smsGroupSelected(conv)) throw PlatformException(code: 'group', message: gmGroupUnavailable);
    final accepted = await _calls.invokeMethod('sendGmGroup', {'thread': thread, 'conv': conv, 'body': body, 'attachments': attachments});
    // A whole JavaScript number can satisfy both type checks.
    final integer = accepted is int ? accepted : null;
    final acknowledged = core.smsGroupAck(
      thread: thread, integer: integer, decimal: integer == null && accepted is double ? accepted : null,
    );
    if (!acknowledged) throw PlatformException(code: 'group', message: gmGroupUnavailable);
  }

  /// Sends one of the app's stickers (lib/chat/stickers.dart) as a picture message: [picture] is its bytes, [name] its
  /// pack and number.
  Future<int> sendSticker(List<String> addresses, Uint8List picture, String name) async =>
      ((await _calls.invokeMethod('sendSticker', {'addresses': addresses, 'picture': picture, 'name': name})) as num).toInt();

  /// Sends a picture message that did not go again, with its own pictures (android Sender.resendMms). [body]: other
  /// words for it, where it was edited first.
  Future<void> resendMms(int id, {String? body}) => _calls.invokeMethod('resendMms', {'id': id, 'body': body});

  /// A line for the app's own log (Settings › Developer; android DevLog.kt). Never a message's words.
  void devLog(String tag, String line) {
    _calls.invokeMethod('devLog', {'tag': tag, 'line': line}).catchError((_) {});
  }

  /// The log's lines, the newest last, and the whole report as text.
  Future<(List<String>, String)> devLogRead(String version) async {
    final reply = core.smsLogReply(jsonEncode(await _map('devLogRead', {'version': version})))!;
    return (reply.lines, reply.report);
  }

  Future<void> devLogClear() => _calls.invokeMethod('devLogClear');

  /// Hands [text] to Android's share sheet: an email, a note, another app.
  Future<void> shareText(String subject, String text) => _calls.invokeMethod('shareText', {'subject': subject, 'text': text});

  /// Whether picture messages can go from this phone, and how the last ones went.
  Future<MmsStatus> mmsStatus() async => MmsStatus.from(await _map('mmsStatus'));

  /// Asks again for the picture messages announced and never fetched; answers how many.
  Future<int> mmsRetry() => _count('mmsRetry');

  late final _notifications = {for (final row in core.smsMutations()) row.method: row.effects};

  Future<void> _write(String method, Map<String, Object?> args) async {
    await _calls.invokeMethod(method, args);
    for (final effect in _notifications[method] ?? const <core.SmsWriteEffect>[]) {
      switch (effect) {
        case core.SmsWriteEffect.read: reads.add(args['thread'] as int);
        case core.SmsWriteEffect.change: changes.add(args['thread'] as int);
        case core.SmsWriteEffect.deletion: deletions.value++;
        case core.SmsWriteEffect.kept: KeptLists.instance.changed();
      }
    }
  }

  Future<void> markRead(int thread) => _write('markRead', {'thread': thread});

  /// Takes away the notification shown for [thread] and leaves the conversation as it is: unread, and not muted, so
  /// the next text notifies as ever (MainActivity's cancelChat, Notifier.cancel; a computer's own calls take it too).
  Future<void> cancelNotification(int thread) => _write('cancelChat', {'thread': thread});

  /// Tries again to bring down a picture message that could not be ([Message.state] `pending_download`).
  Future<void> retryDownload(Message m) => _write('retryDownload', {'id': m.id});
  // Deleted beside Google Messages, a conversation or text may be one Uplink only leaves out: that list is kept on the
  // account too (lib/chat/kept_lists.dart).
  Future<void> deleteThread(int thread) => _write('deleteThread', {'thread': thread});
  Future<void> deleteThreads(List<int> threads) => _write('deleteThreads', {'threads': threads});

  /// Moves as texts or conversations were deleted from here, which a phone's own store says nothing of on [changes]: the
  /// page they were on draws itself again, and what was made of them elsewhere is made again (lib/topics/topic_suggestions.dart).
  final deletions = ValueNotifier<int>(0);

  /// Coming from another texting app: what can be seen (null where Android will not say), and the ways out.
  Future<Arriving> arriving() async {
    final m = await _calls.invokeMethod('arriving');
    return m is Map ? Arriving.from(m) : const Arriving();
  }

  /// Opens a web address in the browser: a link pressed in a message (lib/chat/links.dart). On a computer, its own
  /// browser. True where something took it.
  Future<bool> openLink(String address) => _answer('openLink', {'url': address});

  /// Opens a web address in the one Android app named [app] (its package), never in a browser. False where the phone has
  /// no such app, or it doesn't take the address.
  Future<bool> openLinkIn(String address, {required String app}) => _answer('openLink', {'url': address, 'app': app});

  /// Opens the Android app named [app] (its package): at [at], an address of its own, where it takes that; else as its icon
  /// does. False where the phone has no such app.
  Future<bool> openApp(String app, {String? at}) => _answer('openApp', {'app': app, 'at': ?at});

  /// Open, in turn: the old app's settings (RCS chats is in them), Android's page for this app (⋮ › Allow restricted
  /// settings), Android's Default apps, and Google's page that turns RCS off for a number with a code it texts.
  Future<void> openOldApp() => _calls.invokeMethod('openOldApp');
  Future<void> openAppInfo() => _calls.invokeMethod('openAppInfo');
  Future<void> openDefaultApps() => _calls.invokeMethod('openDefaultApps');
  Future<void> openRcsOff() => _calls.invokeMethod('openRcsOff');
  Future<void> deleteMessage(Message m) => _write('deleteMessage', {'kind': m.kind, 'id': m.id, 'address': m.address});
  Future<void> editMessage(Message m, String body) => _write('editMessage', {'kind': m.kind, 'id': m.id, 'body': body});
  /// Archives [thread], or brings it back out, then says so on [changes], as a change to its flags is said: Android's
  /// own store says nothing of it (MainActivity's `archive`), and Messages, the archive and the conversation's settings
  /// each read it again (review, 2026-12-04: on Android, moved back out from the archive's page, or archived again by
  /// its Undo, Messages kept the old flag and the Archived row its old number).
  Future<void> archive(int thread, bool archived) => _write('archive', {'thread': thread, 'archived': archived});
  /// Gives the conversation a name on this phone, or takes it away with an empty one: a group's.
  Future<void> setThreadName(int thread, String name) => _calls.invokeMethod('threadName', {'thread': thread, 'name': name});

  /// Whether [thread] is an RCS group Google Messages knows: its name is then everyone's, renamed through Google
  /// Messages (GmWeb.renameGroup). False anywhere else, and where nothing answers.
  Future<bool> isRcsGroup(int thread) => _answer('rcsGroup', {'thread': thread});

  Future<void> threadFlag(String name, int thread, bool on) => _calls.invokeMethod('threadFlag', {'name': name, 'thread': thread, 'on': on});
  Future<String?> draft(int thread) => _calls.invokeMethod<String>('draft', {'thread': thread});
  Future<void> setDraft(int thread, String text) => _calls.invokeMethod('setDraft', {'thread': thread, 'text': text});
  Future<void> setBlocked(String address, bool blocked) => _calls.invokeMethod('setBlocked', {'address': address, 'blocked': blocked});

  Future<E2eState> e2e(String address) async => E2eState.from((await _calls.invokeMethod('e2e', {'address': address})) as Map);
  Future<E2eState> e2eOffer(String address) async => E2eState.from((await _calls.invokeMethod('e2eOffer', {'address': address})) as Map);
  Future<void> e2eOff(String address) => _calls.invokeMethod('e2eOff', {'address': address});

  /// Puts away the warning that [address]'s texts are coming without encryption; the next plain one brings it back.
  Future<void> e2ePlainSeen(String address) => _calls.invokeMethod('e2ePlainSeen', {'address': address});
  Future<void> e2eVerify(String address, bool verified) => _calls.invokeMethod('e2eVerify', {'address': address, 'verified': verified});
  Future<void> e2eReset() => _calls.invokeMethod('e2eReset');
  Future<String?> e2eMine() => _calls.invokeMethod<String>('e2eMine');
  Future<List<E2eState>> e2eList() async => E2eState._rows(await _calls.invokeMethod<List>('e2eList'));
  Future<List<Person>> blockedNumbers() async => Person._rows(await _calls.invokeMethod<List>('blockedNumbers'));
  Future<void> notificationSettings() => _calls.invokeMethod('notificationSettings');

  /// Android's own page for the app's bubbles, which decides which conversations may bubble (Settings ›
  /// Notifications › Bubbles; android Bubbles.kt).
  Future<void> bubbleSettings() => _calls.invokeMethod('bubbleSettings');

  /// From a conversation's bubble (lib/app/bubble.dart): the whole app, opened on [thread].
  Future<void> openInApp(int thread) => _calls.invokeMethod('openInApp', {'thread': thread});

  /// Opens the calendar's new event with [title] at [begin] filled in (lib/plugins/actions.dart); false where the
  /// phone has no calendar to take it, or on a computer.
  Future<bool> addEvent({required String title, required DateTime begin, bool allDay = false, String notes = ''}) =>
      _answer('addEvent', {'title': title, 'begin': begin.millisecondsSinceEpoch, 'allDay': allDay, 'notes': notes});

  /// Brings [thread] back as a notification at [at] (android/.../Reminders.kt); false where it could not be set, or on
  /// a computer.
  Future<bool> remind({required int thread, required String title, required String body, required DateTime at}) =>
      _answer('remind', {'thread': thread, 'title': title, 'body': body, 'at': at.millisecondsSinceEpoch});

  /// Android's new contact with [address] filled in; false where nothing could take it, or on a computer.
  Future<bool> addContact(String address) => _answer('addContact', {'address': address});

  /// Opens the map at [place] (an address as written); false where nothing could, or on a computer.
  Future<bool> openMap(String place) => _answer('openMap', {'place': place});

  /// The phone's dialler with [number] in it.
  Future<void> dial(String number) => _provider<Object?>('dial', {'address': number});

  /// Where the phone's own model for summaries stands (android/.../Summaries.kt): "available", "downloading",
  /// "downloadable" or "unavailable". A computer has none of its own.
  Future<String> summaryStatus() async => (await _provider<String>('summaryStatus'))!;

  /// Asks for the model where the phone can have it and has not yet; where it stands after.
  Future<String> summaryPrepare() async => (await _provider<String>('summaryPrepare'))!;

  /// One line on what [conversation] (a line a text, `<name>: <words>`) says, by the phone's own model; null where it
  /// cannot say.
  Future<String?> summarize(String conversation) => _provider<String>('summarize', {'text': conversation});

  /// Up to three replies to the newest of [messages] (`{mine, who, text, at}`, oldest first) by the small model inside
  /// the app (android/.../SmartReplies.kt); empty where it has none.
  Future<List<String>> smartReplies(List<Object?> messages) => _decoded<List<Object?>, List<String>>(
    'smartReplies', {'messages': messages}, (rows) => core.smsSuggestions([for (final row in rows) row is String ? row : null]),
  );

  /// [text] translated into [to] on the phone (android/.../Translate.kt), for the Translate plugin
  /// The local or paired Android phone translates. Standalone desktops can still have a linked phone.
  Future<Map<String, Object?>> translate(String text, {required String to, List<String> known = const [], bool fetch = true, bool wifiOnly = true}) async =>
      (await _provider<Map>('translate', {'text': text, 'to': to, 'known': known, 'fetch': fetch, 'wifiOnly': wifiOnly}))!.cast<String, Object?>();

  /// Every language the phone can translate, `{tag, downloaded, fetching}` each; none where it cannot.
  Future<List<Map<String, Object?>>> translateLanguages() => _decoded<List, List<Map<String, Object?>>>(
    'translateLanguages', null, (rows) => [for (final row in rows) (row as Map).cast<String, Object?>()],
  );

  /// Fetches a language's model for translation, or deletes it ([delete]) to give its room back.
  Future<bool> translateModel(String tag, {bool delete = false, bool wifiOnly = true}) =>
      _answer('translateModel', {'tag': tag, 'action': core.smsModelAction(delete), 'wifiOnly': wifiOnly});

  /// Android's page for the "Paired with…" notification alone, where the person can turn it off.
  Future<void> deskNotificationSettings() => _calls.invokeMethod('deskNotificationSettings');

  /// The app's own update (android Updater.kt): where it stands, a look for a newer version (installed too, where
  /// asked), the one fetched installed. None in the App Store build (lib/store_build.dart), which the App Store
  /// updates (2.5.2, 2.4.5): it never looks for a newer version, never fetches or installs one, and stands disabled.
  Future<UpdateState> update() async {
    final plan = core.smsProvider(method: 'update', network: ownNetwork, store: StoreBuild.on);
    if (!plan.allowed) return const UpdateState(phase: 'disabled');
    return _heardUpdate(UpdateState.from((await _calls.invokeMethod('update')) as Map));
  }

  /// An Android phone's own update told to [RequiredVersion]; never a paired phone's to a computer, whose own feed
  /// (lib/desktop/updates.dart) says its.
  UpdateState _heardUpdate(UpdateState u) {
    if (_host.android) RequiredVersion.instance.heard(u.required, offers: u.required);
    return u;
  }
  Future<void> updateCheck({bool install = false}) => _provider<Object?>('updateCheck', {'install': install});

  Future<void> updateInstall() => _provider<Object?>('updateInstall');

  Future<void> updateBackground() => _provider<Object?>('updateBackground');

  /// A page opened: a look for a newer version, which Android makes no oftener than every five minutes.
  Future<void> updateOnPage() => _provider<Object?>('updatePage');

  Future<void> setAutoUpdate(bool on) => _provider<Object?>('setAutoUpdate', {'on': on});
  Future<void> allowInstalls() => _calls.invokeMethod('allowInstalls');
  Future<void> setOpenThread(int? thread) => _calls.invokeMethod('setOpenThread', {'thread': core.smsOpenThread(thread)});

  Future<List<Map<String, String?>>> searchContacts(String query) async => [
        for (final c in await _list('searchContacts', {'query': query}))
          {for (final e in (c as Map).entries) e.key as String: e.value as String?},
      ];

  Future<Person> contact(String address) async => Person.from(await _calls.invokeMethod('contact', {'address': address}) as Map);

  final _photos = <String, Future<Uint8List?>>{};
  Future<Uint8List?> photo(String uri) => _photos[uri] ??= _calls.invokeMethod<Uint8List>('photo', {'uri': uri});

  /// Lets go of the picture at [uri], which [photo] read for a message being written: the whole file is held until
  /// then. Answers what was read of it. Never for a contact's face, which is drawn all over the app.
  Future<Uint8List?>? dropPhoto(String uri) => _photos.remove(uri);

  /// The files of messages drawn while they are being sent (lib/ui/chat/thread.dart), by the numbers their rows know them
  /// by: where each is, and whether its name says it is no picture. No more than that stays of one once its row goes.
  final _drafts = <int, ({String uri, bool notPicture})>{};

  /// What [partToDraw] read the start of, by the same numbers.
  final _heads = <int, Future<Uint8List?>>{};

  /// The file at [uri], of a message drawn before the phone has it: what the composer read of it ([holdPart]), and
  /// otherwise read only as [part] or [partToDraw] is asked for it, since a document's row draws nothing of it and it
  /// may be a gigabyte. Kept until [dropPart].
  void holdDraft(int id, String uri, {bool notPicture = false}) {
    _drafts[id] = (uri: uri, notPicture: notPicture);
    if (_photos[uri] case final read?) holdPart(id, read);
  }

  bool isDraft(int id) => _drafts.containsKey(id);

  /// The bytes to draw the picture [id] from: [part]'s. Of a draft whose name says it is no picture, its first ones
  /// alone, unless they begin a picture after all: they are refused as the whole file would be, and the row shows its
  /// name in the picture's place.
  Future<Uint8List?> partToDraw(int id) {
    final draft = _drafts[id];
    final head = core.smsPreviewHead(draft?.notPicture ?? false);
    if (head == null) return part(id);
    return _heads[id] ??= _calls.invokeMethod<Uint8List>('photo', {'uri': draft!.uri, 'head': head}).then((b) => b != null && beginsPicture(b) ? part(id) : b);
  }

  /// Whether [partToDraw] may give the start of [id] alone, so what is opened or saved is to be asked of [part].
  bool drewStart(int id) => _drafts[id]?.notPicture ?? false;

  /// Lets go of what was read of a draft's file, its row gone; asked for once more ([part]: a menu that was open on the
  /// row), it is read again. Answers what its row was drawn from.
  Future<Uint8List?>? dropPart(int id) {
    final whole = _parts.remove(id);
    return _heads.remove(id) ?? whole;
  }

  /// What a picture's file starts with, and where: JPEG, PNG, GIF, WebP, BMP, an icon, HEIC or AVIF, and TIFF. The kinds
  /// Flutter reads itself, and the common ones the system's reader takes from it.
  @visibleForTesting
  static bool beginsPicture(Uint8List head) => core.smsPicture(head);

  /// What is held in memory by [photo], [part] and [partToDraw], each file counted once, for a test to count
  /// (test/inbox/perf_audit6_pics2_test.dart). Those an earlier test read never answer in a later one, and are left out.
  @visibleForTesting
  Future<({int files, int bytes})> heldForTest() async {
    final held = Set<Uint8List>.identity();
    for (final read in [..._photos.values, ..._parts.values, ..._heads.values]) {
      unawaited(read.then((b) => b == null ? null : held.add(b), onError: (_) => null));
    }
    await null;
    return (files: held.length, bytes: held.fold(0, (n, b) => n + b.length));
  }

  /// A picture's bytes, kept while it is among the recent parts: a long conversation's pictures are
  /// read again when scrolled back to, where they once stayed in memory for as long as the app ran.
  final _parts = <int, Future<Uint8List?>>{};

  /// Those read, for as long as anything has them. One no longer kept but still on the screen, or decoded in the image
  /// cache, is taken from here: read anew it would be another picture to them, decoded again and blinking.
  final _partFiles = <int, WeakReference<Uint8List>>{};

  Future<Uint8List?> part(int id) {
    final had = _parts.remove(id), still = _partFiles[id]?.target, draft = _drafts[id];
    final bytes = switch (core.smsPartSource(held: had != null, visible: still != null, draft: draft != null)) {
      core.SmsPartSource.held => had!,
      core.SmsPartSource.visible => Future<Uint8List?>.value(still),
      core.SmsPartSource.draft => _calls.invokeMethod<Uint8List>('photo', {'uri': draft!.uri}),
      core.SmsPartSource.phone => _calls.invokeMethod<Uint8List>('part', {'id': id}).then((b) => core.smsPartPresent(b?.length) ? b : null),
    };
    _parts[id] = bytes;
    for (final stale in core.smsDropHandles(_parts.keys.toList(), false)) {
      _parts.remove(stale);
    }
    void complete(Uint8List? data) {
      switch (core.smsPartResult(id: id, current: identical(_parts[id], bytes), present: data != null)) {
        case core.SmsPartResult.leave: return;
        case core.SmsPartResult.retry: _parts.remove(id);
        case core.SmsPartResult.weigh: _weighParts(id, data!);
      }
    }
    unawaited(bytes.then(complete, onError: (_) => complete(null)));
    return bytes;
  }

  /// The part [id] is here, in [bytes]: those asked for longest ago go when over budget.
  /// The last of them stays however large it is, and one still being read is left alone.
  void _weighParts(int id, Uint8List bytes) {
    _partFiles[id] = WeakReference(bytes);
    _trimParts();
  }

  void _trimParts() {
    final evicted = core.smsTrimParts(
      parts: [for (final id in _parts.keys) if (_partFiles[id]?.target?.length case final size?) (id: id, bytes: size)],
      remote: remote, constrained: MemoryPolicy.constrained.value,
    );
    for (final id in evicted) {
      _parts.remove(id);
    }
    _partFiles.removeWhere((_, file) => file.target == null);
  }

  /// A picture held here before the phone has it: a message drawn while it is sending (lib/ui/chat/thread.dart).
  void holdPart(int id, Future<Uint8List?> bytes) => _parts[id] = bytes;

  /// How many of [part]'s pictures are kept, and their files' bytes in all, for a test to count
  /// (test/perf/perf_audit6_memory2_test.dart).
  @visibleForTesting
  Future<({int pictures, int bytes})> partsHeld() async {
    final held = [for (final read in [..._parts.values]) (await read)?.length ?? 0];
    return (pictures: held.length, bytes: held.fold(0, (sum, bytes) => sum + bytes));
  }

  // --- voice messages (android/.../Voice.kt) -------------------------------------------------------------------

  /// Starts recording a voice message with the phone's microphone, asking Android for it the first time. Answers the
  /// most seconds one may run (the carrier's limit on a message decides), or null where the microphone was refused.
  /// [file]: one that goes as a file ([finishVoice]: a network's chat, a space, a friend), which no carrier holds; a
  /// computer then records it with its own microphone and needs no phone (lib/desktop/desk_voice.dart, GMFB-32).
  Future<int?> startVoice({bool file = false}) async {
    final m = await _calls.invokeMethod('voiceStart', file ? const {'file': true} : null) as Map?;
    return core.smsRecordingReply(jsonEncode(m ?? const {}))!.seconds;
  }

  /// How loud the microphone hears it right now, 0 to 1.
  Future<double> voiceLevel() async => (await _provider<num>('voiceLevel'))!.toDouble();

  /// Throws the recording away.
  Future<void> cancelVoice() => _calls.invokeMethod('voiceCancel');

  /// Ends the recording and sends it to [addresses] as a picture message with the sound in it. The conversation.
  Future<int> sendVoice(List<String> addresses) async =>
      (((await _calls.invokeMethod('voiceSend', {'addresses': addresses})) as Map)['thread'] as num).toInt();

  /// Plays the sound in a message's part [part] (or goes on with it, where it was paused); [voice] says how far.
  Future<void> playVoice(int part) => _calls.invokeMethod('voicePlay', {'part': part});
  Future<void> pauseVoice() => _calls.invokeMethod('voicePause');

  /// Stops whatever is playing: leaving the conversation.
  Future<void> stopVoice() => _calls.invokeMethod('voiceStop');

  final _voiceLengths = <int, Future<Duration>>{};

  /// How long the sound in part [part] runs; zero where it cannot be read.
  Future<Duration> voiceLength(int part) => _voiceLengths[part] ??=
      _decoded<num, Duration>('voiceLength', {'part': part}, (ms) => Duration(milliseconds: ms.toInt()));

  // --- videos (android/.../Video.kt; on a Mac macos/Runner/DeskVideo.swift) -------------------------------------

  final _videoPreviews = <int, Future<VideoPreview>>{};

  /// A picture of where the video [a] starts and how long it runs, kept while it is among the last few asked for.
  /// One that could not be had (the phone out of a computer's reach) is asked for again the next time.
  Future<VideoPreview> videoPreview(Attachment a) {
    final had = _videoPreviews.remove(a.id);
    final preview = had ?? _decoded<Map, VideoPreview>(
      'videoPreview', {'part': a.id, 'type': a.type, 'ending': a.ending}, VideoPreview.from,
    );
    holdVideoPreview(a.id, preview);
    preview.then((p) {
      final result = core.smsPartResult(id: a.id, current: identical(_videoPreviews[a.id], preview), present: !p.empty);
      if (result == core.SmsPartResult.retry) _videoPreviews.remove(a.id);
    });
    return preview;
  }

  /// Keep a local frame for a pending video whose temporary id has no phone part.
  void holdVideoPreview(int id, Future<VideoPreview> preview) {
    _videoPreviews[id] = preview;
    for (final stale in core.smsDropHandles(_videoPreviews.keys.toList(), false)) {
      _videoPreviews.remove(stale);
    }
  }

  /// The video [a] as a file the app's own player opens (lib/ui/calls/video_screen.dart): on the phone android Video.kt's
  /// videoFile; on a computer a copy of the phone's bytes (lib/desktop/remote.dart videoCopy). Null where it can't be had.
  Future<String?> videoFile(Attachment a) => _calls.invokeMethod<String>('videoFile', {'part': a.id, 'ending': a.ending});

  /// The conversations (with when each was deleted) and texts deleted beside Google Messages that Android kept: Uplink's
  /// own lists, kept on the account too (lib/chat/kept_lists.dart). Nothing on a computer.
  Future<Map<String, Object?>> hiddenLists() async => (await _provider<Map>('hiddenLists'))!.cast<String, Object?>();

  /// Joins [threads] and [msgs] from the account into those lists; true where any was new.
  Future<bool> addHiddenLists(Map<String, int> threads, List<String> msgs) =>
      _answer('addHiddenLists', {'threads': threads, 'msgs': msgs});

  /// Any files, pictures and videos among them (a Telegram chat's +): their content addresses on the phone, paths on a
  /// computer.
  Future<List<String>> pickFiles() async => List<String>.from(await _list('pickFiles'));

  /// A picked file's path on this device: a phone's content address copied into the app's cache, a path as it is.
  Future<String> cacheCopy(String picked) async => core.smsCopyNeeded(picked) ? (await _calls.invokeMethod<String>('cacheCopy', {'uri': picked}))! : picked;

  /// Ends the recording and gives its file, for a network's chat to send.
  Future<String> finishVoice() async => ((await _calls.invokeMethod('voiceFinish')) as Map)['path'] as String;

  /// Opens a file in whichever app reads its kind.
  Future<void> openFile(String path, {String? name}) => _calls.invokeMethod('openFile', {'path': path, 'name': name});

  Future<List<String>> pickImages() async => List<String>.from(await _list('pickImages'));

  // --- a Files space's files on the phone (lib/files/file_platform.dart; android MainActivity "keepFile" and the rest) --

  /// A picked or shared file (its content address) copied into the app's own folder, to go up from there even after
  /// the app was closed: its path, name and size.
  Future<({String path, String name, int size})> keepFile(String uri) async {
    final m = (await _calls.invokeMethod<Map>('keepFile', {'uri': uri}))!;
    return core.smsKeptFileReply(jsonEncode({'path': m['path'], 'name': m['name'], 'size': m['size']}))!;
  }

  /// Asks where to save the file at [path] (as [name]) and copies it there; false where the person put the page away.
  Future<bool> saveFile(String path, String name, String mime) => _answer('saveFile', {'path': path, 'name': name, 'mime': mime});

  /// Puts the picture at [path] on the phone's clipboard (GMFB-92).
  Future<bool> copyPicture(String path, String name) => _answer('copyPicture', {'path': path, 'name': name});

  /// Shares the file at [path] with another app.
  Future<void> shareFile(String path, String name, String mime) => _calls.invokeMethod('shareFile', {'path': path, 'name': name, 'mime': mime});

  /// Files another app shared into this one before anything listened for them ([sharedIn] has the ones after).
  Future<List<String>> sharedFiles() async => List<String>.from(await _list('sharedFiles'));

  /// What files shared in are, asked of the app that shares them without copying them (android MainActivity
  /// "describeFiles"): each one's address, name, size (-1 where the app doesn't say) and type. Addresses this app would
  /// not copy (its own, a file:// one) are left out.
  Future<List<({String uri, String name, int size, String mime})>> describeFiles(List<String> uris) async =>
      core.smsDescribeReply(jsonEncode(await _calls.invokeMethod<List>('describeFiles', {'uris': uris})))!;

  Future<String?> ownNumber() => _calls.invokeMethod<String>('ownNumber');

  /// On a computer: what the phone's Telegram is asked (its status, approving this computer's login link: lib/inbox/
  /// telegram.dart answerComputer; android DartAsk "telegram").
  Future<Map<String, dynamic>> telegram(Map<String, Object?> what) async =>
      Map<String, dynamic>.from(await _map('telegram', {'what': what}));

  /// On a computer: the networks' sign-ins its phone holds or can read of the account's (lib/inbox/curl_sync.dart
  /// forComputer; android DartAsk "signins"), for a computer that can't open what the account keeps itself.
  /// [held]: those this computer holds, which the phone then signs in with.
  Future<Map<Object?, Object?>> signInsOfPhone({Map<String, Object?> held = const {}}) async =>
      await _map('signins', {'what': <String, Object?>{if (held.isNotEmpty) 'held': held}});

  /// On a computer: how RCS stands on its phone (lib/gm/rcs_share.dart; android DartAsk "rcs").
  Future<Map<Object?, Object?>> rcsOfPhone() async => await _map('rcs', {'what': const <String, Object?>{}});

  Future<Map<String, dynamic>> voiceSync(Map<String, Object?> what) async =>
      Map<String, dynamic>.from(await _map('voice', {'what': what}));

  /// On a paired computer: the phone's identity, friends by username and conversations with them, handed over so the
  /// computer has friends and circles of its own (android DeskCalls "handover"; lib/friends/handover.dart).
  Future<Map<String, dynamic>> handover(Map<String, Object?> what) async =>
      Map<String, dynamic>.from(await _map('handover', {'what': what}));

  /// On a paired computer: friends by username, asked of the phone (android DeskCalls "buddies", answered by the
  /// phone's [Buddies.forComputer]).
  Future<Map<String, dynamic>> buddies(Map<String, Object?> what) async =>
      Map<String, dynamic>.from(await _map('buddies', {'what': what}));

  /// On a paired computer: one of Settings › Me's asks, done by the phone (the 'me' call: android DeskCalls "me",
  /// answered by the phone's [Me.forComputer]).
  Future<Map<String, dynamic>> me(Map<String, Object?> what) async =>
      Map<String, dynamic>.from(await _map('me', {'what': what}));

  /// On the phone: answers what Android asks the app's Dart side by [method] (android DartAsk.kt: what a paired
  /// computer asks that only Dart knows). An error's words, from a [MeError] or another, reach the computer.
  static void answer(String method, Future<Object?> Function(Map<String, Object?> args) work) {
    _answers[method] = work;
    _ChannelCalls._channel.setMethodCallHandler((call) async {
      final w = _answers[call.method];
      if (w == null) throw MissingPluginException();
      try {
        return await w(Map<String, Object?>.from((call.arguments as Map?) ?? const {}));
      } catch (e) {
        throw PlatformException(code: 'failed', message: '$e');
      }
    });
  }

  /// What answers each method Android asks of Dart, as [answer] was given them.
  static final Map<String, Future<Object?> Function(Map<String, Object?>)> _answers = {};
  Future<void> setOwnNumber(String number) => _calls.invokeMethod('setOwnNumber', {'number': number});

  /// The colours Android takes from the wallpaper (Material You), by name ("accent1_100"…); null before Android 12.
  Future<Map<String, int>?> systemPalette() async {
    final m = await _calls.invokeMethod<Map>('systemPalette');
    return m == null ? null : {for (final e in m.entries) e.key as String: (e.value as num).toInt()};
  }

  /// A copy of the picture at [uri] kept by the app as a chat background, [name] saying whose ("all", or a
  /// conversation's number); the copy's path, or null when the picture could not be read.
  Future<String?> importBackground(String uri, String name) => _calls.invokeMethod<String>('importBackground', {'uri': uri, 'name': name});
  Future<void> deleteBackground(String name) => _calls.invokeMethod('deleteBackground', {'name': name});

  /// Whether Ghost Keyboard is on this phone, signed as it should be (android/.../Codes.kt): sign-in codes are
  /// offered to it and to nothing else.
  Future<bool> keyboardHere() => _answer('keyboardHere');

  /// Whether everyone in [addresses] is known to have Uplink (android/.../Backgrounds.kt): a text only the
  /// app writes has come from each of them.
  Future<bool> ghostPeers(List<String> addresses) => _answer('ghostPeers', {'addresses': addresses});

  /// Sends [thread]'s background ([raw], as the choice is kept) to its people as a text their copy of the app wears.
  Future<void> shareBackground(List<String> addresses, int thread, String raw) => _calls.invokeMethod('shareBackground', {'addresses': addresses, 'thread': thread, 'raw': raw});

  // --- paired computers (android/.../Desk.kt) ---------------------------------------------------------------------------

  /// The computers paired with this phone, and where a pairing under way stands.
  Future<List<Computer>> computers() async => [for (final m in await _list('deskList')) Computer.from(m as Map)];
  Future<PairingState> pairing() async => PairingState.from((await _calls.invokeMethod('deskState')) as Map);

  /// The name of the computer a pairing code is from, before anything is done with it. Throws when it is not one.
  Future<String> pairingCodeName(String code) async {
    final m = (await _calls.invokeMethod('deskPeek', {'code': code})) as Map;
    return core.smsCodeName(m['name'] as String?);
  }

  /// The camera, looking for a computer's QR code: its words, or null when the screen was left (or `denied`, when
  /// the camera was refused).
  Future<({String? text, bool denied})> scanPairingCode() async {
    final m = (await _calls.invokeMethod('deskScan')) as Map;
    return core.smsScanReply(jsonEncode({'text': m['text'] as String?, 'denied': m['denied']}, toEncodable: (_) => null))!;
  }

  /// Starts pairing with the computer whose code this is. Throws when it is not a code of ours.
  Future<PairingState> beginPairing(String code, {String? mode}) async => PairingState.from((await _calls.invokeMethod('deskBegin', {'code': code, 'mode': mode})) as Map);
  Future<PairingState> setPairingMode(String mode) async => PairingState.from((await _calls.invokeMethod('deskPendingMode', {'mode': mode})) as Map);
  Future<void> confirmPairing() => _calls.invokeMethod('deskConfirm');
  Future<void> cancelPairing() => _calls.invokeMethod('deskCancel');
  Future<void> pairingShown() => _calls.invokeMethod('deskDone');
  Future<void> unpairComputer(String id) => _calls.invokeMethod('deskUnpair', {'id': id});
  Future<void> setComputerMode(String id, String mode) => _calls.invokeMethod('deskSetMode', {'id': id, 'mode': mode});

  /// Where this phone listens on the local network (`192.168.1.20:47811`), for a computer that cannot find it.
  Future<List<String>> phoneAddresses() async =>
      core.smsPhoneAddresses(jsonEncode(await _list('deskAddresses'), toEncodable: (value) => '$value'))!;

  /// Whether Android lets the app use the network in deep sleep (its battery setting is "Unrestricted").
  Future<bool> unrestrictedBattery() => _answer('deskUnrestricted');

  /// Whether timings are being written to Android's log (`adb shell setprop log.tag.GhostPerf VERBOSE`).
  Future<bool> perfOn() => _answer('perfOn');

  /// The person's choices, each a string under its key: all of them read, and one kept.
  Future<Map<String, String>> prefs() async => {for (final e in (await _map('prefs')).entries) e.key as String: e.value as String};
  Future<void> setPref(String key, String value) {
    final going = _calls.invokeMethod('setPref', {'key': key, 'value': value}).then<void>((_) {});
    _prefsGoing.add(going);
    unawaited(going.catchError((_) {}).whenComplete(() => _prefsGoing.remove(going)));
    return going;
  }

  /// The choices on their way to being kept ([setPref]), each until it is written.
  final Set<Future<void>> _prefsGoing = {};

  /// Once every choice asked to be kept so far is written: before the app starts again ([restartApp]), so what was
  /// changed just before is not lost with it (2026-11-19: a computer signing in to an account came back signed out, the
  /// account's last choices still being written as the app closed).
  Future<void> prefsWritten() => Future.wait([for (final f in [..._prefsGoing]) f.catchError((_) {})]);

  @visibleForTesting
  void dispose() => _sub?.cancel();
}
