import 'package:flutter/widgets.dart';
import '../claude/claude_network.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../inbox/chat_links.dart';
import '../inbox/inbox.dart';
import '../inbox/merged_chats.dart';
import '../kit/semantic_colors.dart';
import '../kit/settings_type.dart';
import '../l10n/words.dart';
import '../me/me.dart' as me;
import '../sms.dart';
import 'common.dart';
import 'conversations.dart' show ConversationRow;
import 'inbox_ui.dart';
import 'me.dart' show NetworkMark;
import 'notes_screen.dart' show conversationPage;
import 'shell.dart';

/// The screens of one person's chats put together (lib/inbox/merged_chats.dart; Matt, 2026-12-09: "mark all of those as
/// the same person, so they show as one DM in the chat list. That DM gets a dropdown (by the composer or in the header)
/// for choosing which platform the next message goes out on"): linking a chat to another from either's menu, the
/// dropdown over the composer, the mark of where each message came, and the merged chat's own menu.

/// Inline service badge. Keep the glyph opaque against the translucent disc.
Widget viaMark(BuildContext context, String via, {double size = 18, double gap = 4, String? label}) {
  final t = context.tokens;
  final native = via == 'uplink' || via == 'sms';
  final known = me.networks.where((n) => n.id == via).firstOrNull;
  final name = switch (via) {
    'uplink' => 'Uplink'.t,
    'sms' => 'Text message'.t,
    _ => known?.name ?? Inbox.instance.named(via)?.name ?? via,
  };
  final hue = switch (via) {
    'uplink' => t.color('app-accent'),
    'sms' => t.hueSwatch('green'),
    _ => NetworkMark.brandColor(via) ?? t.hueSwatch(known?.hue ?? 'blue'),
  };
  final ink = t.color('app-ink');
  final glyph = size * .56;
  return Padding(
    padding: EdgeInsets.symmetric(horizontal: gap),
    child: Semantics(
      label: label ?? name,
      excludeSemantics: true,
      child: Container(
        width: size, height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: hue.withValues(alpha: .5)),
        alignment: Alignment.center,
        child: native
            ? AppIcon(via == 'uplink' ? Lucide.userCheck : Lucide.messageSquare, size: glyph, wash: false, color: ink)
            : FittedBox(fit: BoxFit.scaleDown, child: NetworkMark(
                known ?? me.Network(via, name, 'blue', name.characters.firstOrNull?.toUpperCase() ?? '?', signIn: false),
                size: glyph, tint: ink,
              )),
      ),
    ),
  );
}

/// The active send destination beside a linked person's name.
Widget? mergedBadge(BuildContext context, String person) {
  final target = MergedChats.instance.target(person);
  return target == null ? null : viaMark(context, MergedChats.viaOf(target), label: 'Send on {place}'.tf({'place': MergedChats.placeName(target)}));
}

/// The address of [chat] for linking: a chat with one person on a network.
String chatAddressOf(InboxNetwork network, InboxChat chat) => ChatLinks.chat(network.id, chat.id);

/// Whether [chat] can be linked to others: a chat with one person, not a group or a network's own account.
bool linkable(InboxChat chat) => !chat.group && !chat.service && chat.network != MergedChats.networkId && !ClaudeNetwork.isAssistant(chat.network);

/// The line of a chat's menu that links it to another of the same person's.
Choice combineChoice(BuildContext context, String address, String title) =>
    Choice('Same person as…', Lucide.link, () => showCombinePicker(context, address, title), hint: 'Show their chats as one conversation');

/// Asks which chat [address] (called [title]) is the same person's, among the one-person chats here, and links the two.
Future<void> showCombinePicker(BuildContext context, String address, String title) => push<void>(context, (_) => CombinePicker(address: address, title: title));

/// One chat that could be linked: a network's, or a conversation kept with the phone's messages.
typedef _Candidate = ({String address, String title, String snippet, DateTime date, InboxNetwork? network, InboxChat? chat, Conversation? text});

/// The page that links a chat to another of the same person's: every other chat with one person, newest first, found
/// by name; a press links the two.
class CombinePicker extends StatefulWidget {
  const CombinePicker({super.key, required this.address, required this.title});

  /// The chat being linked, and its name.
  final String address;
  final String title;

  @override
  State<CombinePicker> createState() => _CombinePickerState();
}

class _CombinePickerState extends State<CombinePicker> {
  String _query = '';

