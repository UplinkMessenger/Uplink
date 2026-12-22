/// Shared settings navigation, page presentation and search.
library;

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import 'motion/motion.dart';
import 'boned.dart';
import 'profile_card.dart' show ProfileFace;
import 'settings_hover.dart';
import 'interaction_motion.dart';
import '../art/app_icon.dart';
import '../art/plugin_icon.dart';
import '../dev/test_status.dart' show TestStatusStore;
import '../wallet/wallet.dart' show Wallet;
import '../analytics/analytics.dart';
import '../me/me.dart';
import '../app_state.dart';
import '../ai/qwen.dart';
import '../summaries.dart';
import '../appearance/backgrounds.dart' show lookCorner;
import '../effects.dart';
import '../friends/buddies.dart' show Buddies;
import '../kit/fold.dart';
import '../l10n/words.dart';
import '../kit/settings_kit.dart';
import '../kit/semantic_colors.dart';
import '../kit/graphite.dart';
import '../net/net.dart';
import '../market/market_state.dart' show MarketState;
import '../plugins/pack/pack.dart' show InstalledPlugins;
import '../plugins/plugin.dart' show SmsFacts;
import '../plugins/settings.dart' show pluginPagesGroup;
import '../sms.dart';
import 'common.dart' hide clock;
import 'nav_bar.dart';
import 'nav_style.dart';
import 'settings_panes.dart';
import 'shell.dart';
import 'watched.dart';
import '../store_build.dart';

/// What Settings shows that is not a choice of the person's: what Android has allowed, this phone's number, where
/// the app's update stands, who encryption is on with, the blocked numbers. Asked for as Settings opens and again
/// after anything changes it; the choices themselves are [app].
class SettingsModel extends ChangeNotifier {
  SettingsModel(this.app) : _developer = app.flag('dev_mode', fallback: false) {
    app.addListener(_chosen);
  }

  final AppState app;
  SmsStatus? status;
  String? ownNumber;
  UpdateState update = const UpdateState();
  List<E2eState> e2e = const [];

  /// A short name for this phone's encryption key; null until one is made (the first time a key is sent).
  String? myKey;
  List<Person> blocked = const [];
  int archived = 0;

  /// Ghost Keyboard is on this phone (and is the real one, by its certificate).
  bool keyboardHere = false;

  /// What can be seen of the texting app this one replaced, and of Android's store of texts.
  Arriving arriving = const Arriving();

  /// The computers this phone is paired with (android/.../Desk.kt), and whether Android lets the app use the network
  /// in deep sleep.
  List<Computer> computers = const [];
  bool unrestricted = false;

  /// Where this phone listens on the local network, for a computer that cannot find it by itself.
  List<String> phoneAddresses = const [];

  /// Whether picture messages can go from this phone, and how the last ones went (Settings › Android).
  MmsStatus mms = const MmsStatus();

  /// The app's own log of what went wrong (Settings › Developer): its lines, the newest last, and the report whole.
  /// Asked for once developer mode has been on, as that page is there only then.
  List<String> devLines = const [];
  String devReport = '';

  /// The model the pages of Settings that are open share, and how many of them hold it: the list of sections in
  /// the list's place and the page of one beside it (lib/ui/shell.dart) read the same answers, so what one changes
  /// the other shows.
  static SettingsModel? _shared;
  int _users = 0;

  /// The shared model for [app], started; [give] it back when done with it.
  static SettingsModel take(AppState app, {bool readPhone = true}) {
    final had = _shared;
    if (had != null && identical(had.app, app)) {
      had._users++;
      if (readPhone) had._startPhone();
      return had;
    }
    final made = SettingsModel(app)
      .._users = 1
      ..start(readPhone: readPhone);
    return _shared = made;
  }

  /// Done with it: the last to say so ends it.
  void give() {
    if (--_users > 0) return;
    if (identical(_shared, this)) _shared = null;
    dispose();
  }

  StreamSubscription<UpdateState>? _updates;
  StreamSubscription<int>? _changes;
  StreamSubscription<void>? _computers;
  List<Listenable> _watching = const [];
  Look? _look;
  InstalledPlugins? _installed;
  MarketState? _market;
  bool _gone = false;

  /// Presence shows plugin choices. Opening it directly doesn't need to
  /// query the phone or rebuild as each unrelated answer arrives.
  void start({bool readPhone = true}) {
    // The app's routes come and go on their own (lib/net/net.dart): Settings › Network is drawn again as they do.
    Net.instance.addListener(_say);
    // And as the direct route's devices and links change (Settings › Routes › Direct).
    Net.instance.direct.addListener(_say);
    // And as the first thing goes or comes by a route, and as what did is forgotten: Settings › Routes has its row for
    // Lately in between.
    _used = _usedNow;
    Net.instance.routesUsed.addListener(_sayUsed);
    Me.instance.addListener(_say);
    // The packs on this device (lib/plugins/pack): Settings › Developer's Plugins in development lists them, and the
    // search reads their switches.
    _installed = InstalledPlugins.instance..addListener(_say);
    // And the Marketplace's catalog: Plugins' line says how many updates wait there (lib/plugins/settings.dart).
    _market = MarketState.instance..addListener(_say);
    // And whatever the sections that come from outside are read from (a computer's link to its phone); what tells of
    // more than Settings shows, as what is shown of it changes.
    _watching = SettingsSources.followed;
    if (Qwen.canManageFiles) unawaited(Qwen.instance.look());
    for (final w in _watching) {
      w.addListener(_say);
    }
    _look = Look(Listenable.merge(compared), () => [..._facts(), _aged], _say);
    if (readPhone) _startPhone();
  }

  /// What tells of more than Settings shows, and what it shows of it: the linked networks and the assistants, of each
  /// message ([SettingsSources.add]'s `of`), and what makes summaries, of each one made and each step of a model's
  /// download, whose cards in Settings › Messages draw themselves again.
  static List<Listenable> get compared => [...SettingsSources.compared, Summaries.instance, Qwen.instance];
  List<Object?> _facts() => [...SettingsSources.facts(this), oldModelsKept];

  // The same model can later be shared by the index or another section.
  void _startPhone() {
    if (_updates != null) return;
    _updates = Sms.instance.updates.stream.listen((u) {
      _pending.remove('update');
      _unread.remove('update');
      update = u;
      _say();
    });
    _changes = Sms.instance.changes.stream.listen((_) => _changed());
    _computers = Sms.instance.computersChanged.stream.listen((_) {
      unawaited(_read('computers', Sms.instance.computers, (list) => computers = list, notify: true));
    });
    refresh();
  }

  /// Tells the listeners, unless the model has been let go: an answer may land after it has.
  void _say() {
    if (!_gone) notifyListeners();
  }

  /// Whether anything had gone or come by a route when the pages were last told to draw again. That is all they show of
  /// it: Lately, which shows what each message changes, draws itself again (routesLatelyPage).
  bool _used = false;
  static bool get _usedNow => Net.instance.board?.used.isNotEmpty ?? false;

  void _sayUsed() {
    if (_usedNow != _used) _say();
  }

  @override
  void notifyListeners() {
    _used = _usedNow;
    _shown = _shows;
    _said.clear();
    _toldAt = clock.now();
    _look?.drawn();
    super.notifyListeners();
  }

