/// The plugins the app has and what the ones that are switched on add (the contract is plugin.dart). A screen asks
/// here: which tags a conversation has, which section it is in, what there is for a slot, what to do with a message
/// that has just come. A plugin that is off is never asked, and one that throws is left out and said in the
/// Developer log, so a bad plugin costs its own part and not the list.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:uplink_core/uplink_core.dart' as core;

import '../analytics/analytics.dart';
import '../app_state.dart';
import '../github/github.dart';
import '../mcp_images/session.dart';
import '../sms.dart';
import '../store_build.dart';
import 'bundled.dart';
import 'catalog.dart' show FeaturePlacement, FeaturePages;
import 'codes.dart' show CodesPlugin;
import 'kinds.dart' show KindsPlugin;
import 'spam.dart' show SpamPlugin, spamWhy;
import 'pack/format.dart' show packText;
import 'pack/pack_plugin.dart' show PackPlugin;
import 'plugin.dart';
import 'translate_host.dart';

export 'bundled.dart' show shippedPlugins;

/// The person's choices as the plugins' side reads and writes them: the app's own ([AppStore]), or a map in a test.
abstract interface class PluginStore {
  String? read(String key);
  void write(String key, String value);

  /// Goes up whenever a plugin's switch or one of its choices changes: what was worked out from them is worked out
  /// again.
  int get stamp;

  /// The choices whose keys start with [prefix]: one plugin's own (`plugin_<id>_`), for [PluginRegistry.textMark].
  Map<String, String> withPrefix(String prefix);
}

/// The plugins' choices in the app's own ([AppState]), which keeps them in Android's preferences with the rest.
class AppStore implements PluginStore {
  const AppStore(this.app);
  final AppState app;

  @override
  String? read(String key) {
    final value = app.choice(key, '');
    return value.isEmpty ? null : value;
  }

  @override
  void write(String key, String value) => app.set(key, value);

  @override
  int get stamp => app.pluginsStamp;

  @override
  Map<String, String> withPrefix(String prefix) => app.withPrefix(prefix);
}

/// Choices kept in memory: a test's, or a page drawn with no app round it.
class MemoryStore implements PluginStore {
  MemoryStore([Map<String, String>? values]) : values = {...?values};
  final Map<String, String> values;

  @override
  int stamp = 0;

  @override
  String? read(String key) {
    final value = values[key];
    return value == null || value.isEmpty ? null : value;
  }

  @override
  void write(String key, String value) {
    values[key] = value;
    stamp++;
  }

  @override
  Map<String, String> withPrefix(String prefix) => {for (final e in values.entries) if (e.key.startsWith(prefix)) e.key: e.value};
}

/// One plugin's own choices: the person's, each read and written under the plugin's [prefix] (`plugin_<id>_`).
class _Prefs implements PluginSession {
  _Prefs(this.registry, this.plugin, this.store, this.prefix, {this.tunes = false})
      : generation = registry._scopeChanges[plugin.id];
  final PluginRegistry registry;
  final GhostPlugin plugin;
  final int? generation;
  @override
  bool get deviceActive => registry._authorized(plugin, store, generation);
  final PluginStore store;
  final String prefix;

  /// The plugin has a tuned classifier: a change is told to [PluginRegistry.switches].
  final bool tunes;

  @override
  String? get(String key) => store.read('$prefix$key');

  @override
  void set(String key, String value) {
    final next = core.pluginPrefWrite(previous: store.read('$prefix$key'), value: value, tuned: tunes);
    if (next == core.PluginPrefWrite.skip) return;
    store.write('$prefix$key', value);
    if (next == core.PluginPrefWrite.retune) store.write(PluginRegistry.tunedKey, core.pluginTuned(store.read(PluginRegistry.tunedKey) ?? ''));
  }

  @override
  bool flag(String key, {bool fallback = true}) {
    return core.settingsFlag(name: '$prefix$key', value: get(key), fallback: fallback, computer: false, store: false);
  }

  @override
  void setFlag(String key, bool on) => set(key, core.registryFlag(on));
}

/// Where the person (or a plugin's rule) has filed conversations by hand, which holds whatever the classifiers say:
/// a conversation's number to a section's id, or to [main] for one kept in the main list. Kept in one choice,
/// `plugins_filed`, as `12:codes,40:,77:spam`.
@immutable
class Filing {
  const Filing._(this._by);

  factory Filing.parse(String? raw) {
    if (raw == null || raw.isEmpty) return none;
    final by = {for (final item in core.pluginFiling(raw)) item.thread: item.section};
    return by.isEmpty ? none : Filing._(by);
  }

