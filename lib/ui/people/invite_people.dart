/// Adding people to a space or a circle.
///
/// One sheet for both (showSpaceInvite, and the circle's showCircleInvite through [InviteTarget.circle]): a search,
/// then everyone who could be asked, friends on Uplink first, then the phone's contacts, each with a check to choose
/// them. Friends by username are sent the place at once in the app, as before; anyone else is texted from your own
/// phone, one text each, with the link (on a paired computer, through the phone; on an iPhone of its own, which has no
/// texts, the share sheet opens with the words). Texts are asked about before they go. A sealed copy of each text's
/// invite is left on the relay for the day that person sets the app up (lib/invites/). The link, its QR code and the
/// share sheet stay at the top for anyone else.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../standalone/friend_directory.dart';
import '../chat/conversations.dart' show ConversationsScreen;
import '../common/boned.dart';
import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../circles/circles.dart';
import '../../desktop/ui/qr.dart';
import '../../friends/buddies.dart';
import '../../friends/friends.dart';
import '../../inbox/inbox.dart';
import '../../inbox/people.dart';
import '../../invites/invite_seal.dart';
import '../../invites/text_invites.dart';
import '../../kit/gradient_fill.dart';
import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../me/me.dart';
import '../../sms.dart';
import '../../voice/channels.dart';
import '../../voice/voice.dart';
import '../circles/circle_face.dart';
import '../circles/live_chat_card.dart';
import '../common/common.dart';
import 'add_friend_drawer.dart';
import '../dialup/bevel.dart';
import '../shell/drawer_head.dart';
import '../look/ripple_avatar.dart';
import '../shell/shell.dart';
import '../../l10n/words.dart';
import '../motion/motion.dart';

part 'circle_invite_picker.dart';

/// The sheet's sizes: on a computer a context menu's (showChoices, lib/ui/common/common.dart), as it opens under its button
/// there; on a phone, a finger's.
extension on Tokens {
  double get _nameSize => fontSize(desktopMenus ? 'sm' : 'md');
  double get _lineSize => fontSize(desktopMenus ? 'xs' : 'sm');
  double get _side => space(desktopMenus ? 3 : 4);
}

/// What people are being added to: a space or a circle, and how each kind of invite reaches them.
class InviteTarget {
  const InviteTarget({
    required this.kind,
    required this.name,
    required this.link,
    required this.words,
    required this.sendToFriends,
    this.channel,
    this.inside,
    this.face,
    this.line,
    this.copied,
    this.qrCache,
  });

  // Reopening a sheet for the same circle or space can reuse its matrix.
  // Never retain an invite in a global map of links. The cache dies with
  // the owner and checks the whole link, including the current relay.
  static final _codes = Expando<QrCache>();
  final QrCache? qrCache;

  /// A space ([channel]): friends sent it by Voice.share, the link copied as the space's own is said.
  factory InviteTarget.space(VoiceChannel channel, {required Future<List<Buddy>> Function(VoiceChannel channel, List<Buddy> friends) send, Set<String> Function()? inside, required String words}) =>
      InviteTarget(
        kind: 'space',
        channel: channel,
        name: channel.name,
        link: channel.link,
        qrCache: _codes[channel] ??= QrCache(),
        words: words,
        sendToFriends: (friends) => send(channel, friends),
        inside: inside,
        copied: 'Invite link copied. Anyone with it can join ${channel.name} from a browser.',
      );

  /// A circle ([c]): friends sent its invite envelope (Circles.share), and its face at the top.
  factory InviteTarget.circle(Circle c, {Future<List<Buddy>> Function(Circle circle, List<Buddy> friends)? send}) {
    final link = c.link;
    return InviteTarget(
      kind: 'circle',
      name: c.name,
      link: link,
      qrCache: _codes[c] ??= QrCache(),
      words: 'Join my circle ${c.name} on Uplink: $link',
      sendToFriends: (friends) => (send ?? Circles.instance.share)(c, friends),
      face: CircleFace.of(c, size: 40),
      line: 'Whoever has the link is in the circle.',
      copied: 'Invite link copied. Anyone with it can join ${c.name}.',
    );
  }

  /// 'space' or 'circle': the word the sheet says.
  final String kind;
  final VoiceChannel? channel;
  final String name;
  final String link;

  /// What the share sheet is given.
  final String words;

  /// Sends the place to the friends chosen, in the app; gives back those it could not reach.
  final Future<List<Buddy>> Function(List<Buddy> friends) sendToFriends;

  /// Who is in it now, by id: shown as in it, not offered.
  final Set<String> Function()? inside;
  final Widget? face;
  final String? line;
  final String? copied;
}

/// Someone the sheet offers: a friend by username (invited in the app), or a contact with a number (texted).
@immutable
class InviteCandidate {
  const InviteCandidate({required this.key, required this.name, this.friend, this.number, this.photo, this.ghost = false, this.typed = false});

  final String key;
  final String name;

  /// A friend by username: sent the invite in the app.
  final Buddy? friend;

  /// The number a text goes to.
  final String? number;
  final String? photo;

  /// On Uplink: a friend by username, or a phone contact who is a friend by number (lib/friends/friends.dart).
  /// A friend by number with no username friend to send it to in the app is texted, and the text's link opens in the
  /// app they have.
  final bool ghost;

