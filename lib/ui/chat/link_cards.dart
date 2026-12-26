/// Link previews for texts, spaces and connected chats. Pick a single
/// renderer per link before making requests, including for private repos.
library;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../platform_info.dart';
import '../../plugins/embeds.dart';
import '../../plugins/registry.dart';
import '../../site.dart';
import '../../work/work_link.dart';
import '../work/work_embed.dart';
import '../work/work_source.dart';
import '../work/work_watch.dart';

/// A blend's invite has a card of its own.
final _blendLink = RegExp('$linkHostPattern/join/#b\\.');

final _linkPrefix = RegExp(r'://|www\.|github\.com/', caseSensitive: false);

/// What of the work apps [text] links to (lib/work/work_link.dart), drawn together in the person's own look
/// (lib/ui/work), and a card for each of the first two other links. [work] is where a link to one is asked about, where
/// not of the person's own accounts: a circle's Notion.
List<Widget> linkCardsUnder(
  BuildContext context,
  String text, {
  bool Function(String url)? skip,
  PluginRegistry? registry,
  bool padded = true,
  WorkSource? Function(WorkLink link)? work,
  VoidCallback? onMenu,
}) {
  if (text.isEmpty || !text.contains('.') || !text.contains(_linkPrefix)) return const [];
  final r = registry ?? PluginRegistry.instance;
  final app = AppState.maybeOf(context);
  if (app == null) return const [];
  final store = AppStore(app);
  final embeds = r.plugins.whereType<EmbedsPlugin>().firstOrNull;
  final others = embeds != null && r.isOn(embeds, store) ? r.prefsOf(embeds, store).flag('others') : null;
  final gitHub = WorkHere.gitHub(app, registry: r);

  Widget? plain(String url) => others == null || !others && EmbedService.of(url) == null ? null : EmbedCard(key: ValueKey('embed-$url'), url: url, others: others);

  final seen = <String>{};
  final cards = <Widget>[];
  final entries = <WorkEntry>[];
  int? place;
  for (final url in linksForCards(text)) {
    if ((skip?.call(url) ?? false) || _blendLink.hasMatch(url)) continue;
    final link = WorkLink.parse(url), from = link == null ? null : work?.call(link);
    if (link != null && (from != null || (link.service == WorkService.github ? gitHub : !PlatformInfo.isWeb))) {
      if (entries.length == 12 || !seen.add(link.key)) continue;
      place ??= cards.length;
      entries.add(WorkEntry(link, from: from, onMenu: onMenu));
      continue;
    }
    if (cards.length == 2 || !seen.add(url)) continue;
    final card = plain(url);
    if (card != null) cards.add(card);
  }
  if (entries.isNotEmpty) {
    // One of them is told by its own card's key; the whole by its place under the words.
    cards.insert(place!, WorkEmbeds(key: const ValueKey('work-links'), entries: entries, offer: others != null, plain: (link) => plain(link.url)));
  }
  if (!padded) return cards;
  final gap = context.tokens.space(1);
  return [for (final card in cards) Padding(padding: EdgeInsets.only(top: gap), child: card)];
}