  static const key = 'plugins_filed';
  static const none = Filing._({});

  /// Filed in the main list: no section takes it.
  static const main = '';

  final Map<int, String> _by;

  /// The section [thread] is filed in, [main] for the main list, or null where it was never filed.
  String? of(int thread) => _by[thread];

  /// Every conversation filed by hand, and where: for the phone's side, which hushes the notifications of a conversation
  /// filed in a kind the filter hides (lib/plugins/notify_hush.dart).
  Map<int, String> get all => Map.unmodifiable(_by);
}

/// A section, and the plugin whose it is.
@immutable
class PluginSection {
  const PluginSection(this.plugin, this.section);
  final GhostPlugin plugin;
  final ListSection section;
  String get id => section.id;
}

/// Something to press, and the plugin whose it is: the host it is run with has that plugin's choices.
@immutable
class BoundAction {
  const BoundAction(this.plugin, this.action);
  final GhostPlugin plugin;
  final PluginAction action;
}

/// What one plugin asks for of a message that has just come.
@immutable
class BoundIncoming {
  const BoundIncoming(this.plugin, this.action);
  final GhostPlugin plugin;
  final IncomingAction action;
}

/// What a plugin adds, read once when the registry is made: a plugin's lists are not asked for again.
class _Entry {
  _Entry(this.plugin)
      : classifiers = List.of(plugin.classifiers),
        tuned = List.of(plugin.tuned),
        sections = [for (final s in plugin.sections) PluginSection(plugin, s)],
        slots = List.of(plugin.slots),
        incoming = List.of(plugin.incoming),
        settings = List.of(plugin.settings),
        text = List.of(plugin.text);
  final GhostPlugin plugin;
  final List<Classifier> classifiers;
  final List<TunedClassifier> tuned;
  late final prefix = core.registryPrefix(plugin.id);
  final List<PluginSection> sections;
  final List<SlotFill> slots;
  final List<IncomingRule> incoming;
  final List<PluginSetting> settings;
  late final bool configurable = core.pluginConfigurable(
    keyed: [for (final setting in settings) setting.key != null],
    widgets: [for (final fill in slots) if (fill is WidgetFill<SettingsPlace>) fill.slot.name],
    slot: Slots.settings.name,
  );
  final List<TextRule> text;
}

/// A rule for a message's words, and the plugin whose it is ([PluginRegistry.textRules]).
@immutable
class BoundText {
  const BoundText(this.plugin, this.rule, this.prefs);
  final GhostPlugin plugin;
  final TextRule rule;
  final PluginPrefs prefs;
}

/// It tells its listeners when a plugin is installed, replaced or uninstalled while the app runs: the packs from the
/// Marketplace and in development (lib/plugins/pack), which come and go after the app has started.
class PluginRegistry with ChangeNotifier {
  /// Validates [plugins] and throws for a bad id or two of one name: the built-ins' and a test's, which are wrong in
  /// the code. A plugin that comes later goes through [install], which never throws.
  PluginRegistry(Iterable<GhostPlugin> plugins, {this.onError}) : _entries = [for (final p in plugins) _Entry(p)] {
    final error = core.pluginRegistryError(_entries.map(_registration).toList());
    if (error != null) throw ArgumentError('Plugin ${error.id} (${error.problem})');
  }

  /// The app's own: the plugins it ships with. A test puts its own here; the app never puts another here once it has
  /// started (screens and the API hold this one), and adds packs to it with [install]. Its errors go to the Developer
  /// log from the start, not only once a list of conversations exists to say where they go.
  /// The App Store build ships fewer (lib/store_build.dart, [StoreBuild.leavesOutPlugin]).
  static PluginRegistry instance = PluginRegistry(shippedFor(StoreBuild.on), onError: logPluginError);

  /// The ids of the plugins the app ships with: never replaced or uninstalled, and never a pack's (a pack's start with
  /// x: lib/plugins/pack/format.dart).
  static final Set<String> shippedIds = {for (final p in shippedPlugins) p.id};

  static core.PluginEntry _registration(_Entry e) {
    final plugin = e.plugin;
    return (
      id: plugin.id,
      sdk: plugin is UplinkPlugin ? plugin.apiVersion : null,
      hasScope: plugin.scopes.isNotEmpty,
      server: plugin.scopes.contains(PluginScope.server),
      sections: [for (final s in e.sections) s.id],
    );
  }

  core.PluginRegistration _plan(core.PluginChange what, core.PluginEntry entry) => core.pluginRegistration(
    what: what,
    entry: entry,
    current: [for (final e in _entries) (id: e.plugin.id, sections: [for (final s in e.sections) s.id])],
  );

