/// Notion, as a circle's chats show it. A link to a Notion page or database written in a space of a circle that has
/// Notion set up is drawn under its message as what it links to: a page's title, what it says first and what its
/// database says of
/// it (status, who, when); a database as a board, its rows under the columns of its status.
///
/// What is read is read from Notion's own API (api.notion.com) by each member's device, with the circle's integration
/// token, which the circle keeps for its members (lib/circles). So one person sets it up and nobody else signs in to
/// anything, and Notion gives the token only what its integration was shared: a page nobody shared with it reads as
/// "not shared with this circle's Notion", never as its contents.
///
/// This file is the reading and the shaping, with nothing of the app in it: what sends a request is given
/// ([NotionSend]), so it is tried without a network.
library;

import 'dart:async';
import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

/// Sends one request and answers with its status and body.
typedef NotionSend = Future<({int status, String body})> Function(String method, Uri url, Map<String, String> headers, String? body);

/// A link to something in Notion.
class NotionLink {
  const NotionLink({required this.id, required this.url, this.board = false});

  /// What it links to, as Notion's API names it: 32 hex digits with dashes.
  final String id;
  final String url;

  /// The link has a view (`?v=`), so it is probably a database: asked for as one first.
  final bool board;

  factory NotionLink._read(core.WorkAddress link) => NotionLink(id: link.id, url: link.url, board: link.kind == 'board');

  static NotionLink? of(String url) {
    final link = core.workLink(url);
    return link != null && link.service == 'notion' ? NotionLink._read(link) : null;
  }

  static List<NotionLink> allIn(String text, {int most = 3}) => core.workNotionLinks(text, most).map(NotionLink._read).toList();
}

/// One thing a database says of a page: "Status", "In progress".
class NotionFact {
  const NotionFact(this.name, this.value, {this.colour});
  final String name;
  final String value;

  /// Notion's own name for the colour of a status or a choice ("blue", "green"); null where it has none.
  final String? colour;
}

/// A row of a database, in a board.
class NotionRow {
  const NotionRow({required this.title, required this.url, this.icon});
  final String title;
  final String url;
  final String? icon;
}

/// A column of a board: the rows with one status.
class NotionColumn {
  const NotionColumn({required this.name, required this.rows, this.colour});
  final String name;
  final String? colour;
  final List<NotionRow> rows;
}

/// What a link is drawn as.
class NotionCard {
  const NotionCard({required this.title, required this.url, this.icon, this.excerpt = '', this.facts = const [], this.columns, this.by, this.more = false});
  final String title;
  final String url;

  /// An emoji, where the page or database has one for its icon.
  final String? icon;

  /// A page: what it says first.
  final String excerpt;

  /// A page of a database: what the database says of it.
  final List<NotionFact> facts;

  /// A database: its rows in columns; null for a page.
  final List<NotionColumn>? columns;

  /// The property the columns are (its name), where the database has a status or a choice to stand them by.
  final String? by;

  /// The database has more rows than were read.
  final bool more;

  bool get isBoard => columns != null;
  int get count => columns?.fold<int>(0, (n, c) => n + c.rows.length) ?? 0;
}

enum NotionProblem {
  /// The token was refused: wrong, or taken away in Notion.
  token,

  /// Notion says there is no such page for this token: it was not shared with the integration.
  notShared,

  /// Too many asked at once; worth asking again later.
  busy,

  /// Notion could not be reached, or answered with something else.
  other,
}

class NotionError implements Exception {
  const NotionError(this.problem, [this.detail = '']);
  final NotionProblem problem;
  final String detail;

  /// What the card says in the link's place.
  String get words => switch (problem) {
        NotionProblem.token => 'This circle\'s Notion token was refused. Whoever set Notion up here can put in a new one.',
        NotionProblem.notShared => 'Not shared with this circle\'s Notion. In Notion, open the page\'s ••• menu, Connections, and add the circle\'s integration.',
        NotionProblem.busy => 'Notion is busy. Try again in a moment.',
        NotionProblem.other => 'Notion could not be read${detail.isEmpty ? '' : ': $detail'}.',
      };

  @override
  String toString() => 'NotionError(${problem.name}${detail.isEmpty ? '' : ', $detail'})';
}

/// Reads Notion with one integration token.
class Notion {
  Notion(this.token, {required this.send, DateTime Function()? now}) : _now = now ?? DateTime.now;
  final String token;
  final NotionSend send;
  final DateTime Function() _now;

  /// The version of Notion's API these requests are written for.
  static const version = '2022-06-28';

  /// How long what was read is shown again without asking: a board changes, and a chat scrolled past is not a reason
  /// to ask Notion again.
  static const keep = Duration(minutes: 5);

