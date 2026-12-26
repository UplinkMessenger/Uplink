import 'dart:async';

import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../common/boned.dart';
import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../friends/buddies.dart';
import '../../kit/settings_type.dart';
import '../../me/me.dart';
import '../../sms.dart';
import '../../stardust/pay_to_dm.dart';
import '../../stardust/stardust_here.dart';
import '../../stardust/stardust_v2.dart';
import '../../stardust/tips.dart' show newTipId;
import '../../store_build.dart';
import '../common/common.dart';
import 'profile.dart' show chainWarning;
import 'referral_page.dart' show InviteCodeCard, ReferralPage;
import 'username_friends.dart' show IntroductionsRow, openIntroductions;
import '../../kit/semantic_colors.dart';
import '../../l10n/words.dart';

/// Adding a friend by username, in a drawer from the Add button beside Contacts' search.
///
/// Without a username of your own the drawer asks for one first, there and then. With one, it looks up what is typed
/// as it is typed: someone who has that username shows with Add (or with where you already stand with them). The
/// server finds a username whole, not by its start: nobody can be listed by guessing letters.
///
/// Friends of friends, pressed in it, closes it (true) and opens over the page it was opened from.
Future<void> showAddFriendDrawer(BuildContext context, {Buddies? buddies, Me? me}) async {
  final introduce = await showPanel<bool>(context, (_) => AddFriendDrawer(buddies: buddies, me: me), slideMs: 240);
  if (introduce == true && context.mounted) await openIntroductions(context, buddies ?? Buddies.instance);
}

/// The round Add beside Contacts' search, as tall as the field.
class AddFriendButton extends StatelessWidget {
  const AddFriendButton({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final size = t.lenOf('2.5rem');
    return GlacierPressable(
      key: const ValueKey('add-friend'),
      onPressed: () => showAddFriendDrawer(context),
      semanticLabel: 'Add a friend',
      builder: (context, state) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2')),
        alignment: Alignment.center,
        child: AppIcon(Lucide.userPlus, size: 18, color: t.color('app-ink')),
      ),
    );
  }
}

/// The drawer itself: choosing a username where you have none, and otherwise the search and what it found.
class AddFriendDrawer extends StatefulWidget implements UsagePage {
  const AddFriendDrawer({super.key, this.buddies, this.me, this.pay});

  /// For a test or a picture; the app's own otherwise.
  final Buddies? buddies;
  final Me? me;
  final PayToDm? pay;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'drawer/add-friend';

  @override
  State<AddFriendDrawer> createState() => _AddFriendDrawerState();
}

class _AddFriendDrawerState extends State<AddFriendDrawer> {
  final _field = TextEditingController();
  Timer? _wait;
  String? _problem;
  bool _busy = false;

  /// The username looked up, and what was found; null while nothing whole is typed or the answer is coming.
  String? _looked;
  BuddyLookup? _found;
  // Each edit invalidates pending results immediately, including during the debounce.
  int _asked = 0;

  /// What the one found asks of someone new for a request to reach their Messages (Pay to DM me): 0 for nothing, or
  /// where Stardust isn't spent here.
  int _price = 0;

  /// Whether paying to reach someone is offered on this device: not on an iPhone, nor in a store build, and only where
  /// the relay holds payments.
  static bool get _paysHere => StardustHere.spends && !StoreBuild.on && StardustV2.instance.on;

  Buddies get _buddies => widget.buddies ?? Buddies.instance;
  Me get _me => widget.me ?? Me.instance;

  @override
  void dispose() {
    _wait?.cancel();
    _field.dispose();
    super.dispose();
  }