  final List<_Entry> _entries;
  Map<GhostPlugin, _Entry>? _handles;
  Map<GhostPlugin, _Entry> get _registered =>
      _handles ??= (Map<GhostPlugin, _Entry>.identity()..addEntries(_entries.map((e) => MapEntry(e.plugin, e))));
  core.RegistryIndex? _index;
  core.RegistryIndex get _views => _index ??= core.registryIndex([
    for (final e in _entries)
      (circle: e.plugin.scopes.contains(PluginScope.circle), text: e.text.isNotEmpty, incoming: e.incoming.isNotEmpty),
  ]);

  // Cache links to the SDK's typed callbacks, not the permission to call them.
  var _slots = Expando<Map<Type, List<(_Entry, SlotFill)>>>();

  /// Told when a plugin throws while being asked something: which one, and what it threw.
  void Function(GhostPlugin plugin, Object error)? onError;

  final List<void Function(GhostPlugin plugin, Object error)> _errorListeners = [];

  /// Also told what [onError] is told, after it: what keeps a pack's own errors (lib/plugins/pack/installed.dart).
  void addErrorListener(void Function(GhostPlugin plugin, Object error) listener) => _errorListeners.add(listener);
  void removeErrorListener(void Function(GhostPlugin plugin, Object error) listener) => _errorListeners.remove(listener);

  /// Says what [plugin] threw to [onError] and to each listener, each on its own: one that throws itself stops none
  /// of the others, nor whatever was asking the plugin.
  void _tell(GhostPlugin plugin, Object error) {
    try {
      onError?.call(plugin, error);
    } catch (_) {}
    for (final listener in List.of(_errorListeners)) {
      try {
        listener(plugin, error);
      } catch (_) {}
    }
  }

  int _version = 0;

  /// Goes up on every install, replace and uninstall.
  int get version => _version;

  /// Adds [plugin] after every plugin here now, and tells listeners. Never throws: null when it is in, else why not:
  /// 'bad_id' (not ^[a-z0-9]{1,32}$), 'id_taken', 'bad_section' (not ^[a-z0-9]{1,48}$, or 'other'),
  /// 'section_taken', 'unsupported_sdk', 'threw' (a getter threw while its lists were read).
  String? install(GhostPlugin plugin) => _register(plugin, core.PluginChange.install);

  /// Replace in place to preserve the order in which sections are asked.
  String? replace(GhostPlugin plugin) => _register(plugin, core.PluginChange.replace);

  String? _register(GhostPlugin plugin, core.PluginChange what) {
    final _Entry entry;
    final core.PluginEntry item;
    try {
      entry = _Entry(plugin);
      item = _registration(entry);
    } catch (_) {
      return 'threw';
    }
    final plan = _plan(what, item);
    if (plan.problem != null) return plan.problem;
    final at = plan.index;
    if (at == null) {
      _entries.add(entry);
    } else {
      _invalidate(_entries[at].plugin);
      _entries[at] = entry;
    }
    _changed();
    return null;
  }

  bool uninstall(String id) {
    final plan = _plan(core.PluginChange.remove, (id: id, sdk: null, hasScope: false, server: false, sections: const <String>[]));
    if (plan.problem != null) return false;
    final at = plan.index!;
    _invalidate(_entries[at].plugin);
    _entries.removeAt(at);
    _changed();
    return true;
  }

  void _changed() {
    _classifiers = null;
    _lastClassifiers = null;
    _index = null;
    _handles = null;
    _slots = Expando();
    _version++;
    notifyListeners();
  }

  List<GhostPlugin> get plugins => [for (final e in _entries) e.plugin];

  /// There are no plugins at all: nothing is worked out for anyone.
  bool get isEmpty => _entries.isEmpty;

  // --- the switch ---------------------------------------------------------------------------------------------------

  /// The choice a plugin's switch is kept under.
  // A legacy plugin_performance value may have come from another device.
  // Require fresh local consent for developer tools after upgrading.
  static final _keys = Expando<String>();
  static String switchKey(GhostPlugin plugin) => _keys[plugin] ??= core.pluginSwitchKey(plugin.id, plugin.home.area);

  // The value behind a network's switch can change without the preference store changing.
  final _last = Expando<({(core.PluginSwitch, String?, bool, bool, bool?) key, core.PluginAccess access})>();

