/// One thing in one of the apps a team works in, as a chat draws it: a line of the Ledger or a Working card
/// (lib/ui/work). Every app's reader comes to this (lib/work/readers), so either look draws any of them.
///
/// The names an app's people gave (a status, a page's title) are kept as they are. The app's own words, and ours, are
/// translated as they are drawn: a [WorkState] says which it is.
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../art/app_icon.dart';
import 'work_link.dart';

/// How a thing is going, which is what its colour says.
enum WorkTone { quiet, going, good, attention, bad }

/// "Not started", "Failed", "High": a word with a colour.
@immutable
class WorkState {
  /// [label] is ours, translated as it is drawn.
  const WorkState(String label, this.tone)
      : name = label,
        id = '',
        tint = null,
        theirs = false;

  /// The word is the team's own, never translated; [id] is what the app knows it by, to choose it again.
  const WorkState.theirs(this.name, this.tone, {this.id = '', this.tint}) : theirs = true;

  final String name, id;
  final WorkTone tone;
  final bool theirs;

  /// The colour the team gave it, where the app says one: the mark over a board's column, as they know it there.
  final int? tint;

  @override
  bool operator ==(Object other) => other is WorkState && other.name == name && other.id == id && other.tone == tone && other.theirs == theirs;
  @override
  int get hashCode => Object.hash(name, id, tone, theirs);
}

/// Someone, by the name the app has for them.
@immutable
class WorkPerson {
  const WorkPerson(this.name, {this.id = ''});
  final String name, id;
}

/// One thing said of it: "Platform", "Mobile app". Chosen from [choices] where this account may change it.
@immutable
class WorkField {
  const WorkField(String label, this.value, {this.state, this.key = '', this.choices = const []})
      : name = label,
        theirs = false;
  const WorkField.theirs(this.name, this.value, {this.state, this.key = '', this.choices = const []}) : theirs = true;

  final String name, value;
  final bool theirs;

  /// The value as a word with a colour, where it is one.
  final WorkState? state;

  /// What the app calls the field, to change it by.
  final String key;
  final List<WorkState> choices;

  bool get canChange => choices.isNotEmpty;
}

/// A picture of it, by an address that needs no sign-in.
@immutable
class WorkPicture {
  const WorkPicture(this.url, {this.name = '', this.own = false});
  final String url, name;

  /// It is in the app's own store, behind an address made for this account for an hour or so: asked for there, and
  /// never through a relay, which would then hold a way to it.
  final bool own;
}

/// A column of a board: a status and the first of what has it.
@immutable
class WorkColumn {
  const WorkColumn(this.state, this.rows, {this.count = 0});
  final WorkState state;
  final List<String> rows;
  final int count;
}

/// What a button on it does.
enum WorkDoes {
  /// Asks the app for a change ([WorkReader.act]).
  act,

  /// Opens [WorkAct.url].
  open,

  /// Puts [WorkAct.url] on the clipboard.
  copy,

  /// Opens a box for a few words, which go to the app.
  comment,
}

@immutable
class WorkAct {
  const WorkAct(this.id, {required this.label, required this.icon, this.does = WorkDoes.act, this.url = '', this.ask, this.done = ''});

  /// What the reader knows it by.
  final String id;
  final String label;
  final LucideIcon icon;
  final WorkDoes does;
  final String url;

  /// Asked first, where it can't be taken back or others see it at once.
  final String? ask;

  /// Said once it is done.
  final String done;
}

@immutable
class WorkItem {
  const WorkItem({
    required this.link,
    required this.title,
    this.where = '',
    this.note = '',
    this.code = '',
    this.words = '',
    this.state,
    this.fields = const [],
    this.facts = const [],
    this.pictures = const [],
    this.columns,
    this.bars = const [],
    this.progress,
    this.owner,
    this.ownable = false,
    this.at,
    this.acts = const [],
    this.scan = '',
    bool? needs,
    this.moving = false,
    this.copied = false,
    this.account = '',
    this.accountName = '',
  }) : _needs = needs;

  final WorkLink link;
  final String title;

  /// Where it is kept: a database, a project, a repository.
  final String where;

  /// The one line a Ledger has room for beside the title.
  final String note;

  /// A place in code: "RoutePlanner.submit in RoutePlanner.tsx".
  final String code;

  /// How it begins, or what it says.
  final String words;
  final WorkState? state;
  final List<WorkField> fields;

  /// Short facts for a card, each on its own: "312 events", "47 people".
  final List<String> facts;
  final List<WorkPicture> pictures;

  /// A database as a board; null for anything else.
  final List<WorkColumn>? columns;

  /// How much of it there was, hour by hour, oldest first.
  final List<int> bars;

  /// How far along, 0 to 1, while it is under way and that is known.
  final double? progress;
  final WorkPerson? owner;

  /// It is a thing someone takes on, so nobody having it is worth showing.
  final bool ownable;

  /// When it last changed.
  final DateTime? at;
  final List<WorkAct> acts;

  /// An address shown as a code for a phone to scan (a build to install).
  final String scan;
  final bool? _needs;

  /// Something is wrong with it and nobody has it.
  bool get needs => core.workNeeds(explicit: _needs, tone: state?.tone.name, owned: owner != null);

  /// It is under way (a build, a deploy), so it is worth asking after again soon.
  final bool moving;

  /// Told by the message it came in (Slack's copy of a post) and not by the app itself.
  final bool copied;

  /// The account that opened it ([WorkAccount.id]) and its name, for the corner of a card.
  final String account, accountName;

  bool get isBoard => columns != null;

  WorkItem of(String id, String name) => WorkItem(
        link: link, title: title, where: where, note: note, code: code, words: words, state: state, fields: fields, facts: facts, pictures: pictures, columns: columns,
        bars: bars, progress: progress, owner: owner, ownable: ownable, at: at, acts: acts, scan: scan, needs: _needs, moving: moving, copied: copied, account: id, accountName: name,
      );
}