  /// The rows of a database read for a board, and the most of a column drawn.
  static const rowsRead = 60;

  /// A token as Notion makes them, so a note pasted by mistake is not sent to Notion as one.
  static bool looksLikeToken(String s) => core.workToken('notion', s);

  final Map<String, ({DateTime at, NotionCard card})> _kept = {};
  final Map<String, Future<NotionCard>> _asking = {};

  /// What was read of [link] lately, without asking.
  NotionCard? kept(NotionLink link) {
    final k = _kept[link.id];
    return k != null && _now().difference(k.at) < keep ? k.card : null;
  }

  /// What [link] links to. Throws a [NotionError] where it cannot be read.
  Future<NotionCard> card(NotionLink link, {bool fresh = false}) {
    if (!fresh) {
      final had = kept(link);
      if (had != null) return Future.value(had);
    }
    return _asking[link.id] ??= _read(link).then((c) {
      _kept[link.id] = (at: _now(), card: c);
      return c;
    }).whenComplete(() {
      // In a block: an arrow would hand whenComplete the very future it is finishing, to wait on for good.
      _asking.remove(link.id);
    });
  }

  /// Whether the token is one Notion takes: asks who it is. The integration's name where it is.
  Future<String> check() async {
    final j = await _ask('GET', 'users/me');
    final name = j['name'];
    return name is String && name.trim().isNotEmpty ? name.trim() : 'Notion integration';
  }

  Future<NotionCard> _read(NotionLink link) async {
    // A link does not say whether it is a page or a database: the likelier is asked for first, then the other.
    Future<NotionCard> page() async => _page(await _ask('GET', 'pages/${link.id}'), link);
    Future<NotionCard> board() async => _board(await _ask('GET', 'databases/${link.id}'), link);
    try {
      return await (link.board ? board() : page());
    } on NotionError catch (e) {
      if (e.problem != NotionProblem.notShared) rethrow;
      return await (link.board ? page() : board());
    }
  }

  /// Any request of Notion's API, [path] under /v1/, as Claude's tools ask it (lib/circles/claude_notion.dart). Throws
  /// a [NotionError] as the rest do.
  Future<Map<String, Object?>> request(String method, String path, {Map<String, Object?>? body}) => _ask(method, path, body: body);

  Future<Map<String, Object?>> _ask(String method, String path, {Map<String, Object?>? body}) async {
    final ({int status, String body}) r;
    try {
      r = await send(
        method,
        Uri.parse('https://api.notion.com/v1/$path'),
        {'Authorization': 'Bearer $token', 'Notion-Version': version, if (body != null) 'Content-Type': 'application/json'},
        body == null ? null : jsonEncode(body),
      ).timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const NotionError(NotionProblem.other, 'no answer');
    } on NotionError {
      rethrow;
    } catch (_) {
      throw const NotionError(NotionProblem.other, 'no connection');
    }
    if (core.workNotionError(r.status) case final code?) {
      final problem = NotionProblem.values.byName(code);
      throw NotionError(problem, problem == NotionProblem.other ? 'Notion answered ${r.status}' : '');
    }
    try {
      final j = jsonDecode(r.body);
      if (j is Map<String, Object?>) return j;
    } catch (_) {}
    throw const NotionError(NotionProblem.other, 'an answer that could not be read');
  }

  Future<NotionCard> _page(Map<String, Object?> page, NotionLink link) async {
    Map<String, Object?> blocks = const {};
    try {
      blocks = await _ask('GET', 'blocks/${link.id}/children?page_size=12');
    } on NotionError {
      // A title and facts can be shown even if the opening words could not be read.
    }
    return _show(link, page, blocks, database: false);
  }

  Future<NotionCard> _board(Map<String, Object?> db, NotionLink link) async {
    final rows = await _ask('POST', 'databases/${link.id}/query', body: {'page_size': rowsRead});
    return _show(link, db, rows, database: true);
  }

  static NotionCard _show(NotionLink link, Map record, Map children, {required bool database}) {
    final card = core.workNotionCard(url: link.url, database: database, record: jsonEncode(record), children: jsonEncode(children));
    return NotionCard(
      title: card.page.title,
      url: card.page.url,
      icon: card.page.icon,
      facts: [for (final f in card.facts) NotionFact(f.name, f.value, colour: f.colour)],
      excerpt: card.excerpt,
      columns: card.columns?.map((c) => NotionColumn(
        name: c.name,
        colour: c.colour,
        rows: [for (final r in c.rows) NotionRow(title: r.title, url: r.url, icon: r.icon)],
      )).toList(),
      by: card.by,
      more: card.more,
    );
  }
}
