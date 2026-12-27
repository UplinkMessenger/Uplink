/// Link previews for texts, spaces and connected chats. Pick a single
/// renderer per link before making requests, including for private repos.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../platform_info.dart';
import '../../plugins/embeds.dart';
import '../../plugins/registry.dart';
import '../../work/work_link.dart';
import '../work/work_embed.dart';
import '../work/work_source.dart';
import '../work/work_watch.dart';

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
  if (!core.workMayLink(text)) return const [];
  final r = registry ?? PluginRegistry.instance;
  final app = AppState.maybeOf(context);
  if (app == null) return const [];
  final store = AppStore(app);
  final embeds = r.plugins.whereType<EmbedsPlugin>().firstOrNull;
  final others = embeds != null && r.isOn(embeds, store) ? r.prefsOf(embeds, store).flag('others') : null;
  final gitHub = WorkHere.gitHub(app, registry: r);

  Widget? plain(String url) => others == null || !others && EmbedService.of(url) == null ? null : EmbedCard(key: ValueKey('embed-$url'), url: url, others: others);

  final rows = <core.WorkCardCandidate>[];
  final items = <int, WorkEntry>{};
  for (final url in linksForCards(text)) {
    if (skip?.call(url) ?? false) continue;
    final link = WorkLink.parse(url), from = link == null ? null : work?.call(link);
    if (link != null) items[rows.length] = WorkEntry(link, from: from, onMenu: onMenu);
    rows.add((url: url, key: link?.key ?? '', service: link?.service.name ?? '', supplied: from != null,
        embed: others == false && EmbedService.of(url) != null));
  }
  final order = core.workCardOrder(links: rows, web: PlatformInfo.isWeb, github: gitHub, others: others);
  final cards = [for (final i in order.plain) plain(rows[i].url)!];
  if (order.work.isNotEmpty) {
    cards.insert(order.place, WorkEmbeds(key: const ValueKey('work-links'),
        entries: [for (final i in order.work) items[i]!], offer: others != null, plain: (link) => plain(link.url)));
  }
  if (!padded) return cards;
  final gap = context.tokens.space(1);
  return [for (final card in cards) Padding(padding: EdgeInsets.only(top: gap), child: card)];
}