  /// A number typed into the search, not in the contacts.
  final bool typed;

  bool get byText => friend == null;
}

/// The phone's contacts, put together with the networks' as Contacts does (lib/inbox/people.dart), those with a number
/// alone: a text needs one. Friends by number are marked as on Uplink.
Future<List<Someone>> appInviteContacts() async {
  final found = await Sms.instance.searchContacts('');
  final phone = [
    for (final c in found)
      if ((c['address'] ?? '').isNotEmpty) PhoneContact(address: c['address']!, name: c['name'], photo: c['photo'], label: c['label'], friend: Friends.instance.isFriend(c['address']!)),
  ];
  var networks = const <InboxContact>[];
  try {
    networks = [for (final n in Inbox.instance.ready) ...n.contacts];
  } catch (_) {}
  final people = gather(phone, networks);
  final rows = core.screenContactNumbers([for (final p in people) [for (final r in p.reaches) r.address != null]]);
  return [for (final i in rows) people[i]];
}

/// Prepare the phone and network names, handles and numbers once per contact load.
core.InviteContact _contact(Someone person) {
  final i = core.screenCircleFirst([for (final r in person.reaches) r.address != null]);
  final number = person.reaches[i!].address!;
  return (
    name: person.name,
    number: number,
    friend: person.friend,
    id: null,
    contacts: [
      for (final r in person.reaches)
        if (r.contact case final c?) (name: c.name, number: c.number, handle: c.handle),
    ],
  );
}

/// Only the encryption record may identify a number's install, never a route.
/// Look it up afresh, including on Send. inviteCandidates already checks that
/// id against the set of listed friends, so no scan per number is needed here.
core.InviteContact _identified(core.InviteContact entry, Buddy? Function(String)? pick) {
  if (!entry.friend) return entry;
  final id = pick == null ? Friends.instance.idOf(entry.number) : pick(entry.number)?.id;
  return (name: entry.name, number: entry.number, friend: true, id: id, contacts: entry.contacts);
}

List<core.InviteCandidate> _inviteOffers(Buddies buddies, Iterable<core.InviteContact> contacts, String search, {Buddy? Function(String)? buddyOf}) =>
    core.inviteCandidates(
      friends: [for (final f in buddies.shownFriends) (id: f.id, name: f.shown, username: f.username, beyond: buddies.beyond(f))],
      phone: contacts.map((entry) => _identified(entry, buddyOf)).toList(),
      typed: search,
    );

/// The name your invites go out under: your name as friends see it, else your username; empty where you have neither.
String inviterName([Me? me]) {
  final m = me ?? Me.instance;
  return core.screenInviter(m.displayName, m.username);
}

/// Raises the sheet for [target]: under the button that asked for it on a computer, from the foot of the screen on a
/// phone. The rest are for a test or a picture; the app's own otherwise.
Future<void> showInvitePeople(
  BuildContext context,
  InviteTarget target, {
  Buddies? buddies,
  Future<List<Someone>> Function()? contacts,
  TextInvites? texts,
  void Function(String words)? share,
  void Function(String words)? compose,
  String? me,
  bool? canText,
}) {
  return showPanel<void>(context, (_) => InvitePeopleSheet(
    target: target, buddies: buddies, contacts: contacts, texts: texts, share: share, compose: compose, me: me, canText: canText,
  ), popover: true);
}

/// The circle's sheet, as showCircleInvite (lib/ui/circles/circle_invite.dart) is to raise it: friends sent the circle
/// (Circles.share), contacts texted its link, the link and its QR code. [send], [compose], [buddies], [contacts],
/// [texts] and [canText] are for a test; the app's own otherwise.
Future<void> showCircleInvitePeople(
  BuildContext context,
  Circle c, {
  Future<List<Buddy>> Function(Circle circle, List<Buddy> friends)? send,
  void Function(String words)? compose,
  Buddies? buddies,
  Future<List<Someone>> Function()? contacts,
  TextInvites? texts,
  bool? canText,
}) {
  final shell = AppShell.maybeOf(context);
  final target = InviteTarget.circle(c, send: send);
  final write = compose ?? (shell == null ? (String words) => unawaited(Sms.instance.shareText(c.name, words)) : (String words) => shell.compose(body: words));
  return showInvitePeople(context, target, buddies: buddies, contacts: contacts, texts: texts, compose: write, canText: canText);
}

/// The sheet itself ([showInvitePeople] raises it): the link, its QR code and Share at the top, a search, then everyone
/// who could be asked, each with a check, and Send.
class InvitePeopleSheet extends StatefulWidget implements UsagePage {
  const InvitePeopleSheet({super.key, required this.target, this.buddies, this.contacts, this.texts, this.share, this.compose, this.me, this.canText, this.buddyOf, this.chosen, this.asking = false, this.qr = false, this.query});
  final InviteTarget target;

  /// The username friend a number belongs to, where its install is one (the routes know each number's install, and a
  /// username friend's id is the same install's); the app's own otherwise.
  final Buddy? Function(String number)? buddyOf;
  final Buddies? buddies;
  final Future<List<Someone>> Function()? contacts;
  final TextInvites? texts;

  /// Opens the share sheet with words; the system's otherwise.
  final void Function(String words)? share;

