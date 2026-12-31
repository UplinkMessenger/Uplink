import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../inbox/chat_links.dart';
import '../../inbox/link_suggestions.dart';
import '../../inbox/merged_chats.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../common/common.dart';
import '../inbox/inbox_ui.dart' show openInboxChat;
import '../shell/shell.dart' show AppShell;
import 'merged_chat_ui.dart' show openMember, viaMark;

/// Share one lookup between the header action and the inline banner. Neither
/// the composer nor the timeline subscribes to changes on other networks.
class LinkPrompts extends StatefulWidget {
  const LinkPrompts({super.key, required this.address, required this.child});
  final String? address;
  final Widget child;

  @override
  State<LinkPrompts> createState() => _LinkPromptsState();
}

class _LinkPromptsState extends State<LinkPrompts> {
  Listenable? _changes;
  LinkSuggestions? _offer;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(LinkPrompts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.address != widget.address) _watch();
  }

  void _watch() {
    _changes?.removeListener(_refresh);
    final id = widget.address;
    _offer = id == null ? null : LinkSuggestions.find(id);
    _changes = id == null ? null : LinkSuggestions.changes;
    _changes?.addListener(_refresh);
  }

  void _refresh() {
    final offer = LinkSuggestions.find(widget.address!);
    if (offer == null && _offer == null) return;
    setState(() => _offer = offer);
  }

  @override
  void dispose() {
    _changes?.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Scope(offer: _offer, child: widget.child);
}

class _Scope extends InheritedWidget {
  const _Scope({required this.offer, required super.child});
  final LinkSuggestions? offer;
  static LinkSuggestions? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Scope>()?.offer;

  @override
  bool updateShouldNotify(_Scope oldWidget) => offer != oldWidget.offer;
}

// A null result closes the menu. Only an explicit Dismiss returns an empty list.
void _apply(BuildContext context, LinkSuggestions offer, List<String> selected) {
  final address = offer.current.address;
  final links = ChatLinks.instance;
  if (_Scope.of(context)?.current.address != address || !offer.sameAccounts(LinkSuggestions.find(address))) {
    toast(context, 'These chats have changed. Check the accounts again.'.t);
    return;
  }
  if (selected.isEmpty) {
    final others = [for (final peer in offer.others) peer.address];
    links.dismissSuggestions(address, others);
    toast(context, 'Suggestion dismissed'.t, action: GlacierToastAction(label: 'Undo'.t, onPress: () {
      if (ChatLinks.instance == links) links.dismissSuggestions(address, others, dismissed: false);
    }));
    return;
  }
  final person = links.linkSelected(address, selected);
  if (person == null) {
    toast(context, 'Couldn\'t link these chats on this device'.t, tone: GlacierToastTone.danger);
    return;
  }
  final merged = MergedChats.instance;
  final chat = merged.chatById(person);
  final page = GlobalKey();
  toast(context, '{count} chats linked'.tf({'count': '${selected.length + 1}'}),
      action: GlacierToastAction(label: 'Undo'.t, onPress: () {
    final members = links.membersOf(person);
    if (links != ChatLinks.instance || members.length != selected.length + 1 ||
        !members.contains(address) || !selected.every(members.contains)) {
      return;
    }
    final shown = page.currentContext;
    if (shown != null && ModalRoute.of(shown)?.isCurrent == true) {
      if (AppShell.maybeOf(shown) != null) {
        openMember(shown, address);
      } else {
        Navigator.of(shown).maybePop();
      }
    }
    links.separate(person);
  }));
  if (chat != null) openInboxChat(context, merged, chat, pageKey: page);
}

class LinkPromptAction extends StatelessWidget {
  const LinkPromptAction({super.key});

  @override
  Widget build(BuildContext context) {
    final offer = _Scope.of(context);
    if (offer == null || offer.others.length < 2) return const SizedBox.shrink();
    final t = context.tokens;
    return IconTap(
      key: const ValueKey('link-matches'),
      icon: Lucide.link,
      label: 'Review matching chats',
      mark: Stack(clipBehavior: Clip.none, children: [
        AppIcon(Lucide.link, size: 19, color: t.color('app-ink')),
        PositionedDirectional(end: -3, top: -3, child: Container(width: 8, height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: t.color('app-accent'), border: Border.all(color: t.color('app-paper'))))),
      ]),
      onPressed: () async {
        final selected = await showAnchoredMenu<List<String>>(context, (_) => _Picker(offer: offer));
        if (context.mounted && selected != null) _apply(context, offer, selected);
      },
    );
  }
}

class LinkPromptBody extends StatelessWidget {
  const LinkPromptBody({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final offer = _Scope.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (offer != null && offer.others.length == 1)
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .32),
          child: SingleChildScrollView(primary: false, child: _Banner(offer: offer)),
        ),
      Expanded(child: child),
    ]);
  }
}

Widget _avatar(LinkPeer peer) => Builder(builder: (context) => Avatar(
  people: [peer.face], size: 34, presence: false,
  badge: viaMark(context, peer.via, size: 15, gap: 0),
));

BoxDecoration _surface(Tokens t) => BoxDecoration(
  color: t.color('app-paper-2'),
  border: Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')),
  borderRadius: BorderRadius.circular(16),
);

