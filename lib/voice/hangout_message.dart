import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/plugin_note.dart';

import '../agents/agent.dart' show AgentAttribution;
import '../chat/mentions.dart';
import '../circles/blend.dart' show BlendTag;
import '../files/chat_uploads.dart';
import '../files/files_model.dart';
import '../games/game_activity.dart';
import '../me/cosmetics.dart';
import 'message_card.dart';
import 'polls.dart';
import 'voice_shape.dart';

export 'package:uplink_plugin_sdk/plugin_note.dart';
export 'message_card.dart';
export 'polls.dart';

/// Someone in a hangout's chat room, as they said they are.
@immutable
class HangoutPerson {
  const HangoutPerson(this.id, {this.name = '', this.username, this.inVoice = false, this.guest = false, this.music = '', this.camera = false, this.screen = false, this.status = '', this.pictureHash = '', this.game, this.cosmetics = Cosmetics.none, this.circle, this.heard = true});

  HangoutPerson.of(core.RoomPerson it)
    : this(
        it.id,
        name: it.name,
        username: it.username,
        inVoice: it.inCall,
        guest: it.guest,
        music: it.music,
        camera: it.camera,
        screen: it.screen,
        status: it.status,
        pictureHash: it.picture,
        game: switch (it.game) {
          final json? => GameActivity.fromJson(jsonDecode(json)),
          null => null,
        },
        cosmetics: wornIn(it.worn),
        circle: tagOf(it.circle),
        heard: it.heard,
      );

  static Cosmetics wornIn(String? json) => json == null ? Cosmetics.none : Cosmetics.fromJson(jsonDecode(json)) ?? Cosmetics.none;

  final String id;

  /// Whether this is what they said: false between the relay's word that they came and their greeting.
  final bool heard;

  /// The circle they speak from in a blend (lib/circles/blend.dart); null elsewhere.
  final BlendTag? circle;
  final String name;
  final String? username;

  /// How they are now, and a mark of their picture (ProfilePictures.hashOf); '' for none. The picture itself is asked of
  /// them when someone looks at their profile (HangoutRoom.pictureOf).
  final String status;
  final String pictureHash;

  /// What they play; null for nothing.
  final GameActivity? game;

  /// What their profile wears.
  final Cosmetics cosmetics;
  final bool inVoice;
  final bool guest;

  /// The song they play to the space's call (lib/voice/spotify.dart), in words; '' for none.
  final String music;

  /// In the space's call with their camera on, or sharing their screen there. Never both: a shared screen is sent in the
  /// camera's place.
  final bool camera, screen;
}

BlendTag? tagOf(core.RoomTag? it) => it == null ? null : BlendTag(id: it.id, name: it.name, hue: it.hue);

/// One message in a hangout's chat: words, and files, a sticker or a voice message with them. The core reads and keeps
/// them (native/core/src/spaces/message.rs); this is one as a screen has it.
///
/// Its files are sealed and kept on the relay under the space's own seed, as a Files space's are
/// (lib/files/files_store.dart, [ChatUploads]), but never written in its list: only the message knows of them.
@immutable
class HangoutMessage {
  const HangoutMessage({
    required this.id,
    required this.from,
    required this.name,
    required this.text,
    required this.at,
    this.files = const [],
    this.sticker,
    this.voice = false,
    this.shape,
    this.mentions = const [],
    this.poll,
    this.note,
    this.edited,
    this.reply,
    this.thread,
    this.circle,
    this.paid,
    this.cards = const [],
    this.agent,
    this.inside = false,
    this.member = true,
    this.editable = false,
    String? summary,
  }) : _summary = summary;