  /// The search field changed: a whole, well-formed username is looked up once typing has paused for 350 ms.
  void _typed(String _) {
    _wait?.cancel();
    final asked = ++_asked;
    setState(() {
      _problem = null;
      _looked = null;
      _found = null;
      _price = 0;
    });
    if (_me.username == null) return;
    final name = tidyHandle(_field.text);
    // A username here, or name@relay for someone on another relay (lib/net/home_record.dart).
    if (!Buddies.goodAddress(name)) return;
    // A name on another relay is not asked of anyone as it is typed (lib/friends/buddies.dart lookup says so at once):
    // only when Add is pressed.
    _wait = Timer(const Duration(milliseconds: 350), () => _look(name, asked));
  }

  Future<void> _look(String name, int asked) async {
    setState(() => _looked = name);
    try {
      final found = await _buddies.lookup(name);
      if (!mounted || asked != _asked) return;
      setState(() => _found = found);
      final id = found == BuddyLookup.someone ? _buddies.foundIdOf(name) : null;
      if (id != null && _paysHere) {
        final price = await (widget.pay ?? PayToDm.instance).priceOf(id);
        if (mounted && asked == _asked) setState(() => _price = price);
      }
    } catch (e) {
      if (!mounted || asked != _asked) return;
      setState(() {
        if (_found == null) _looked = null;
        _problem = '$e';
      });
    }
  }