  core.PluginAccess _access(GhostPlugin plugin, PluginStore store, {bool inCircle = false, bool? circleOn}) {
    final build = StoreBuild.on;
    final dev = store.read('dev_mode');
    final pack = plugin is PackPlugin ? plugin : null;
    final core.PluginSwitch choice = (
      id: plugin.id, area: plugin.home.area,
      device: plugin.scopes.contains(PluginScope.device), circle: plugin.scopes.contains(PluginScope.circle),
      defaultOn: plugin.onByDefault, choice: store.read(switchKey(plugin)),
      ownSwitch: plugin is OwnSwitch ? (plugin as OwnSwitch).on : null,
      effects: pack?.pack.effects != null, approved: pack?.effectsGranted ?? false,
      callTool: pack?.pack.tool?.usesCall ?? false, music: pack?.pack.tool?.music != null,
    );
    final key = (choice, dev, build, inCircle, circleOn);
    final last = _last[plugin];
    if (last != null && last.key == key) return last.access;
    final access = core.pluginAccess(
      switches: [choice],
      devMode: core.settingsFlag(name: 'dev_mode', value: dev, fallback: false, computer: false, store: build),
      appStore: build, inCircle: inCircle, circleOn: circleOn,
    ).single;
    _last[plugin] = (key: key, access: access);
    return access;
  }

  bool isOn(GhostPlugin plugin, PluginStore store) => _access(plugin, store).on;

  final _scopeChanges = <String, int>{};
  void _invalidate(GhostPlugin plugin) {
    final id = plugin.id;
    _scopeChanges[id] = (_scopeChanges[id] ?? 0) + 1;
    if (plugin is PackPlugin && plugin.pack.mcp != null) McpImageSession.closeProvider(plugin.pack.mcp!.provider);
  }

  /// Bind a pending action to the current installation and scope. A switch
  /// off and back on invalidates the action even if the final value matches.
  bool Function() authorize(GhostPlugin plugin, PluginStore store, {bool Function()? circleOn}) {
    final generation = _scopeChanges[plugin.id];
    final installed = version;
    bool current() => _authorized(plugin, store, generation, installed: installed, circleOn: circleOn);
    return current() ? current : () => false;
  }

  bool _authorized(GhostPlugin plugin, PluginStore store, int? generation, {int? installed, bool Function()? circleOn}) {
    final binding = core.pluginBinding(
      installed: installed, version: version, generation: generation, current: _scopeChanges[plugin.id],
      present: installed == null ? _registered.containsKey(plugin) : _entries.map((e) => e.plugin).contains(plugin),
      circle: circleOn != null,
    );
    final access = binding == core.PluginBinding.expired ? null : _access(plugin, store);
    return core.registryAuthorization(
      binding: binding, device: access?.deviceSession ?? false, circle: access?.circleSession ?? false,
    ) ?? circleOn!();
  }

  /// Told of every switch moved through [setOn]: the person's (a switch, Add, Remove, the app's API), and a pack added
  /// switched on. Plugin sync listens (lib/plugins/plugin_sync.dart, GMFB-9) and tells its own moves from the person's.
  static void Function(GhostPlugin plugin, bool on)? switched;

  /// Switches [plugin] on or off: its choice in [store], or its own switch where it keeps one ([OwnSwitch]).
  void setOn(GhostPlugin plugin, PluginStore store, bool on) {
    final access = _access(plugin, store);
    for (final task in core.pluginToggle(access, on)) {
      switch (task) {
        case core.PluginToggle.invalidate:
          _invalidate(plugin);
        case core.PluginToggle.leave:
          if (store is AppStore) unawaited(GitHub.leave(store.app.choice('acct_address', '')));
        case core.PluginToggle.switched:
          Analytics.instance.capture(UsageEvent.pluginToggled, {'plugin': plugin.id, 'on': on});
          try {
            switched?.call(plugin, on);
          } catch (_) {}
        case core.PluginToggle.network:
          unawaited((plugin as OwnSwitch).turn(on));
        case core.PluginToggle.on:
        case core.PluginToggle.off:
          store.write(access.key, task.name);
        case core.PluginToggle.notify:
          notifyListeners();
      }
    }
  }

  /// Whether [plugin] is on where [circleOn] says what a circle has said of it: in a circle's space a plugin a circle
  /// may hold ([PluginScope.circle]) is on as the circle says (null: the circle has said nothing, so off), whatever this
  /// device's switch; anywhere else, and for any other plugin, as this device's switch says.
  bool isOnIn(GhostPlugin plugin, PluginStore store, {bool inCircle = false, bool? circleOn}) {
    return _access(plugin, store, inCircle: inCircle, circleOn: circleOn).scoped;
  }