class _Banner extends StatelessWidget {
  const _Banner({required this.offer});
  final LinkSuggestions offer;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final peer = offer.others.single;
    final description = Row(children: [
      SizedBox(width: 60, height: 36, child: Stack(clipBehavior: Clip.none, children: [
        _avatar(offer.current),
        PositionedDirectional(start: 24, child: _avatar(peer)),
      ])),
      const SizedBox(width: 12),
      Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Same person?'.t, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
        const SizedBox(height: 3),
        Text('You also chat with {handle} on {service}.'.tf({'handle': _handle(peer), 'service': peer.service}),
          style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
      ])),
    ]);
    final actions = _Actions(count: 2, onDismiss: () => _apply(context, offer, []),
      onLink: () => _apply(context, offer, [peer.address]));
    return Container(
      key: const ValueKey('link-banner'),
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      padding: const EdgeInsets.all(12),
      decoration: _surface(t),
      child: LayoutBuilder(builder: (_, box) => box.maxWidth >= 540 * MediaQuery.textScalerOf(context).scale(1)
          ? Row(children: [Expanded(child: description), const SizedBox(width: 12), actions])
          : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end,
            children: [description, const SizedBox(height: 10), actions])),
    );
  }
}

String _handle(LinkPeer peer) => '@${peer.handle.trim().replaceFirst(RegExp(r'^@'), '')}';

class _Picker extends StatefulWidget {
  const _Picker({required this.offer});
  final LinkSuggestions offer;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  final _selected = <String>{};
  late final _changes = LinkSuggestions.changes;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final offer = widget.offer;
    final current = offer.current;
    final hint = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'));
    return Container(
      key: const ValueKey('link-picker'),
      width: 352, decoration: _surface(t),
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(primary: false, child: ListenableBuilder(
        listenable: _changes,
        builder: (context, _) {
          if (!offer.sameAccounts(LinkSuggestions.find(current.address))) {
            return Text('These chats have changed. Check the accounts again.'.t, style: hint);
          }
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Which chats are {name}’s?'.tf({'name': current.title}),
              style: pageText(t, t.fontSize('lg'), weight: 'semibold')),
            const SizedBox(height: 6),
            Text('These accounts share the username {handle}. Only link ones you recognize.'.tf({'handle': _handle(current)}), style: hint),
            const SizedBox(height: 12),
            _row(current, open: true),
            for (final peer in offer.others) _row(peer),
            const SizedBox(height: 10),
            Text('See messages together in Uplink. Each reply goes to one app.'.t, style: hint),
            const SizedBox(height: 14),
            Align(alignment: AlignmentDirectional.centerEnd, child: _Actions(
              count: _selected.length + 1,
              picker: true,
              onDismiss: () => Navigator.pop(context, <String>[]),
              onLink: _selected.isEmpty ? null : () => Navigator.pop(context, _selected.toList()),
            )),
          ]);
        },
      )),
    );
  }

  Widget _row(LinkPeer peer, {bool open = false}) {
    final t = context.tokens;
    final selected = _selected.contains(peer.address);
    final title = '${peer.title} · ${peer.service}';
    return Semantics(checked: open ? null : selected, child: GlacierPressable(
      key: ValueKey('link-peer-${peer.address}'), semanticLabel: title,
      onPressed: open ? null : () => setState(() {
        if (!_selected.remove(peer.address)) _selected.add(peer.address);
      }),
      builder: (_, state) => Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: state.focused || state.hovered || state.pressed ? t.color('app-paper-3') : null,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
        child: Row(children: [
          _avatar(peer), const SizedBox(width: 10),
          Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
            Text(peer.snippet, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ])),
          const SizedBox(width: 8),
          if (open) Text('Open'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))
          else Container(
            width: 20, height: 20,
            decoration: BoxDecoration(color: selected ? t.color('app-accent') : null,
              border: Border.all(color: t.color(selected ? 'app-accent' : 'app-ink-3')), borderRadius: BorderRadius.circular(6)),
            child: selected ? AppIcon(Lucide.check, size: 14, color: t.color('app-on-accent')) : null,
          ),
        ]),
      ),
    ));
  }
}

class _Actions extends StatelessWidget {
  const _Actions({required this.count, required this.onDismiss, required this.onLink, this.picker = false});
  final int count;
  final bool picker;
  final VoidCallback onDismiss;
  final VoidCallback? onLink;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget button(String label, VoidCallback? onPress, {bool primary = false}) {
      final ink = t.color(primary ? 'app-on-accent' : 'app-ink-2');
      return GlacierPressable(
        semanticLabel: label, onPressed: onPress,
        builder: (_, state) => GlacierFocusRing(visible: state.focused, radius: 22, child: Opacity(
          opacity: onPress == null ? .45 : state.pressed ? .8 : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(22),
              color: primary ? t.color('app-accent') : state.hovered ? t.color('app-paper-3') : null),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (primary) ...[AppIcon(Lucide.link, size: 15, color: ink), const SizedBox(width: 7)],
              Flexible(child: Text(label, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink))),
            ]),
          ),
        )),
      );
    }

    return Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 6, children: [
      button('Dismiss'.t, onDismiss),
      button(picker && count > 1 ? 'Link {count} chats'.tf({'count': '$count'}) : 'Link chats'.t, onLink, primary: true),
    ]);
  }
}