  /// Starts a new text with words, to anyone (Text an invite); the share sheet where there is none.
  final void Function(String words)? compose;

  /// The inviter's name as the texts say it; [inviterName] otherwise.
  final String? me;

  /// Whether this device can send texts (a phone, or a computer through one); not on an iPhone of its own.
  final bool? canText;

  /// For a picture: who is chosen, by [InviteCandidate.key], whether the texts are being asked about, the QR code
  /// shown, and what is searched.
  final Set<String>? chosen;
  final bool asking;
  final bool qr;
  final String? query;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'drawer/invite';

  @override
  State<InvitePeopleSheet> createState() => _InvitePeopleSheetState();
}

class _InvitePeopleSheetState extends State<InvitePeopleSheet> {
  late final Set<String> _chosen = {...?widget.chosen};
  late bool _asking = widget.asking;
  late bool _qr = widget.qr;
  late String _query = widget.query ?? '';
  bool _sending = false;

  /// Set at once on Send, before anything is awaited or built again: two presses in one frame send once.
  bool _went = false;
  List<({core.InviteContact entry, String? photo})>? _contacts;
  bool _contactsFailed = false;
  bool _showLoadingRows = false;

  /// The list's height before a search narrowed it, kept while there is one: a panel that shrank under the words being
  /// typed could change sides of its button.
  final _list = GlobalKey();
  double _listHeight = 0;

