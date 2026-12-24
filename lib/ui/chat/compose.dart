import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../common/boned.dart';
import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../inbox/inbox.dart';
import '../../inbox/people.dart' show Reach;
import '../../kit/settings_type.dart';
import '../../sms.dart';
import '../common/common.dart';
import '../dialup/dialup.dart';
import '../inbox/inbox_ui.dart' show inboxMark;
import '../people/person_reach.dart' show openReach;
import '../people/people_lookup.dart';
import '../shell/shell.dart';
import 'thread.dart';

/// A new message: who it is to (contacts as they are typed, or a number), then the conversation with them.
///
/// What is typed also finds people on the networks signed in (GMFB-61, Matt, Android 0.12.25: "I'd like to be able to
/// lookup contacts from connected platforms to start new chats for example slack or telegram"): each under the
/// phone's own, named with its network and its mark, and a press opens the chat with them there
/// ([InboxNetwork.findPeople], [InboxNetwork.chatWith]). Only while nobody is chosen: a text to several people has no
/// place for someone on another network.
class ComposeScreen extends StatefulWidget implements UsagePage {
  const ComposeScreen({super.key, this.addresses = const [], this.body});
  final List<String> addresses;
  final String? body;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'new/message';

  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  final List<Person> _to = [];
  List<String>? _opening;
  final _field = TextEditingController();
  final _focus = FocusNode();
  // The contacts found for what is typed, as the phone answers them.
  List<Map<String, String?>> _matches = const [];
  // The people found on the networks signed in, a network after another, and the searches begun: an answer to an
  // older one is dropped.
  List<InboxContact> _onNetworks = const [];
  int _asked = 0;

  /// The phone's contacts have answered once (none is only said then), and networks still being asked for what is typed.
  bool _read = false;
  int _waiting = 0;
  Timer? _debounce;

  /// The most people shown from one network: the list is the phone's first.
  static const _mostEach = 6;

  @override
  void initState() {
    super.initState();
    for (final a in widget.addresses) {
      if (_to.any((p) => p.address == a)) continue;
      final recipient = Person(address: a);
      _to.add(recipient);
      unawaited(_label(recipient));
    }
    _search('');
  }