  /// What the pages show that the phone is asked for, or that its changes are the only word of: how it is reached, what
  /// it can do there, whether its texts are on, and the friends beside Me. With what is shown of the sources.
  List<Object?> get _shows => [
        status, ownNumber, update, e2e, myKey, blocked, archived, keyboardHere, arriving, computers, unrestricted, phoneAddresses, mms, devLines,
        Sms.calls, switch (Sms.calls) { CapableCalls(:final caps) => caps.join(' '), _ => null }, Sms.standalone, Sms.phoneTexts, Sms.textsOff,
        Buddies.instance.requests.length, Buddies.instance.shownFriends.length,
        ..._facts(),
      ];

  // That as it stood when the pages were last told to draw again, when that was, and what the rows drawn since say.
  List<Object?> _shown = const [];
  DateTime _toldAt = clock.now();
  final Map<String, (SettingsSection, String?)> _said = {};

  /// What [s]'s row says beside its name, for a row, a page or the search that shows it. Nobody tells of some of it (what
  /// is kept on a computer, the wallet's line), so it is asked again when the phone is, and at the news of what is
  /// [compared]: a computer without its phone may hear no other.
  String? said(SettingsSection s) => (_said[s.id] = (s, s.summary?.call(this))).$2;

  /// Whether the pages would be drawn otherwise now.
  bool get _otherwise => !_sameAnswer(_shows, _shown) || _aged;

  /// Whether a row says something else than it was drawn with. After a minute the pages are taken to, for the ages on them.
  bool get _aged => _said.values.any((row) => row.$1.summary?.call(this) != row.$2) || clock.now().difference(_toldAt).abs() >= const Duration(minutes: 1);

  /// What is being read for the first time, by [waiting]'s names.
  final Set<String> _unread = {};
  bool _readOnce = false;

  /// [what] (a name given in [refresh]) hasn't been read yet, and is being: its rows are drawn in bones (lib/ui/boned.dart)
  /// rather than as if there were none. False once it has answered or been refused, and for a model never started.
  bool waiting(String what) => _unread.contains(what);

  // A lifecycle refresh can start before the first read finishes. A stream
  // event can also supersede just one field, leaving the other reads useful.
  final Map<String, Object> _pending = {};

  Future<void> _read<T>(String name, Future<T> Function() read, void Function(T) apply, {bool notify = false}) async {
    final request = _pending[name] = Object();
    try {
      final value = await read();
      if (!_gone && _pending[name] == request) apply(value);
    } catch (_) {
      // Android can deny one setting independently of all the others.
    } finally {
      if (_pending[name] == request) {
        _pending.remove(name);
        if (_unread.remove(name) || notify) _say();
      }
    }
  }

  /// Whether developer mode has been on while Settings was open: its page stays when it is switched off there. The log is
  /// read as it is first switched on, in bones until it has been.
  bool _developer;

  void _chosen() {
    if (!_developer && app.flag('dev_mode', fallback: false)) {
      _developer = true;
      if (_updates != null) {
        _unread.add('log');
        refresh(quietly: true);
      }
    }
    notifyListeners();
  }

  /// When the phone was last asked for a change of its own, and the wait before it is asked for those since.
  DateTime _askedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _next;

  /// Something changed on the phone (a message, a receipt, a permission), and which of the answers it is in isn't said.
  /// They are asked for at once, and once more after half a second for all that changed meanwhile, as in a lively chat.
  void _changed() {
    if (_next != null) return;
    const apart = Duration(milliseconds: 500);
    final now = clock.now(), since = now.difference(_askedAt).abs();
    if (since < apart) {
      _next = Timer(apart - since, () {
        _next = null;
        _changed();
      });
      return;
    }
    _askedAt = now;
    refresh(quietly: true);
  }

  /// Asks the phone for all of it. The first time, each field is shown as it comes, without waiting for the slowest;
  /// from then on the pages are drawn again at the end. [quietly], for a change of the phone's own, only where they
  /// would be drawn otherwise: what was done here may be in none of the answers.
  Future<void> refresh({bool quietly = false}) async {
    final first = !_readOnce;
    _readOnce = true;
    Future<void> ask<T>(String name, Future<T> Function() read, void Function(T) apply) {
      if (first) _unread.add(name);
      return _read(name, read, apply);
    }

    final sms = Sms.instance;
    await Future.wait([
      ask('status', sms.status, (s) => SmsFacts.heardStatus(status = s)),
      ask('ownNumber', sms.ownNumber, (n) => ownNumber = n),
      ask('update', sms.update, (u) => update = u),
      ask('e2e', sms.e2eList, (list) => e2e = list),
      ask('myKey', sms.e2eMine, (key) => myKey = key),
      ask('blocked', sms.blockedNumbers, (list) => blocked = list),
      ask('keyboardHere', sms.keyboardHere, (here) => keyboardHere = here),
      ask('arriving', sms.arriving, (a) => arriving = a),
      ask('computers', sms.computers, (list) => computers = list),
      ask('unrestricted', sms.unrestrictedBattery, (allowed) => unrestricted = allowed),
      ask('phoneAddresses', sms.phoneAddresses, (list) => phoneAddresses = list),
      ask('mms', sms.mmsStatus, (s) => mms = s),
      if (_developer) ask('log', () => sms.devLogRead(appVersion), (log) {
        devLines = log.$1;
        devReport = log.$2;
      }),
      ask('archived', sms.archivedCount, (count) => archived = count),
    ]);
    if (!first && !_gone && (!quietly || _otherwise)) _say();
  }

  @override
  void dispose() {
    _gone = true;
    Net.instance.removeListener(_say);
    Net.instance.direct.removeListener(_say);
    Net.instance.routesUsed.removeListener(_sayUsed);
    Me.instance.removeListener(_say);
    _installed?.removeListener(_say);
    _market?.removeListener(_say);
    for (final w in _watching) {
      w.removeListener(_say);
    }
    _look?.dispose();
    app.removeListener(_chosen);
    _next?.cancel();
    _updates?.cancel();
    _changes?.cancel();
    _computers?.cancel();
    super.dispose();
  }
}

/// Whether [a] and [b] say the same: the phone's answers, which are made anew each time it is asked, by their fields.
bool _sameAnswer(Object? a, Object? b) => switch ((a, b)) {
      (final List<Object?> a, final List<Object?> b) => a.length == b.length && a.indexed.every((x) => _sameAnswer(x.$2, b[x.$1])),
      (final SmsStatus a, final SmsStatus b) => a.same(b),
      (final UpdateState a, final UpdateState b) => a.same(b),
      (final E2eState a, final E2eState b) => a.same(b),
      (final Person a, final Person b) => a.same(b),
      (final Arriving a, final Arriving b) => a.same(b),
      (final Computer a, final Computer b) => a.same(b),
      (final MmsStatus a, final MmsStatus b) => a.same(b),
      _ => a == b,
    };

/// What a section's summary says while what it is told from is still being read: its row draws a bar there.
const settingsWaiting = '\uE000';

/// Which kind of device a section is for. The phone and a computer share Settings and its pages; the few that are
/// about one of them alone say so, and are left out on the other.
enum SettingsWhere { everywhere, phone, computer }

/// Sections that come from outside the list in settings_panes.dart: a plugin's own page (lib/plugins/settings.dart),
/// a computer's own sections (lib/desktop/ui/desk_settings.dart), and whatever else has something to set. A source is
/// asked each time Settings is drawn, so what it gives can come and go (a plugin switched off takes its page with
/// it).
abstract final class SettingsSources {
  static final List<List<SettingsSection> Function()> _first = [];
  static final List<List<SettingsSection> Function()> _after = [];
  static final Map<List<SettingsSection> Function(), ({List<Listenable> watch, List<Object?> Function(SettingsModel model)? of})> _watch = {};