  Buddies get _buddies => widget.buddies ?? Buddies.instance;
  bool get _canText => widget.canText ?? Sms.texts;
  String get _me => widget.me ?? inviterName();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // Let an already completed contact read run before requesting another
    // frame. A pending read still shows loading rows on the next frame.
    scheduleMicrotask(() {
      if (mounted && _contacts == null && !_showLoadingRows) setState(() => _showLoadingRows = true);
    });
  }

  /// Reads the contacts that could be asked; until then, and where they can't be read, friends alone are offered.
  Future<void> _load() async {
    try {
      final found = await (widget.contacts ?? appInviteContacts)();
      if (!mounted) return;
      // If results already fill the list and no placeholder needs removing,
      // an empty phone book changes neither the rows nor the Send button.
      if (found.isEmpty && !_showLoadingRows) {
        _contacts = const [];
        return;
      }
      setState(() => _contacts = [for (final person in found) (entry: _contact(person), photo: person.photo)]);
    } catch (_) {
      // No contacts to read (not allowed, or no phone to ask): friends and the link are still here.
      if (mounted) {
        setState(() {
          _contacts = const [];
          _contactsFailed = true;
        });
      }
    }
  }

  Set<String> get _inside => widget.target.inside?.call() ?? const {};

  List<core.InviteCandidate> _offers(String search) =>
      _inviteOffers(_buddies, _contacts?.map((s) => s.entry) ?? const [], search, buddyOf: widget.buddyOf);

  InviteCandidate _offer(core.InviteCandidate item) => InviteCandidate(
    key: item.key,
    name: item.name,
    friend: item.id == null ? null : _buddies.byId(item.id!),
    number: item.number,
    photo: item.contact == null ? null : _contacts?[item.contact!].photo,
    ghost: item.onApp,
    typed: item.number != null && item.contact == null,
  );

  void _toggle(InviteCandidate c) => setState(() => _chosen.contains(c.key) ? _chosen.remove(c.key) : _chosen.add(c.key));

  List<core.InviteCandidate> _chosenOffers([List<core.InviteCandidate>? unfiltered]) => core.invitePicked(
    all: unfiltered ?? _offers(''),
    typed: [for (final c in _typedNumbers.values) (key: c.key, name: c.name, id: null, number: c.number, contact: null, onApp: c.ghost)],
    chosen: _chosen.toList(),
  );

  final Map<String, InviteCandidate> _typedNumbers = {};

  /// Send: friends not already inside are sent the place in the app, the rest are texted (asked about first), or the
  /// share sheet opens where this device has no texts. Says who was reached and who was not, and closes if anyone was.
  Future<void> _go() async {
    if (_sending || _went) return;
    final chosen = _chosenOffers();
    final delivery = core.inviteDelivery(chosen: chosen, inside: _inside.toList(), confirmed: _asking, canText: _canText);
    if (delivery.action == 'none') return;
    if (delivery.action == 'ask') return setState(() => _asking = true);
    final picked = chosen.map(_offer).toList();
    final friends = [for (final id in delivery.friends) ?_buddies.byId(id)];
    final byText = delivery.texts.map(_offer).toList();
    _went = true;
    // How many were invited and how, to what kind of thing: never who.
    Analytics.instance.capture(UsageEvent.inviteMade, {'to': widget.target.kind, 'friends': friends.length, 'by_text': byText.length});
    setState(() => _sending = true);
    final nav = Navigator.of(context);
    final shown = context;
    final words = inviteText(me: _me, name: widget.target.name, link: widget.target.link);
    final missed = <String>[];
    try {
      if (friends.isNotEmpty) {
        final away = await widget.target.sendToFriends(friends);
        missed.addAll(away.map((f) => f.shown));
      }
      if (byText.isNotEmpty) {
        final invite = WaitingInvite(kind: widget.target.kind, link: widget.target.link, name: widget.target.name, by: _me);
        if (delivery.action == 'send') {
          final texts = widget.texts ?? TextInvites();
          final failed = await texts.send([for (final c in byText) TextInvitee(c.name, c.number!, onGhost: c.ghost)], invite, words);
          missed.addAll(failed.map((f) => f.name));
        } else {
          // No texts here (an iPhone of its own): the share sheet, with the words and the link written. No copies are
          // left on the relay: the share sheet does not say whether it went, or to whom, and a copy for someone never
          // sent the words would wait for them all the same. The link in the words does the work.
          (widget.share ?? (w) => unawaited(Sms.instance.shareText(widget.target.name, w).catchError((_) {})))(words);
        }
      }
      if (!shown.mounted) return;
      final result = core.screenInviteResult(attempts: friends.length + byText.length, names: [for (final c in picked) c.name], missed: missed);
      final reached = result.reached;
      if (reached == 0) {
        toast(shown, 'Couldn\'t reach ${missed.join(', ')}. Try again in a moment, or share the link.', tone: GlacierToastTone.danger);
        setState(() {
          _sending = false;
          _went = false;
          _asking = false;
        });
        return;
      }
      final said = result.only == null ? 'Invited $reached' : 'Invited ${result.only}';
      toast(shown, missed.isEmpty ? said : '$said; couldn\'t reach ${missed.join(', ')}', tone: missed.isEmpty ? GlacierToastTone.neutral : GlacierToastTone.warning);
      nav.pop();
    } catch (e) {
      if (shown.mounted) toast(shown, 'Couldn\'t send the invites: $e', tone: GlacierToastTone.danger);
      if (mounted) {
        setState(() {
          _sending = false;
          _went = false;
          _asking = false;
        });
      }
    }
  }

  // The header and search field stay put while the list loads, filters or
  // changes selection. Rebuild them for new sheet inputs, theme or QR state.
  List<Widget>? _controls;

  @override
  void didUpdateWidget(InvitePeopleSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controls = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controls = null;
  }

  void _toggleQr() => setState(() {
    _qr = !_qr;
    _controls = null;
  });

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pad = MediaQuery.paddingOf(context);
    final target = widget.target;
    final menu = t.desktopMenus;
    final controls = _controls ??= <Widget>[
      _Top(target: target),
      _Ways(target: target, qr: _qr, onQr: _toggleQr, share: widget.share, compose: widget.compose),
      if (_qr)
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t._side, 0, t._side, t.space(2)),
          child: Center(
            child: Semantics(
              label: 'The invite link to ${target.name}, as a QR code',
              child: ExcludeSemantics(child: QrView(data: target.link, cache: target.qrCache, size: 168, radius: isBevelChrome(t) ? 0 : 14)),
            ),
          ),
        ),
      Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t._side, t.space(1), t._side, t.space(1)),
        child: GlacierSearchField(
          key: const ValueKey('invite-search'),
          placeholder: 'Search friends and contacts'.t,
          size: menu ? GlacierFieldSize.sm : GlacierFieldSize.md,
          autoFocus: menu,
          onValueChange: (v) => setState(() {
            if (_query.isEmpty) _listHeight = _list.currentContext?.size?.height ?? 0;
            _query = v;
          }),
        ),
      ),
    ];
    final content = ListenableBuilder(
      listenable: target.channel == null && target.inside == null ? _buddies : Listenable.merge([_buddies, Voice.instance]),
      builder: (context, _) {
        final offers = _offers(_query);
        final all = offers.map(_offer).toList();
        for (final c in all) {
          if (c.typed) _typedNumbers[c.key] = c;
        }
        final inside = _inside;
        final rows = core.screenInvitation(
          ghost: [for (final c in all) c.ghost], contacts: _contacts != null, failed: _contactsFailed,
          hasFriends: _buddies.friends.isNotEmpty, query: _query, circle: target.channel?.circle != null,
        );
        final ghost = [for (final i in rows.friends) all[i]];
        final others = [for (final i in rows.others) all[i]];
        final friendless = rows.friendless;
        final items = <WidgetBuilder>[];
        final indexByKey = <Key, int>{};
        void add(WidgetBuilder build, {Key? key}) {
          if (key != null) indexByKey[key] = items.length;
          items.add(build);
        }
        if (rows.live) {
          add((_) => LiveChats(channel: target.channel));
        }
        if (ghost.isNotEmpty || friendless) add((_) => const _Heading('On Uplink'));
        if (friendless) {
          add((_) => Padding(
                padding: EdgeInsetsDirectional.fromSTEB(t._side, 0, t._side, t.space(1)),
                child: Text('No friends here yet. Add someone by their username and you can invite them in one press.', style: pageText(t, t._lineSize, color: t.color('app-ink-2'), height: 1.4)),
              ));
          add((_) => _AddFriend(onPress: () {
                final root = Navigator.of(context, rootNavigator: true).context;
                Navigator.of(context).pop();
                unawaited(showAddFriendDrawer(root));
              }));
        }
        for (final c in ghost) {
          final key = ValueKey('invite-${c.key}');
          add((_) => _PersonRow(
                key: key,
                candidate: c,
                inside: c.friend != null && inside.contains(c.friend!.id),
                insideWord: 'In the ${target.kind}',
                chosen: _chosen.contains(c.key),
                onPress: () => _toggle(c),
              ), key: key);
        }
        if (others.isNotEmpty) add((_) => _Heading(_canText ? 'Contacts · invited by text' : 'Contacts'));
        for (final c in others) {
          final key = ValueKey('invite-${c.key}');
          add((_) => _PersonRow(key: key, candidate: c, chosen: _chosen.contains(c.key), onPress: () => _toggle(c)), key: key);
        }
        if (rows.empty) {
          add((_) => _Empty(query: _query, noContacts: _contactsFailed));
        }
        if (_contacts == null && all.isEmpty) _showLoadingRows = true;
        if (_contacts == null && _showLoadingRows) {
          if (others.isEmpty) add((_) => _Heading(_canText ? 'Contacts · invited by text' : 'Contacts'));
          add((_) => BonedList(
                label: 'Reading your contacts…',
                count: 8,
                row: (context, i) => _PersonRow(candidate: InviteCandidate(key: 'bone-$i', name: boneWords(13, i), number: '+1 555 010 00${10 + i}'), chosen: false, onPress: () {}),
              ));
        }
        // A handful of static rows move and repaint together. Keep separate
        // layers and off-screen state for longer lists and live chat controls.
        final isolateRows = rows.live || items.length >= 6;
        final top = <Widget>[
          ...controls,
          Flexible(
            child: ConstrainedBox(
              key: _list,
              constraints: BoxConstraints(minHeight: menu && _query.isNotEmpty ? _listHeight : 0),
              child: _FadedFoot(
                child: ListView.builder(
                  key: const ValueKey('invite-list'),
                  shrinkWrap: items.length < 14,
                  addAutomaticKeepAlives: isolateRows,
                  addRepaintBoundaries: isolateRows,
                  padding: EdgeInsets.only(bottom: _FadedFoot.height(t)),
                  itemCount: items.length,
                  findChildIndexCallback: (key) => indexByKey[key],
                  itemBuilder: (context, i) => items[i](context),
                ),
              ),
            ),
          ),
        ];
        final picked = _chosen.isEmpty ? const <InviteCandidate>[] : _chosenOffers(_query.isEmpty ? offers : null).map(_offer).toList();
        final foot = <Widget>[
          // Nobody to choose at all (no friends, no contacts): no button to press for nobody.
          if (all.isNotEmpty || _chosen.isNotEmpty || _contacts == null) ...[
            Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
            _asking ? _Ask(picked: picked, canText: _canText, words: inviteText(me: _me, name: target.name, link: target.link), sending: _sending, onBack: () => setState(() => _asking = false), onSend: _go) : _Send(picked: picked, inside: inside, sending: _sending, onSend: _go),
          ] else
            SizedBox(height: t.space(2)),
        ];
        Widget column(List<Widget> children) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
        if (!menu) return column([...top, ...foot]);
        // Send is always in the panel; where the room left over it is too short for the list, all of that scrolls.
        final least = MediaQuery.textScalerOf(context).scale(t.lenOf('15rem')) + (_qr ? 168 : 0);
        return LayoutBuilder(
          builder: (context, panel) => column([
            Flexible(
              child: LayoutBuilder(
                builder: (context, room) => SingleChildScrollView(
                  child: ConstrainedBox(constraints: BoxConstraints(maxHeight: math.max(room.maxHeight, least)), child: column(top)),
                ),
              ),
            ),
            ConstrainedBox(constraints: BoxConstraints(maxHeight: panel.maxHeight), child: column([...foot.take(foot.length - 1), Flexible(child: foot.last)])),
          ]),
        );
      },
    );
    // Under its button (showPanel places it and keeps it inside the window); a press on the panel itself stays in it.
    if (menu) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: t.lenOf('34rem')),
          child: PopoverBody(child: content),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).pop(),
      child: Align(
        alignment: Alignment.center,
        child: GestureDetector(
          onTap: () {},
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), pad.bottom + t.space(3)),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: t.lenOf('30rem'), maxHeight: MediaQuery.sizeOf(context).height - pad.top - pad.bottom - t.space(8)),
              child: _Frame(child: content),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sheet's card: the page's raised paper, round-cornered; Dial-Up's a square raised window, as its dialogs are.