  List<_Candidate> get _candidates {
    final links = ChatLinks.instance;
    final mine = links.personOf(widget.address);
    bool open(String a) => a != widget.address && (mine == null || links.personOf(a) != mine);
    final out = <_Candidate>[
      for (final n in Inbox.instance.ready)
        for (final c in n.chats)
          if (linkable(c) && open(chatAddressOf(n, c))) (address: chatAddressOf(n, c), title: c.title, snippet: c.snippet, date: c.date, network: n, chat: c, text: null),
      for (final c in MergedChats.instance.texts)
        if (open(ChatLinks.text(c.people.first.address))) (address: ChatLinks.text(c.people.first.address), title: c.title, snippet: c.snippet, date: c.date, network: null, chat: null, text: c),
    ];
    final q = _query.trim().toLowerCase();
    // Those named as the chat is first, then the newest.
    final name = widget.title.toLowerCase();
    int rank(_Candidate c) => c.title.toLowerCase() == name ? 0 : c.title.toLowerCase().split(' ').first == name.split(' ').first ? 1 : 2;
    final found = [for (final c in out) if (q.isEmpty || c.title.toLowerCase().contains(q)) c];
    found.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : b.date.compareTo(a.date);
    });
    return found;
  }

  void _preview(_Candidate c) {
    showChoices(context, title: c.title, choices: [
      Choice('Open chat', Lucide.messageSquare, () {
        if (c.chat != null) return openInboxChat(context, c.network!, c.chat!);
        final text = c.text!;
        push<void>(context, (_) => conversationPage(thread: text.id, people: text.people));
      }),
    ]);
  }

  void _pick(_Candidate c) {
    // Said as it is: nothing kept is no link (GMFB-176), where the toast had said the chats were one all the same.
    if (!ChatLinks.instance.keeps) {
      toast(context, 'Couldn\'t link these chats on this device'.t, tone: GlacierToastTone.danger);
      return;
    }
    ChatLinks.instance.link(widget.address, c.address);
    toast(context, 'Their chats are one conversation now'.t);
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final list = _candidates;
    return GhostPage(
      title: 'Same person as…',
      back: true,
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(2)),
          child: Text('Pick another chat with this person. Their messages are shown together, and you choose where each reply goes.'.t,
              style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
        ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(2)),
          child: GlacierSearchField(placeholder: 'Search chats'.t, size: GlacierFieldSize.md, onValueChange: (v) => setState(() => _query = v)),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(child: Text('No other chats with one person'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final c = list[i];
                    if (c.chat != null) return InboxChatRow(key: ValueKey('combine-${c.address}'), chat: c.chat!, onPress: () => _pick(c), onLongPress: () => _preview(c));
                    return ConversationRow(
                      key: ValueKey('combine-${c.address}'),
                      conversation: c.text!,
                      badge: viaMark(context, MergedChats.viaOf(c.address), size: 16, gap: 0),
                      onPress: () => _pick(c),
                      onLongPress: () => _preview(c),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

/// Over the composer of [person]'s chat: where the next message goes, and a press to choose another of their chats.
class SendOnBar extends StatelessWidget {
  const SendOnBar({super.key, required this.person});
  final String person;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final merged = MergedChats.instance;
    final target = merged.target(person);
    if (target == null) return const SizedBox.shrink();
    final ink = t.color('app-ink-2');
    return Padding(
      padding: EdgeInsetsDirectional.only(start: t.space(1), bottom: t.space(1)),
      child: Row(children: [
        Text('Send on'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        SizedBox(width: t.space(1)),
        GlacierPressable(
          key: const ValueKey('send-on'),
          semanticLabel: 'Send on {place}'.tf({'place': MergedChats.placeName(target)}),
          onPressed: () => showSendOn(context, person),
          builder: (context, state) => Container(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(2), 3, t.space(1) + 2, 3),
            decoration: BoxDecoration(
              color: t.color(state.pressed || state.hovered ? 'app-paper-3' : 'app-paper-2'),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              viaMark(context, MergedChats.viaOf(target)),
              const SizedBox(width: 2),
              Text(MergedChats.placeName(target).t, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: ink)),
              SizedBox(width: t.space(1)),
              AppIcon(Lucide.chevronDown, size: 12, wash: false, color: ink),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// The choice of where [person]'s next messages go: each of their chats, with its mark and its name there.
Future<void> showSendOn(BuildContext context, String person) {
  final merged = MergedChats.instance;
  final target = merged.target(person);
  return showChoices(context, title: 'Send on', choices: [
    for (final m in merged.membersOf(person))
      Choice(
        MergedChats.placeName(m.address),
        Lucide.messageSquare,
        () => merged.choose(person, m.address),
        mark: viaMark(context, MergedChats.viaOf(m.address), size: 20, gap: 0),
        hint: m.address == target ? '${m.text?.title ?? m.chat!.title} · ${'Now'.t}' : (m.text?.title ?? m.chat!.title),
      ),
  ]);
}

/// Opens one of a person's chats on its own: its network's page, or the conversation of texts.
void openMember(BuildContext context, String address) {
  final m = MergedChats.instance.membersOf(ChatLinks.instance.personOf(address) ?? '').where((m) => m.address == address).firstOrNull;
  if (m == null) return;
  if (m.network != null) return openInboxChat(context, m.network!, m.chat!);
  final c = m.text!;
  final shell = AppShell.maybeOf(context);
  if (shell != null) return shell.openThread(c.id, c.people);
  push<void>(context, (_) => conversationPage(thread: c.id, people: c.people));
}

/// The merged chat's menu, from its name or its row: each chat on its own, another linked, one let go, all let go.
Future<void> showMergedMenu(BuildContext context, String person, {String? title}) {
  final merged = MergedChats.instance;
  final members = merged.membersOf(person);
  final name = title ?? merged.chatOf(person)?.title ?? '';
  return showChoices(context, title: name, choices: [
    for (final m in members)
      Choice('Open on {place}'.tf({'place': MergedChats.placeName(m.address)}), Lucide.messageSquare, () => openMember(context, m.address),
          mark: viaMark(context, MergedChats.viaOf(m.address), size: 20, gap: 0), hint: m.text?.title ?? m.chat!.title),
    if (members.isNotEmpty) combineChoice(context, members.first.address, name),
    for (final m in members)
      Choice('Separate {place}'.tf({'place': MergedChats.placeName(m.address)}), Lucide.unlink, () {
        ChatLinks.instance.unlink(m.address);
        toast(context, 'Separated'.t);
      }),
    Choice('Separate all', Lucide.unlink, () {
      ChatLinks.instance.separate(person);
      toast(context, 'Their chats are apart again'.t);
    }, danger: true),
  ]);
}