  /// Adds a source. Its sections follow the app's own, in the groups they name; [first] puts them before. Settings
  /// is drawn again whenever one of [watch] changes: what the source's rows and pages say is read from them. Where they
  /// tell of more than that (a network, of each message), [of] gives all that is read of them by a `when`, a `summary`
  /// or a page that doesn't draw itself again, and Settings is drawn again only when some of it is another.
  static void add(List<SettingsSection> Function() source, {bool first = false, List<Listenable> watch = const [], List<Object?> Function(SettingsModel model)? of}) {
    remove(source);
    (first ? _first : _after).add(source);
    if (watch.isNotEmpty || of != null) _watch[source] = (watch: watch, of: of);
  }

  static void remove(List<SettingsSection> Function() source) {
    _first.remove(source);
    _after.remove(source);
    _watch.remove(source);
  }

  /// What the sources' sections are read from: what Settings is drawn again for at each change ([followed]), and what
  /// it is for only where the [facts] differ ([compared]).
  static List<Listenable> get watched => [...followed, ...compared];
  static List<Listenable> get followed => [for (final w in _watch.values) if (w.of == null) ...w.watch];
  static List<Listenable> get compared => [for (final w in _watch.values) if (w.of != null) ...w.watch];
  static List<Object?> facts(SettingsModel model) => [for (final w in _watch.values) ...?w.of?.call(model)];

  /// [own], with every source's sections before and after it, and those not for this kind of device ([here]: a
  /// computer where the phone is reached through a link, a phone otherwise) left out.
  static List<SettingsSection> around(List<SettingsSection> own, {SettingsWhere? here}) {
    here ??= Sms.remote ? SettingsWhere.computer : SettingsWhere.phone;
    final all = [for (final source in _first) ...source(), ...own, for (final source in _after) ...source()];
    // Plugins at the very top of the list, above even a computer's own sections: the way to the Plugins page. The
    // plugins' own pages are last of all, by name, from
    // whichever source (GMFB-174): there are as many as the person has plugins on, and above the app's own they pushed
    // Me and the rest off the list's first screen.
    bool plugin(SettingsSection s) => s.group == 'plugins';
    bool page(SettingsSection s) => s.group == pluginPagesGroup;
    final pages = all.where(page).toList()..sort((a, b) => fold(a.label).compareTo(fold(b.label)));
    return [
      for (final s in [...all.where(plugin), ...all.where((s) => !plugin(s) && !page(s)), ...pages])
        if ((s.where == SettingsWhere.everywhere || s.where == here) && !StoreBuild.leavesOutSection(s.id)) s,
    ];
  }
}

/// One section: a row on the list and the page it opens.
@immutable
class SettingsSection {
  const SettingsSection({required this.id, required String label, required this.icon, required this.hue, required this.group, required this.page, this.summary, this.screen, this.where = SettingsWhere.everywhere, this.when, this.listed = true, this.entry, this.inside, this.apart = false}) : english = label;

  /// The section whose page it is drawn on, where it is a part of one (GMFB-112, tintin: "Settings - million options,
  /// remove things that aren't important, better sorting"; Matt: fold related sections into one page each): unlisted
  /// itself, opened by its id or found by a search on that page at its heading. Null for a section of its own.
  final String? inside;

  /// A part of [inside] that keeps a page of its own, reached by a row on [inside]'s: a long list (the languages, the
  /// blocked) or a screen of its own (Archived, the chat background).
  final bool apart;

  /// This section as a part of [parent]'s page ([inside], [apart]), unlisted.
  SettingsSection within(String parent, {bool apart = false}) => SettingsSection(id: id, label: english, icon: icon, hue: hue, group: group, page: page, summary: summary, screen: screen, where: where, when: when, listed: false, entry: entry, inside: parent, apart: apart);

  /// The kind of device it is for.
  final SettingsWhere where;

  /// Whether it is there at all, as the person's choices stand: a plugin's own section, while the plugin is on.
  /// Always, where not given.
  final bool Function(SettingsModel model)? when;

  final String id;

  /// Its name as written; [label] is it in the language drawn (lib/l10n/words.dart).
  final String english;
  String get label => english.t;
  final Widget icon;

  /// Its colour, by the names settings.css keeps (kit/settings_css.dart).
  final String hue;

  /// Rows with the same group share one card.
  final String group;

  /// The row's second line, read live.
  final String Function(SettingsModel model)? summary;

  /// Its page's cards.
  final List<Widget> Function(BuildContext context, SettingsModel model) page;

  /// A screen of its own in place of a page of cards: Archived, the chat background.
  final Widget Function(BuildContext context, SettingsModel model)? screen;

  /// Whether it has a row in Settings' list and the Settings ring's menu. One that is not (a network's page, which
  /// Connections leads to) is still opened by its id, and Settings' search still finds what is on it.
  final bool listed;

  /// What stands in Settings' list in place of its row, on a card of its own: the Plugins page's way in, a band in
  /// colour with the plugins' tiles on it. [open] opens it; [selected] is that its page is the
  /// one beside the list. A search's hit for it is a plain row, as every other section's.
  final Widget Function(BuildContext context, SettingsModel model, VoidCallback open, bool selected)? entry;
}

/// Open the first core destination, even when the plugin catalog comes first.
SettingsSection? settingsFirst(Iterable<SettingsSection> sections) => sections.where((s) => s.listed && s.group != 'plugins' && s.group != pluginPagesGroup).firstOrNull ?? sections.where((s) => s.listed).firstOrNull;

/// Whether [s] is in Settings on this device as [model] stands: for its kind of device, in this build, and its [when].
bool settingsHere(SettingsSection s, SettingsModel model) {
  final here = Sms.remote ? SettingsWhere.computer : SettingsWhere.phone;
  return (s.where == SettingsWhere.everywhere || s.where == here) && !StoreBuild.leavesOutSection(s.id) && (s.when?.call(model) ?? true);
}

/// Group visible parts into one destination. A part with [SettingsSection.apart]
/// keeps its own page and is reached through a row in the group.
SettingsSection settingsFolded({required String id, required String label, required Widget icon, required String hue, required String group, required List<SettingsSection> parts}) {
  List<SettingsSection> present(SettingsModel m) => [for (final p in parts) if (settingsHere(p, m)) p];
  final always = parts.isNotEmpty && parts.every((p) => p.where == SettingsWhere.everywhere && p.when == null && !StoreBuild.leavesOutSection(p.id));
  return SettingsSection(
    id: id,
    label: label,
    icon: icon,
    hue: hue,
    group: group,
    when: always ? null : (m) => present(m).isNotEmpty,
    summary: (m) => switch (id) {
      'you' => _profileName(),
      'alerts' when m.status?.notifications == false => 'Off in Android',
      _ => '',
    },
    page: (context, m) => settingsPartsPage(context, m, present(m), title: label),
  );
}

String _profileName() {
  final me = Me.instance;
  if (me.displayName.trim().isNotEmpty) return me.displayName;
  return me.username == null ? 'Set up your profile'.t : '@${me.username}';
}

/// Follow nested destinations such as Devices > This phone > Android.
String? settingsOwner(List<SettingsSection> sections, String? id) {
  final seen = <String>{};
  while (id != null && seen.add(id)) {
    final parent = sections.where((s) => s.id == id).firstOrNull?.inside;
    if (parent == null) break;
    id = parent;
  }
  return id;
}

