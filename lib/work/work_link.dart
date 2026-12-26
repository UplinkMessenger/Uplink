/// The links of the apps a team works in, as addresses: which app a link goes to, and which thing of its own it names.
///
/// Taken apart here and nowhere else. What a reader asks an app for is built from the names below, each held to the
/// letters that app uses for it, so nothing written in a message becomes part of a request as it stands.
library;

import '../github/link.dart';
import '../notion/notion.dart';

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

  static WorkService? named(String name) => values.where((s) => s.name == name).firstOrNull;
}

/// What a link names.
enum WorkKind { page, board, issue, deployment, project, build, update, submission, file, pull, commit, repository }

/// One link to something in one of the apps.
class WorkLink {
  const WorkLink._(this.service, this.kind, this.id, this.url, {this.place = '', this.part = '', this.unsure = false});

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
  String get key => '${service.name}:${kind == WorkKind.file ? '$id#$part' : id}'.toLowerCase();

  /// The same thing, opening [url] instead: the address the app itself gives for it, where that is one of its own.
  WorkLink opening(String url) => parse(url)?.service == service ? WorkLink._(service, kind, id, url, place: place, part: part, unsure: unsure) : this;

  /// The GitHub link it is, for the reader that plugin keeps (lib/github/github.dart).
  GitHubLink? get github => service == WorkService.github ? GitHubLink.parse(url) : null;

  static final _slug = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$');
  static final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
  static final _hex = RegExp(r'^[0-9a-f]{32}$');
  static final _urls = RegExp(r'https?://[^\s<>()\[\]"]+', caseSensitive: false);

  /// Sentry's own pages, which no organization's address may be taken for.
  static const _sentrys = {'www', 'docs', 'blog', 'status', 'help', 'us', 'de', 'develop', 'forum', 'changelog', 'sandbox', 'try', 'cookbook', 'vanguard'};

