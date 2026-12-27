import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../friends/buddies.dart';
import '../../inbox/contact_search.dart';
import '../../inbox/inbox.dart';
import '../../inbox/people.dart';
import '../../kit/graphite.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../sms.dart';
import '../../store_build.dart';
import 'add_friend_drawer.dart';
import 'blocking.dart';
import '../common/boned.dart';
import '../common/common.dart';
import '../dialup/dialup.dart' show DialupColors, RetroButton, isBevelChrome;
import '../inbox/inbox_ui.dart' show inboxMark, openInboxChat;
import '../look/interaction_motion.dart';
import '../shell/nav_bar.dart' show HoverTip;
import '../chat/notes_screen.dart';
import 'profile_card.dart' show FaceToProfile;
import 'referral_page.dart' show InviteCodeCard;
import 'people_lookup.dart';
import '../shell/shell.dart';
import 'username_friends.dart';
import '../motion/motion.dart';

part 'contact_views.dart';

core.ScreenContact _contactFacts(Someone s) => (
  friend: s.friend, inPhone: s.inPhone, routes: [for (final r in s.reaches) r.kind],
);

/// One query and one network selection across all three views.
class ContactsScreen extends StatefulWidget implements UsagePage {
  const ContactsScreen({super.key});

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'contacts';

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  final _search = ContactSearch();
  bool _opening = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// The conversation with [person], opened in place of this page.
  Future<void> _open(Person person) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final thread = await Sms.instance.threadFor([person.address]);
      if (!mounted) return;
      // In the app's frame the conversation takes this page's place in the pane, and the list marks it.
      final shell = AppShell.maybeOf(context);
      if (shell != null) return shell.openThread(thread, [person]);
      Navigator.of(context).pushReplacement(PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (context, _, _) => conversationPage(thread: thread, people: [person]),
        transitionsBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
      ));
    } catch (e) {
      if (mounted) {
        setState(() => _opening = false);
        toast(context, 'Couldn\'t open that conversation: $e', tone: GlacierToastTone.danger);
      }
    }
  }

  /// The chat with [contact] on its network, made there where there is none yet.
  Future<void> _openOn(InboxContact contact) async {
    final network = Inbox.instance.named(contact.network);
    if (network == null || _opening) return;
    setState(() => _opening = true);
    try {
      final chat = await network.chatWith(contact);
      if (!mounted) return;
      setState(() => _opening = false);
      if (chat == null) {
        toast(context, 'Couldn\'t start a chat with ${contact.name} on ${network.name}', tone: GlacierToastTone.danger);
        return;
      }
      openInboxChat(context, network, network.chatById(chat) ?? InboxChat(network: network.id, id: chat, title: contact.name, date: DateTime.now(), avatar: contact.avatar));
    } catch (e) {
      if (mounted) {
        setState(() => _opening = false);
        toast(context, 'Couldn\'t start that chat: ${plainError(e)}', tone: GlacierToastTone.danger);
      }
    }
  }

  /// Writes to [s] by the way [r]: their chat on a network, or the conversation with their number or username.
  void _reach(Someone s, Reach r) {
    final c = r.contact;
    if (c != null) {
      unawaited(_openOn(c));
    } else {
      // A friend by username's name is theirs, not a contact's, and goes with them.
      unawaited(_open(Person(address: r.address!, name: core.screenContactName(s.inPhone, r.address!) ? s.name : null, photo: s.photo)));
    }
  }

  /// A press on someone: straight to them where there is one way to write, else which way, each with its mark.
  void _pressed(Someone s) {
    final routes = _routes(s);
    if (routes.length == 1) return _reach(s, routes.single);
    // No way to write to them is known: said, not a choice of nothing.
    if (routes.isEmpty) {
      toast(context, 'There\'s no way to message ${s.name} from here yet');
      return;
    }
    showChoices(context, title: 'Message ${s.name} with', choices: _ways(s));
  }

  /// A selected service is an explicit choice of where to write.
  /// Long-press still offers all the routes.
  List<Reach> _routes(Someone s) {
    final rows = core.screenRoutes(person: _contactFacts(s), filter: _search.filter, phone: _search.hasPhone);
    return [for (final i in rows) s.reaches[i]];
  }

  /// A line for each way to write to [s], with the way's own mark.
  List<Choice> _ways(Someone s) => [
        for (final r in s.reaches)
          if (r.contact == null && (s.friend || _search.hasPhone))
            Choice(s.friend ? 'Uplink' : 'Text message', s.friend ? Lucide.userCheck : Lucide.messageSquare, () => _reach(s, r), hint: s.friend ? '${r.address} · over the internet' : r.address)
          else if (r.contact != null)
            Choice(
              Inbox.instance.named(r.contact!.network)?.name ?? r.contact!.network,
              Lucide.messageSquare,
              () => _reach(s, r),
              mark: _sourceMark(context.tokens, r.contact!.network, 20),
              hint: [r.contact!.handle ?? r.contact!.number ?? r.contact!.name, ?r.contact!.workspaceName].join(' · '),
            ),
      ];

  /// Someone's menu, from a finger held on their row or a mouse's other button: each way to write to them, their
  /// number to copy, and Block for a number the phone can block (lib/ui/people/blocking.dart), undone in Blocked.
  void _menu(Someone s) {
    final number = s.number;
    // An Uplink friend (an `@username` here): blocked in one step, as from their card (App Review 1.2).
    final buddy = number != null && number.startsWith('@') ? Buddies.instance.standingFor(number) : null;
    showChoices(context, title: s.name, choices: [
      ..._ways(s),
      if (number != null && number.isNotEmpty)
        Choice(number.startsWith('@') ? 'Copy username' : 'Copy number', Lucide.copy, () {
          Clipboard.setData(ClipboardData(text: number));
          toast(context, 'Copied');
        }, hint: number),
      if (number != null && number.isNotEmpty && !number.startsWith('@') && Sms.can('setBlocked'))
        blockChoice(context, BlockTarget.number(number, s.name), blocked: false),
      if (buddy != null)
        Choice('Block', Lucide.ban, () => unawaited(askBlockGhost(context, id: buddy.id, username: buddy.username, name: buddy.name, key: buddy.key)), danger: true),
    ]);
  }

  /// The list of everyone blocked: in the pane in the app's frame, else a page over this one.
  void _openBlocked() {
    final shell = AppShell.maybeOf(context);
    if (shell != null) {
      shell.show(BlockedScreen(onBack: shell.contacts), showing: 'contacts');
    } else {
      push<void>(context, (_) => const BlockedScreen());
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final app = AppState.of(context);
    final view = _ContactView.values.byName(core.screenContactView(app.choice('contacts_view', '')));
    return LayoutBuilder(builder: (context, bounds) {
      final wide = bounds.maxWidth >= 760;
      return GhostPage(
        title: 'Contacts',
        actions: [
          _ViewPicker(view: view, labels: bounds.maxWidth >= 620 && MediaQuery.textScalerOf(context).scale(16) <= 20 && !isBevelChrome(t), select: (v) => app.set('contacts_view', v.name)),
        ],
        body: ListenableBuilder(
          listenable: _search,
          builder: (context, _) {
            final rail = wide && _search.showFilters;
            // Another way of seeing them comes from the side its button is on.
            final results = Passage(place: view, at: view.index, child: _ContactResults(
              search: _search,
              view: view,
              people: _search.people,
              routes: _routes,
              onPress: _pressed,
              onMenu: _menu,
              onReach: _reach,
            ));
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(1), t.space(4), t.space(2)),
                child: Row(spacing: t.space(2), children: [
                  Expanded(child: GlacierSearchField(
                    placeholder: _search.filter == 'all'
                        ? (bounds.maxWidth < 480 ? 'Search contacts'.t : 'Search by name, @handle or number'.t)
                        : 'Search ${_sourceName(_search.filter)}',
                    onValueChange: _search.type,
                    autoCorrect: false,
                    spellCheck: false,
                  )),
                  const HoverTip(message: 'Add a friend', below: true, child: AddFriendButton()),
                  HoverTip(
                    message: 'Blocked', below: true, end: true,
                    child: _RoundButton(key: const ValueKey('contacts-blocked'), icon: Lucide.ban, label: 'Blocked', onPressed: _openBlocked),
                  ),
                ]),
              ),
              PeopleLookup(query: _search.query, filter: _search.filter, open: _openOn),
              if (_search.showFilters && !rail) _Sources(search: _search, rail: false),
              Expanded(child: rail
                  ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SizedBox(width: 202, child: _Sources(search: _search, rail: true)),
                      Container(width: t.len('glacier-hairline'), color: t.color('app-rule')),
                      Expanded(child: results),
                    ])
                  : results),
            ]);
          },
        ),
      );
    });
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({super.key, required this.icon, required this.label, required this.onPressed});
  final LucideIcon icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final size = t.lenOf('2.5rem');
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: t.color(state.pressed || state.focused ? 'app-paper-3' : 'app-paper-2')),
        alignment: Alignment.center,
        child: AppIcon(icon, size: 18, color: t.color('app-ink')),
      ),
    );
  }
}