  /// What the plugins that are on in a call (or a circle) have to press at [slot]: [circleOn] says what the circle has
  /// said of each plugin, by its id ([isOnIn]).
  List<BoundAction> actionsIn<P>(ActionSlot<P> slot, P place, PluginStore store, {bool inCircle = false, bool? Function(String id)? circleOn}) =>
      _actions(slot, place, store, (p) => isOnIn(p, store, inCircle: inCircle, circleOn: circleOn?.call(p.id)));

  /// The widgets the plugins that are on in a call (or a circle) put at [slot] ([actionsIn]).
  List<Widget> widgetsIn<P>(WidgetSlot<P> slot, BuildContext context, P place, PluginStore store, {bool inCircle = false, bool? Function(String id)? circleOn}) =>
      _widgets(slot, context, place, store, (p) => isOnIn(p, store, inCircle: inCircle, circleOn: circleOn?.call(p.id)));

  /// The plugins a circle may hold, for Circle settings › Plugins.
  List<GhostPlugin> get circlePlugins => [for (final i in _views.circles) _entries[i].plugin];

  /// Which plugins are on, as a mark that changes only when one is switched. What the classifiers said of a
  /// conversation holds until it does: they are given none of the person's other choices.
  /// A tuned classifier is told its plugin's choices ([TunedClassifier]): any of them changing is a change here too.
  /// It starts with [version]: a pack replaced by its update (or a reload in development) keeps its place and its
  /// switch, so without it every conversation would keep the old copy's tags.
  /// Whether the phone's contacts can be read is in it too: a pack sees only strangers it can tell from contacts, so
  /// once that changes every conversation's tags are worked out again (lib/plugins/pack/format.dart packSees).
  String switches(PluginStore store) => core.pluginSwitches(
    version: version, contacts: SmsFacts.contactsReadable, on: [for (final e in _entries) isOn(e.plugin, store)], tuned: store.read(tunedKey) ?? '',
  );

  /// What the text rules' answers are worked out from: which of their plugins are on, and those plugins' own choices.
  /// Not [PluginStore.stamp], which goes up for every plugin's every choice (a conversation filed, Spam's strictness,
  /// Android's preferences read again): each of those asked every bubble on the screen again, on a computer one
  /// round trip to the phone each.
  String textMark(PluginStore store) => core.pluginTextMark([
    for (final i in _views.text) (
      id: _entries[i].plugin.id, on: isOn(_entries[i].plugin, store),
      own: [for (final pair in store.withPrefix(_entries[i].prefix).entries) (name: pair.key, value: pair.value)],
    ),
  ]);

  /// Bumped whenever a plugin's own choice changes, for [switches].
  static const tunedKey = 'plugins_tuned';

  /// The plugin's own choices, kept under its name (`plugin_<id>_<key>`).
  PluginSession prefsOf(GhostPlugin plugin, PluginStore store) {
    final e = _registered[plugin];
    return _Prefs(this, plugin, store, e?.prefix ?? core.registryPrefix(plugin.id), tunes: e?.tuned.isNotEmpty ?? false);
  }

  /// The rows a plugin gives its card on Settings › Plugins.
  List<PluginSetting> settingsOf(GhostPlugin plugin) => [...?_registered[plugin]?.settings];

  /// Whether there is anything to set of [plugin]: a switch, a choice or words of its own, or something it puts in
  /// [Slots.settings]. One whose rows only explain ([PluginSetting.note]) has nothing to set.
  bool hasSettings(GhostPlugin plugin) => _registered[plugin]?.configurable ?? false;

  List<_Entry> _on(PluginStore store, [List<int>? candidates]) {
    final rows = candidates == null ? _entries : [for (final i in candidates) _entries[i]];
    final enabled = [for (final e in rows) isOn(e.plugin, store)];
    if (!enabled.contains(true)) return const [];
    final active = core.windowIndexes(enabled);
    return [for (final i in active) rows[i]];
  }

  /// Everything asked of a plugin goes through here: what it throws is told ([_tell]) and [otherwise] stands in, so
  /// one plugin's fault never breaks the screen that asked.
  T _ask<T>(GhostPlugin plugin, T otherwise, T Function() ask) {
    try {
      return ask();
    } catch (error) {
      _tell(plugin, error);
      return otherwise;
    }
  }

  // --- (a) tags -----------------------------------------------------------------------------------------------------

  /// What every classifier of the plugins that are on says of [facts]. Not kept: [TagStore] keeps it for the list.
  TagSet classify(MessageFacts facts, PluginStore store) => classifyMany([facts], store).single;