List<Widget> settingsPartsPage(BuildContext context, SettingsModel model, List<SettingsSection> parts, {String? title}) {
  if (parts.length == 1 && !parts.single.apart && parts.single.screen == null) return parts.single.page(context, model);
  final out = <Widget>[];
  final rows = <SettingRow>[];
  String? heading;
  // Group only the links that survived the platform and permission checks.
  String? groupOf(SettingsSection part) => switch ((part.inside, part.id)) {
    ('about-app', 'language' || 'shortcuts' || 'kept') => 'Preferences'.t,
    ('about-app', _) => 'Uplink'.t,
    ('devices', 'computers' || 'phone' || 'rcs' || 'account-sessions') => 'Your devices'.t,
    ('devices', 'keyboard') => 'Keyboard'.t,
    ('devices', _) => 'Chat apps'.t,
    ('security', 'blocked' || 'pay-to-dm' || 'reports') => 'People & data'.t,
    ('network', _) => 'Services'.t,
    _ => null,
  };
  void rowsDone() {
    if (rows.isEmpty) return;
    final shortcuts = out.indexWhere((w) => w is SettingsActions);
    if (shortcuts >= 0 && parts.first.inside == 'you') {
      out[shortcuts] = SettingsActions([...(out[shortcuts] as SettingsActions).rows, ...rows]);
    } else if (parts.first.inside == 'network' && settingsDesktop(context.tokens) && out.length > 1 && out.last is PaneSection) {
      // The two short groups sit beside each other below the route controls.
      final diagnostics = out.removeLast();
      final services = PaneSection(title: heading, children: [...rows]);
      out.add(LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < 550) {
          return Column(children: [diagnostics, SizedBox(height: settingsSectionGap(context.tokens)), services]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: diagnostics), const SizedBox(width: 28), Expanded(child: services),
        ]);
      }));
    } else {
      out.add(PaneSection(title: heading, children: [...rows]));
    }
    rows.clear();
  }

  for (final p in parts) {
    if (p.apart || p.screen != null) {
      final group = groupOf(p);
      if (group != heading) rowsDone();
      heading = group;
      final summary = model.said(p) ?? '';
      final glyph = p.icon;
      final accent = settingsAccent(context.tokens, p.id);
      rows.add(SettingRow(
        key: ValueKey('settings-part-${p.id}'),
        icon: glyph is AppIcon && accent != null ? AppIcon(glyph.icon, color: accent, size: 18) : glyph,
        label: switch (p.id) {
          'about' || 'mac-about' || 'browser-about' => 'About Uplink'.t,
          'archived' => 'Archived chats'.t,
          _ => p.english,
        },
        value: summary.isEmpty ? null : summary == settingsWaiting ? BonedText(boneWords(12), label: null) : Text(translatedParts(summary), maxLines: 2, overflow: TextOverflow.ellipsis),
        onPress: () => push<void>(context, (context) => p.screen != null ? SettingsSeek(seek: null, child: Builder(builder: (context) => p.screen!(context, model))) : SectionPage(section: p, model: model)),
      ));
      continue;
    }
    rowsDone();
    final widgets = p.page(context, model);
    if (widgets.isEmpty) continue;
    // The first part already has the page header. Keep a search anchor
    // without inserting a second header or an empty gap before the preview.
    if (out.isEmpty || p.english == title || p.id == 'sounds' || p.id == 'receipts' || p.id == 'usage') {
      out.add(SettingsFindableMark(key: ValueKey('settings-part-${p.id}'), name: p.label, child: widgets.first));
      out.addAll(widgets.skip(1));
    } else {
      out.add(SettingsPartHeading(p.label, key: ValueKey('settings-part-${p.id}')));
      out.addAll(widgets);
    }
  }
  rowsDone();
  return out;
}

/// Where [s] is opened, with [seek]: a part drawn on another section's page ([SettingsSection.inside]) opens that page
/// at the setting, or at the part's heading; anything else, itself. [sections]: Settings' own, where they are at hand.
(SettingsSection, String?) settingsOpenedAt(SettingsSection s, SettingsModel model, String? seek, {List<SettingsSection>? sections}) {
  final inside = s.inside;
  if (inside == null || s.apart || s.screen != null) return (s, seek);
  final parent = (sections ?? settingsSections).where((p) => p.id == inside && settingsHere(p, model)).firstOrNull;
  if (parent == null) return (s, seek);
  // Alone on its page there is no heading: the page itself is the part.
  final first = s.id == 'me' || s.id == 'appearance' || s.id == 'messages' || s.id == 'notifications' ||
      s.id == 'security-switches' || s.id == 'routes-switches' || s.english == parent.english;
  return (parent, seek ?? (first ? null : s.id == 'privacy' ? 'Blocked'.t : s.label));
}

/// A part's name over its cards on a page folded from several (GMFB-112), found by a search or a link to the part.
class SettingsPartHeading extends StatelessWidget {
  const SettingsPartHeading(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SettingsFindableMark(
      name: label,
      child: settingsDesktop(t) ? Semantics(header: true, child: PaneCaps(label)) : Padding(
        padding: EdgeInsetsDirectional.only(start: t.space(2), end: t.space(2), top: t.space(2)),
        child: Semantics(header: true, child: Text(label, style: pageText(t, t.fontSize('lg'), weight: 'semibold', color: t.color('app-ink')))),
      ),
    );
  }
}

/// The setting a search found on a section that draws a screen of its own ([SettingsSection.screen]), for that screen
/// to show: the Plugins page opens the plugin of that name.
class SettingsSeek extends InheritedWidget {
  const SettingsSeek({super.key, required this.seek, required super.child});
  final String? seek;

  static String? of(BuildContext context) => context.getInheritedWidgetOfExactType<SettingsSeek>()?.seek;

  @override
  bool updateShouldNotify(SettingsSeek old) => old.seek != seek;
}

/// A section's page can play a message effect over itself (Effects): asked for from a row on it.
class EffectsHost extends InheritedWidget {
  const EffectsHost({super.key, required this.play, required super.child});
  final void Function(ScreenEffect effect) play;

  static EffectsHost? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<EffectsHost>();

  @override
  bool updateShouldNotify(EffectsHost old) => false;
}

/// Settings' home: a search field over the list of sections. While words are typed the list gives way to what they
/// find: sections and settings, each with where it is, opening there.
///
/// In the app's frame (lib/ui/shell.dart) it stands in the list's place, and a section's page opens in the pane:
/// over it on a phone, beside it in a window with room, where the first section is open from the start and the
/// row of the one open is marked. That is Ghost.md's Settings in a window.
/// With no frame round it (a test of the one screen) a section's page opens over it.
class SettingsScreen extends StatefulWidget implements UsagePage {
  const SettingsScreen({super.key});

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'settings';

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  SettingsModel? _model;
  String _query = '';

  /// What this page is drawn again for; and what it is only while words are typed ([SettingsModel.compared]), since the
  /// search reads the cards that draw themselves again too.
  Listenable? _watched, _compared;

  /// What the search has read of the sections and their pages, kept from one letter typed to the next, and the ids of
  /// those sections. Read again once something it was read from has changed ([_stale]).
  SettingsIndex? _index;
  List<String> _indexed = const [];

  void _stale() => _index = null;