  /// Takes the username typed as your own; the drawer turns to the search once it is yours.
  Future<void> _claim() async {
    if (_busy || Sms.followsPhone) return;
    final want = tidyHandle(_field.text);
    if (!Me.goodUsername(want)) {
      setState(() => _problem = '3 to 20 letters, digits or _, starting with a letter.');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await _me.claimUsername(want);
      if (!mounted) return;
      _field.clear();
      toast(context, 'You\'re @$want');
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Pays what [name] asks of someone new, to the relay's hold wallet, and asks them to be a friend with the payment's
  /// id: the request lands at the top of their Messages, and the Stardust comes back if they answer.
  Future<void> _payAndAsk(String name) async {
    if (_busy || name != _looked) return;
    final buddies = _buddies;
    final id = buddies.foundIdOf(name);
    if (id == null || _price <= 0) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    final pay = newTipId();
    try {
      await StardustV2.instance.payToReach(id, _price, pay);
    } on StardustSpendError catch (e) {
      if (mounted) setState(() => _problem = e.message);
      if (mounted) setState(() => _busy = false);
      return;
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
      if (mounted) setState(() => _busy = false);
      return;
    }
    // A committed payment still needs its request if the drawer has since closed.
    await _sendRequest(buddies, name, pay: pay);
  }

  /// Asks [name] to be a friend, or accepts where they asked first.
  Future<void> _add(String name) async {
    if (_busy || name != _looked) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    await _sendRequest(_buddies, name);
  }

  /// [pay] is the receipt for a paid request, or empty for a regular request.
  Future<void> _sendRequest(Buddies buddies, String name, {String pay = ''}) async {
    try {
      final b = await buddies.add(name, pay: pay);
      if (!mounted) return;
      if (buddies.unreached(b)) {
        // Found on their relay, but this app's relay couldn't pass the request to it.
        setState(() => _problem = addUnreachedWords(b.username, buddies.unreachedWhy(b)));
      } else {
        toast(context, b.state == 'yes' ? 'You and @${b.username} are friends' : 'Friend request sent to @${b.username}');
        chainWarning(context, b.username);
      }
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pad = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Align(
      alignment: panelAlignment(context),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), (keyboard > 0 ? keyboard : pad.bottom) + t.space(3)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: t.lenOf('30rem')),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(t.radius('xl')),
            child: ColoredBox(
              color: t.color('app-paper-2'),
              child: ListenableBuilder(
                listenable: Listenable.merge([_buddies, _me]),
                builder: (context, _) => Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(4), t.space(4), t.space(4)),
                  child: SingleChildScrollView(child: _me.username == null ? _username(t) : _search(t)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _title(Tokens t, String title, String about) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: pageText(t, t.fontSize('lg'), weight: 'semibold')),
        SizedBox(height: t.space(1)),
        Text(about, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'), height: 1.4)),
        SizedBox(height: t.space(3)),
      ]);

  Widget? _problemLine(Tokens t) => _problem == null
      ? null
      : Padding(
          padding: EdgeInsets.only(top: t.space(2)),
          child: Text(_problem!, style: pageText(t, t.fontSize('sm'), color: t.danger)),
        );

  /// First, a username of your own: friends find you by it, and know a request is yours.
  Widget _username(Tokens t) => Column(key: const ValueKey('choose-username'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title(t, 'Choose your username', 'Friends find you by it, and it shows on the requests you send. You can change it later in Settings › Me.'),
        Row(children: [
          Expanded(
            child: GlacierInput(
              key: const ValueKey('username-field'),
              controller: _field,
              placeholder: '@yourname'.t,
              ariaLabel: 'Your username',
              autoFocus: true,
              autoCorrect: false,
              autoCapitalize: TextCapitalization.none,
              size: GlacierFieldSize.md,
              onSubmitted: (_) => _claim(),
            ),
          ),
          SizedBox(width: t.space(2)),
          _Button(key: const ValueKey('claim-username'), label: _busy ? 'Saving…' : 'Save', filled: true, onPress: _busy || Sms.followsPhone ? null : _claim),
        ]),
        ?_problemLine(t),
      ]);

  /// Then, looking someone up by theirs.
  Widget _search(Tokens t) {
    final name = _looked;
    final known = name == null ? null : _buddies.all.where((b) => b.username == name).firstOrNull;
    Widget? result;
    if (name != null) {
      final request = known != null && _buddies.unreached(known) ? 'Friend request queued' : 'Friend request sent';
      final (sub, action) = switch (_found) {
        null => ('Looking…', null),
        BuddyLookup.nobody => ('Nobody has this username', null),
        BuddyLookup.you => ('That\'s you', null),
        // On another relay: nobody there is asked until Add is pressed, so nothing is known of them yet.
        BuddyLookup.elsewhere => switch (known?.state) {
            'yes' => ('Friends already', null),
            'asked' => (request, null),
            _ => ('On ${name.substring(name.indexOf('@') + 1)}: Add asks that relay', _Button(key: const ValueKey('add-found'), label: _busy ? 'Asking…' : 'Add', icon: Lucide.userPlus, filled: true, onPress: _busy ? null : () => _add(name))),
          },
        BuddyLookup.someone => switch (known?.state) {
            'yes' => ('Friends already', null),
            'asked' => (request, null),
            'invited' => ('Asked to be your friend', _Button(key: const ValueKey('add-found'), label: 'Accept', filled: true, onPress: _busy ? null : () => _add(name))),
            _ => (name.contains('@') ? 'On ${name.substring(name.indexOf('@') + 1)}' : 'On Uplink', _Button(key: const ValueKey('add-found'), label: _busy ? 'Asking…' : 'Add', icon: Lucide.userPlus, filled: true, onPress: _busy ? null : () => _add(name))),
          },
      };
      result = Padding(
        padding: EdgeInsets.only(top: t.space(3)),
        child: Row(children: [
          Avatar(people: [Person(address: '@$name', name: _found == BuddyLookup.someone ? name : null)], size: t.lenOf('2.5rem')),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(bareName(name), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'medium')),
              if (_found == null)
                BonedText('On Uplink', label: 'Looking…', style: pageText(t, t.fontSize('sm')))
              else
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
            ]),
          ),
          if (_found == null) ...[SizedBox(width: t.space(2)), Boned(child: _Button(label: 'Add', icon: Lucide.userPlus, filled: true, onPress: () {}))],
          if (action != null) ...[SizedBox(width: t.space(2)), action],
        ]),
      );
      if (_price > 0 && _found == BuddyLookup.someone && known == null && _paysHere) {
        result = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          result,
          Padding(
            padding: EdgeInsets.only(top: t.space(3)),
            child: Row(children: [
              Expanded(
                child: Text(payToReachWords(bareName(name), _price),
                    key: const ValueKey('pay-to-reach-hint'), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'), height: 1.4)),
              ),
              SizedBox(width: t.space(2)),
              _Button(key: const ValueKey('pay-to-reach'), label: _busy ? 'Paying…' : payToReachLabel(_price), mark: const StardustIcon(size: 16), onPress: _busy ? null : () => _payAndAsk(name)),
            ]),
          ),
        ]);
      }
    }
    return Column(key: const ValueKey('find-friend'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _title(t, 'Add a friend', addFriendWords()),
      GlacierSearchField(
        key: const ValueKey('find-friend-field'),
        controller: _field,
        placeholder: 'Search by @username'.t,
        size: GlacierFieldSize.md,
        autoFocus: true,
        autoCorrect: false,
        autoCapitalize: TextCapitalization.none,
        onValueChange: _typed,
      ),
      ?result,
      ?_problemLine(t),
      // The other ways to a friend, for whoever has no username to look up. Gone from the first letter, so that they
      // don't come back at every pause in the typing.
      if (_field.text.trim().isEmpty || _found == BuddyLookup.nobody) ...[
        if (_buddies.introductions.available && _buddies.friends.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: t.space(2)),
            child: IntroductionsRow(buddies: _buddies, onPress: () => Navigator.of(context).pop(true)),
          ),
        if (!StoreBuild.on)
          InviteCodeCard(onOpenPass: () {
            final nav = Navigator.of(context);
            nav.pop();
            unawaited(pushOn<void>(nav, nav.context, (_) => const ReferralPage()));
          }),
      ],
    ]);
  }
}

