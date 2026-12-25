import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../look/interaction_motion.dart';

import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../appearance/backgrounds.dart';
import '../../kit/settings_kit.dart';
import '../../friends/buddies.dart' show Buddies;
import '../../friends/friends.dart';
import '../../friends/groups.dart';
import '../../sms.dart';
import '../look/background_picker.dart';
import '../people/blocking.dart' show askBlockGhost, askUnblockGhost;
import '../common/boned.dart';
import '../common/common.dart';
import 'conversations.dart' show ConversationsScreen;
import '../account/encryption.dart';
import '../people/profile_card.dart' show FaceToProfile;
import '../account/safety_number_ui.dart';
import '../../friends/safety_number.dart';
import '../settings/export_ui.dart';
import '../../l10n/words.dart';

/// One conversation's own settings, from the cog at its top: who is in it, its background and the colour of
/// your bubbles in it, its encryption, and whether it is muted or pinned.
class ChatSettingsScreen extends StatefulWidget implements UsagePage {
  const ChatSettingsScreen({super.key, required this.thread, required this.people});
  final int thread;
  final List<Person> people;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'conversation/settings';

  @override
  State<ChatSettingsScreen> createState() => _ChatSettingsScreenState();
}

class _ChatSettingsScreenState extends State<ChatSettingsScreen> {
  /// Whether this is an RCS group Google Messages knows, whose name is everyone's.
  bool? _rcsGroup;
  bool _readConversation = false, _readPrivacy = false;
  int _request = 0;

  Conversation? _conversation;
  E2eState _e2e = const E2eState();

  /// The Friend row was pressed: asks, accepts, or (asked first) takes a request back or stops being friends.
  Future<void> _friend(Person who) async {
    final friends = Friends.instance;
    switch (_e2e.friend) {
      case '':
        await _changeFriend(() => friends.add(who.address), 'Friend request sent to ${who.label}');
      case 'invited':
        await _changeFriend(() => friends.accept(who.address), 'You and ${who.label} are friends');
      default:
        final friend = _e2e.isFriend;
        // An iPhone or a computer of its own sends no texts: nothing goes "as a text again" there.
        final stop = Sms.standalone ? 'Stop being friends with {name}?'.tf({'name': who.label}) : 'Stop being friends with ${who.label}? What you write to them goes as a text again.';
        showChoices(context, title: friend ? stop : 'Take back the friend request to ${who.label}?', choices: [
          Choice(friend ? 'Remove friend' : 'Take back', Lucide.userRound, () => _changeFriend(() => friends.remove(who.address)), danger: true),
        ]);
    }
  }

  Future<void> _changeFriend(Future<void> Function() change, [String? success]) async {
    try {
      await change();
      if (mounted && success != null) toast(context, success);
    } catch (e) {
      if (mounted) toast(context, e is StateError ? e.message : 'Couldn\'t update friendship.', tone: GlacierToastTone.danger);
    }
    // Re-read the phone even after a refusal. The local change and its
    // delivery to the other person can have different outcomes.
    if (mounted) await _load();
  }

  StreamSubscription<int>? _changes;

  /// The group of friends this conversation is, where it is one (lib/friends/groups.dart).
  Group? get _ghost => Groups.instance.ofThread(widget.thread);
  bool get _group => widget.people.length > 1 || _ghost != null || gmGroupOf(widget.people) != null;

  void _groupsChanged() {
    if (mounted) setState(() {});
  }

  /// A friend by username was added, removed or blocked (from this page's Block, say): where friendship stands is read
  /// again.
  void _buddiesChanged() {
    if (mounted) _load();
  }

  /// A member's row was pressed, by an admin: make them one too (or no longer), or take them out.
  void _member(Group g, GroupMember m) {
    showChoices(context, title: m.label, choices: [
      Choice(m.admin ? 'Remove as admin' : 'Make admin', Lucide.shieldCheck, () => _try(() => Groups.instance.setAdmin(g.id, m.id, !m.admin))),
      Choice('Remove from group', Lucide.userMinus, () => _try(() => Groups.instance.remove(g.id, m.id)), danger: true),
    ]);
  }