class _Frame extends StatelessWidget {
  const _Frame({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (isBevelChrome(t)) return Bevel(child: child);
    return ClipRRect(borderRadius: BorderRadius.circular(t.radius('xl')), child: ColoredBox(color: t.color('app-paper-2'), child: child));
  }
}

/// The drawer's head, the members drawer's own (lib/ui/shell/drawer_head.dart): the place's face where it has one, Invite
/// people, the space's or circle's name under it, and Close.
class _Top extends StatelessWidget {
  const _Top({required this.target});
  final InviteTarget target;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(bottom: t.space(2)),
      child: DrawerHead(title: 'Invite people', subtitle: target.name, face: target.face, note: target.line, small: context.tokens.desktopMenus, closeKey: const ValueKey('invite-close')),
    );
  }
}

/// The list's foot fading into the card, so a list cut off by the card's foot (the question before the texts, risen
/// under it) ends in a fade rather than through the middle of a row. Room as tall as the fade is left at the list's
/// end, so its last row comes clear of it when scrolled to.
class _FadedFoot extends StatelessWidget {
  const _FadedFoot({required this.child});
  final Widget child;

  static double height(Tokens t) => t.space(4);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ground = isBevelChrome(t) ? DialupColors.of(t).chrome : t.color('app-paper-2');
    final fade = height(t);
    return Stack(clipBehavior: Clip.none, children: [
      child,
      PositionedDirectional(
        start: 0,
        end: 0,
        // A point past the list, which ends between two pixels as often as not: a fade that ended there too covered its
        // last row of them in part, and a slice of what is scrolled under it showed.
        bottom: -1,
        height: fade + 1,
        child: IgnorePointer(
          child: GradientFill(LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [ground.withValues(alpha: 0), ground, ground], stops: [0, fade / (fade + 1), 1])),
        ),
      ),
    ]);
  }
}