  static core.PluginClassifier _classifier(GhostPlugin plugin, [_Entry? entry]) => (
    codes: plugin is CodesPlugin, kinds: plugin is KindsPlugin, spam: plugin is SpamPlugin,
    pack: plugin is PackPlugin, tuned: entry?.tuned.isNotEmpty ?? false, plain: entry?.classifiers.isNotEmpty ?? false,
  );

  /// Only the choices that apply to built-in classifiers leave the store.
  core.ClassificationRules classificationRules(PluginStore store, [Iterable<GhostPlugin>? enabled]) {
    final on = enabled ?? _on(store).map((e) => e.plugin);
    return _rules(store, core.pluginClassifiers([for (final plugin in on) _classifier(plugin)]));
  }

  static core.ClassificationRules _rules(PluginStore store, core.PluginClassifiers plan) => (
    codes: plan.codes, kinds: plan.kinds, spam: plan.spam,
    choices: [
      for (final prefix in plan.prefixes)
        for (final choice in store.withPrefix(prefix).entries) (name: choice.key, value: choice.value),
    ],
  );

  // The core knows which entries can classify a message. Discover those
  // positions once per registry change, instead of consulting the switches
  // of every unrelated plugin for every bubble as it enters the viewport.
  List<int>? _classifiers;
  ({List<_Entry> active, core.PluginClassifiers plan})? _lastClassifiers;

  ({List<_Entry> active, core.PluginClassifiers plan}) _dispatch(PluginStore store) {
    core.PluginClassifiers plan(List<_Entry> entries) => core.pluginClassifiers([for (final e in entries) _classifier(e.plugin, e)]);
    final candidates = _classifiers ??= plan(_entries).ask.map((step) => step.index).toSet().toList();
    // Always recheck access. A plugin can have a switch of its own, or
    // lose a grant without a write to this preference store.
    final active = _on(store, candidates);
    final last = _lastClassifiers;
    if (last != null && listEquals(last.active, active)) return last;
    return _lastClassifiers = (active: active, plan: plan(active));
  }

  /// Ask the built-ins for the whole batch before drawing the list, keeping the original dispatch order.
  List<TagSet> classifyMany(List<MessageFacts> facts, PluginStore store) {
    if (facts.isEmpty) return const [];
    final (active: on, :plan) = _dispatch(store);
    final results = plan.builtin ? core.classifyTexts(_rules(store, plan), [
      for (final text in facts) (
        thread: text.thread, text: text.text, senders: text.senders, group: text.group,
        contact: text.contact, outgoing: text.outgoing,
      ),
    ]) : const <core.ClassifiedText>[];
    final found = [for (final _ in facts) <Tag>[]];
    for (final step in plan.ask) {
      final e = on[step.index];
      switch (step.mode) {
        case core.PluginDispatchMode.codes:
          for (final (i, row) in results.indexed) {
            if (row.code case final code?) found[i].add(Tag(CodesPlugin.tag, code));
          }
        case core.PluginDispatchMode.kinds:
          for (final (i, row) in results.indexed) {
            if (row.kind case final kind?) found[i].add(Tag(KindsPlugin.tag, kind.name));
          }
        case core.PluginDispatchMode.spam:
          for (final (i, row) in results.indexed) {
            if (row.spam case final spam?) found[i].add(Tag(SpamPlugin.tag, spamWhy(spam)));
          }
        case core.PluginDispatchMode.batch:
          final plugin = e.plugin as PackPlugin;
          final prefs = prefsOf(plugin, store);
          final all = _ask(plugin, const <List<Tag>>[], () => plugin.classifyMany(facts, prefs));
          for (final (i, tags) in all.indexed) {
            found[i].addAll(tags);
          }
        case core.PluginDispatchMode.other:
          final prefs = prefsOf(e.plugin, store);
          for (final (i, text) in facts.indexed) {
            for (final classifier in e.classifiers) {
              found[i].addAll(_ask(e.plugin, const <Tag>[], () => classifier(text)));
            }
            for (final classifier in e.tuned) {
              found[i].addAll(_ask(e.plugin, const <Tag>[], () => classifier(text, prefs)));
            }
          }
      }
    }
    return [for (final tags in found) tags.isEmpty ? TagSet.none : TagSet(tags)];
  }

  // --- (b) sections -------------------------------------------------------------------------------------------------

  /// The sections of the plugins that are on, in the order they are asked.
  List<PluginSection> sections(PluginStore store) => [for (final e in _on(store)) ...e.sections];

  String? _filedRaw;
  Filing _filed = Filing.none;

  /// Where conversations have been filed by hand.
  Filing filing(PluginStore store) {
    final raw = store.read(Filing.key);
    if (raw != _filedRaw) {
      _filedRaw = raw;
      _filed = Filing.parse(raw);
    }
    return _filed;
  }