  /// Add people: the friends who are not in it yet.
  void _addPeople(Group g) {
    final inIt = {for (final m in g.members) Friends.digits(m.shown)};
    final can = Friends.instance.friends.where((f) => !inIt.contains(Friends.digits(f.address))).toList();
    if (can.isEmpty) {
      toast(context, 'Every friend of yours is in it already');
      return;
    }
    showChoices(context, title: 'Add a friend to ${g.title}', choices: [
      for (final f in can) Choice(f.person?.label ?? f.address, Lucide.userPlus, () => _try(() => Groups.instance.add(g.id, f.address))),
    ]);
  }

  /// Leave group, asked first.
  void _leave(Group g) {
    showChoices(context, title: 'Leave ${g.title}? Its conversation stays on this phone, and you can be added again.', choices: [
      Choice('Leave group', Lucide.logOut, () => _try(() => Groups.instance.leave(g.id)), danger: true),
    ]);
  }

  /// Makes a change to the group of friends, and says why in a toast where it is refused.
  Future<void> _try(Future<void> Function() change) async {
    try {
      await change();
    } catch (e) {
      if (mounted) toast(context, e is StateError ? e.message : 'Couldn\'t change the group', tone: GlacierToastTone.danger);
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
    _changes = Sms.instance.changes.stream.listen((_) => _load());
    Groups.instance.addListener(_groupsChanged);
    Buddies.instance.addListener(_buddiesChanged);
  }

  @override
  void dispose() {
    Groups.instance.removeListener(_groupsChanged);
    Buddies.instance.removeListener(_buddiesChanged);
    _changes?.cancel();
    super.dispose();
  }

  /// Reads the conversation again, whether it is an RCS group, and (one person only) where encryption and friendship
  /// stand with them. Run at the start and whenever the phone says something changed.
  Future<void> _load() async {
    // Refreshes keep the last answer on screen. A slow earlier read must
    // never overwrite the result of a switch the user has just changed.
    final request = ++_request;
    bool current() => mounted && request == _request;
    // All asked at once, each shown as it comes.
    await Future.wait([
      () async {
        try {
          // This one alone: the whole list is a long read on a phone with thousands.
          final c = await Sms.instance.conversation(widget.thread);
          if (current()) _conversation = c;
        } catch (_) {
          // Keep the last successful value or the ordinary empty state.
        } finally {
          if (current()) setState(() => _readConversation = true);
        }
      }(),
      // An RCS group's name is everyone's.
      if (_group)
        () async {
          final rcs = await Sms.instance.isRcsGroup(widget.thread);
          if (current() && rcs != _rcsGroup) setState(() => _rcsGroup = rcs);
        }(),
      if (!_group && widget.people.isNotEmpty)
        () async {
          try {
            final e = await Sms.instance.e2e(widget.people.first.address);
            if (current()) _e2e = e;
          } catch (_) {
            // The device may not support reading this state.
          } finally {
            if (current()) setState(() => _readPrivacy = true);
          }
        }(),
    ]);
  }

  // Respond to the press immediately, even over a slow paired connection.
  final _pending = <String, bool>{};
  final _presses = <String, int>{};

  Future<void> _flag(String name, bool on) async {
    final thread = widget.thread;
    final pin = name == 'pinned';
    final saving = _pending.containsKey(name);
    setState(() {
      _pending[name] = on;
      _presses[name] = (_presses[name] ?? 0) + 1;
    });
    if (pin) ConversationsScreen.live?.previewPin(thread, on);
    // Let the spring reverse immediately. Serialize writes per switch so
    // the last press wins even when the first reply takes a while.
    if (saving) return;
    var confirmedPin = _conversation?.pinned ?? !on;
    while (true) {
      final next = _pending[name]!;
      try {
        await Sms.instance.threadFlag(name, thread, next);
        if (pin) confirmedPin = next;
      } catch (_) {
        if (_pending[name] != next) continue;
        if (pin) ConversationsScreen.live?.previewPin(thread, confirmedPin);
        if (mounted) toast(context, 'Couldn’t save this setting.'.t, tone: GlacierToastTone.danger);
      }
      if (_pending[name] != next) continue;
      if (mounted) await _load();
      if (_pending[name] == next) break;
    }
    if (mounted) setState(() => _pending.remove(name));
  }

  Widget _switch(String name, bool? saved, String label) {
    final checked = _pending[name] ?? saved ?? false;
    final control = MotionCue(
      cue: Cue.settle,
      value: _presses[name] ?? 0,
      child: GlacierSwitch(
        checked: checked,
        onCheckedChange: (on) => _flag(name, on),
        ariaLabel: label,
      ),
    );
    return _readConversation ? control : BoneWhole(child: control);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    final thread = widget.thread;
    final people = widget.people;
    // A username can be copied, but it isn't a telephone number.
    bool copies(Person person) => Sms.remote || person.address.startsWith('@');
    final c = _conversation;
    final waiting = !_readConversation;
    final own = ChatBackground.own(app, thread);
    final ghost = _ghost;
    final title = ghost != null ? ghost.title : (people.isEmpty ? (c?.name ?? 'Conversation') : (c?.name ?? Conversation.peopleTitle(people)));
    // The Uplink friend a one-to-one conversation is with (an `@username` one): blocked from here as from their card.
    final withGhost = !_group && people.isNotEmpty && people.first.address.startsWith('@');
    final buddy = withGhost ? Buddies.instance.standingFor(people.first.address) : null;
    final blockedGhost = withGhost && buddy == null ? Buddies.instance.blockedFor(people.first.address) : null;
    // Friends (lib/friends/friends.dart): offered where both have the app and a relay server answers; where the two
    // already stand somewhere it is always said. Asked and answered on the phone, which holds the keys and the routes.
    final offersFriend = blockedGhost == null && !Sms.paired && (_e2e.friend.isNotEmpty || (Friends.instance.available && (_e2e.on || _e2e.offerable)));
    // Keys for texts are the phone's: a device of its own has none to show, and its friends' messages are always sealed
    // (the Friends row says so). With nothing left to show, no Privacy heading over nothing.
    final privacy = !_group && people.isNotEmpty && (!Sms.standalone || offersFriend || buddy != null || blockedGhost != null);
    return GlacierScope(
      attrs: const {'hue': 'indigo'},
      child: Builder(builder: (context) {
        final t = context.tokens;
        return SettingsPaneScope(
          finder: SettingsFinder(),
          child: GhostPage(
            title: 'Conversation settings',
            body: ListView(
              padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
              children: [
                Column(mainAxisSize: MainAxisSize.min, children: [
                  if (!_group && people.length == 1) FaceToProfile(address: people.first.address, child: Avatar(people: people, size: t.lenOf('4.5rem'))) else Avatar(people: people, size: t.lenOf('4.5rem')),
                  SizedBox(height: t.space(3)),
                  bonedWhile(waiting && people.isEmpty && ghost == null, label: 'Loading…',
                    Text(title, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xl'), weight: 'bold', color: t.color('app-ink')))),
                  if (_e2e.on) ...[
                    SizedBox(height: t.space(1)),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      AppIcon(Lucide.lock, size: 12, strokeWidth: 2.4, wash: false, color: t.color('app-ink-3')),
                      const SizedBox(width: 4),
                      Text(_e2e.isFriend ? (_e2e.verified ? 'Friend · verified' : 'Friend · encrypted') : (_e2e.verified ? 'Encrypted · verified' : 'Encrypted'), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
                    ]),
                  ],
                ]),
                SizedBox(height: t.space(5)),
                // A group can be given a name. It is this phone's own: a group text has nowhere to carry one. On a
                // computer it is asked of the phone, where the phone can (Sms.can).
                // A group of friends has a name every member sees, which its admins give it; its members, with who
                // is an admin; and, for an admin, adding a friend, making another admin and taking someone out.
                // Anyone can leave.
                if (ghost != null) ...[
                  if (ghost.amAdmin) ...[
                    PaneSection(title: 'Group name', footer: const Tr('Everyone in the group sees this name.'), children: [
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                        child: _GroupName(
                          key: ValueKey('shared-${ghost.name}'),
                          thread: thread,
                          name: ghost.name.isEmpty ? null : ghost.name,
                          people: people,
                          onSaved: _load,
                          save: (typed) => Groups.instance.rename(ghost.id, typed),
                        ),
                      ),
                    ]),
                    SizedBox(height: t.space(5)),
                  ],
                  PaneSection(
                    title: '${ghost.members.length} ${ghost.members.length == 1 ? 'member' : 'members'}',
                    footer: Text(ghost.gone ? 'You are no longer in this group.' : 'What is written here goes to each member over the internet, encrypted, never as a text.'),
                    children: [
                      for (final m in ghost.members)
                        SettingRow(
                          icon: AppIcon(m.admin ? Lucide.shieldCheck : Lucide.userRound, size: 18),
                          // As this phone knows them (GroupMember.shown), never the address the group's admin wrote.
                          label: m.label,
                          value: m.admin ? const Tr('Admin') : null,
                          hint: m.name != null && !m.me && !m.standIn ? Text(m.shown) : null,
                          pressIsMenu: true,
                          onPress: ghost.amAdmin && !m.me ? () => _member(ghost, m) : null,
                        ),
                      if (ghost.amAdmin) SettingRow(icon: const AppIcon(Lucide.userPlus, size: 18), label: 'Add people', onPress: () => _addPeople(ghost)),
                      if (!ghost.gone) SettingRow(icon: const AppIcon(Lucide.logOut, size: 18), label: 'Leave group', onPress: () => _leave(ghost)),
                    ],
                  ),
                  SizedBox(height: t.space(5)),
                ],
                if (ghost == null && _group && Sms.can('threadName')) ...[
                  bonedWhile(waiting || _rcsGroup == null, label: 'Loading the group', PaneSection(
                      title: 'Group name',
                      // An RCS group's name goes to everyone through Google Messages; a picture-message (MMS) group has no
                      // name of its own to share, so it is this phone's alone.
                      footer: Text(_rcsGroup == true ? 'Everyone in the group sees this name: it is renamed through Google Messages.' : 'Only you see this name. Picture-message (MMS) groups have no shared name, so the others see the group as they always have.'),
                      children: [
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                      child: BoneWhole(
                        child: _GroupName(key: ValueKey('name-${c?.name}'), thread: thread, name: c?.name, people: people, onSaved: _load),
                      ),
                    ),
                  ])),
                  SizedBox(height: t.space(5)),
                ],
                if (ghost == null) PaneSection(title: _group ? '${people.length} people' : 'Person', children: [
                  for (final p in people)
                    SettingRow(
                      icon: AppIcon(copies(p) ? Lucide.copy : Lucide.phone, size: 18),
                      label: p.label,
                      hint: p.name != null && p.name!.isNotEmpty ? Text(p.address) : null,
                      onPress: copies(p)
                          ? () async {
                              await Clipboard.setData(ClipboardData(text: p.address));
                              if (context.mounted) toast(context, p.address.startsWith('@') ? 'Copied' : 'Number copied');
                            }
                          : () => const MethodChannel('ghost_messaging/sms').invokeMethod('dial', {'address': p.address}),
                    ),
                ]),
                SizedBox(height: t.space(5)),
                PaneSection(
                  title: 'Look',
                  footer: Text(Sms.paired
                      ? 'For this conversation alone, on this computer. The phone keeps what it wears there.'
                      : 'For this conversation alone. Every other conversation keeps what it wears.'),
                  children: [
                    SettingRow(
                      icon: const AppIcon(Lucide.image, size: 18),
                      label: 'Chat background',
                      value: Text(own == null ? 'Same as every chat' : own.label),
                      onPress: () => push<void>(context, (_) => BackgroundPicker(thread: thread, who: _group ? null : (people.isEmpty ? null : people.first.label), people: people)),
                    ),
                    SettingRow(
                      icon: const AppIcon(Lucide.palette, size: 18),
                      label: 'Your bubbles here',
                      layout: SettingRowLayout.stacked,
                      control: BubbleSwatches(chosen: app.choice('bubble_$thread', ''), same: true, onPick: (id) => app.set('bubble_$thread', id)),
                    ),
                    SettingRowBox(child: BackgroundPreview(background: ChatBackground.of(app, thread), thread: thread)),
                  ],
                ),
                if (privacy) ...[
                  SizedBox(height: t.space(5)),
                  PaneSection(title: 'Privacy', children: [
                    if (!Sms.standalone) bonedWhile(!_readPrivacy, label: 'Loading…', SettingRow(
                      icon: AppIcon(_e2e.on ? (_e2e.verified ? Lucide.shieldCheck : Lucide.lock) : Lucide.keyRound, size: 18),
                      label: 'Encryption',
                      hint: Text(switch (_e2e.state) {
                        'on' when _e2e.plainWarning => 'On, but ${people.first.label}\'s last ${_e2e.plain == 1 ? 'text' : '${_e2e.plain} texts'} came without it. They may not be able to read what you send.${Sms.can('e2eOff') ? '' : ' It is turned off from the phone.'}',
                        'on' when !Sms.can('e2eOff') => _e2e.verified ? 'On, and the safety number is verified. It is turned off from the phone.' : 'On. It is turned off, and its safety number compared, from the phone.',
                        'on' => _e2e.verified ? 'On, and the safety number is verified.' : 'On. Compare the safety number to be sure nobody is in the middle.',
                        'pending' => _e2e.changed ? '${people.first.label} sent a NEW key. Review it before accepting.' : '${people.first.label} sent their key and waits for your yes.',
                        'offered' => 'Your key was sent. It starts when ${people.first.label} accepts.',
                        _ when !Sms.can('e2eOffer') => 'Off. It is turned on from the phone.',
                        _ => _e2e.hasGhost ? '${people.first.label} has Uplink too: your texts can go sealed so only your two phones read them.' : 'Off. It needs ${people.first.label} to have Uplink too.',
                      }),
                      // Keys are made, sent and agreed to by the phone that holds them: a computer asks it to (Sms.can), or shows
                      // where it stands where its phone's app is from before it could.
                      onPress: Sms.can('e2eOffer') ? () => showEncryptionChoices(context, people.first, _e2e, _load) : null,
                    )),
                    if (offersFriend)
                      SettingRow(
                        icon: AppIcon(_e2e.isFriend ? Lucide.userCheck : Lucide.userPlus, size: 18),
                        label: switch (_e2e.friend) { 'yes' => 'Friends', 'invited' => 'Accept friend request', 'want' || 'asked' => 'Friend request sent', _ => 'Add friend' },
                        hint: Text(switch (_e2e.friend) {
                          'yes' when Sms.standalone => 'What you write to {name} goes over the internet, sealed end to end. Tap to stop being friends.'.tf({'name': people.first.label}),
                          'yes' => 'What you write to ${people.first.label} goes over the internet, encrypted, and as a text only where it can\'t. Tap to stop being friends.',
                          'invited' => '${people.first.label} asked. Friends chat over the internet, encrypted, not by text.',
                          'want' || 'asked' => 'Waiting for ${people.first.label} to accept. Tap to take it back.',
                          _ => '${people.first.label} has Uplink too. Friends chat over the internet, encrypted, not by text.',
                        }),
                        onPress: () => _friend(people.first),
                      ),
                    // The safety number with a friend by username (docs/security/compromise-recovery.md, stage 0): sixty digits from
                    // both identity keys, compared in person or by scanning, and marked once they match.
                    if (buddy != null && Buddies.instance.me != null)
                      SettingRow(
                        key: const ValueKey('chat-safety-number'),
                        icon: AppIcon(SafetyNumber.verified(app, id: buddy.id, key: buddy.key) ? Lucide.shieldCheck : Lucide.hash, size: 18),
                        label: 'Safety number',
                        hint: Text(SafetyNumber.verified(app, id: buddy.id, key: buddy.key)
                            ? 'Verified: you compared it with {name}.'.tf({'name': people.first.label})
                            : 'Compare it with {name} to be sure nobody is in the middle.'.tf({'name': people.first.label})),
                        onPress: () => showFriendSafetyNumber(context, buddy, onChanged: () => setState(() {})),
                      ),
                    // Block (App Review 1.2): the friend this conversation is with, in one step, as from their card.
                    if (buddy != null)
                      SettingRow(
                        key: const ValueKey('chat-block'),
                        icon: const AppIcon(Lucide.ban, size: 18),
                        label: 'Block',
                        onPress: () => askBlockGhost(context, id: buddy.id, username: buddy.username, name: buddy.name, key: buddy.key),
                      ),
                    // Blocked from here or anywhere else: undone where it shows, as from Settings › Blocked.
                    if (blockedGhost != null)
                      SettingRow(
                        key: const ValueKey('chat-unblock'),
                        icon: const AppIcon(Lucide.ban, size: 18),
                        label: 'Unblock',
                        hint: Text('You blocked {name}: their friend requests and messages to you are dropped.'.tf({'name': people.first.label})),
                        onPress: () => askUnblockGhost(context, blockedGhost),
                      ),
                  ]),
                ],
                SizedBox(height: t.space(5)),
                PaneSection(title: 'This conversation', children: [
                  bonedWhile(waiting, label: 'Loading…', SettingRow(
                    icon: const AppIcon(GhostIcons.bellOff, size: 18),
                    label: 'Mute notifications',
                    hint: Text(Sms.paired ? 'On the phone: messages still arrive, quietly.' : 'Messages still arrive, quietly.'),
                    control: _switch('muted', c?.muted, 'Mute notifications'),
                  )),
                  bonedWhile(waiting, SettingRow(
                    icon: const AppIcon(Lucide.pin, size: 18),
                    label: 'Pin to top',
                    control: _switch('pinned', c?.pinned, 'Pin to top'),
                  )),
                  bonedWhile(waiting, SettingRow(
                    icon: AppIcon((c?.archived ?? false) ? Lucide.archiveRestore : Lucide.archive, size: 18),
                    label: (c?.archived ?? false) ? 'Move back to Messages' : 'Archive',
                    onPress: () async {
                      final to = !(c?.archived ?? false);
                      try {
                        await Sms.instance.archive(thread, to);
                      } catch (e) {
                        if (context.mounted) toast(context, 'Couldn\'t ${to ? 'archive' : 'unarchive'}: $e', tone: GlacierToastTone.danger);
                        return;
                      }
                      if (!mounted) return;
                      await _load();
                      if (context.mounted) toast(context, to ? 'Archived' : 'Moved back to Messages');
                    },
                  )),
                  // Export (GMFB-36): the whole conversation as a Markdown or JSON file, with its files if asked.
                  SettingRow(
                    icon: const AppIcon(Lucide.download, size: 18),
                    label: 'Export conversation',
                    hint: const Tr('Every message as Markdown or JSON, with its pictures and files if you like.'),
                    onPress: () => exportTexts(context, thread, c?.title ?? widget.people.map((p) => p.label).join(', '), widget.people),
                  ),
                ]),
              ],
            ),
          ),
        );
      }),
    );
  }
}