  void _reread() {
    if (mounted && _query.trim().isNotEmpty) setState(_stale);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final model = _model ??= SettingsModel.take(AppState.of(context));
    _watched?.removeListener(_stale);
    // The wallet and the test results too: their lines here stand in bones until each has been read. And the language,
    // which the search's words are in.
    _watched = Listenable.merge([model, ?AppShell.maybeOf(context)?.settingsSection, Wallet.instance, TestStatusStore.instance, Words.instance])..addListener(_stale);
    _compared?.removeListener(_reread);
    _compared = Listenable.merge(SettingsModel.compared)..addListener(_reread);
    _stale();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watched?.removeListener(_stale);
    _compared?.removeListener(_reread);
    _model?.give();
    super.dispose();
  }

  /// What the words typed find among [sections].
  List<SettingsHit> _find(String query, SettingsModel model, List<SettingsSection> sections) {
    final ids = [for (final s in sections) s.id];
    if (!listEquals(ids, _indexed)) _stale();
    _indexed = ids;
    // With this page's own context: a change in what the pages read of the app round them makes the index stale too.
    return (_index ??= settingsIndex(context, model, sections)).search(query);
  }

  /// Back from one of Android's own pages (a permission, the default SMS app): what it allowed is asked again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _model?.refresh(quietly: true);
  }

  /// Opens a section: in the frame's pane where there is a frame, over this page where there is none. A hit on Plugins'
  /// own search page (every plugin's switch, on or off) carries its words as the seek, which alone makes it Discover in
  /// Plugins at that plugin (AppShellState.settings), on a phone as beside the list.
  void _open(SettingsSection s, {String? seek}) {
    (s, seek) = settingsOpenedAt(s, _model!, seek);
    // Keep the chosen plugin visible while folding the other extra rows.
    final app = _model!.app;
    if (s.group == pluginPagesGroup && app.flag('settings_all_plugins', fallback: false)) {
      app.setFlag('settings_all_plugins', false);
    }
    final shell = AppShell.maybeOf(context);
    if (shell != null) return shell.settings(s.id, seek);
    final model = _model!;
    push<void>(context, (context) => s.screen != null ? SettingsSeek(seek: seek, child: Builder(builder: (context) => s.screen!(context, model))) : SectionPage(section: s, model: model, seek: seek));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final model = _model!;
    final shell = AppShell.maybeOf(context);
    // Beside its page: the frame's list and pane are side by side.
    final beside = shell != null && AppShell.wideOf(context);
    return ListenableBuilder(
      listenable: _watched!,
      builder: (context, _) {
        final all = [for (final s in settingsSections) if (s.when?.call(model) ?? true) s];
        final sections = [for (final s in all) if (s.listed) s];
        final query = _query.trim();
        final hits = query.isEmpty ? const <SettingsHit>[] : _find(query, model, all);
        // A part open beside the list marks the section whose page it is on.
        final open = beside ? shell.settingsSection.value : null;
        final chosen = settingsOwner(all, open);
        final catalog = sections.where((s) => s.id == 'plugins').firstOrNull;
        // Beside the pane there is always a section in it: the first (settingsFirst), until another is pressed.
        final first = settingsFirst(sections);
        if (beside && chosen == null && first != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && shell.settingsOpen && shell.wide && shell.settingsSection.value == null) shell.settings(first.id);
          });
        }
        final actions = catalog == null ? const <Widget>[] : [
          SettingsCatalogAction(selected: chosen == catalog.id, onOpen: () => _open(catalog)),
        ];
        return GlacierScope(
          classes: settingsGraphite(t) ? const {'settingsGraphiteList'} : const {},
          child: GhostPage(
            title: 'Settings',
            titleWidget: SettingsTitle('Settings'.t, sidebar: true),
            onBack: beside ? shell.closeSettings : null,
            bigTitle: beside ? true : null,
            actions: actions,
            body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: GlacierSearchField(placeholder: 'Search settings'.t, size: beside ? GlacierFieldSize.sm : GlacierFieldSize.md, onValueChange: (v) => setState(() {
                  _query = v;
                  if (v.trim().isEmpty) _stale();
                })),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsetsDirectional.fromSTEB(9, 0, 9, MediaQuery.paddingOf(context).bottom + (beside && !AppShell.railOf(context) ? NavPill.clearance(t) : (AppShell.maybeOf(context) != null && NavStyle.of(AppState.of(context)).unified ? AppShell.pillRoom(context) + t.space(4) : t.space(8)))),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    if (query.isEmpty)
                      SettingsList(model: model, sections: sections.where((s) => s.id != 'plugins').toList(), chosen: chosen, beside: beside, onOpen: _open)
                    else if (hits.isEmpty)
                      Padding(
                        padding: EdgeInsets.all(t.space(4)),
                        child: Text('Nothing called “$query”.', textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
                      )
                    else
                      SettingsGroup(flat: true, rows: [
                        for (var i = 0; i < hits.length; i++)
                          SettingsSectionRow(
                            label: hits[i].setting ?? hits[i].section.label,
                            icon: hits[i].section.icon,
                            hue: hits[i].section.hue,
                            accent: settingsAccent(t, settingsOwner(all, hits[i].section.id)),
                            // Show the route back to the main list.
                            summary: <String>{
                              if (hits[i].section.inside != null) all.firstWhere((s) => s.id == settingsOwner(all, hits[i].section.id), orElse: () => hits[i].section).label,
                              if (hits[i].setting != null) hits[i].section.label,
                            }.join(' › '),
                            index: i,
                            chevron: !beside,
                            flat: true,
                            onPress: () => _open(hits[i].section, seek: hits[i].setting),
                          ),
                      ]),
                  ],
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

class SettingsCatalogAction extends StatelessWidget {
  const SettingsCatalogAction({super.key, required this.selected, required this.onOpen});
  final bool selected;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final updates = MarketState.instance.updates.length;
    final status = updates == 1 ? '1 update waiting'.t : '{n} updates waiting'.tf({'n': updates});
    return GlacierPressable(
      key: const ValueKey('settings-plugins'),
      onPressed: onOpen,
      semanticLabel: updates == 0 ? 'Plugins'.t : ['Plugins'.t, status].join(', '),
      builder: (_, state) => GlacierFocusRing(
        visible: state.focused, radius: 7, offset: -1,
        child: Container(
          constraints: BoxConstraints(minHeight: AppShell.wideOf(context) ? 34 : 44),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: selected || state.pressed ? t.color('app-paper-3') : state.hovered ? t.color('app-paper-2') : null,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(pluginIcon, size: 16, color: settingsAccent(t, 'plugins') ?? t.color('app-ink-2'), wash: false),
            const SizedBox(width: 6),
            Flexible(child: Text('Plugins'.t, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('.8125rem'), weight: 'medium'))),
            if (updates > 0) Text(' $updates', semanticsLabel: status, style: pageText(t, 12, weight: 'semibold')),
          ]),
        ),
      ),
    );
  }
}

/// A section's page: its cards, staggered in as Ghost Keyboard's arrive. Opened from a search with [seek], the
/// setting of that name is scrolled into view and lit once the page is drawn.
class SectionPage extends StatefulWidget {
  const SectionPage({super.key, required this.section, required this.model, this.seek});

  final SettingsSection section;
  final SettingsModel model;
  final String? seek;