  /// An additive pack tab can also display a conversation already classified
  /// elsewhere. Only the primary section owns badges, filing and incoming effects.
  Iterable<PluginSection> additionalViews(MessageFacts facts, TagSet tags, PluginStore store,
      PluginSection primary, Iterable<PluginSection> tabs) sync* {
    final all = tabs.toList(growable: false);
    final indices = core.pluginExtraTabs(
      primary: primary.id, plugin: primary.plugin.id, hidden: primary.section.hidden,
      filed: filing(store).of(facts.thread) != null, text: packText(facts),
      choices: [for (final s in all) (id: s.id, builtin: s.plugin.source == PluginSource.builtIn, filter: s.section.filter, leaves: s.section.leavesMain)],
    );
    for (final i in indices) {
      final s = all[i];
      if (_ask(s.plugin, false, () => s.section.takes(facts, tags, prefsOf(s.plugin, store)))) yield s;
    }
  }

  /// The first of [sections] that takes the conversation, in their order; null where none does.
  PluginSection? _taker(MessageFacts facts, TagSet tags, PluginStore store, List<PluginSection> sections) {
    for (final s in sections) {
      if (_ask(s.plugin, false, () => s.section.takes(facts, tags, prefsOf(s.plugin, store)))) return s;
    }
    return null;
  }

  /// The section a conversation is in, or null for the main list: where it was filed by hand if it was (and that
  /// section's plugin is still on), else the first section that takes it. [among] is [sections], where the caller
  /// has them already.
  PluginSection? sectionOf(MessageFacts facts, TagSet tags, PluginStore store, {List<PluginSection>? among}) {
    final sections = among ?? this.sections(store);
    if (sections.isEmpty) return null;
    final filed = filing(store).of(facts.thread);
    if (filed != null) {
      final i = core.pageItem([for (final s in sections) s.id], filed);
      final picked = i == null ? null : sections[i];
      final plugin = picked?.plugin;
      switch (core.pluginManual(
        filed: filed, present: picked != null, builtin: plugin?.source == PluginSource.builtIn,
        paused: plugin is PackPlugin && plugin.paused, text: packText(facts),
      )) {
        case 'main':
          return null;
        case 'filed':
          return picked;
      }
    }
    return _taker(facts, tags, store, sections);
  }

  /// Files a conversation in [section] (null: the main list), to stay there. Where that is where the sections would
  /// put it anyway, what was filed is forgotten and they decide again from then on.
  void move(MessageFacts facts, TagSet tags, String? section, PluginStore store) {
    final byRules = _taker(facts, tags, store, sections(store))?.id;
    final next = core.pluginFile(kept: store.read(Filing.key) ?? '', thread: facts.thread, section: section, automatic: byRules);
    store.write(Filing.key, next);
  }

  /// How a section draws a conversation of its own, or null for the main list's row.
  RowLook? look(PluginSection s, MessageFacts facts, TagSet tags, PluginStore store) {
    final row = s.section.row;
    return row == null ? null : _ask(s.plugin, null, () => row(facts, tags, prefsOf(s.plugin, store)));
  }

  // --- (c) slots ----------------------------------------------------------------------------------------------------

  // Each registered callback has a host-side type as well as a slot name.
  // The requested type is known only here, the core selects the matching
  // positions in registry order. Recheck the live scope on each use.
  List<(_Entry, SlotFill)> _fills<F extends SlotFill>(Slot<Object?> slot) {
    final byType = _slots[slot] ??= <Type, List<(_Entry, SlotFill)>>{};
    return byType[F] ??= [
      for (final row in core.registryFills(slot.name, [
        for (final e in _entries) [for (final fill in e.slots) fill is F ? fill.slot.name : null],
      ]))
        (_entries[row.entry], _entries[row.entry].slots[row.slot]),
    ];
  }

  /// Whether a place can be used at all. These inspect registrations, never
  /// grants or switches. The callback still needs a live check in [_builders].
  bool hasActions<P>(ActionSlot<P> slot) => _fills<ActionFill<P>>(slot).isNotEmpty;

  bool hasWidgets<P>(WidgetSlot<P> slot, {GhostPlugin? except}) =>
      _fills<WidgetFill<P>>(slot).any((row) => !identical(row.$1.plugin, except));

  Iterable<(_Entry, F)> _builders<F extends SlotFill>(Slot<Object?> slot, bool Function(GhostPlugin) active) sync* {
    final fills = _fills<F>(slot);
    final enabled = <_Entry, bool>{};
    for (final (entry, fill) in fills) {
      // An earlier callback may have uninstalled or replaced another entry.
      if (!identical(_registered[entry.plugin], entry)) continue;
      if (enabled.putIfAbsent(entry, () => active(entry.plugin))) yield (entry, fill as F);
    }
  }

