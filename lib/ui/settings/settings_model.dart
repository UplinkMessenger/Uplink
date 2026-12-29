/// Shared settings state model, section types, and section page host.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../ai/qwen.dart';
import '../../app_state.dart';
import '../../app_version.dart';
import '../../art/app_icon.dart';
import '../../chat/effects.dart';
import '../../friends/buddies.dart' show Buddies;
import '../../kit/fold.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../market/market_state.dart' show MarketState;
import '../../me/me.dart';
import '../../net/net.dart';
import '../../plugins/pack/pack.dart' show InstalledPlugins;
import '../../plugins/plugin.dart' show SmsFacts;
import '../../plugins/settings.dart' show pluginPagesGroup;
import '../../sms.dart';
import '../../store_build.dart';
import '../../ai/summaries.dart';
import '../common/boned.dart';
import '../common/common.dart' hide clock;
import '../shell/shell.dart';
import '../calls/watched.dart';

export '../../app_version.dart' show appVersion;

/// Whether a device that needs no model of its own still keeps some from before: Messages has a card to remove them.
bool get oldModelsKept => core.settingsOldModels(
  canRun: Qwen.deviceRunsIt,
  manages: Qwen.canManageFiles,
  files: [for (final model in QwenModel.values) settingsDownload(model)],
);

core.SettingsDownload settingsDownload(QwenModel model) =>
    (state: Qwen.instance.stateOf(model).name, partial: Qwen.instance.partialBytes(model));

/// Opens a settings section by [id], optionally scrolling to [seek].
typedef OpenSettingsSection = void Function(BuildContext context, SettingsModel model, String id, {String? seek});

/// What Settings shows that is not a choice of the person's: what Android has allowed, this phone's number, where
/// the app's update stands, who encryption is on with, the blocked numbers. Asked for as Settings opens and again
/// after anything changes it; the choices themselves are [app].
class SettingsModel extends ChangeNotifier {
  SettingsModel(this.app) : _reads = core.settingsReader(app.flag('dev_mode', fallback: false)) {
    app.addListener(_chosen);
  }

  final AppState app;

  // Only cache the device rule and matching positions. A section with the
  // same id can arrive with a different visibility check or page factory.
  final _eligible = <(String, SettingsWhere, bool, bool), bool>{};
  List<String> _ids = const [];
  final _named = <String, List<int>>{};

  List<int> _positions(List<SettingsSection> all, String id) {
    final ids = [for (final s in all) s.id];
    if (!listEquals(_ids, ids)) {
      _ids = ids;
      _named.clear();
    }
    return _named[id] ??= core.inspectionNamed(ids, id);
  }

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
  /// the list's place and the page of one beside it (lib/ui/shell/shell.dart) read the same answers, so what one changes
  /// the other shows.
  static SettingsModel? _shared;
  int _users = 0;