  @override
  State<SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<SectionPage> {
  final _finder = SettingsFinder();
  final _effects = GlobalKey<EffectLayerState>();

  @override
  void initState() {
    super.initState();
    final seek = widget.seek;
    if (seek == null) return;
    // Two frames: one to build the page whole, one for it to be laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) => WidgetsBinding.instance.addPostFrameCallback((_) {
          final found = _finder.find(seek);
          if (found == null || !mounted) return;
          found.reveal();
        }));
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final model = widget.model;
    return GlacierScope(
      attrs: {'hue': section.hue, 'settings-section': section.inside ?? section.id},
      classes: settingsGraphite(context.tokens) ? const {'settingsGraphiteDetail'} : const {},
      child: ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          final t = context.tokens;
          model.said(section);
          return SettingsPaneScope(
            finder: _finder,
            whole: widget.seek != null,
            seeking: widget.seek,
            child: EffectsHost(
              play: (effect) => _effects.currentState?.play(effect, text: effectLabel(effect)),
              child: GhostPage(
                title: section.label,
                rule: true,
                titleWidget: Row(children: [
                  if (PaneRoot.beside(context) && AppShell.maybeOf(context) != null)
                    IconTap(icon: Lucide.panelLeft, size: 18, label: 'Toggle sidebar', onPressed: () => AppShell.maybeOf(context)?.toggleSide()),
                  Expanded(child: SettingsTitle(section.label)),
                ]),
                body: Stack(children: [
                  Positioned.fill(
                    child: ListView(
                      padding: EdgeInsetsDirectional.fromSTEB(settingsInset(t), settingsDesktop(t) ? 24 : t.space(2), settingsInset(t), t.space(8) + MediaQuery.paddingOf(context).bottom),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      children: [Center(child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 698),
                        child: Builder(builder: (context) => PaneBody(children: section.page(context, model))),
                      ))],
                    ),
                  ),
                  Positioned.fill(child: EffectLayer(key: _effects, style: pageText(t, 26, color: t.color('app-ink')))),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// One section's page by its [id]: what the frame puts in its pane for a row of Settings' list, and the way in
/// from outside Settings. [seek] is a setting on it to scroll to and light (a search found it).
class SettingsSectionScreen extends StatefulWidget implements UsagePage {
  const SettingsSectionScreen(this.id, {super.key, this.seek});
  final String id;
  final String? seek;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'settings/$id';

  @override
  State<SettingsSectionScreen> createState() => _SettingsSectionScreenState();
}

class _SettingsSectionScreenState extends State<SettingsSectionScreen> {
  SettingsModel? _model;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _model ??= SettingsModel.take(AppState.of(context), readPhone: widget.id != 'presence');
  }

  @override
  void didUpdateWidget(SettingsSectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id == 'presence' && widget.id != oldWidget.id) _model!._startPhone();
  }

  @override
  void dispose() {
    _model?.give();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = _model!;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final all = settingsSections;
        final section = [for (final s in all) if (s.id == widget.id && (s.when?.call(model) ?? true)) s].firstOrNull;
        // A section that is not here (another kind of device's, a plugin's that was switched off): Settings itself.
        // In the frame that is the list this page was opened from, so the page only has to go.
        if (section == null) {
          final shell = AppShell.maybeOf(context);
          if (shell == null) return const SettingsScreen();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && shell.settingsSection.value == widget.id) shell.settingsGone();
          });
          return ColoredBox(color: context.tokens.color('glacier-bg'), child: const SizedBox.expand());
        }
        if (section.screen != null) return SettingsSeek(seek: widget.seek, child: Builder(builder: (context) => section.screen!(context, model)));
        // A part of another section's page (GMFB-112) is that page, at the part.
        final (page, seek) = settingsOpenedAt(section, model, widget.seek, sections: all);
        return SectionPage(key: ValueKey('section-${page.id}-${seek ?? ''}'), section: page, model: model, seek: seek);
      },
    );
  }
}

/// The list of sections: Settings' home.
class SettingsList extends StatelessWidget {
  const SettingsList({super.key, required this.model, required this.sections, this.onOpen, this.chosen, this.beside = false});

  final SettingsModel model;
  final List<SettingsSection> sections;

  /// Asked to open a section; where not given, its page opens over the list.
  final ValueChanged<SettingsSection>? onOpen;

  /// The section whose page is shown beside the list, which its row is marked for.
  final String? chosen;

  /// A section's page is beside the list, not over it: a row leads nowhere else, so it has no chevron.
  final bool beside;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final groups = <String, List<SettingsSection>>{};
    for (final section in sections) {
      groups.putIfAbsent(section.group, () => []).add(section);
    }
    var index = 0;
    final expanded = model.app.flag('settings_all_plugins', fallback: false);
    void open(SettingsSection s) => onOpen != null ? onOpen!(s) : push<void>(context, (context) =>
        s.screen != null ? s.screen!(context, model) : SectionPage(section: s, model: model));
    Widget entry(SettingsSection section) {
      final selected = beside && section.id == chosen;
      final profile = section.id == 'you';
      return SettingsReveal(
        key: ValueKey('settings-nav-${section.id}'),
        shown: selected,
        foot: beside && !AppShell.railOf(context) ? NavPill.clearance(t) : 0,
        child: section.entry?.call(context, model, () => open(section), selected) ??
          SettingsSectionRow(
            label: section.label,
            icon: profile ? ProfileFace(name: Me.instance.displayName.isEmpty ? Me.instance.username ?? 'You'.t : Me.instance.displayName, picture: Me.instance.pictureSharp, size: 34) : section.icon,
            hue: section.hue,
            accent: settingsAccent(t, section.id),
            summary: profile || section.id == 'alerts' ? model.said(section) : null,
            badge: profile && Me.instance.unseen > 0 ? '${Me.instance.unseen}' : null,
            index: index++,
            selected: selected,
            chevron: !beside,
            flat: true,
            onPress: () => open(section),
          ),
      );
    }

    return TravelScope(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final MapEntry(key: name, value: group) in groups.entries) ...[
        if (name == pluginPagesGroup || name == 'preferences' || name == 'system')
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(10, 18, 10, 7),
            child: Row(children: [
              Expanded(child: name == pluginPagesGroup
                  ? const PaneCaps('Plugin settings', key: ValueKey('settings-plugins-heading'))
                  : PaneCaps(settingsGroupLabel(name))),
              if (name == pluginPagesGroup) Text('${group.length}', style: pageText(t, 11, color: t.color('app-ink-3'))),
            ]),
          ),
        for (final (i, s) in group.indexed)
          if (name != pluginPagesGroup || expanded || i < 3 || s.id == chosen) entry(s),
        if (name == pluginPagesGroup && group.length > 3)
          SettingsSectionRow(
            key: const ValueKey('settings-plugins-expand'), flat: true, chevron: false,
            label: expanded ? 'Show less'.t : 'Show all'.t,
            icon: RotatedBox(quarterTurns: expanded ? 2 : 0, child: AppIcon(settingsDesktop(t) ? settingsOutline(Lucide.chevronDown) : Lucide.chevronDown, size: 17, color: t.color('app-ink-3'))),
            index: index++, summary: null, hue: 'graphite',
            onPress: () => model.app.setFlag('settings_all_plugins', !expanded),
          ),
      ],
    ]));
  }
}

/// Scrolls its child into view when [shown] becomes true and the child is not wholly seen ([foot]: how much of
/// the list's end something stands over, which is not seen either).
class SettingsReveal extends StatefulWidget {
  const SettingsReveal({super.key, required this.shown, required this.child, this.foot = 0});
  final bool shown;
  final double foot;
  final Widget child;

  @override
  State<SettingsReveal> createState() => _SettingsRevealState();
}

class _SettingsRevealState extends State<SettingsReveal> {
  @override
  void initState() {
    super.initState();
    if (widget.shown) _reveal();
  }