/// A group's name, typed: kept as the field is left or Enter is pressed; emptied, the group goes by its people's
/// names again.
class _GroupName extends StatefulWidget {
  const _GroupName({super.key, required this.thread, required this.name, required this.people, required this.onSaved, this.save});

  /// How the name is kept, where it is not this phone's own name for the conversation: a group of friends'.
  final Future<void> Function(String name)? save;
  final int thread;
  final String? name;
  final List<Person> people;
  final VoidCallback onSaved;

  @override
  State<_GroupName> createState() => _GroupNameState();
}

class _GroupNameState extends State<_GroupName> {
  late final _text = TextEditingController(text: widget.name ?? '');
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Done also blurs the editor. Submit a shared rename at most once.
    if (_saving || !mounted) return;
    final typed = _text.text.trim();
    if (typed == (widget.name ?? '')) return;
    setState(() => _saving = true);
    try {
      final own = widget.save;
      await (own != null ? own(typed) : Sms.instance.setThreadName(widget.thread, typed));
      if (!mounted) return;
      toast(context, typed.isEmpty ? 'Name removed' : 'Named $typed');
      widget.onSaved();
    } catch (_) {
      if (mounted) toast(context, 'Couldn\'t save the name', tone: GlacierToastTone.danger);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => GlacierInput(
        controller: _text,
        disabled: _saving,
        placeholder: Conversation.peopleTitle(widget.people),
        ariaLabel: 'Group name',
        size: GlacierFieldSize.md,
        onSubmitted: (_) => _save(),
        onBlur: _save,
      );
}