  /// What [url] names in one of the apps, or null for any other address.
  static WorkLink? parse(String url) {
    final at = url.trim();
    final u = Uri.tryParse(at);
    if (u == null || u.scheme != 'https' || u.userInfo.isNotEmpty || u.hasPort || at.contains(r'\')) return null;
    final host = u.host.toLowerCase();
    final List<String> path;
    try {
      path = [for (final s in u.pathSegments) if (s.isNotEmpty) s];
    } on FormatException {
      return null;
    }
    String at0(int i) => i < path.length ? path[i] : '';

    if (host == 'sentry.io' || host.endsWith('.sentry.io')) return _sentry(at, host, path);
    if (host == 'vercel.com' || host == 'www.vercel.com') {
      if (path.length < 2 || !_slug.hasMatch(path[0]) || !_slug.hasMatch(path[1]) || _vercels.contains(path[0].toLowerCase())) return null;
      final team = path[0].toLowerCase();
      if (RegExp(r'^[A-Za-z0-9]{20,40}$').hasMatch(at0(2))) {
        return WorkLink._(WorkService.vercel, WorkKind.deployment, 'dpl_${path[2]}', at, place: team, part: path[1]);
      }
      return path.length == 2 ? WorkLink._(WorkService.vercel, WorkKind.project, '$team/${path[1]}', at, place: team, part: path[1]) : null;
    }
    if (host.endsWith('.vercel.app')) {
      return RegExp(r'^[a-z0-9-]{1,63}\.vercel\.app$').hasMatch(host) ? WorkLink._(WorkService.vercel, WorkKind.deployment, host, at, unsure: true) : null;
    }
    if (host == 'expo.dev' || host == 'www.expo.dev') {
      if (at0(0) != 'accounts' || at0(2) != 'projects' || !_slug.hasMatch(at0(1)) || !_slug.hasMatch(at0(3))) return null;
      final kind = switch (at0(4)) { 'builds' => WorkKind.build, 'updates' => WorkKind.update, 'submissions' => WorkKind.submission, _ => null };
      final id = at0(5).toLowerCase();
      return kind == null || !_uuid.hasMatch(id) ? null : WorkLink._(WorkService.expo, kind, id, at, place: at0(1).toLowerCase(), part: at0(3));
    }
    if (host == 'linear.app') {
      if (!_slug.hasMatch(at0(0))) return null;
      final id = at0(2);
      if (at0(1) == 'issue' && RegExp(r'^[A-Za-z][A-Za-z0-9]{0,9}-[0-9]{1,7}$').hasMatch(id)) {
        return WorkLink._(WorkService.linear, WorkKind.issue, id.toUpperCase(), at, place: at0(0).toLowerCase());
      }
      // A project's address ends with the short name Linear finds it by: "map-rework-1f2e3d4c5b6a".
      final slug = RegExp(r'([0-9a-f]{12})$').firstMatch(id)?.group(1);
      return at0(1) == 'project' && slug != null ? WorkLink._(WorkService.linear, WorkKind.project, slug, at, place: at0(0).toLowerCase()) : null;
    }
    if (host == 'figma.com' || host == 'www.figma.com') {
      if (!const {'file', 'design', 'board', 'slides', 'proto', 'deck'}.contains(at0(0)) || !RegExp(r'^[A-Za-z0-9]{10,64}$').hasMatch(at0(1))) return null;
      // A frame is written 1-2 in an address and 1:2 to Figma's API.
      final node = (u.queryParameters['node-id'] ?? '').replaceAll('-', ':');
      return WorkLink._(WorkService.figma, WorkKind.file, path[1], at, part: RegExp(r'^[0-9]{1,12}:[0-9]{1,12}$').hasMatch(node) ? node : '');
    }
    if (host == 'github.com' || host == 'www.github.com') {
      final g = GitHubLink.parse(at);
      if (g == null) return null;
      final kind = switch (g.kind) { GitHubKind.issue => WorkKind.issue, GitHubKind.pull => WorkKind.pull, GitHubKind.commit => WorkKind.commit, GitHubKind.repository => WorkKind.repository };
      return WorkLink._(WorkService.github, kind, g.path, at, place: g.repo.split('/').first.toLowerCase());
    }
    return _notion(at, host, path, u);
  }

  /// Vercel's own pages, which no team's address may be taken for.
  static const _vercels = {
    'docs', 'blog', 'changelog', 'templates', 'pricing', 'contact', 'account', 'dashboard', 'login', 'signup', 'new', 'legal', 'guides', 'integrations', 'marketplace', 'solutions', 'help',
    'security', 'about', 'careers', 'customers', 'enterprise', 'home', 'kb', 'oauth', 'import', 'teams', 'support', 'academy', 'events', 'partners', 'products', 'design', 'font', 'ai', 'api', 'abuse', 'geist',
  };

  static WorkLink? _sentry(String url, String host, List<String> path) {
    var org = host == 'sentry.io' ? '' : host.substring(0, host.length - '.sentry.io'.length);
    var rest = path;
    if (org.isEmpty && rest.length > 2 && rest[0] == 'organizations') {
      org = rest[1].toLowerCase();
      rest = rest.sublist(2);
    }
    if (org.contains('.') || !_slug.hasMatch(org) || _sentrys.contains(org) || rest.length < 2 || rest[0] != 'issues') return null;
    // By its number, or by the short name its page shows (MOBILE-4KD).
    final id = rest[1];
    if (!RegExp(r'^(?:[0-9]{1,20}|[A-Z0-9][A-Z0-9_-]{0,60}-[A-Z0-9]{1,12})$').hasMatch(id)) return null;
    return WorkLink._(WorkService.sentry, WorkKind.issue, id, url, place: org);
  }

  static WorkLink? _notion(String url, String host, List<String> path, Uri u) {
    if (!RegExp(r'^(?:[a-z0-9-]+\.)?notion\.(?:so|site|com)$').hasMatch(host)) return null;
    // A database's own page in the newer addresses: /ds/<the source>/<the view>?db=<the database>.
    final db = (u.queryParameters['db'] ?? '').toLowerCase();
    if (path.firstOrNull == 'ds' && _hex.hasMatch(db)) return WorkLink._(WorkService.notion, WorkKind.board, _dashed(db), url);
    final n = NotionLink.of(url);
    // Its site for the world (acme.notion.site) and a team's own address (notion.so/acme/…) say whose it is.
    final names = path.firstOrNull == 'p' ? path.sublist(1) : path;
    final first = names.length > 1 ? names.first.toLowerCase() : host.endsWith('.notion.site') ? host.split('.').first : '';
    return n == null ? null : WorkLink._(WorkService.notion, n.board ? WorkKind.board : WorkKind.page, n.id, url, place: _slug.hasMatch(first) ? first : '');
  }

  static String _dashed(String h) => '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';

  /// The links in [text] that name something in one of the apps, each thing once, in the order written.
  static List<WorkLink> allIn(String text, {int most = 12}) {
    if (!text.contains('://')) return const [];
    final out = <WorkLink>[];
    for (final m in _urls.allMatches(text)) {
      // A full stop or a comma after a link is the sentence's, not the link's.
      final link = parse(m.group(0)!.replaceFirst(RegExp(r'[.,;:!?…]+$'), ''));
      if (link == null || out.any((x) => x.key == link.key)) continue;
      out.add(link);
      if (out.length >= most) break;
    }
    return out;
  }

  @override
  bool operator ==(Object other) => other is WorkLink && other.key == key && other.kind == kind && other.url == url;

  @override
  int get hashCode => Object.hash(key, kind, url);

  @override
  String toString() => 'WorkLink($key)';
}
