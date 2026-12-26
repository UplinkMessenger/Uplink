// Slash commands for roles in a circle's composer, such as /promote, with the list that completes them as you type.
// Used by lib/ui/calls/hangout_screen.dart. Every change still opens the review in lib/ui/circles/access_menu.dart.
import 'dart:math' as math;
import 'package:flutter/widgets.dart';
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
  final words = input.toLowerCase().split(RegExp(r'\s+'));
  final choices = <CommandItem>[];
  String slug(String name) => name.trim().toLowerCase().replaceAll(RegExp(r'[\s~]+'), '-');
  T? resolve<T extends Object>(
    int at,
    List<T> list,
    String Function(T) token,
    String Function(T) detail, {
    String Function(T)? suffix,
    Iterable<T>? domain,
  }) {
    final q = at < words.length ? words[at] : '';
    final counts = <String, int>{};
    for (final item in domain ?? list) {
      final k = token(item);
      counts[k] = (counts[k] ?? 0) + 1;
    }
    final tokens = <String, T>{};
    for (final item in list) {
      final k = token(item);
      final unique = counts[k] == 1 ? k : '$k~${suffix?.call(item) ?? ((domain ?? list).toList().indexOf(item) + 1)}';
      tokens[unique] = item;
    }
    final exact = tokens[q];
    if (exact != null && (at != 0 || words.length > 1)) return exact;
    if (words.length > at + 1 && words.skip(at + 1).any((w) => w.isNotEmpty)) return null;
    for (final e in tokens.entries) {
      if (!e.key.contains(q)) continue;
      final next = [...words.take(at), e.key, ''].join(' ');
      choices.add((label: e.key, detail: detail(e.value), choose: () => fill(next)));
    }
    return null;
  }

  final verb = resolve(0, _verbs.keys.toList(), (v) => '/$v', (v) => _verbs[v]!);
  if (verb == null) return choices;
  final action = RoleAction.values.where((a) => a.name == verb).firstOrNull;
  final people = identical(circles, Circles.instance)
      ? circlePeople(c)
      : [for (final e in circles.seenIn(c).entries) CirclePerson(id: e.key, name: e.value)];
  final target = resolve(
    1,
    people.where((p) => !p.guest && (verb == 'check' || circles.canQuickEdit(c, p.id))).toList(),
    (p) => '@${slug(p.name)}',
    memberLabel,
    suffix: (p) => p.id,
    domain: people,
  );
  if (target == null) return choices;
  void ready(String detail, VoidCallback choose) {
    if (words.skip(action == null ? 4 : 3).any((w) => w.isNotEmpty)) return;
    choices.add((label: verb == 'check' ? 'Check access' : 'Review /$verb', detail: detail, choose: choose));
  }

  if (action != null) {
    final steps = circles.roleSteps(c, [target.id]);
    final roles = destinations(c, action).where((r) => steps.containsKey((action, r.id))).toList();
    final role = resolve(
      2,
      roles,
      (r) => slug(r.name),
      (r) => '${r.name} · ${r.perms.length} permissions',
      suffix: (r) => r.id,
      domain: destinations(c, action),
    );
    if (role != null) {
      ready('${memberLabel(target)} → ${role.name}', () => reviewRoles(context, circles, c, [target], action, role, done: clear));
    }
  } else {
    final may = verb == 'check' ? null : circles.spaceSteps(c, target.id);
    bool eligible(CircleSpace s, CirclePerm n) =>
        !s.isBlend &&
        CirclePerm.inSpace(s.kind).contains(n) &&
        (may == null || ((verb == 'grant' ? may[s.seed]?.give : may[s.seed]?.take)?.contains(n) ?? false));
    final node = resolve(
      2,
      [
        for (final n in CirclePerm.values)
          if (!n.signs && c.spaces.any((s) => eligible(s, n))) n,
      ],
      (n) => n.node,
      (n) => n.label,
    );
    if (node == null) return choices;
    final space = resolve(3, c.spaces.where((s) => eligible(s, node)).toList(), (s) => '#${slug(s.name)}', (s) => s.name, domain: c.spaces);
    if (space != null) {
      ready('${memberLabel(target)} · ${node.node} · #${space.name}', () {
        reviewNode(context, circles, c, target, space, node, verb, done: clear);
        if (verb == 'check') clear();
      });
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
