// Slash commands for roles in a circle's composer, such as /promote, with the list that completes them as you type.
// Used by lib/ui/calls/hangout_screen.dart. Every change still opens the review in lib/ui/circles/access_menu.dart.
import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../kit/settings_type.dart';
import '../common/common.dart';
import 'new_circle.dart';
import '../motion/motion.dart';

const _verbs = {
  'promote': 'Replace the highest role with a higher one',
  'demote': 'Move to a lower role',
  'add': 'Add a role and keep existing roles',
  'remove': 'Remove one role',
  'grant': 'Grant a permission in one space',
  'revoke': 'Remove a direct grant',
  'check': 'Explain a space permission',
};

typedef CommandItem = ({String label, String detail, VoidCallback choose});

/// Resolve whole arguments only. A partial match completes text, never
/// executes a command. A display name shared by two people needs a suffix.
List<CommandItem> accessCommands(
  BuildContext context,
  Circles circles,
  Circle? c,
  String input,
  ValueChanged<String> fill,
  VoidCallback clear,
) {
  if (c == null || !circles.can(c, CirclePerm.roles)) return [];
  final people = identical(circles, Circles.instance)
      ? circlePeople(c)
      : [for (final e in circles.seenIn(c).entries) CirclePerson(id: e.key, name: e.value)];
  final options = core.circleCompletions(
    record: c.manifest.said, me: circles.signer?.id ?? '', input: input,
    people: [for (final p in people) (id: p.id, name: p.name, guest: p.guest, quick: circles.canQuickEdit(c, p.id))],
  );
  final choices = <CommandItem>[];
  for (final option in options) {
    final verb = option.verb;
    CirclePerson person() => people[option.person!];
    CircleRole role() => commandRole(c, option.role!);
    CircleSpace space() => c.spaces[option.space!];
    CirclePerm permission() => CirclePerm.values[option.right!.index];
    void suggest(String detail) => choices.add((label: option.token, detail: detail, choose: () => fill(option.fill)));
    switch (option.kind) {
      case core.CircleSuggestion.verb:
        suggest(_verbs[verb]!);
      case core.CircleSuggestion.person:
        suggest(memberLabel(person()));
      case core.CircleSuggestion.role:
        suggest('${role().name} · ${role().perms.length} permissions');
      case core.CircleSuggestion.right:
        suggest(permission().label);
      case core.CircleSuggestion.space:
        suggest(space().name);
      case core.CircleSuggestion.review:
        final target = person();
        if (option.step case final action?) {
          choices.add((
            label: 'Review /$verb', detail: '${memberLabel(target)} → ${role().name}',
            choose: () => reviewRoles(context, circles, c, [target], action, role(), done: clear),
          ));
        } else {
          choices.add((
            label: verb == 'check' ? 'Check access' : 'Review /$verb',
            detail: '${memberLabel(target)} · ${permission().node} · #${space().name}',
            choose: () {
              reviewNode(context, circles, c, target, space(), permission(), verb, done: clear);
              if (verb == 'check') clear();
            },
          ));
        }
    }
  }
  return choices;
}

class AccessSuggestions extends StatelessWidget {
  const AccessSuggestions({super.key, required this.items, required this.index, required this.close, required this.controller});
  final List<CommandItem> items;
  final int index;
  final VoidCallback close;
  final ScrollController controller;
  static const extent = 46.0;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final quiet = pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'));
    final label = pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'));
    return LayoutBuilder(
      builder: (context, box) {
        final height = math.min(
          5 * extent,
          math.max(extent, (MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom) * .29),
        );
        return Container(
          key: const ValueKey('circle-commands'),
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: t.color('app-paper-2'),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: t.color('app-rule')),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const SizedBox(width: 8),
                  AppIcon(Lucide.shieldCheck, size: 16),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text('Circle commands · Only you can see this', style: quiet, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  IconTap(icon: Lucide.x, label: 'Close commands', box: 32, size: 16, onPressed: close),
                ],
              ),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text('No matching action available. Use // to send a literal slash.', style: quiet),
                )
              else
                SizedBox(
                  height: math.min(height, extent * items.length),
                  child: TravelScope(ms: Pace.small, child: ListView.builder(
                    controller: controller,
                    itemCount: items.length,
                    itemExtent: extent,
                    itemBuilder: (context, i) {
                      final item = items[i];
                      return GlacierPressable(
                        semanticLabel: '${item.label}, ${item.detail}',
                        onPressed: item.choose,
                        builder: (_, s) => TravelMark(on: i == index, color: t.color('app-accent').withValues(alpha: .13), radius: 8, child: Container(
                          alignment: AlignmentDirectional.centerStart,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            color: i != index && (s.focused) ? t.color('app-accent').withValues(alpha: .13) : null,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(item.label, style: label, maxLines: 1, overflow: TextOverflow.ellipsis),
                              Text(item.detail, style: quiet, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        )),
                      );
                    },
                  )),
                ),
            ],
          ),
        );
      },
    );
  }
}