  HangoutMessage.of(core.RoomMessage it)
    : this(
        id: it.id,
        from: it.from,
        name: it.name,
        text: it.text,
        at: it.at,
        files: [for (final file in it.files) fileOf(file, by: it.from, byName: it.name, at: it.at)],
        sticker: it.sticker,
        voice: it.voice,
        shape: VoiceShape.read(it.shape),
        mentions: [for (final m in it.mentions) Mention(m.start, m.length, m.id)],
        poll: switch (it.poll) {
          final poll? => PollSpec.from(poll),
          null => null,
        },
        note: switch (it.note) {
          final note? => PluginChatNote(note.plugin, note.kind, {for (final d in note.details) d.name: d.value}),
          null => null,
        },
        edited: it.edited,
        reply: switch (it.reply) {
          final reply? => SpaceReply(id: reply.id, from: reply.from, name: reply.name, text: reply.text),
          null => null,
        },
        thread: it.thread,
        circle: tagOf(it.circle),
        paid: it.paid == null ? null : (jsonDecode(it.paid!) as Map).cast(),
        cards: [for (final card in it.cards) MessageCard.of(card)],
        agent: it.agent == null ? null : AgentAttribution.fromJson(jsonDecode(it.agent!)),
        inside: it.inside,
        member: it.member,
        editable: it.editable,
        summary: it.summary,
      );

  static SpaceFile fileOf(core.RoomFile it, {required String by, required String byName, required int at}) => SpaceFile(
    id: it.id,
    name: it.name,
    size: it.size,
    mime: it.mime,
    sha: it.sha,
    key: it.key,
    prefix: it.prefix,
    by: by,
    byName: byName,
    at: at,
    chunk: it.chunk,
    folder: it.folder,
    thumb: it.thumb,
    width: it.width,
    height: it.height,
  );

  final String id;

  /// In a blend, the circle its writer wrote from (lib/circles/blend.dart): drawn as a tag beside their name.
  final BlendTag? circle;

  /// Who wrote it (their id on the hub, as the hub said), and the name they wrote it under.
  final String from;
  final String name;

  /// The words: all of it for a message of words, any that went with files or a sticker otherwise (often none).
  final String text;

  /// When, in milliseconds since 1970, by the writer's clock.
  final int at;

  /// Pictures, videos, GIFs and any other files with it, at most [mostFiles]; who added them is [from].
  final List<SpaceFile> files;

  /// A sticker the app carries, by its name (stickerName in lib/chat/stickers.dart).
  final String? sticker;

  /// Its one file is a voice message, recorded in the chat.
  final bool voice;

  /// How loud that voice message is from start to end, as the microphone heard it: what it is drawn as.
  final VoiceShape? shape;

  /// Who its words mention, by where each "@Name" is in [text].
  final List<Mention> mentions;

  /// A poll, whose question is [text] (lib/voice/polls.dart); null for any other message.
  final PollSpec? poll;

  /// What a plugin is saying, for it to draw as a card; [text] is the same in words, which is what a build without the
  /// plugin shows.
  final PluginChatNote? note;

  /// When its writer last changed its words (ms), or null where never.
  final int? edited;

  /// The message it answers, as it was when answered.
  final SpaceReply? reply;

  /// The message whose thread this is in, by its id: shown in that thread's panel, not in the chat.
  final String? thread;

  /// In a paid circle where posts cost, its receipt (lib/circles/paid_circle.dart SpendReceipt).
  final Map<String, Object?>? paid;

  /// Cards under its words, put there by an app built on Uplink with the SDK (lib/voice/message_card.dart).
  final List<MessageCard> cards;

  /// Whose word it is written on, where a delegated agent wrote it for a person (lib/agents/agent.dart).
  final AgentAttribution? agent;

  /// In a space open to websites: whether it is the circle's alone, and whether its writer is known to be in the circle.
  final bool inside, member;

  /// Whether its words may be changed at all: not a poll's, a sticker's or a plugin's note's.
  final bool editable;

  /// The message in a line, for a list's preview: its words, or what came.
  String get summary => _summary ?? text;
  final String? _summary;

  /// The most files one message carries.
  static const mostFiles = 10;

  /// Something besides words.
  bool get extras => files.isNotEmpty || sticker != null || poll != null || cards.isNotEmpty;
}