/// The ways to anyone not listed, small, under the title: a new text with the invite written, the link copied, given
/// to another app, or shown as a QR code.
class _Ways extends StatelessWidget {
  const _Ways({required this.target, required this.qr, required this.onQr, this.share, this.compose});
  final InviteTarget target;
  final bool qr;
  final VoidCallback onQr;
  final void Function(String words)? share, compose;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t._side, 0, t._side, t.space(2)),
      child: Wrap(spacing: t.space(t.desktopMenus ? 1 : 2), runSpacing: t.space(t.desktopMenus ? 1 : 2), children: [
        // A text is a phone's to send, and the share sheet a phone's or a computer's: neither in a browser (Sms.browser),
        // where the link is copied or shown as its QR code.
        if (compose != null && !Sms.browser)
          _Pill(
            key: const ValueKey('invite-text'),
            icon: Lucide.messageSquare,
            label: 'Text an invite',
            onPress: () {
              Navigator.of(context).pop();
              compose!(target.words);
            },
          ),
        _Pill(
          key: const ValueKey('invite-copy'),
          icon: Lucide.link,
          label: 'Copy invite link',
          onPress: () {
            final root = Navigator.of(context, rootNavigator: true).context;
            Navigator.of(context).pop();
            Clipboard.setData(ClipboardData(text: target.link));
            Analytics.instance.capture(UsageEvent.inviteMade, {'to': target.kind, 'by': 'link'});
            toast(root, target.copied ?? 'Invite link copied.');
          },
        ),
        if (!Sms.browser) _Pill(
          key: const ValueKey('invite-share'),
          icon: Lucide.share2,
          label: 'Share link…',
          onPress: () {
            Navigator.of(context).pop();
            (share ?? (w) => unawaited(Sms.instance.shareText(target.name, w).catchError((_) {})))(target.words);
          },
        ),
        _Pill(key: const ValueKey('invite-qr'), icon: LucideMore.qrCode, label: qr ? 'Hide QR code' : 'QR code', on: qr, onPress: onQr),
      ]),
    );
  }
}

/// A small button with an icon and a word, held down while [on]; a bevel under Dial-Up's chrome.
class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.icon, required this.label, required this.onPress, this.on = false});
  final LucideIcon icon;
  final String label;
  final VoidCallback onPress;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    return GlacierPressable(
      onPressed: onPress,
      semanticLabel: label,
      builder: (context, state) {
        final ink = bevel ? DialupColors.of(t).onChrome : t.color('app-ink');
        final words = Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(icon, size: t.desktopMenus ? 13 : 15, wash: false, color: ink),
          SizedBox(width: t.space(1) * 1.5),
          Text(label, style: pageText(t, t._lineSize, weight: 'medium', color: ink)),
        ]);
        final inner = EdgeInsets.symmetric(horizontal: t.space(t.desktopMenus ? 2 : 3), vertical: t.space(1) * (t.desktopMenus ? 1 : 1.5));
        if (bevel) return Bevel(style: state.pressed || on ? BevelStyle.pressed : BevelStyle.raised, kind: BevelKind.button, padding: inner, child: words);
        return Container(
          padding: inner,
          decoration: BoxDecoration(
            color: t.color(state.pressed || on ? 'app-paper-3' : 'app-paper'),
            borderRadius: BorderRadius.circular(t.radius('full')),
            border: Border.all(color: t.color('app-rule')),
          ),
          child: words,
        );
      },
    );
  }
}

/// Add a friend, where there are none yet: the add-friend drawer, in the sheet's place.
class _AddFriend extends StatelessWidget {
  const _AddFriend({required this.onPress});
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      onPressed: onPress,
      semanticLabel: 'Add a friend',
      builder: (context, state) => _RowGround(
        state: state,
        vertical: t.space(3),
        child: Row(children: [
          AppIcon(Lucide.userPlus, size: t.desktopMenus ? 16 : 20, color: t.color('app-ink')),
          SizedBox(width: t.space(t.desktopMenus ? 2 : 3)),
          Text('Add a friend', style: pageText(t, t._nameSize, weight: 'medium', color: t.color('app-ink'))),
        ]),
      ),
    );
  }
}

