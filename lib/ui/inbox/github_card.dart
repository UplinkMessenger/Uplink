// The preview under a GitHub link in a chat. lib/ui/chat/link_cards.dart draws it and lib/github/github.dart reads it.
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../appearance/backgrounds.dart' show lookCorner;
import '../../github/github.dart';
import '../../github/link.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../me/me.dart' show networkOf;
import '../../sms.dart';
import '../common/boned.dart';
import '../common/common.dart' show IconTap;
import '../people/me.dart' show NetworkMark;

class GitHubCard extends StatefulWidget {
  const GitHubCard({super.key, required this.github, required this.link});
  final GitHub github;
  final GitHubLink link;

  @override
  State<GitHubCard> createState() => _GitHubCardState();
}

class _GitHubCardState extends State<GitHubCard> {
  @override
  Widget build(BuildContext context) {
    final github = widget.github, link = widget.link;
    Widget loading() =>
        Boned(label: 'Loading GitHub preview', child: _body(GitHubPreview(link.repo, boneWords(48), [boneWords(20)], 'Public')));
    if (Boned.within(context)) return loading();
    return ListenableBuilder(
      listenable: github,
      builder: (context, _) {
        if (!github.active) return const SizedBox.shrink();
        final preview = github.preview(link);
        return FutureBuilder<GitHubPreview>(
          // Never retain a previous account's private snapshot while loading.
          key: ValueKey((github, github.version, link.path)),
          // Seen before, it has its words in the first frame, so nothing in the chat moves as its row comes back.
          initialData: github.shown(link),
          future: preview,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              final error = snapshot.error;
              return _body(null, problem: error is GitHubProblem ? error.message : GitHubProblem.offline.message);
            }
            return snapshot.hasData ? _body(snapshot.requireData) : loading();
          },
        );
      },
    );
  }

  Widget _body(GitHubPreview? card, {String? problem}) {
    final t = context.tokens;
    final link = widget.link;
    final ink = t.color('app-ink'), muted = t.color('app-ink-2');
    final small = pageText(t, t.fontSize('xs'), color: muted, height: 1.4);
    final heading = pageText(t, t.fontSize('sm'), color: ink, weight: 'semibold', height: 1.35);
    final state = card?.state ?? '';
    final statusColor = switch (state) {
      'Open' => t.hueSwatch('green'),
      'Merged' => t.hueSwatch('purple'),
      'Closed' => t.hueSwatch('red'),
      _ => muted,
    };
    return GlacierPressable(
      semanticLabel: 'Open ${link.repo} on GitHub',
      onPressed: () => Sms.instance.openLink(link.url),
      builder: (context, pressed) => Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: EdgeInsets.all(t.space(3)),
        decoration: BoxDecoration(
          color: t.color(pressed.pressed ? 'app-paper-3' : 'app-paper-2'),
          borderRadius: BorderRadius.circular(lookCorner(t, '0.85rem')),
          border: Border.all(color: t.color('app-rule')),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                NetworkMark(networkOf('github'), size: 18),
                SizedBox(width: t.space(2)),
                Expanded(
                  child: Text(
                    link.repo,
                    style: link.kind == GitHubKind.repository ? heading : small,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                SizedBox(width: t.space(2)),
                if (problem != null)
                  IconTap(
                    icon: Lucide.refreshCw,
                    label: 'Retry GitHub preview',
                    size: 16,
                    box: 32,
                    onPressed: () => setState(() => widget.github.forget(link)),
                  )
                else
                  AppIcon(Lucide.externalLink, size: 14, color: muted, wash: false),
              ],
            ),
            if (card != null && link.kind != GitHubKind.repository)
              Padding(
                padding: EdgeInsets.only(top: t.space(2)),
                child: Text(card.title, style: heading, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            if (problem != null || (card?.summary.isNotEmpty ?? false))
              Padding(
                padding: EdgeInsets.only(top: t.space(2)),
                child: Text(problem ?? card!.summary, style: small, maxLines: 3, overflow: TextOverflow.ellipsis),
              ),
            if (card != null) ...[
              SizedBox(height: t.space(3)),
              Wrap(
                spacing: t.space(3),
                runSpacing: t.space(1),
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (state.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(Lucide.circleDot, size: 13, color: statusColor, wash: false),
                        SizedBox(width: t.space(1)),
                        Flexible(child: Text(state, style: small)),
                      ],
                    ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(card.visibility == 'Public' ? Lucide.globe : Lucide.lock, size: 13, color: muted, wash: false),
                      SizedBox(width: t.space(1)),
                      Flexible(child: Text(card.visibility, style: small)),
                    ],
                  ),
                  for (final fact in card.facts) Text(fact, style: small, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
