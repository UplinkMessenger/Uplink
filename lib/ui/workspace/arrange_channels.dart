/// Arranging a workspace's channels by hand, for a finger as much as a mouse (the list itself takes a mouse's drag:
/// workspace_screen.dart): every group's heading and its channels in one column, each dragged by its handle. A heading
/// moved moves its group with its channels; a channel moved goes into the group whose heading is above it. Kept in
/// Uplink alone (lib/inbox/workspace_layout.dart): Discord's server and Slack's sidebar are not changed.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' show ChannelGroup, PlacedChannel;

import '../../analytics/analytics.dart' show UsagePage;
import '../../art/app_icon.dart';
import '../../inbox/workspace_layout.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../circles/new_circle.dart' show askCircleWords;
import '../common/common.dart';
import '../dialup/bevel.dart';

class ArrangeChannelsScreen extends StatelessWidget implements UsagePage {
  const ArrangeChannelsScreen({
    super.key,
    required this.workspace,
    required this.network,
    required this.layouts,
    required this.items,
    required this.names,
    required this.icons,
    required this.nameOf,
  });

  /// The workspace's key ("discord:100") and its network's id.
  final String workspace;
  final String network;
  final WorkspaceLayouts layouts;

  /// The channels as the service places them, arranged again each time the layout changes.
  final List<PlacedChannel> items;
  final Map<String, String> names;
  final Map<String, LucideIcon> icons;
  final String Function(ChannelGroup g) nameOf;

  @override
  String get usagePage => 'workspace/$network/arrange';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    return ListenableBuilder(
      listenable: layouts,
      builder: (context, _) {
        final layout = layouts.layoutOf(workspace);
        final drawn = layout.arrange(items);
        // Every group has its heading here, none ('') too, so a channel can be put back in it.
        final shown = core.workspaceMoves(drawn, null).ungrouped ? [noChannelGroup, ...drawn] : drawn;
        final rows = <({ChannelGroup group, String? item})>[
          for (final g in shown) ...[(group: g, item: null), for (final i in g.channels) (group: g, item: i)],
        ];
        return GhostPage(
          title: 'Arrange channels'.t,
          actions: [
            IconTap(key: const ValueKey('arrange-new-section'), icon: Lucide.plus, label: 'New section'.t, size: 20, onPressed: () => askCircleWords(context, title: 'New section'.t, hint: 'Its name'.t, then: (name) {
                  if (name.trim().isEmpty) return;
                  layout.addGroup(layout.arrange(items), name.trim());
                  layouts.save(workspace);
                })),
            if (!layout.isEmpty)
              IconTap(key: const ValueKey('arrange-reset'), icon: Lucide.rotateCcw, label: network == 'discord' ? 'Use Discord\'s order'.t : 'Use Slack\'s order'.t, size: 20, onPressed: () {
                layout.reset();
                layouts.save(workspace);
              }),
          ],
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(2)),
              child: Text(
                (network == 'discord'
                        ? 'Drag a channel or a category by its handle to move it. This changes the order in Uplink only, not the server\'s.'
                        : 'Drag a channel or a section by its handle to move it. Sections are Uplink\'s own; Slack\'s sidebar isn\'t changed.')
                    .t,
                style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'), height: 1.4),
              ),
            ),
            Expanded(
              child: ReorderableList(
                padding: EdgeInsets.only(bottom: t.space(8) + MediaQuery.paddingOf(context).bottom),
                itemCount: rows.length,
                proxyDecorator: (child, _, _) => ColoredBox(color: bevel ? DialupColors.of(t).chrome : t.color('app-paper-3'), child: child),
                onReorderItem: (from, to) {
                  if (from == to) return;
                  layout.reorderRows(shown, from, to);
                  layouts.save(workspace);
                },
                itemBuilder: (context, i) {
                  final r = rows[i];
                  final item = r.item;
                  final heading = item == null;
                  final name = heading ? nameOf(r.group) : (names[item] ?? item);
                  return Container(
                    key: ValueKey(heading ? 'arrange-group-${r.group.id}' : 'arrange-channel-$item'),
                    padding: EdgeInsetsDirectional.fromSTEB(heading ? t.space(4) : t.space(8), heading ? t.space(3) : t.space(1), t.space(2), t.space(1)),
                    child: Row(children: [
                      if (!heading) ...[AppIcon(icons[item] ?? Lucide.hash, size: 16, color: t.color('app-ink-3')), SizedBox(width: t.space(2))],
                      Expanded(
                        child: Text(heading ? name.toUpperCase() : name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: heading ? pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-ink-3'), tracking: 0.6) : pageText(t, t.fontSize('md'), weight: 'medium')),
                      ),
                      ReorderableDragStartListener(
                        index: i,
                        child: Semantics(
                          label: 'Move {name}'.tf({'name': name}),
                          child: Padding(padding: EdgeInsets.all(t.space(2)), child: AppIcon(Lucide.gripVertical, size: 20, color: t.color('app-ink-3'))),
                        ),
                      ),
                    ]),
                  );
                },
              ),
            ),
          ]),
        );
      },
    );
  }
}
