/// Link previews for texts, spaces and connected chats. Pick a single
/// renderer per link before making requests, including for private repos.
library;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../app_state.dart';
import '../github/github.dart';
import '../github/link.dart';
import '../links.dart';
import '../plugins/embeds.dart';
import '../plugins/github.dart';
import '../plugins/registry.dart';
import '../site.dart';
import 'github_card.dart';

/// A blend's invite has a card of its own.
final _blendLink = RegExp('$linkHostPattern/join/#b\\.');

final _linkPrefix = RegExp(r'://|www\.|github\.com/', caseSensitive: false);

List<Widget> linkCardsUnder(
  BuildContext context,
  String text, {
  bool Function(String url)? skip,
  PluginRegistry? registry,
  bool padded = true,
}) {
  if (text.isEmpty || !text.contains('.') || !text.contains(_linkPrefix)) return const [];
  final r = registry ?? PluginRegistry.instance;
  final app = AppState.maybeOf(context);
  if (app == null) return const [];
  final store = AppStore(app);
  final embeds = r.plugins.whereType<EmbedsPlugin>().firstOrNull;
  final github = r.plugins.whereType<GitHubPlugin>().firstOrNull;
  final useGitHub = github != null && r.isOn(github, store);
  final others = embeds != null && r.isOn(embeds, store) ? r.prefsOf(embeds, store).flag('others') : null;
  if (!useGitHub && others == null) return const [];
  final seen = <String>{};
  final cards = <Widget>[];
  for (final link in MessageLink.find(text)) {
    final url = link.address;
    if ((skip?.call(url) ?? false) || _blendLink.hasMatch(url)) continue;
    final gh = useGitHub ? GitHubLink.parse(url) : null;
    final Widget card;
    if (gh != null) {
      final id = 'github-${gh.path.toLowerCase()}';
      if (!seen.add(id)) continue;
      card = GitHubCard(key: ValueKey(id), github: GitHub.forUser(app.choice('acct_address', '')), link: gh);
    } else {
      if (others == null || !seen.add(url)) continue;
      if (!others && EmbedService.of(url) == null) continue;
      card = EmbedCard(key: ValueKey('embed-$url'), url: url, others: others);
    }
    cards.add(
      padded
          ? Padding(
              padding: EdgeInsets.only(top: context.tokens.space(1)),
              child: card,
            )
          : card,
    );
    if (cards.length == 2) break;
  }
  return cards;
}
