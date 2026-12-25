import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../motion/motion.dart';
import '../../app_lock/app_lock.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../desktop/notices.dart';
import '../../app/island_notice.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../calls/call_sign.dart';
import '../common/common.dart';
import '../people/profile_card.dart' show ProfileFace;
import '../shell/shell.dart' show AppShell;

/// When the sidebar has no visible island, a message still needs a place
/// to appear. Network chats and mentions also use this banner.
class MessageBanner extends StatefulWidget {
  const MessageBanner({super.key, required this.hasIsland});
  final bool hasIsland;

  @override
  State<MessageBanner> createState() => _MessageBannerState();
}

class _MessageBannerState extends State<MessageBanner> {
  Timer? _end;
  IslandNotice? _notice;

  @override
  void initState() {
    super.initState();
    IslandNotices.latest.addListener(_changed);
  }

  @override
  void dispose() {
    IslandNotices.latest.removeListener(_changed);
    _end?.cancel();
    super.dispose();
  }

  void _changed() {
    final next = IslandNotices.latest.value;
    _end?.cancel();
    if (next != null) {
      _end = Timer(IslandNotices.duration, () => IslandNotices.clear(next.key));
    }
    setState(() => _notice = next);
  }

  @override
  Widget build(BuildContext context) {
    // Locked, what was said is gone in that frame, not on its way out.
    return ListenableBuilder(
      listenable: AppLock.instance,
      builder: (context, _) => AppLock.instance.locked
          ? const SizedBox.shrink()
          : Unfold(
              room: false,
              from: Alignment(Directionality.of(context) == TextDirection.rtl ? -1 : 1, -1),
              rise: 14,
              scale: .97,
              onInsert: true,
              child: _banner(context),
            ),
    );
  }

  Widget? _banner(BuildContext context) {
    final notice = _notice;
    if (notice == null) return null;
    final app = AppState.of(context);
    if (!app.flag('notif_island') || (notice.thread != null && (widget.hasIsland || AppShell.threadOf(context) == notice.thread))) {
      return null;
    }
    final t = context.tokens;
    return SafeArea(
      bottom: false,
      minimum: EdgeInsets.all(t.space(3)),
      child: Align(
        alignment: AlignmentDirectional.topEnd,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 388),
          child: Builder(
            builder: (context) {
              final words = app.flag('notif_preview') ? notice.said : DeskNotices.hidden;
              return DecoratedBox(
                  key: const ValueKey('message-banner'),
                  decoration: BoxDecoration(
                    color: t.color('app-paper-2'),
                    border: Border.all(color: t.color('app-rule')),
                    borderRadius: BorderRadius.circular(t.radius('lg')),
                    boxShadow: const [BoxShadow(color: Color(0x20000000), blurRadius: 18, offset: Offset(0, 5))],
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: GlacierPressable(
                            key: const ValueKey('message-banner-open'),
                            onPressed: () {
                              IslandNotices.clear(notice.key);
                              DeskNotices.instance?.pressed(notice.key);
                            },
                            builder: (context, state) => GlacierFocusRing(
                              visible: state.focused,
                              child: Opacity(
                                opacity: state.pressed ? .7 : 1,
                                child: Padding(
                                  padding: EdgeInsets.all(t.space(3)),
                                  child: Row(
                                    children: [
                                      _face(context, notice),
                                      SizedBox(width: t.space(3)),
                                      Expanded(
                                        child: NoticeWords(title: notice.who, body: words, count: notice.unread),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconTap(
                        key: const ValueKey('message-banner-dismiss'),
                        icon: Lucide.x,
                        label: 'Dismiss',
                        size: 16,
                        onPressed: () => IslandNotices.clear(notice.key),
                      ),
                    ],
                  ),
                );
            },
          ),
        ),
      ),
    );
  }

  Widget _face(BuildContext context, IslandNotice notice) {
    const size = 38.0;
    if (CallSign.on && (notice.people?.isNotEmpty ?? false)) {
      return SignMark(name: notice.who, size: 54, wait: 260, child: Avatar(people: notice.people!, size: size, presence: false));
    }
    if (notice.people?.isNotEmpty ?? false) return Avatar(people: notice.people!, size: size, presence: false);
    final fallback = ProfileFace(name: notice.who, size: size, ground: context.tokens.color('app-paper-3'));
    final picture = notice.picture;
    if (picture == null || picture.isEmpty) return fallback;
    return ClipOval(
      child: Image.memory(
        picture,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

/// Keep the sender and the newest message legible independently, even in
/// a narrow sidebar or when a group has a long name.
class NoticeWords extends StatelessWidget {
  const NoticeWords({super.key, required this.title, required this.body, this.count = 1, this.compact = false});
  final String title;
  final String body;
  final int count;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final size = t.fontSize('sm');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, size, height: 1.25, weight: 'semibold'),
              ),
            ),
            if (count > 1) ...[
              SizedBox(width: t.space(2)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(color: t.color('app-accent'), borderRadius: BorderRadius.circular(12)),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: pageText(t, 11, weight: 'bold', color: t.color('app-on-accent')),
                ),
              ),
            ] else if (!compact) ...[
              SizedBox(width: t.space(2)),
              Text('now'.t, style: pageText(t, 12, color: t.color('app-ink-3'))),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Text(
          body,
          key: compact ? const ValueKey('island-said-words') : null,
          maxLines: compact ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: pageText(t, size, height: 1.25, color: t.color('app-ink-2')),
        ),
      ],
    );
  }
}