/// A message with files, shown in the chat while they go up: sent once all of them are there, kept
/// with a try again where one fails. Only on this device, and only while the app is open. It tells of each step they
/// take, to the row that shows them (lib/ui/spaces/space_chat_files.dart SpaceOutgoing): the room, which tells everyone, says
/// only that one starts, is up, stopped or is let go of. Never disposed of: it goes with the last row that holds it.
class OutgoingMessage extends ChangeNotifier {
  OutgoingMessage({required this.id, required this.text, required this.files, required this.at, this.voice = false, this.shape, this.mentions = const [], this.reply, this.thread});
  final String id;

  /// The message whose thread it goes in (GMFB-36), or null for one of the space's own: shown in that thread while it
  /// is on its way, not in the chat.
  final String? thread;

  /// The message it answers, where it does (GMFB-13).
  final SpaceReply? reply;
  final String text;

  /// Who [text] mentions, counted in [text].
  final List<Mention> mentions;
  final List<OutgoingFile> files;
  final int at;
  final bool voice;

  /// How loud it is from start to end, where it is a voice message.
  final VoiceShape? shape;

  /// Why it wasn't sent, where all its files went up and the message itself was refused.
  String? error;

  /// A file of it got further, or waits, or goes on.
  void moved() => notifyListeners();

  /// Whether it stopped (the message refused, or any file), and whether trying again could mend it.
  bool get failed => error != null || files.any((f) => f.error != null);
  bool get retryable => error == null && files.every((f) => f.error == null || f.retryable);

  /// How far all of it has got, by size.
  double get progress {
    final total = files.fold<int>(0, (n, f) => n + f.size);
    if (total <= 0) return files.every((f) => f.file != null) ? 1 : 0;
    return files.fold<double>(0, (n, f) => n + (f.file != null ? 1 : f.progress) * f.size) / total;
  }
}

/// A message the automod keeps for a moderator to look at (HangoutRoom.heldMessages), and why.
class HeldMessage {
  HeldMessage(this.message, this._rules, {this.reviewable = false});
  final HangoutMessage message;
  final String _rules;

  /// Whether this device may let it through or take it away.
  final bool reviewable;
  late final core.Verdict verdict = core.roomVerdict(automodTextOf(message), _rules);
}

/// What the automod reads of [m]: its words, a poll's answers, its files' names, then each card's title (its kind where it
/// has none, which is what is shown), words, footer, facts and buttons; the empty ones left out, each on a line of its own.
String automodTextOf(HangoutMessage m) => [
  m.text,
  ...?m.poll?.options,
  for (final f in m.files) f.name,
  for (final c in m.cards) ...[
    c.head,
    c.description,
    c.footer,
    for (final f in c.fields) f.name.isEmpty ? f.value : '${f.name} ${f.value}',
    for (final a in c.actions) a.label,
  ],
].where((s) => s.isNotEmpty).join('\n');

/// The message a space's message answers, as it was when answered: its id, who wrote it and the start of its words, so the
/// quote shows even where the message itself has gone or was never loaded here.
@immutable
class SpaceReply {
  const SpaceReply({required this.id, required this.from, required this.name, required this.text});

  /// The quote of [m].
  factory SpaceReply.of(HangoutMessage m) {
    final words = m.summary.replaceAll(RegExp(r'\s+'), ' ').trim();
    return SpaceReply(id: m.id, from: m.from, name: m.name, text: words.length > most ? '${words.substring(0, most - 1)}…' : words);
  }

  final String id;
  final String from;
  final String name;

  /// At most [most] characters of its words (or what it was, where it had none: "Sticker", "Photo").
  final String text;

  /// The longest the quoted words are kept; longer ones end in an ellipsis.
  static const most = 140;

  Map<String, Object> toJson() => {'id': id, 'f': from, 'n': name, 'x': text};
}

/// An emoji on a message, and who put it there: [mine] where this person did, on any of their devices.
typedef ReactionTally = core.RoomReaction;