  /// Contact names arrive after the chips. Never relabel a removed or
  /// re-added recipient, and keep the supplied address if lookup fails.
  Future<void> _label(Person recipient) async {
    final Person contact;
    try {
      contact = await Sms.instance.contact(recipient.address);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final index = _to.indexOf(recipient);
    if (index == -1) return;
    setState(() => _to[index] = Person(
      address: recipient.address, name: contact.name, photo: contact.photo, business: contact.business,
    ));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Looks contacts up for [q], once typing has paused for 120 ms: the phone's, and each network's people.
  void _search(String q) {
    _debounce?.cancel();
    final asked = ++_asked;
    _debounce = Timer(const Duration(milliseconds: 120), () async {
      unawaited(_searchNetworks(q, asked));
      final found = await Sms.instance.searchContacts(q).catchError((Object _) => const <Map<String, String?>>[]);
      // Only the newest search's: a slow answer to an older one took its place.
      if (mounted && asked == _asked) {
        setState(() {
          _matches = found;
          _read = true;
        });
      }
    });
  }

  /// The people [q] finds on every network signed in, each asked on its own: one that fails or is slow holds up
  /// nobody else's. Nobody for nothing typed.
  Future<void> _searchNetworks(String q, int asked) async {
    final networks = q.trim().isEmpty ? const <InboxNetwork>[] : Inbox.instance.ready;
    // Each network's people are shown as they come, in the networks' own order: they were all held back for the slowest,
    // up to eight seconds.
    final found = List<List<InboxContact>>.filled(networks.length, const []);
    if (mounted && asked == _asked) {
      setState(() {
        _onNetworks = const [];
        _waiting = networks.length;
      });
    }
    await Future.wait([
      for (final (i, n) in networks.indexed)
        n.findPeople(q).timeout(const Duration(seconds: 8)).then((list) => list.take(_mostEach).toList(), onError: (Object _) => const <InboxContact>[]).then((list) {
          if (!mounted || asked != _asked) return;
          found[i] = list;
          setState(() {
            _onNetworks = [for (final l in found) ...l];
            _waiting--;
          });
        }),
    ]);
  }

  /// The chat with [c] on its network, made there where there is none yet (lib/ui/people/person_reach.dart).
  void _openOn(InboxContact c) => unawaited(openReach(context, c.name, Reach.on(c)));

  /// What is typed can be written to as it stands: a phone number (three or more digits and their punctuation) or an
  /// email address.
  bool get _typedNumber {
    final q = _field.text.trim();
    return (RegExp(r'^[+()\-\s0-9.]+$').hasMatch(q) && RegExp(r'\d').allMatches(q).length >= 3) ||
        RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(q);
  }

  /// Adds [p] to who it is to (once), and clears the field for the next.
  void _add(Person p) {
    if (!_to.any((x) => x.address == p.address)) setState(() => _to.add(p));
    _field.clear();
    _search('');
    _focus.requestFocus();
  }

  /// On to the conversation with the people chosen (a number still in the field among them), carrying the draft.
  Future<void> _next() async {
    if (_typedNumber) _add(Person(address: _field.text.trim()));
    if (_to.isEmpty) return;
    final addresses = _to.map((p) => p.address).toList();
    if (listEquals(_opening, addresses)) return;
    _opening = addresses;
    final query = _field.text;
    bool current() => identical(_opening, addresses) && _field.text == query &&
        listEquals(addresses, [for (final p in _to) p.address]);
    final int thread;
    try {
      thread = await Sms.instance.threadFor(addresses);
      if (!mounted || !current()) return;
    } catch (_) {
      if (mounted && current()) toast(context, "Couldn't open the conversation. Try again.", tone: GlacierToastTone.danger);
      return;
    } finally {
      if (identical(_opening, addresses)) _opening = null;
    }
    if (!mounted) return;
    final recipients = List<Person>.of(_to);
    // In the app's frame the conversation takes this page's place in the pane, and the list marks it.
    final shell = AppShell.maybeOf(context);
    if (shell != null) return shell.openThread(thread, recipients, draft: widget.body);
    Navigator.of(context).pushReplacement(PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (context, _, _) => ThreadScreen(thread: thread, people: recipients, draft: widget.body),
      transitionsBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gutter = t.space(4);
    final ready = _to.isNotEmpty || _typedNumber;
    // Dial-Up: Next is one of the era's raised buttons on the title bar, and the field a white box sunk into the page.
    final dialup = isBevelChrome(t);
    return GhostPage(
      title: 'New message',
      actions: [
        if (dialup)
          RetroButton(onPressed: ready ? _next : null, label: 'Next', faceHeight: 32, minFaceWidth: 64)
        else
        Padding(
          padding: EdgeInsetsDirectional.only(end: t.space(2)),
          child: GlacierPressable(
            onPressed: ready ? _next : null,
            builder: (context, state) => Container(
              padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
              decoration: BoxDecoration(color: t.color(ready ? (state.pressed ? 'app-ink-2' : 'app-ink') : 'app-paper-3'), borderRadius: BorderRadius.circular(t.lenOf('1.2rem'))),
              child: Text('Next', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color(ready ? 'app-paper' : 'app-ink-3'))),
            ),
          ),
        ),
      ],
      body: _face(dialup, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(gutter, 0, gutter, t.space(2)),
          child: Wrap(
            spacing: t.space(2),
            runSpacing: t.space(2),
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final p in _to)
                GlacierPressable(
                  onPressed: () => setState(() => _to.remove(p)),
                  semanticLabel: 'Remove ${p.label}',
                  builder: (context, state) => Container(
                    padding: EdgeInsetsDirectional.fromSTEB(t.space(1), t.space(1), t.space(3), t.space(1)),
                    decoration: BoxDecoration(color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'), borderRadius: BorderRadius.circular(dialup ? 0 : t.lenOf('1rem'))),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Avatar(people: [p], size: t.lenOf('1.5rem')),
                      SizedBox(width: t.space(2)),
                      Text(p.label, style: pageText(t, t.fontSize('sm'), weight: 'medium')),
                      SizedBox(width: t.space(1)),
                      AppIcon(Lucide.x, size: 14, color: t.color('app-ink-3'), wash: false),
                    ]),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(gutter, 0, gutter, t.space(2)),
          child: _well(dialup, GlacierInput(
            controller: _field,
            focusNode: _focus,
            autoFocus: true,
            placeholder: _to.isEmpty ? 'Name or number' : 'Add someone else',
            ariaLabel: 'To',
            size: GlacierFieldSize.md,
            inputMode: TextInputType.text,
            enterKeyHint: TextInputAction.next,
            autoCorrect: false,
            onChange: (v) { setState(() {}); _search(v); },
            onSubmitted: (_) => _typedNumber ? _add(Person(address: _field.text.trim())) : _next(),
          )),
        ),
        if (_to.isEmpty) PeopleLookup(query: _field.text, open: _openOn),
        Expanded(
          child: Builder(builder: (context) {
            final items = <WidgetBuilder>[];
            final indexByKey = <Key, int>{};
            void add(WidgetBuilder build, {Key? key}) {
              if (key != null) indexByKey[key] = items.length;
              items.add(build);
            }
            if (_typedNumber) {
              final address = _field.text.trim();
              add((_) => _ContactRow(
                person: Person(address: address),
                line: 'Send to $address',
                onPress: () => _add(Person(address: address)),
              ));
            }
            for (final c in _matches) {
              add((_) => _ContactRow(
                person: Person(address: c['address'] ?? '', name: c['name'], photo: c['photo']),
                line: [c['label'], c['address']].where((s) => s != null && s.isNotEmpty).join(' · '),
                onPress: () => _add(Person(address: c['address'] ?? '', name: c['name'], photo: c['photo'])),
              ));
            }
            // People on the networks signed in (GMFB-61), while nobody is chosen yet.
            if (_to.isEmpty) {
              for (final c in _onNetworks) {
                if (Inbox.instance.named(c.network) case final n?) {
                  final key = ValueKey(c.key);
                  add((_) => _ContactRow(
                    key: key,
                    // Named by their id there, so their presence is found (Avatar), as Contacts does.
                    person: Person(address: '${c.network}:${c.id}', name: c.name, photo: c.avatar),
                    line: [n.name, c.workspaceName, c.handle ?? c.number].where((s) => s != null && s.isNotEmpty).join(' · '),
                    mark: inboxMark(n, size: 18),
                    onPress: () => _openOn(c),
                  ), key: key);
                }
              }
            }
            // What is still being looked for: the phone's contacts at first, then a row for each network not yet heard.
            if (!_read || (_to.isEmpty && _waiting > 0)) {
              add((_) => BonedList(
                label: 'Loading',
                count: _read ? _waiting : 12,
                row: (context, i) => _ContactRow(
                  person: Person(address: '', name: boneWords(13, i)),
                  line: boneWords(20, i + 2),
                  mark: _read ? const AppIcon(Lucide.messageSquare, size: 18) : null,
                  onPress: null,
                ),
              ));
            }
            return _results(dialup, _typedNumber || _matches.isNotEmpty || (_to.isEmpty && _onNetworks.isNotEmpty), gutter, ListView.builder(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.only(bottom: t.space(4)),
              itemCount: items.length,
              findChildIndexCallback: (key) => indexByKey[key],
              itemBuilder: (context, i) => items[i](context),
            ));
          }),
        ),
      ])),
    );
  }
}

