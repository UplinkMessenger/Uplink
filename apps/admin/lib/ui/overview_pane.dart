import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/kit/settings_type.dart' show pageText;
import 'package:ghost_messaging/ui/circles/circle_face.dart' show CircleFace, spaceKindIcon, spaceKindTitle;
import 'package:ghost_messaging/ui/circles/new_circle.dart' show circlePeople;
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel;
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/art/lucide.g.dart';

import '../admin_model.dart';
import '../sdk_spaces.dart';
import 'admin_home.dart';
import 'admin_kit.dart';

/// Everything looked after here at a glance: how many circles, spaces and people, who is here now and who is banned,
/// and a card for each circle and space that opens it.
class OverviewPane extends StatelessWidget {
  const OverviewPane({super.key, required this.circles, required this.spaces, required this.onChoose});
  final List<Circle> circles;
  final List<VoiceChannel> spaces;
  final ValueChanged<AdminPlace> onChoose;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final people = peopleOf(circles);
    final here = people.where((p) => p.here).length;
    final banned = circles.fold(0, (n, c) => n + c.manifest.removed.length);
    final spaceCount = circles.fold(0, (n, c) => n + c.spaces.length) + spaces.length + SdkSpaces.instance.all.length;
    return LayoutBuilder(builder: (context, box) {
      final side = box.maxWidth > 1080 + 2 * t.space(6) ? (box.maxWidth - 1080) / 2 : t.space(6);
      final columns = box.maxWidth > 1000 ? 3 : (box.maxWidth > 680 ? 2 : 1);
      final gap = t.space(3);
      final width = (box.maxWidth - 2 * side - gap * (columns - 1)) / columns;
      return ListView(
        key: const ValueKey('admin-overview'),
        padding: EdgeInsetsDirectional.fromSTEB(side, t.space(6), side, t.space(8)),
        children: [
          const AdminPlaceHead(icon: Lucide.layoutGrid, hue: AdminHues.overview, title: 'Overview', hint: 'The circles and spaces you look after, and who is in them.'),
          Wrap(spacing: gap, runSpacing: gap, children: [
            for (final s in [
              AdminStat(key: const ValueKey('admin-stat-circles'), icon: Lucide.circle, hue: AdminHues.circle, value: '${circles.length}', label: circles.length == 1 ? 'circle' : 'circles'),
              AdminStat(key: const ValueKey('admin-stat-spaces'), icon: Lucide.hash, hue: AdminHues.space, value: '$spaceCount', label: spaceCount == 1 ? 'space' : 'spaces'),
              AdminStat(key: const ValueKey('admin-stat-people'), icon: Lucide.users, hue: AdminHues.people, value: '${people.length}', label: '$here here now'),
              AdminStat(key: const ValueKey('admin-stat-banned'), icon: Lucide.ban, hue: AdminHues.danger, value: '$banned', label: 'banned'),
            ])
              SizedBox(width: columns == 1 ? width : (box.maxWidth - 2 * side - gap * 3) / 4 - 0.01, child: s),
          ]),
          SizedBox(height: t.space(6)),
          _heading(t, 'Circles', '${circles.length}'),
          if (circles.isEmpty)
            const AdminNote('You don\'t own or help run any circle yet. Make one in Uplink, or ask a circle\'s owner to make you an admin; it shows here as soon as it is.', icon: Lucide.circle)
          else
            Wrap(spacing: gap, runSpacing: gap, children: [for (final c in circles) SizedBox(width: width, child: _CircleCard(circle: c, onOpen: () => onChoose((kind: AdminKind.circle, id: c.seed))))]),
          SizedBox(height: t.space(6)),
          _heading(t, 'Spaces', '${spaces.length + SdkSpaces.instance.all.length}'),
          Wrap(spacing: gap, runSpacing: gap, children: [
            for (final s in spaces)
              SizedBox(
                width: width,
                child: AdminCard(
                  key: ValueKey('admin-space-card-${s.seed}'),
                  hue: AdminHues.space,
                  onPressed: () => onChoose((kind: AdminKind.space, id: s.seed)),
                  semanticLabel: s.name,
                  child: AdminCardHead(icon: spaceKindIcon(s.kind), hue: AdminHues.space, title: s.name, subtitle: '${spaceKindTitle(s.kind)} · yours'),
                ),
              ),
            for (final e in SdkSpaces.instance.all)
              SizedBox(
                width: width,
                child: AdminCard(
                  key: ValueKey('admin-sdk-card-${e.id}'),
                  hue: AdminHues.sdk,
                  onPressed: () => onChoose((kind: AdminKind.sdk, id: e.id)),
                  semanticLabel: e.space.name,
                  child: AdminCardHead(icon: Lucide.code, hue: AdminHues.sdk, title: e.space.name, subtitle: 'Made with the SDK${e.relay == null ? '' : ' · ${e.relay}'}'),
                ),
              ),
            SizedBox(
              width: width,
              child: AdminCard(
                key: const ValueKey('admin-add-sdk-card'),
                onPressed: () => onChoose((kind: AdminKind.addSdk, id: '')),
                semanticLabel: 'Add a space by its link',
                child: AdminCardHead(icon: Lucide.plus, hue: AdminHues.sdk, title: 'Add a space by its link', subtitle: 'One made on a website with the SDK'),
              ),
            ),
          ]),
        ],
      );
    });
  }

  Widget _heading(Tokens t, String words, String count) => Padding(
        padding: EdgeInsets.only(bottom: t.space(3)),
        child: Row(children: [
          Text(words, style: pageText(t, t.fontSize('lg'), weight: 'semibold')),
          SizedBox(width: t.space(2)),
          AdminChip(count),
        ]),
      );
}

class _CircleCard extends StatelessWidget {
  const _CircleCard({required this.circle, required this.onOpen});
  final Circle circle;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = circle;
    final circles = Circles.instance;
    final me = myId();
    final role = c.manifest.ownerId == me ? 'Owner' : (me != null && c.manifest.granted(me) ? 'Admin' : 'Moderator');
    final people = circlePeople(c).where((p) => !p.me).length;
    final online = circles.onlineIn(c);
    Widget fact(LucideIcon icon, String words, {Color? hue}) => Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(icon, size: 14, color: hue ?? t.color('app-ink-3')),
          SizedBox(width: t.space(1)),
          Directionality(textDirection: TextDirection.ltr, child: Text(words, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2')))),
        ]);
    return AdminCard(
      key: ValueKey('admin-circle-card-${c.seed}'),
      hue: AdminHues.circle,
      onPressed: onOpen,
      semanticLabel: c.name,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AdminCardHead(icon: Lucide.circle, hue: AdminHues.circle, lead: CircleFace.of(c, size: 40, ringed: false), title: c.name, subtitle: '${c.spaces.length} ${c.spaces.length == 1 ? 'space' : 'spaces'}', end: AdminChip(role, hue: AdminHues.circle)),
        Wrap(spacing: t.space(3), runSpacing: t.space(1), children: [
          fact(Lucide.users, '$people known'),
          fact(Lucide.circle, '$online here', hue: online > 0 ? AdminHues.online : null),
          fact(Lucide.ban, '${c.manifest.removed.length} banned', hue: c.manifest.removed.isEmpty ? null : AdminHues.danger),
          fact(Lucide.shieldCheck, '${c.manifest.roles.length} ${c.manifest.roles.length == 1 ? 'role' : 'roles'}'),
        ]),
      ]),
    );
  }
}
