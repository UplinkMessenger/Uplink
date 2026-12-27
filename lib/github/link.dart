import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

/// Parsed separately from the web address opened by a tap. Neither a query
/// string nor a path supplied by a message ever becomes an API endpoint.
class GitHubLink {
  GitHubLink._(this.url, core.WorkRepo link)
      : _link = link,
        repo = link.repo,
        kind = GitHubKind.values.byName(link.kind),
        ref = link.reference,
        path = link.path,
        repoPath = link.base;

  final core.WorkRepo _link;
  final String url, repo, ref, path, repoPath;
  final GitHubKind kind;

  static GitHubLink? parse(String url) {
    final result = core.workGithub(url);
    return result == null ? null : GitHubLink._(url, result);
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
    final date = DateTime.tryParse('${item['updated_at'] ?? ''}'.trim())?.toIso8601String().split('T').first;
    final shown = core.workGitPreview(link: link._link, repo: jsonEncode(repo), item: jsonEncode(item), date: date);
    if (shown == null) throw const FormatException();
    return GitHubPreview(shown.title, shown.summary, shown.facts, shown.visibility, state: shown.state);
  }
}