  @override
  void didUpdateWidget(SettingsReveal old) {
    super.didUpdateWidget(old);
    if (widget.shown && !old.shown) _reveal();
  }

  /// Scrolls the list, once this frame is laid out, so the row is seen whole.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final box = context.findRenderObject();
        final position = Scrollable.maybeOf(context)?.position;
        if (box is! RenderBox || !box.attached || position == null) return;
        final viewport = RenderAbstractViewport.maybeOf(box);
        if (viewport == null) return;
        // Where the list would stand with the row's top at its top, and with the row's foot at its foot.
        final top = viewport.getOffsetToReveal(box, 0).offset, foot = viewport.getOffsetToReveal(box, 1).offset + widget.foot;
        // Seen whole already (a press on it): nothing moves.
        if (position.pixels <= top && position.pixels >= foot) return;
        final t = context.tokens;
        Scrollable.ensureVisible(context, alignment: 0.5, duration: t.graphite || t.reducedMotion ? Duration.zero : const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
      });

  @override
  Widget build(BuildContext context) => widget.child;
}

/// `.settingsScreen__group`: rows sharing one card, a hairline between them. The Marketplace's list's too.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.rows, this.flat = false});
  final List<Widget> rows;

  /// Ruled down the side beside a page: no card, the rows flat on the side's tone with no line between them, each a
  /// card of its own when filled ([SettingsSectionRow.flat]), as the conversations' are.
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hairline = t.len('glacier-hairline');
    final rule = t.color('app-rule');
    if (flat) {
      return GlacierScope(
        classes: const {'settingsScreen__group'},
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: rows),
      );
    }
    // Under Uplink's own look a card is barely off the page, a hairline round it (`--app-card-line: hairline`).
    final lined = t.raw('app-card-line')?.trim() == 'hairline';
    return GlacierScope(
      classes: const {'settingsScreen__group'},
      child: Container(
        foregroundDecoration: lined ? BoxDecoration(borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-card-rule'), width: hairline)) : null,
        child: ClipRRect(
        borderRadius: BorderRadius.circular(t.radius('lg')),
        child: ColoredBox(
          color: t.color('app-paper-2'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rows.length; i++)
                i == 0 ? rows[i] : DecoratedBox(decoration: BoxDecoration(border: Border(top: BorderSide(color: rule, width: hairline))), child: Padding(padding: EdgeInsets.only(top: hairline), child: rows[i])),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

/// `.settingsScreen__row`: the section's chip in its colour, its name and a line under it, and a chevron. Plugins'
/// page draws its sections with it (lib/ui/market/marketplace_screen.dart).
class SettingsSectionRow extends StatelessWidget {
  const SettingsSectionRow({super.key, required this.label, required this.icon, required this.hue, required this.summary, required this.index, required this.onPress, this.selected = false, this.chevron = true, this.danger = false, this.summaryDanger = false, this.flat = false, this.badge, this.accent});

  /// Sidebar and search rows share static hover and selection colours.
  final bool flat;
  final bool danger;

  final String label;
  final Widget icon;
  final String hue;
  final String? summary;
  final int index;
  final VoidCallback onPress;

  /// Its line is something to act on, in the danger tone: My submissions' "1 needs changes".
  final bool summaryDanger;
  final String? badge;
  final Color? accent;

  /// Its page is the one shown beside the list.
  final bool selected;

  /// Whether it leads somewhere else (a page over the list); beside its page it does not.
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = t.space(3);
    if (flat) return _navigation(context, t);
    final chip = t.lenOf('1.85rem');
    final hasSummary = summary != null && summary!.isNotEmpty;
    return SettingsRise(
      index: index,
      child: GlacierPressable(
        onPressed: onPress,
        semanticLabel: label,
        builder: (context, state) => settingsRowSurface(
          context, state,
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: t.lenOf('3.5rem')),
            child: Padding(
              padding: EdgeInsets.all(gap),
              child: Row(
                children: [
                  GlacierScope(
                    attrs: {'hue': hue},
                    child: Builder(
                      builder: (context) {
                        final hued = context.tokens;
                        return Container(
                          width: chip,
                          height: chip,
                          decoration: BoxDecoration(color: settingsHueWash(hued), borderRadius: BorderRadius.circular(t.lenOf('0.55rem'))),
                          alignment: Alignment.center,
                          child: ExcludeSemantics(child: IconTheme.merge(data: IconThemeData(color: settingsHue(hued)), child: icon)),
                        );
                      },
                    ),
                  ),
                  SizedBox(width: gap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(label, style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink'))),
                        if (hasSummary) ...[
                          SizedBox(height: t.lenOf('0.1rem')),
                          if (summary == settingsWaiting)
                            BonedText(boneWords(18, label.length), label: null, style: pageText(t, t.fontSize('sm')))
                          else
                            Text(translatedParts(summary!), maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color(summaryDanger ? 'app-danger' : 'app-ink-3'))),
                        ],
                      ],
                    ),
                  ),
                  if (chevron) ...[SizedBox(width: gap), ExcludeSemantics(child: SettingsIcon(SettingsGlyph.chevronRight, size: 18, color: t.color('app-ink-4')))],
                ],
              ),
            ),
          ),
          selected: selected,
        ),
      ),
    );
  }

  Widget _navigation(BuildContext context, Tokens t) {
    final item = icon;
    final avatar = item is ProfileFace;
    final accent = danger || avatar ? null : this.accent;
    final glyph = item is AppIcon
        ? SizedBox.square(
            dimension: 18,
            child: Center(child: AppIcon(settingsDesktop(t) ? settingsOutline(item.icon) : item.icon,
                color: accent == null ? null : settingsIconInk(t, accent), size: 17, wash: false, strokeWidth: 1.8)),
          )
        : item;
    final ink = danger ? t.danger : t.color('app-ink');
    final secondary = danger ? t.danger : t.color('app-ink-3');
    final radius = settingsDesktop(t) ? 7.0 : lookCorner(t, '0.4375rem');
    final desktop = t.attrs['platform'] == 'desktop';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Semantics(
        selected: selected,
        child: GlacierPressable(
          onPressed: onPress,
          builder: (context, state) {
            final active = selected || state.pressed;
            final highlighted = active || state.hovered;
            return GlacierFocusRing(
              visible: state.focused, radius: radius, offset: -1,
              child: TravelMark(on: selected, color: t.color('app-paper-3'), radius: radius, child: ClipRRect(
                borderRadius: BorderRadius.circular(radius),
                child: SettingsHover(
                  // Pressed, it keeps the hover's tone: the chosen one's comes to it from the row it was on.
                  hovered: highlighted && !selected, active: false,
                  color: settingsGraphite(t) ? t.colorOf('var(--app-row-hover, #212123)') : t.color('app-paper-2'),
                  child: Container(
                    foregroundDecoration: t.rowMark(selected, radius),
                    constraints: BoxConstraints(minHeight: avatar ? 54 : desktop ? 40 : 48),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Row(children: [
                      ExcludeSemantics(child: IconTheme.merge(
                        data: IconThemeData(color: highlighted ? ink : secondary),
                        // Keep custom plugin artwork in the same slot as standard glyphs.
                        child: accent == null ? glyph : Container(
                          width: 28, height: 28,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: accent.withValues(alpha: selected ? .24 : .15)),
                          child: glyph,
                        ),
                      ).onActivation(context, ControlEffect.settings, active)),
                      const SizedBox(width: 11),
                      Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(label, style: pageText(t, t.lenOf(desktop ? '0.875rem' : '0.9375rem'),
                          color: highlighted || avatar || danger ? ink : t.color('app-ink-2'), weight: selected || avatar ? 'semibold' : 'medium')),
                        if (summary?.isNotEmpty == true)
                          Text(summary!, style: pageText(t, t.lenOf('0.75rem'), color: secondary), maxLines: 2, overflow: TextOverflow.ellipsis),
                      ])),
                      if (badge != null) Padding(
                        padding: const EdgeInsetsDirectional.only(start: 6),
                        child: Text(badge!, textDirection: TextDirection.ltr, style: pageText(t, 12, weight: 'semibold', color: ink)),
                      ),
                      if (chevron) ExcludeSemantics(child: SettingsIcon(SettingsGlyph.chevronRight, size: 15, color: secondary)),
                    ]),
                  ),
                ),
              )),
            );
          },
        ),
      ),
    );
  }
}

