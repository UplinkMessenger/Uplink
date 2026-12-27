import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../inbox/inbox.dart';
import '../../app_state.dart';
import '../../plugins/embeds.dart';
import '../../plugins/registry.dart';
import '../../claude/claude_network.dart';
import '../../kit/picture_decode.dart' show fittedPicture, wholeDecodeHeight;
import '../../kit/settings_type.dart';
import '../../sms.dart';
import '../../work/work_from_card.dart';
import '../common/boned.dart';
import '../common/common.dart' show ButtonFeedback, MenuTarget, linkMenu, messageWhen;
import '../chat/skeleton.dart' show SkeletonPicture;
import '../chat/thread.dart' show LinkedText;
import '../work/work_embed.dart';
import '../work/work_prefs.dart';
import '../work/work_watch.dart' show WorkEntry;

/// An app's cards under its message ([InboxMessage.cards]). One about a page, an issue or a build is drawn as that is, in
/// the person's own look (lib/ui/work), unless they switched that off; any other as Slack draws an attachment: a dot of
/// the colour the app gave it, who, a title, the words, fields two to a row, a footer with its time, and buttons that
/// open their address. Nothing on one answers back to the app; that is Slack's own to do.
List<Widget> inboxCards(BuildContext context, InboxMessage m, {VoidCallback? onMenu}) {
  if (m.cards.isEmpty) return const [];
  final redraw = AppState.maybeOf(context)?.flag(WorkPrefs.posts) ?? false;
  final alone = m.shownText.isEmpty && m.media.isEmpty;
  // Assistant task cards have their own controls, whatever they link to.
  final items = [
    for (final c in m.cards)
      !redraw || c is AssistantTaskCard ? null : workFromCard(c, said: m.shownText, at: m.date),
  ];
  final order = core.workInboxOrder([for (final item in items) item?.link.key]);
  final out = <Widget>[
    for (final i in order.plain) InboxCardView(key: ValueKey('card-${m.id}-$i'), card: m.cards[i]),
  ];
  if (order.work.isNotEmpty) {
    final work = [for (final i in order.work) WorkEntry(items[i]!.link, copy: items[i], onMenu: onMenu)];
    out.insert(order.place, WorkEmbeds(key: ValueKey('work-${m.id}'), entries: work));
  }
  final gap = context.tokens.space(1);
  return [for (final (i, card) in out.indexed) Padding(padding: EdgeInsets.only(top: i == 0 && alone ? 0 : gap), child: card)];
}

class InboxCardView extends StatelessWidget {
  const InboxCardView({super.key, required this.card, this.maxWidth = 440});
  final InboxCard card;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = card;
    final ink = t.color('app-ink');
    final ink3 = t.color('app-ink-3');
    final small = pageText(t, t.fontSize('sm'), color: ink, height: 1.35);
    final label = pageText(t, t.fontSize('xs'), weight: 'semibold', color: ink3, height: 1.3);
    final radius = BorderRadius.circular(t.lenOf('0.625rem'));
    final gap = SizedBox(height: t.space(1));