Widget _well(bool dialup, Widget field) => dialup ? DialupWell(child: field) : field;

/// Dial-Up's page is the window's silver face, with white only in its wells, as every other Dial-Up page has it: this
/// one was plain white to the bottom edge under its sunken field.
Widget _face(bool dialup, Widget body) => dialup ? Builder(builder: (context) => ColoredBox(color: DialupColors.of(context.tokens).chrome, child: body)) : body;

/// The people found, in a white well sunk into Dial-Up's face (as the Chat List's rows are) while there are any.
Widget _results(bool dialup, bool any, double gutter, Widget list) =>
    dialup && any ? Padding(padding: EdgeInsetsDirectional.fromSTEB(gutter, 0, gutter, gutter), child: Sunken(child: list)) : list;

/// One person found: their face, their name, and [line] under it.
class _ContactRow extends StatelessWidget {
  const _ContactRow({super.key, required this.person, required this.line, required this.onPress, this.mark});
  final Person person;
  final String line;
  final VoidCallback? onPress;

  /// The mark of the network they are on, at the row's end, for someone found there.
  final Widget? mark;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      onPressed: onPress,
      builder: (context, state) => insetRow(t, state, vertical: t.space(2) + 2,
        child: Row(children: [
          Avatar(people: [person], size: t.lenOf('2.5rem')),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(person.name ?? person.address, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'medium')),
              if (person.name != null || line.isNotEmpty)
                Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
            ]),
          ),
          if (mark != null) ...[SizedBox(width: t.space(2)), mark!],
        ]),
      ),
    );
  }
}
