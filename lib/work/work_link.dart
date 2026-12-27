/// The links of the apps a team works in, as addresses: which app a link goes to, and which thing of its own it names.
///
/// Taken apart here and nowhere else. What a reader asks an app for is built from the names below, each held to the
/// letters that app uses for it, so nothing written in a message becomes part of a request as it stands.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import '../github/link.dart';

/// An app whose links open out in a chat.
enum WorkService {
  notion('Notion'),
  sentry('Sentry'),
  vercel('Vercel'),
  expo('Expo'),
  linear('Linear'),
  figma('Figma'),
  github('GitHub');

  const WorkService(this.label);

  /// Its name, the same in every language.
  final String label;

  static WorkService? named(String name) => core.workKnownService(name) ? values.byName(name) : null;
}

/// What a link names.
enum WorkKind { page, board, issue, deployment, project, build, update, submission, file, pull, commit, repository }

/// One link to something in one of the apps.
class WorkLink {
  WorkLink.fromCore(core.WorkAddress link, {String? opening})
      : service = WorkService.values.byName(link.service),
        kind = WorkKind.values.byName(link.kind),
        id = link.id,
        url = opening ?? link.url,
        place = link.place,
        part = link.part,
        unsure = link.unsure,
        key = link.key,
        _link = link;
  final core.WorkAddress _link;
  String get source => _link.url;

  final WorkService service;
  final WorkKind kind;

  /// What the app calls it, in its own letters.
  final String id;

  /// The address as it was written: what a press opens.
  final String url;

  /// Whose it is, where the address says: Sentry's and Linear's organization, Vercel's team, Expo's account. Lower
  /// case. The account that belongs there is asked first.
  final String place;

  /// Vercel's and Expo's project, or Figma's frame.
  final String part;

  /// It may be no such thing at all: any site can be on vercel.app. Nothing is said of one that could not be read.
  final bool unsure;

  /// The thing itself, however its address was written.
  final String key;

  /// The same thing, opening [url] instead: the address the app itself gives for it, where that is one of its own.
  WorkLink opening(String url) => core.workOpening(service.name, url) ? WorkLink.fromCore(_link, opening: url) : this;

  /// The GitHub link it is, for the reader that plugin keeps (lib/github/github.dart).
  GitHubLink? get github => service == WorkService.github ? GitHubLink.parse(url) : null;

  static WorkLink? parse(String url) {
    final link = core.workLink(url);
    return link == null ? null : WorkLink.fromCore(link);
  }

  static List<WorkLink> allIn(String text, {int most = 12}) => core.workLinks(text, most).map(WorkLink.fromCore).toList();

  @override
  bool operator ==(Object other) => other is WorkLink && other.key == key && other.kind == kind && other.url == url;

  @override
  int get hashCode => Object.hash(key, kind, url);

  @override
  String toString() => 'WorkLink($key)';
}