    Widget field(InboxCardField f) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (f.title.isNotEmpty) Text(f.title, style: label),
          if (f.value.isNotEmpty) LinkedText(f.value, ink: ink, style: small),
        ]);

    // Short fields two to a row, as Slack lays them; a long one across the card.
    final rows = <Widget>[];
    for (var i = 0; i < c.fields.length; i++) {
      final f = c.fields[i];
      final next = i + 1 < c.fields.length ? c.fields[i + 1] : null;
      if (f.short && next != null && next.short) {
        rows.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: field(f)),
          SizedBox(width: t.space(3)),
          Expanded(child: field(next)),
        ]));
        i++;
      } else {
        rows.add(field(f));
      }
    }

    final footer = [if (c.footer.isNotEmpty) c.footer, if (c.date != null) messageWhen(c.date!)].join('  ·  ');
    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (c.author.isNotEmpty) ...[Text(c.author, style: label), gap],
      if (c.title.isNotEmpty) ...[
        c.link == null
            ? Text(c.title, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink, height: 1.3))
            : MenuTarget(
                open: () => linkMenu(context, c.link!),
                child: GlacierPressable(
                  onPressed: () => Sms.instance.openLink(c.link!),
                  // Underlined as a link in a message's words is (LinkedText).
                  builder: (context, state) => Text(c.title,
                      style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink, height: 1.3)
                          .copyWith(decoration: TextDecoration.underline, decorationColor: ink.withValues(alpha: 0.5))),
                ),
              ),
        if (c.text.isNotEmpty || rows.isNotEmpty) gap,
      ],
      if (c.text.isNotEmpty) LinkedText(c.text, ink: ink, style: small),
      for (final (i, r) in rows.indexed) Padding(padding: EdgeInsets.only(top: i == 0 && c.text.isEmpty ? 0 : t.space(2)), child: r),
      for (final image in c.images)
        Padding(
          padding: EdgeInsets.only(top: c.title.isEmpty && c.text.isEmpty && rows.isEmpty ? 0 : t.space(2)),
          child: _CardImage(url: image.url, alt: image.alt, link: c.link, source: c.source),
        ),
      if (c.buttons.isNotEmpty)
        Padding(
          padding: EdgeInsets.only(top: t.space(2)),
          child: Wrap(spacing: t.space(1), runSpacing: t.space(1), children: [
            for (final b in c.buttons)
              Semantics(
                button: true,
                link: true,
                label: b.text,
                child: GlacierPressable(
                  // The Claude chat's own buttons (Stop) are the app's to do, not a page to open.
                  onPressed: () {
                    if (c is AssistantTaskCard) {
                      c.network.act(b.url);
                    } else if (!ClaudeNetwork.owns(b.url)) {
                      Sms.instance.openLink(b.url);
                    }
                  },
                  builder: (context, state) => Container(
                    padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1)),
                    decoration: BoxDecoration(
                      color: state.pressed ? t.color('app-paper-3') : t.color('app-paper'),
                      border: Border.all(color: t.color('app-rule')),
                      borderRadius: BorderRadius.circular(t.lenOf('0.5rem')),
                    ),
                    child: Text(b.text, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink)),
                  ),
                ),
              ),
          ]),
        ),
      if (footer.isNotEmpty) Padding(padding: EdgeInsets.only(top: t.space(2)), child: Text(footer, style: pageText(t, t.fontSize('xs'), color: ink3, height: 1.3))),
    ]);

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        // An attachment's line above it, outside its edge, as Slack has it.
        if (c.pretext.isNotEmpty) Padding(padding: EdgeInsets.only(bottom: t.space(1)), child: LinkedText(c.pretext, ink: ink, style: small)),
        Container(
          decoration: BoxDecoration(color: t.color('app-paper-2'), border: Border.all(color: t.color('app-rule')), borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), t.space(2) + 2),
          child: c.color == null
              ? body
              : Row(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  // Level with the middle of the first line.
                  Padding(
                    padding: EdgeInsetsDirectional.only(top: t.fontSize(c.author.isEmpty ? 'sm' : 'xs') * .65 - 4, end: t.space(2)),
                    child: Container(key: const ValueKey('card-colour'), width: 8, height: 8, decoration: BoxDecoration(color: Color(c.color!), shape: BoxShape.circle)),
                  ),
                  Flexible(child: body),
                ]),
        ),
      ]),
    );
  }
}

/// Use the same relay and preferences as link previews. Never send an
/// authenticated Slack file URL to the relay or load a remote iframe.
class _CardImage extends StatelessWidget {
  const _CardImage({required this.url, required this.alt, this.link, this.source});
  final String url, alt;
  final String? link, source;

  String? _preview(BuildContext context) {
    final host = Uri.parse(url).host.toLowerCase();
    if (host == 'files.slack.com' || host.endsWith('.files.slack.com')) return null;
    final registry = PluginRegistry.instance;
    final plugin = registry.plugins.whereType<EmbedsPlugin>().firstOrNull;
    final app = AppState.maybeOf(context);
    if (plugin == null || app == null) return null;
    final store = AppStore(app);
    if (!registry.isOn(plugin, store)) return null;
    if (!registry.prefsOf(plugin, store).flag('others') && EmbedService.of(source ?? link ?? url) == null) return null;
    return Embeds.pictureAt(url);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (Boned.within(context)) return const BoneWhole(child: SizedBox(width: 240, height: 160));
    final preview = _preview(context);
    final label = alt.isEmpty ? 'Open image' : alt;
    Widget fallback() => Text(label, maxLines: 2, overflow: TextOverflow.ellipsis,
      style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')).copyWith(decoration: TextDecoration.underline));
    return MenuTarget(
      open: () => linkMenu(context, link ?? url),
      child: GlacierPressable(
        onPressed: () => Sms.instance.openLink(link ?? url),
        semanticLabel: label,
        builder: (context, state) => Opacity(
          opacity: state.buttonOpacity(),
          child: preview == null ? fallback() : ClipRRect(
            borderRadius: BorderRadius.circular(t.radius('sm')),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: Image(image: fittedPicture(NetworkImage(preview), 880, wholeDecodeHeight(context, 260)), fit: BoxFit.contain, excludeFromSemantics: true,
                frameBuilder: SkeletonPicture.sized(240, 160),
                errorBuilder: (_, _, _) => fallback()),
            ),
          ),
        ),
      ),
    );
  }
}