/// The ground of a row to press, lit as a context menu's are on a computer; on a phone [vertical] is its room above and
/// below.
class _RowGround extends StatelessWidget {
  const _RowGround({required this.state, required this.vertical, required this.child});
  final PressState state;
  final double vertical;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (t.desktopMenus) {
      return Container(
        margin: EdgeInsets.symmetric(horizontal: t.space(1)),
        padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1) + 2),
        decoration: BoxDecoration(color: state.focused || state.pressed ? t.color('app-paper-3') : null, borderRadius: BorderRadius.circular(t.radius('md'))),
        child: child,
      );
    }
    return ColoredBox(
      color: state.pressed ? t.color('app-paper-3') : const Color(0x00000000),
      child: Padding(padding: EdgeInsets.symmetric(horizontal: t._side, vertical: vertical), child: child),
    );
  }
}

/// A small heading over a part of the list.
class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t._side, t.space(t.desktopMenus ? 2 : 3), t._side, t.space(1)),
      child: Text(text, style: pageText(t, t._lineSize, weight: 'semibold', color: t.color('app-ink-3'))),
    );
  }
}

/// Someone to choose: their face, name, username or number, and a check while chosen. A friend already in the place
/// says so instead.
class _PersonRow extends StatelessWidget {
  const _PersonRow({super.key, required this.candidate, required this.chosen, required this.onPress, this.inside = false, this.insideWord = '', this.route});
  final InviteCandidate candidate;
  final bool chosen, inside;
  final String insideWord;
  final String? route;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = candidate;
    final f = c.friend;
    final menu = t.desktopMenus;
    final face = menu ? 28.0 : 40.0;
    // How an invite reaches them is their heading's to say, but where it isn't as the heading says: a friend by number,
    // drawn as a friend is (round, plain initials), is sent a text whose link opens in the app they have.
    final under = route ?? (f != null
        ? (f.name.isNotEmpty ? '@${f.username}' : null)
        : c.typed
            ? 'Not in your contacts · by text'
            : c.ghost
                ? '${c.number} · text, opens in the app'
                : c.number!);
    return GlacierPressable(
      onPressed: inside ? null : onPress,
      semanticLabel: inside ? '${c.name}, ${insideWord.toLowerCase()}' : '${c.name}${c.ghost ? ', on Uplink' : ''}${chosen ? ', chosen' : ''}',
      builder: (context, state) => _RowGround(
        state: state,
        vertical: t.space(2),
        child: Row(children: [
          if (f != null || c.typed || c.ghost)
            RippleAvatar(name: c.name, level: 0, size: face)
          else
            Avatar(people: [Person(address: c.number!, name: c.name, photo: c.photo)], size: face, presence: false),
          SizedBox(width: t.space(menu ? 2 : 3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t._nameSize, weight: menu ? 'medium' : 'semibold', color: t.color('app-ink'))),
              if (under != null) Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t._lineSize, color: t.color('app-ink-3'))),
            ]),
          ),
          SizedBox(width: t.space(2)),
          if (inside) Text(insideWord, style: pageText(t, t._lineSize, weight: 'semibold', color: t.online)) else _Check(on: chosen),
        ]),
      ),
    );
  }
}

/// A round check, filled while chosen; Dial-Up's a square sunken box, as its checkboxes are.
class _Check extends StatelessWidget {
  const _Check({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final small = t.desktopMenus;
    final size = t.lenOf(small ? '1.125rem' : '1.5rem');
    if (isBevelChrome(t)) {
      final d = DialupColors.of(t);
      return SizedBox(
        width: size,
        height: size,
        child: Bevel(style: BevelStyle.sunken, color: d.paper, child: Center(child: on ? AppIcon(Lucide.check, size: small ? 11 : 14, strokeWidth: 3, wash: false, color: d.ink) : null)),
      );
    }
    final tick = small ? 11.0 : 14.0, paper = t.color('app-paper');
    return PickMark(
      on: on, side: size, ground: t.color('app-ink'), edge: t.color('app-ink-3'), line: small ? 1.5 : 2,
      tick: PickTick(on: on, size: tick, color: paper, child: AppIcon(Lucide.check, size: tick, strokeWidth: 3, wash: false, color: paper)),
    );
  }
}

/// Said where the list has nobody: nobody matching, or nobody at all.
class _Empty extends StatelessWidget {
  const _Empty({required this.query, required this.noContacts});
  final String query;
  final bool noContacts;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final words = query.trim().isNotEmpty
            ? 'Nobody called "${query.trim()}". Type a whole number to text an invite to it.'
            : noContacts
                ? 'Your contacts can\'t be read here. Share the link, or add a friend by their username.'
                : 'No friends or contacts yet. Share the link with anyone.';
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t._side, t.space(3), t._side, t.space(2)),
      child: Text(words, style: pageText(t, t._lineSize, color: t.color('app-ink-2'), height: 1.4)),
    );
  }
}

