/// Parsed separately from the web address opened by a tap. Neither a query
/// string nor a path supplied by a message ever becomes an API endpoint.
class GitHubLink {
  const GitHubLink._(this.url, this.repo, this.kind, this.ref);

  final String url;
  final String repo;
  final GitHubKind kind;
  final String ref;

  String get repoPath => '/repos/$repo';
  String get path => switch (kind) {
    GitHubKind.repository => repoPath,
    GitHubKind.issue => '$repoPath/issues/$ref',
    GitHubKind.pull => '$repoPath/pulls/$ref',
    GitHubKind.commit => '$repoPath/commits/$ref',
  };

  static final _owner = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9-]{0,38}$');
  static final _repo = RegExp(r'^[a-zA-Z0-9._-]{1,100}$');
  static final _number = RegExp(r'^[1-9][0-9]{0,9}$');
  static final _sha = RegExp(r'^[a-fA-F0-9]{7,40}$');
  static const _reserved = {
    'account',
    'apps',
    'business',
    'collections',
    'contact',
    'dashboard',
    'enterprises',
    'events',
    'explore',
    'features',
    'issues',
    'login',
    'marketplace',
    'new',
    'notifications',
    'orgs',
    'organizations',
    'pricing',
    'pulls',
    'search',
    'security',
    'settings',
    'site',
    'sponsors',
    'topics',
    'trending',
    'users',
  };

  static GitHubLink? parse(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !{'https', 'http'}.contains(uri.scheme) ||
        !{'github.com', 'www.github.com'}.contains(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        url.contains('\\')) {
      return null;
    }
    final List<String> parts;
    try {
      parts = uri.pathSegments;
    } on FormatException {
      // Invalid percent-encoded UTF-8 can survive Uri.tryParse.
      return null;
    }
    if (parts.length < 2 || !_owner.hasMatch(parts.first) || _reserved.contains(parts.first.toLowerCase())) return null;
    final name = parts[1].replaceFirst(RegExp(r'\.git$'), '');
    if (!_repo.hasMatch(name) || name == '.' || name == '..') return null;
    final repo = '${parts.first}/$name';
    if (parts.length >= 4) {
      final ref = parts[3];
      final kind = switch (parts[2]) {
        'issues' when _number.hasMatch(ref) => GitHubKind.issue,
        'pull' when _number.hasMatch(ref) => GitHubKind.pull,
        'commit' when _sha.hasMatch(ref) => GitHubKind.commit,
        _ => null,
      };
      if (kind != null) return GitHubLink._(url, repo, kind, ref);
    }
    // Files, branches and releases get the repository summary. A tap still
    // goes to the original link, including its line or comment anchor.
    return GitHubLink._(url, repo, GitHubKind.repository, '');
  }
}

enum GitHubKind { repository, issue, pull, commit }

/// Only plain text appears in the card. Never render Markdown, avatars or
/// images from an issue body or a repository description.
class GitHubPreview {
  const GitHubPreview(this.title, this.summary, this.facts, this.visibility, {this.state = ''});

  final String title, summary, visibility, state;
  final List<String> facts;

  factory GitHubPreview.read(GitHubLink link, Map repo, Map item) {
    final visibility = switch (repo['visibility']) {
      'internal' => 'Internal',
      'private' => 'Private',
      _ => repo['private'] == false ? 'Public' : 'Private',
    };
    String words(Object? text) {
      if (text is! String) return '';
      final short = text.length > 600 ? '${text.substring(0, 600)}…' : text;
      return short.replaceAll(RegExp(r'\s+'), ' ').trim();
    }

    final language = words(repo['language']);
    final branch = words(repo['default_branch']);
    final user = item['user'] ?? item['author'];
    final author = user is Map ? words(user['login']) : '';
    final updated = DateTime.tryParse(words(item['updated_at']));
    final date = updated?.toIso8601String().split('T').first;
    switch (link.kind) {
      case GitHubKind.repository:
        return GitHubPreview(
          link.repo,
          words(repo['description']),
          [
            if (language.isNotEmpty) language,
            if (repo['stargazers_count'] case int n) '$n ${n == 1 ? 'star' : 'stars'}',
            if (repo['forks_count'] case int n) '$n ${n == 1 ? 'fork' : 'forks'}',
            if (branch.isNotEmpty) branch,
            if (date != null) 'Updated $date',
          ],
          visibility,
          state: repo['archived'] == true ? 'Archived' : '',
        );
      case GitHubKind.pull:
      case GitHubKind.issue:
        final title = words(item['title']);
        if (title.isEmpty) throw const FormatException();
        final merged = item['merged'] == true || (item['pull_request'] as Map?)?['merged_at'] != null;
        final state = merged
            ? 'Merged'
            : item['state'] == 'closed'
            ? 'Closed'
            : item['draft'] == true
            ? 'Draft'
            : 'Open';
        final pull = link.kind == GitHubKind.pull || item['pull_request'] != null;
        return GitHubPreview(
          title,
          words(item['body']),
          [
            '${pull ? 'Pull request' : 'Issue'} #${link.ref}',
            if (author.isNotEmpty) '@$author',
            if (item['comments'] case int n) '$n ${n == 1 ? 'comment' : 'comments'}',
            if (item case {'additions': int added, 'deletions': int removed}) '+$added −$removed',
            if (date != null) 'Updated $date',
          ],
          visibility,
          state: state,
        );
      case GitHubKind.commit:
        final lines = (item['commit']['message'] as String).trim().split('\n');
        final stats = item['stats'];
        return GitHubPreview(words(lines.first), words(lines.skip(1).join(' ')), [
          'Commit ${link.ref.substring(0, 7)}',
          if (author.isNotEmpty) '@$author',
          if (stats case {'additions': int added, 'deletions': int removed}) '+$added −$removed',
        ], visibility);
    }
  }
}
