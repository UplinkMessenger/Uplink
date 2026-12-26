import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// What newcomers to a circle are told, and what is told of a circle in its spaces.
///
/// - **The welcome** is words whoever may change the circle writes (CircleManifest.welcomeText). A newcomer's app opens
///   the circle on the welcome space, and that space's chat starts with the welcome as a card addressed to whoever
///   reads it. Nothing is sent for it: every app draws it from the circle's record.
/// - **A read-only space** is one where only the owner and the admins write. The box is offered to no one else, every
///   member's app drops what anyone else says there, and its room on the relay takes no one else's words
///   ([ReadOnlyRoom]).
/// - **The system space** is a read-only space where each member's app writes, for that member alone, the circle's
///   comings and goings as they are heard ([CircleSystemNote]).
/// - **The greeting space** is one where each member's app says who just joined, with Wave beside it, which sends a
///   welcome in the member's own name. It is the circle's General unless its admins chose another, or none.

/// The most a welcome may say.
const circleWelcomeMax = 1000;

/// The welcome's words for [name] (the newcomer's own, or "friend").
String welcomeFor(String text, String name) => core.circleWelcomeFor(text, name);

/// A read-only space's room on the relay: it takes words from the circle's owner and the admins in [join] alone.
@immutable
class ReadOnlyRoom {
  const ReadOnlyRoom(this.room, this._said);

  /// The room's name (16 bytes in hex).
  final String room;

  /// What it is joined with, as JSON.
  final String _said;
  Map<String, Object?> get join => jsonDecode(_said) as Map<String, Object?>;

  /// What is said of it where the list of admins changes.
  Map<String, Object?> get grantsJson => join..removeWhere((name, _) => name == 'base' || name == 'owner');

  @override
  bool operator ==(Object other) => other is ReadOnlyRoom && other.room == room && other._said == _said;

  @override
  int get hashCode => Object.hash(room, _said);
}

/// What a line of a circle's news is of, in the core's order.
enum SystemNoteKind {
  joined('j'),
  removed('r'),
  kicked('k'),
  admin('a'),
  unadmin('u'),

  /// In a blend's chat: a circle came into the blend, or went from it (lib/circles/blends.dart).
  blendIn('bi'),
  blendOut('bo'),

  /// In a circle's system space: a blend another circle hosts was added to the circle, or the circle left one.
  blendAdded('ba'),
  blendLeft('bl'),

  /// A circle relay offered to the circle, accepted, withdrawn by its host or the circle, or declined (the id is the
  /// relay's name, the name its host's).
  relayOffered('ro'),
  relayAccepted('ra'),
  relayWithdrawn('rw'),
  relayDeclined('rd');

  const SystemNoteKind(this.wire);

  /// Its letter where notes are kept; a letter this build doesn't know is no kind.
  final String wire;
  static SystemNoteKind? of(Object? w) => values.where((k) => k.wire == w).firstOrNull;
}

/// A line of a circle's news: what happened, to whom, and when.
@immutable
class CircleSystemNote {
  const CircleSystemNote({required this.kind, required this.id, required this.name, required this.at, this.more = ''});
  final SystemNoteKind kind;

  /// Whom it is of: their id, and the name they went by ('' where none was heard). Of a blend: the circle's place in it
  /// and its name ([SystemNoteKind.blendIn], [SystemNoteKind.blendOut]), or the space's seed and name
  /// ([SystemNoteKind.blendAdded], [SystemNoteKind.blendLeft]).
  final String id;
  final String name;

  /// What else it says: the host circle's name, of a blend added to a circle or left by it.
  final String more;

  /// When (ms since 1970).
  final int at;

  factory CircleSystemNote.of(core.CircleNote it) => CircleSystemNote(kind: SystemNoteKind.values[it.news.index], id: it.id, name: it.name, at: it.at, more: it.more);

  /// In words, as the system space shows it.
  String get line {
    final who = name.isEmpty ? 'Someone' : name;
    return switch (kind) {
      SystemNoteKind.joined => '$who joined the circle',
      SystemNoteKind.removed => '$who was banned from the circle',
      SystemNoteKind.kicked => '$who was kicked from the circle',
      SystemNoteKind.admin => '$who is now an admin',
      SystemNoteKind.unadmin => '$who is no longer an admin',
      SystemNoteKind.blendIn => '${name.isEmpty ? 'A circle' : name} joined the blend',
      SystemNoteKind.blendOut => '${name.isEmpty ? 'A circle' : name} left the blend',
      SystemNoteKind.blendAdded => '${name.isEmpty ? 'A space' : name} was added: a blend with ${more.isEmpty ? 'another circle' : more}',
      SystemNoteKind.blendLeft => 'The circle left ${name.isEmpty ? 'a blend' : name}${more.isEmpty ? '' : ', the blend with $more'}',
      SystemNoteKind.relayOffered => '$who offered a circle relay',
      SystemNoteKind.relayAccepted => '$who\'s circle relay was accepted',
      SystemNoteKind.relayWithdrawn => '$who\'s circle relay was withdrawn',
      SystemNoteKind.relayDeclined => '$who\'s circle relay was declined',
    };
  }

  Map<String, Object?> toJson() => {'k': kind.wire, 'i': id, 'n': name, 'at': at, if (more.isNotEmpty) 'x': more};

  static CircleSystemNote? fromJson(Object? j) {
    if (j is! Map || j['i'] is! String || j['at'] is! int) return null;
    final kind = SystemNoteKind.of(j['k']);
    if (kind == null) return null;
    return CircleSystemNote(kind: kind, id: j['i'] as String, name: j['n'] is String ? j['n'] as String : '', at: j['at'] as int, more: j['x'] is String ? j['x'] as String : '');
  }

  @override
  bool operator ==(Object other) => other is CircleSystemNote && other.kind == kind && other.id == id && other.at == at;

  @override
  int get hashCode => Object.hash(kind, id, at);
}