  /// What the plugins that are on have to press at [slot], each with the plugin whose it is.
  List<BoundAction> actions<P>(ActionSlot<P> slot, P place, PluginStore store) => _actions(slot, place, store, (p) => isOn(p, store));

  List<BoundAction> _actions<P>(ActionSlot<P> slot, P place, PluginStore store, bool Function(GhostPlugin) active) {
    final out = <BoundAction>[];
    for (final (e, fill) in _builders<ActionFill<P>>(slot, active)) {
      for (final action in _ask(e.plugin, const <PluginAction>[], () => fill.build(place, prefsOf(e.plugin, store)))) {
        out.add(BoundAction(e.plugin, action));
      }
    }
    return out;
  }

  /// Keep the public action callbacks in their original order, including
  /// error reporting for a plugin whose answer is not displayed here.
  List<BoundAction> actionsOf<P>(ActionSlot<P> slot, P place, PluginStore store, GhostPlugin only) {
    final built = actions(slot, place, store);
    return [for (final i in core.windowIndexes([for (final b in built) identical(b.plugin, only)])) built[i]];
  }

  /// The widgets the plugins that are on put at [slot]; those of [only] alone, where given.
  List<Widget> widgets<P>(WidgetSlot<P> slot, BuildContext context, P place, PluginStore store, {GhostPlugin? only}) =>
      _widgets(slot, context, place, store, (p) => isOn(p, store) && (only == null || identical(only, p)));

  List<Widget> _widgets<P>(WidgetSlot<P> slot, BuildContext context, P place, PluginStore store, bool Function(GhostPlugin) active) {
    final out = <Widget>[];
    for (final (e, fill) in _builders<WidgetFill<P>>(slot, active)) {
      out.addAll(_ask(e.plugin, const <Widget>[], () => fill.build(context, place, prefsOf(e.plugin, store))));
    }
    return out;
  }

  // --- (e) what a message's words are shown as ---------------------------------------------------------------------

  /// The device's own language tools, as the plugins' text rules are handed them: the phone's (or, on a computer,
  /// the paired phone's) translation. A test puts a fake here.
  static TextHost textHost = const DeviceTextHost();

  /// The text rules of the plugins that are on, in order, each with its plugin's choices: the first to answer has the
  /// bubble (shown_store.dart asks them and keeps the answers).
  List<BoundText> textRules(PluginStore store) => [
        for (final e in _on(store, _views.text))
          for (final rule in e.text) BoundText(e.plugin, rule, prefsOf(e.plugin, store)),
      ];

  /// Tells [onError], and each error listener, that [plugin] threw while being asked something away from the registry
  /// (a text rule's future, a button's run).
  void failed(GhostPlugin plugin, Object error) => _tell(plugin, error);

  // --- (d) messages that have just come -----------------------------------------------------------------------------

  /// What the plugins that are on ask for of a conversation whose newest message has just come.
  List<BoundIncoming> incoming(MessageFacts facts, TagSet tags, PluginStore store) {
    final out = <BoundIncoming>[];
    late final section = sectionOf(facts, tags, store)?.id;
    final entries = [for (final i in _views.incoming) _entries[i]];
    for (final e in entries) {
      // Resolve permissions as each plugin is reached. The previous plugin
      // may have switched this one off, uninstalled it or replaced it.
      if (!identical(_registered[e.plugin], e) || !isOn(e.plugin, store)) continue;
      final current = section;
      for (final rule in e.incoming) {
        if (!identical(_registered[e.plugin], e)) break;
        for (final action in _ask(e.plugin, const <IncomingAction>[], () => rule(facts, tags, current, prefsOf(e.plugin, store)))) {
          out.add(BoundIncoming(e.plugin, action));
        }
      }
    }
    return out;
  }
}

/// The app's own registry's onError: a line in the Developer log, as the list has always written one (Sms.devLog
/// swallows its own failures).
void logPluginError(GhostPlugin plugin, Object error) => Sms.instance.devLog('plugin', core.registryError(plugin.id, error.toString()));

/// Runs [action] with [host], telling [registry] (onError and every error listener) what it throws: a plugin's button
/// never breaks the screen it is on.
Future<void> runPluginAction(PluginRegistry registry, GhostPlugin plugin, PluginAction action, PluginHost host) async {
  try {
    await action.run(host);
  } catch (error) {
    registry.failed(plugin, error);
  }
}