/// The foot: who is chosen and the one button that invites them.
class _Send extends StatelessWidget {
  const _Send({required this.picked, required this.inside, required this.sending, required this.onSend});
  final List<InviteCandidate> picked;
  final Set<String> inside;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final n = picked.length;
    final plan = core.screenInvites([for (final c in picked) c.byText], sending);
    final texts = plan.texts;
    final label = n == 0 ? 'Send invites' : n == 1 ? 'Send invite' : 'Send $n invites';
    final hint = texts == 0 ? null : texts == n ? (texts == 1 ? 'By text' : 'By text, one each') : '${n - texts} in the app, $texts by text';
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t._side, t.space(t.desktopMenus ? 2 : 3), t._side, t.space(t.desktopMenus ? 2 : 3)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Primary(key: const ValueKey('invite-send'), label: label, icon: Lucide.send, enabled: plan.enabled, onPress: onSend),
        if (hint != null) ...[
          SizedBox(height: t.space(1) * 1.5),
          Text(hint, textAlign: TextAlign.center, style: pageText(t, t._lineSize, color: t.color('app-ink-3'))),
        ],
      ]),
    );
  }
}

/// Asked before any text goes (Matt's brief: "Send 3 invites by text?"): how many, the words each gets, Back and Send.
class _Ask extends StatelessWidget {
  const _Ask({required this.picked, required this.canText, required this.words, required this.sending, required this.onBack, required this.onSend});
  final List<InviteCandidate> picked;
  final bool canText;
  final String words;
  final bool sending;
  final VoidCallback onBack, onSend;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final plan = core.screenInvites([for (final c in picked) c.byText], sending);
    final texts = plan.texts;
    final friends = plan.friends;
    final question = canText ? 'Send ${texts == 1 ? 'an invite' : '$texts invites'} by text?' : 'Share the invite with ${texts == 1 ? picked[plan.first!].name : '$texts people'}?';
    final how = canText
        ? '${Sms.paired ? 'Sent from your phone' : 'From your number'}, one text each${friends > 0 ? ', and $friends ${friends == 1 ? 'friend' : 'friends'} invited in the app' : ''}. Once they set up Uplink, the invite will be waiting.'
        : 'This phone can\'t send texts: the share sheet opens with the invite written, for you to send.';
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t._side, t.space(t.desktopMenus ? 2 : 3), t._side, t.space(t.desktopMenus ? 2 : 3)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(question, key: const ValueKey('invite-ask'), style: pageText(t, t._nameSize, weight: 'bold', color: t.color('app-ink'))),
              SizedBox(height: t.space(1)),
              Text(how, style: pageText(t, t._lineSize, color: t.color('app-ink-2'), height: 1.4)),
              SizedBox(height: t.space(2)),
              // The words as they will arrive.
              Container(
                padding: EdgeInsets.all(t.space(t.desktopMenus ? 2 : 3)),
                decoration: BoxDecoration(color: t.color('app-paper'), borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : t.radius('lg')), border: Border.all(color: t.color('app-rule'))),
                child: Text(words, maxLines: 4, overflow: TextOverflow.ellipsis, style: pageText(t, t._lineSize, color: t.color('app-ink'), height: 1.4)),
              ),
            ]),
          ),
        ),
        SizedBox(height: t.space(t.desktopMenus ? 2 : 3)),
        Row(children: [
          Expanded(child: _Primary(key: const ValueKey('invite-back'), label: 'Back', quiet: true, enabled: !sending, onPress: onBack)),
          SizedBox(width: t.space(2)),
          Expanded(
            flex: 2,
            child: _Primary(key: const ValueKey('invite-confirm'), label: canText ? (texts == 1 ? 'Send text' : 'Send $texts texts') : 'Share invite', icon: canText ? Lucide.send : Lucide.share2, enabled: !sending, onPress: onSend),
          ),
        ]),
      ]),
    );
  }
}

/// The sheet's button: the page's ink, or quiet; Dial-Up's raised, sinking while pressed.
class _Primary extends StatelessWidget {
  const _Primary({super.key, required this.label, required this.enabled, required this.onPress, this.icon, this.quiet = false});
  final String label;
  final LucideIcon? icon;
  final bool enabled, quiet;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    return GlacierPressable(
      onPressed: enabled ? onPress : null,
      semanticLabel: label,
      builder: (context, state) {
        final off = !enabled;
        // Off: the kit's quiet disabled look (soft words on the paper's grey), not the dark button faded, which read as
        // on but muddy on a dark page (as the circle's invite sheet does).
        final ink = bevel ? (off ? DialupColors.of(t).disabled : DialupColors.of(t).onChrome) : t.color(off ? 'app-ink-3' : (quiet ? 'app-ink' : 'app-paper'));
        final words = Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[AppIcon(icon!, size: t.desktopMenus ? 14 : 16, wash: false, color: ink), SizedBox(width: t.space(2))],
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t._nameSize, weight: 'bold', color: ink))),
        ]);
        final inner = EdgeInsets.symmetric(vertical: t.desktopMenus ? t.space(1) + 2 : t.space(3), horizontal: t.space(3));
        if (bevel) return Bevel(style: state.pressed && !off ? BevelStyle.sunken : BevelStyle.raised, kind: BevelKind.button, padding: inner, child: words);
        final fill = off ? 'app-paper-3' : quiet ? (state.pressed ? 'app-paper-3' : 'app-paper') : (state.pressed ? 'app-ink-2' : 'app-ink');
        return Container(
          padding: inner,
          decoration: BoxDecoration(
            color: t.color(fill),
            borderRadius: BorderRadius.circular(t.radius('full')),
            border: quiet && !off ? Border.all(color: t.color('app-rule')) : null,
          ),
          child: words,
        );
      },
    );
  }
}