// --- the search -------------------------------------------------------------------------------------------------------
// Ghost Keyboard's settings_search.dart: nothing is listed by hand. The index is read off the pages themselves (each
// is a list of the kit's cards and rows, which say their own names), so a setting is found the day it is added.

final RegExp _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// How many times words have been split so far ([_words]): counted for test/perf_audit6_settings_test.dart.
@visibleForTesting
int settingsWordSplits = 0;

/// [text] as its words, folded for matching: letters and numbers kept, everything else a gap.
List<String> _words(String text) {
  settingsWordSplits++;
  return fold(text).split(_notWord).where((w) => w.isNotEmpty).toList();
}

/// Every word of [query] starts a word of [text].
bool settingsMatch(String query, String text) {
  final want = _words(query);
  return want.isNotEmpty && _starts(want, _words(text));
}

/// Every one of [want] starts one of [have].
bool _starts(List<String> want, List<String> have) => want.every((w) => have.any((h) => h.startsWith(w)));

/// One thing found: a section, or a setting on its page.
class SettingsHit {
  const SettingsHit(this.section, {this.setting});
  final SettingsSection section;

  /// The setting found on the section's page, as the page names it; null when the section itself was found.
  final String? setting;
}

/// What a page draws that can be looked for: each card's title, each row's label with its hint. A card is found by
/// its title alone: what its footnote says is about its rows, which are found themselves.
List<(String, String)> pageEntries(List<Widget> widgets) {
  final out = <(String, String)>[];
  String textOf(Widget? w) => w is Tr ? w.words.t : (w is Text ? (w.data ?? '') : '');
  void walk(Widget w) {
    if (w is PaneSection) {
      if ((w.title ?? '').isNotEmpty) out.add((w.title!.t, ''));
      for (final c in w.children) {
        walk(c);
      }
    } else if (w is SettingRow) {
      out.add((w.label.t, textOf(w.hint)));
    } else if (w is PaneHero) {
      out.add((w.title.t, textOf(w.meta)));
    } else if (w is PaneLive) {
      walk(w.cards());
    } else if (w is Column) {
      w.children.forEach(walk);
    } else if (w is PaneFindable) {
      out.addAll((w as PaneFindable).findable);
    }
  }

  for (final w in widgets) {
    walk(w);
  }
  return out;
}

/// What can be found, with the words it is found by split once for every letter typed.
class _Findable {
  _Findable(this.hit, String text, {this.duplicate = false}) : words = _words(text);
  final SettingsHit hit;
  final List<String> words;

  /// A part named as the page it is drawn on, which that name finds instead: this, only by what else it says.
  final bool duplicate;

  /// Its name, which ranks it: folded, and as words.
  late final String name = fold(hit.setting ?? hit.section.label);
  late final List<String> nameWords = _words(name);
}

/// Everything the search can find ([settingsIndex]): sections, then settings, each in the order they stand.
class SettingsIndex {
  SettingsIndex._(this._all);
  final List<_Findable> _all;

  /// Rank exact names and prefixes above matches in hints and state lines.
  List<SettingsHit> search(String query, {int limit = 40}) {
    final want = _words(query);
    if (want.isEmpty) return [];
    final ranked = List.generate(4, (_) => <SettingsHit>[]);
    final needle = fold(query.trim());
    for (final f in _all) {
      if (!_starts(want, f.words) || (f.duplicate && _starts(want, f.nameWords))) continue;
      final rank = f.name == needle ? 0 : f.name.startsWith(needle) ? 1 : _starts(want, f.nameWords) ? 2 : 3;
      ranked[rank].add(f.hit);
    }
    return ranked.expand((group) => group).take(limit).toList();
  }
}

/// What [query] finds in [sections], read for it alone; the search field keeps its index for all that is typed.
List<SettingsHit> searchSettings(BuildContext context, SettingsModel model, List<SettingsSection> sections, String query, {int limit = 40}) =>
    settingsIndex(context, model, sections).search(query, limit: limit);

/// Reads [sections] and their pages for the search.
/// Include the page name so "notifications preview" finds the switch.
SettingsIndex settingsIndex(BuildContext context, SettingsModel model, List<SettingsSection> sections) {
  final found = <_Findable>[];
  final settings = <_Findable>[];
  final seen = <String>{};
  // A section folded from parts (GMFB-112) is found by its name; what is on its page, by its parts', each found where
  // it is.
  final folded = {for (final s in sections) ?s.inside};
  final destinations = {for (final s in sections) s.id: s};
  // Shortcut rows are also destinations. Prefer a direct search result.
  const shortcuts = {'background', 'emoji-effects', 'emoji', 'effects', 'plugin-quiet', 'android-alerts', 'message-marks', 'rcs'};
  final direct = {for (final s in sections) if (shortcuts.contains(s.id)) s.label};
  for (final s in sections) {
    // A network that is a plugin, on, has its page in Settings (GMFB-174): found there, not again at the page
    // Connections leads to.
    if (s.id.startsWith('inbox-') && destinations.containsKey('plugin-net${s.id.substring(6)}')) continue;
    final alias = switch (s.id) {
      'voice' => 'voice and video',
      'friends-joining' => 'Friends joining'.t,
      'about' || 'mac-about' || 'browser-about' => 'About Uplink'.t,
      _ => '',
    };
    final duplicate = !s.apart && destinations[s.inside]?.label == s.label;
    found.add(_Findable(SettingsHit(s), '${s.label} $alias ${model.said(s) ?? ''}', duplicate: duplicate));
    // The combined emoji page uses the two original, searchable routes.
    if (s.id == 'emoji-effects' || (folded.contains(s.id) && s.id != 'developer' && s.id != 'voice')) continue;
    // A section with a screen of its own is searched by its page too, which is empty for most (Archived), and for
    // the Plugins page is every plugin by name: a hit opens the screen at it ([SettingsSeek]).
    for (final (label, detail) in pageEntries(s.page(context, model))) {
      if (label == s.label || (s.inside != null && direct.contains(label)) || !seen.add('${s.id}|$label')) continue;
      settings.add(_Findable(SettingsHit(s, setting: label), '$label $detail ${s.label}'));
    }
  }
  return SettingsIndex._([...found, ...settings]);
}

/// [settingsMatch] of one [query] against many texts: the query is split into its words once.
bool Function(String text) settingsMatcher(String query) {
  final want = _words(query);
  if (want.isEmpty) return (_) => false;
  return (text) {
    final have = _words(text);
    return want.every((w) => have.any((h) => h.startsWith(w)));
  };
}