/// What is said under someone found who asks Stardust of someone new (Pay to DM me, lib/stardust/pay_to_dm.dart).
String payToReachWords(String name, int n) => '{name} asks {n} stardust for a request to reach their Messages. It comes back to you if they answer.'.tf({'name': name, 'n': '$n'});

/// The button that pays it and asks.
String payToReachLabel(int n) => 'Pay {n}'.tf({'n': '$n'});

/// What the add-friend drawer says above its field: how someone on another relay is found.
String addFriendWords() => 'For someone on another relay, type @name@their.relay'.t;

/// What is said when someone was found on another relay but this app's relay could not pass the request to theirs.
/// What is said where a request to someone on another relay could not be passed on: [why] as the relay said it where
/// it said (their relay refused it, or is holding too much), else that the two relays don't talk; and that the request
/// is kept and sent again by itself for two weeks.
String addUnreachedWords(String username, [String? why]) => 'Found @$username, but ${why ?? 'your relay doesn\'t pass messages to theirs yet'}. The request is kept, and sent again by itself for two weeks.';

class _Button extends StatelessWidget {
  const _Button({super.key, required this.label, this.icon, this.mark, this.filled = false, this.onPress});
  final String label;
  final LucideIcon? icon;
  final Widget? mark;
  final bool filled;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final off = onPress == null;
    return GlacierPressable(
      onPressed: onPress,
      semanticLabel: label,
      builder: (context, state) {
        final ground = filled ? t.color('app-ink') : t.color('app-paper-3');
        final ink = filled ? t.color('app-paper') : t.color('app-ink');
        return Opacity(
          opacity: off ? 0.5 : state.buttonOpacity(),
          child: Container(
            height: t.lenOf('2.5rem'),
            padding: EdgeInsets.symmetric(horizontal: t.space(4)),
            decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(t.lenOf('2.5rem'))),
            alignment: Alignment.center,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (mark != null || icon != null) ...[mark ?? AppIcon(icon!, size: 16, color: ink), SizedBox(width: t.space(1) + 2)],
              Text(label, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
            ]),
          ),
        );
      },
    );
  }
}