  /// The shared model for [app], started; [give] it back when done with it.
  static SettingsModel take(AppState app, {bool readPhone = true}) {
    final had = _shared;
    if (had != null && identical(had.app, app)) {
      had._users++;
      if (readPhone) had.startPhone();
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
    if (readPhone) startPhone();
  }

  /// What tells of more than Settings shows, and what it shows of it: the linked networks and the assistants, of each
  /// message ([SettingsSources.add]'s `of`), and what makes summaries, of each one made and each step of a model's
  /// download, whose cards in Settings › Messages draw themselves again.
  static List<Listenable> get compared => [...SettingsSources.compared, Summaries.instance, Qwen.instance];
  List<Object?>? _drawingFacts;
  List<Object?> _facts() => _drawingFacts ?? [...SettingsSources.facts(this), oldModelsKept];

  // The same model can later be shared by the index or another section.
  void startPhone() {
    if (_updates != null) return;
    _updates = Sms.instance.updates.stream.listen((u) {
      _reads = core.settingsReadResult(state: _reads, name: 'update').next;
      update = u;
      _say();
    });
    _changes = Sms.instance.changes.stream.listen((_) => _changed());
    _computers = Sms.instance.computersChanged.stream.listen((_) {
      unawaited(_read(core.SettingsReadEvent.computers));
    });
    refresh();
  }

  /// Tells the listeners, unless the model has been let go: an answer may land after it has.
  void _say() {
    if (!_gone) notifyListeners();
  }

  // A batch of phone replies often resolves together. Apply every reply in
  // order, but take one snapshot of the networks, models and rows for them.
  // A slow permission or paired-device lookup gets its own notification.
  bool _answerQueued = false;

  void _answered() {
    if (_answerQueued) return;
    _answerQueued = true;
    scheduleMicrotask(() {
      if (_answerQueued) _say();
    });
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
    _answerQueued = false;
    _used = _usedNow;
    // Both the phone comparison and the watched-source comparison need
    // the same snapshot. Release it before callbacks can change anything.
    _drawingFacts = _facts();
    try {
      _shown = _shows;
      _said.clear();
      _toldAt = clock.now();
      _look?.drawn();
    } finally {
      _drawingFacts = null;
    }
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
  bool get _aged => _said.values.any((row) => row.$1.summary?.call(this) != row.$2) || core.settingsAged(clock.now().difference(_toldAt).inMicroseconds);

  core.SettingsReads _reads;

  // Opening another section often produces the same sequence of answers.
  // Reuse only the core's bookkeeping for each question, never a phone
  // value. A refresh, reordered reply or live event can change any of the
  // pending rounds even when the question name is unchanged.
  static final _replies = <String, ({core.SettingsReads before, int round, core.SettingsReadResult result})>{};

  core.SettingsReadResult _reply(String name, int round) {
    final previous = _replies[name];
    if (previous != null && previous.round == round) {
      final before = previous.before;
      if (before.round == _reads.round && before.started == _reads.started && before.developer == _reads.developer &&
          listEquals(before.pending, _reads.pending) && listEquals(before.waiting, _reads.waiting)) {
        return previous.result;
      }
    }
    final result = core.settingsReadResult(state: _reads, name: name, round: round);
    _replies[name] = (before: _reads, round: round, result: result);
    return result;
  }

  /// A refused answer also ends the initial wait.
  bool waiting(String what) => core.pageItem(_reads.waiting, what) != null;

  void _chosen() {
    unawaited(_read(core.SettingsReadEvent.preferences, quietly: true));
    notifyListeners();
  }

  /// When the phone was last asked for a change of its own, and the wait before it is asked for those since.
  DateTime _askedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _next;

  /// Something changed on the phone (a message, a receipt, a permission), and which of the answers it is in isn't said.
  /// They are asked for at once, and once more after half a second for all that changed meanwhile, as in a lively chat.
  void _changed() {
    if (_next != null) return;
    final now = clock.now();
    final delay = core.settingsRefresh(now.difference(_askedAt).inMilliseconds);
    if (delay > 0) {
      _next = Timer(Duration(milliseconds: delay), () {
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
  Future<void> refresh({bool quietly = false}) => _read(core.SettingsReadEvent.refresh, quietly: quietly);

  Future<void> _read(core.SettingsReadEvent event, {bool quietly = false}) async {
    final plan = core.settingsReadPlan(
      state: _reads, event: event, developer: app.flag('dev_mode', fallback: false), phone: _updates != null,
    );
    _reads = plan.next;
    if (plan.requests.isEmpty) return;

    Future<void> ask<T>(String name, Future<T> Function() read, void Function(T) apply) async {
      late final T value;
      var answered = false;
      try {
        value = await read();
        answered = true;
      } catch (_) {
        // Android can deny one setting independently of all the others.
      }
      if (_gone) return;
      final result = _reply(name, plan.next.round);
      _reads = result.next;
      if (result.accept && answered) apply(value);
      if (result.notify) _answered();
    }

    final sms = Sms.instance;
    final requests = <String, Future<void> Function()>{
      'status': () => ask('status', sms.status, (s) => SmsFacts.heardStatus(status = s)),
      'ownNumber': () => ask('ownNumber', sms.ownNumber, (n) => ownNumber = n),
      'update': () => ask('update', sms.update, (u) => update = u),
      'e2e': () => ask('e2e', sms.e2eList, (list) => e2e = list),
      'myKey': () => ask('myKey', sms.e2eMine, (key) => myKey = key),
      'blocked': () => ask('blocked', sms.blockedNumbers, (list) => blocked = list),
      'keyboardHere': () => ask('keyboardHere', sms.keyboardHere, (here) => keyboardHere = here),
      'arriving': () => ask('arriving', sms.arriving, (a) => arriving = a),
      'computers': () => ask('computers', sms.computers, (list) => computers = list),
      'unrestricted': () => ask('unrestricted', sms.unrestrictedBattery, (allowed) => unrestricted = allowed),
      'phoneAddresses': () => ask('phoneAddresses', sms.phoneAddresses, (list) => phoneAddresses = list),
      'mms': () => ask('mms', sms.mmsStatus, (s) => mms = s),
      'log': () => ask('log', () => sms.devLogRead(appVersion), (log) {
        devLines = log.$1;
        devReport = log.$2;
      }),
      'archived': () => ask('archived', sms.archivedCount, (count) => archived = count),
    };
    await Future.wait([for (final name in plan.requests) requests[name]!()]);
    if (plan.refreshAtEnd && !_gone && (!quietly || _otherwise)) _say();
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

  // Only cache the plan. Widget factories supplied by a plugin or a
  // device can change even when its position and label are unchanged.
  static ({List<core.SettingsSectionInfo> inputs, bool computer, bool store, List<String> order})? _lastOrder;
  static final _folders = <String, ({List<core.SettingsVisibility> parts, bool store, bool always})>{};
  static final _pluginLabels = <String, ({String label, String folded})>{};

  // Both ordering and grouping need the folded label. Match the translated
  // text as well as the plugin id, so a language change takes effect at once.
  static String _pluginLabel(SettingsSection section) {
    final label = section.label;
    final previous = _pluginLabels[section.id];
    if (previous != null && previous.label == label) return previous.folded;
    final folded = fold(label);
    _pluginLabels[section.id] = (label: label, folded: folded);
    return folded;
  }

  /// [own], with every source's sections before and after it, and those not for this kind of device ([here]: a
  /// computer where the phone is reached through a link, a phone otherwise) left out.
  static List<SettingsSection> around(List<SettingsSection> own, {SettingsWhere? here}) {
    here ??= Sms.remote ? SettingsWhere.computer : SettingsWhere.phone;
    final all = [for (final source in _first) ...source(), ...own, for (final source in _after) ...source()];
    final each = {for (final section in all) section.id: section};
    final inputs = [for (final section in all) settingsInfo(section)];
    final computer = here == SettingsWhere.computer;
    var plan = _lastOrder;
    if (plan == null || plan.computer != computer || plan.store != StoreBuild.on || !listEquals(plan.inputs, inputs)) {
      final order = core.settingsOrder(sections: inputs, computer: computer, store: StoreBuild.on);
      plan = _lastOrder = (inputs: inputs, computer: computer, store: StoreBuild.on, order: order);
      _folders.clear();
      _pluginLabels.removeWhere((id, _) => !each.containsKey(id));
    }
    return [for (final id in plan.order) each[id]!];
  }
}

core.SettingsSectionInfo settingsInfo(SettingsSection section, {String home = ''}) => (
  id: section.id,
  group: section.group,
  label: section.group == pluginPagesGroup ? SettingsSources._pluginLabel(section) : '',
  device: section.where.name,
  home: home,
);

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
SettingsSection? settingsFirst(Iterable<SettingsSection> sections) {
  final all = sections.toList(growable: false);
  final listed = [for (final i in core.windowIndexes([for (final s in all) s.listed])) all[i]];
  final index = core.settingsFirst([for (final section in listed) section.group]);
  return index == null ? null : listed[index];
}

/// Keep the visibility callbacks lazy. They can read platform state.
SettingsSection? settingsNamed(List<SettingsSection> all, String id, SettingsModel model, {bool filtered = false}) {
  for (final i in model._positions(all, id)) {
    final section = all[i];
    if (filtered ? (section.when?.call(model) ?? true) : settingsHere(section, model)) return section;
  }
  return null;
}

/// Whether [s] is in Settings on this device as [model] stands: for its kind of device, in this build, and its [when].
bool settingsHere(SettingsSection s, SettingsModel model) {
  final key = (s.id, s.where, Sms.remote, StoreBuild.on);
  final eligible = model._eligible[key] ??= core.settingsEligible(id: s.id, device: s.where.name, computer: Sms.remote, store: StoreBuild.on);
  if (!eligible) return false;
  return s.when?.call(model) ?? true;
}

/// Group visible parts into one destination. A part with [SettingsSection.apart]
/// keeps its own page and is reached through a row in the group.
SettingsSection settingsFolded({required String id, required String label, required Widget icon, required String hue, required String group, required List<SettingsSection> parts}) {
  List<SettingsSection> present(SettingsModel m) => [for (final p in parts) if (settingsHere(p, m)) p];
  final inputs = [for (final part in parts) (id: part.id, device: part.where.name, conditional: part.when != null)];
  var plan = SettingsSources._folders[id];
  if (plan == null || plan.store != StoreBuild.on || !listEquals(plan.parts, inputs)) {
    final always = core.settingsUnconditional(inputs, StoreBuild.on);
    plan = SettingsSources._folders[id] = (parts: inputs, store: StoreBuild.on, always: always);
  }
  return SettingsSection(
    id: id,
    label: label,
    icon: icon,
    hue: hue,
    group: group,
    when: plan.always ? null : (m) => parts.any((part) => settingsHere(part, m)),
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
  return me.publicUsername == null ? 'Set up your profile'.t : '@${me.publicUsername}';
}

/// Follow nested destinations such as Devices > This phone > Android.
String? settingsOwner(List<SettingsSection> sections, String? id) =>
    id == null ? null : core.settingsOwner([for (final section in sections) (id: section.id, parent: section.inside)], id);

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
    if (out.isEmpty || p.english == title || p.id == 'sounds' || p.id == 'receipts' || p.id == 'usage' || p.id == 'both-here') {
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
