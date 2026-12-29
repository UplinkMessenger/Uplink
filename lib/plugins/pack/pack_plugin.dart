/// Adapts a checked pack to the registry. Classification keeps the section, row and card with each text.
library;

import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/plugin_icon.dart';

import '../../art/app_icon.dart';
import '../../sms.dart';
import '../../ui/people/collectible_names.dart';
import '../plugin.dart';
import '../live/host.dart';
import '../live/page.dart';
import '../progress/host.dart';
import '../progress/page.dart';
import '../torrents.dart';
import '../registry.dart';
import 'call_media.dart';
import 'format.dart';
import 'gated_host.dart';
import 'installed.dart';
import 'portable_ui.dart';
import 'review.dart';

/// Adapts checked modules to the same SDK contract as bundled plugins.
/// Portable programs never receive a PluginHost, BuildContext or raw place.
class PackPlugin extends UplinkPlugin {
  PackPlugin(
    PluginPack pack, {
    required PluginSource source,
    PackApproval? approval,
    void Function(PackPlugin plugin, Object error)? onError,
    void Function(PackPlugin plugin, String what)? onTrouble,
    Future<bool> Function(String url)? openLink,
    DateTime Function()? now,
    bool paused = false,
  }) : this._(
    pack,
    core.packHostLayout((
      id: pack.id,
      sections: [for (final s in pack.rules.sections) (key: s.key, kind: s.kind)],
      settings: [for (final s in pack.settings) (key: s.key, kind: s.type)],
      slots: [for (final a in pack.rules.actions) a.slots.toList()],
      incoming: [for (final r in pack.rules.incoming) r.setting],
      remote: Sms.remote,
      tool: pack.permissions.contains(PackPermission.tool),
      calls: pack.tool?.usesCall ?? false,
    )),
    source: source, approval: approval, onError: onError, onTrouble: onTrouble,
    openLink: openLink, now: now, paused: paused,
  );

  PackPlugin._(
    this.pack,
    this._layout, {
    required this.source,
    this.approval,
    void Function(PackPlugin plugin, Object error)? onError,
    this.onTrouble,
    Future<bool> Function(String url)? openLink,
    DateTime Function()? now,
    bool paused = false,
  }) : onError = onError ?? _toTheApp,
       _openLink = openLink,
       _now = now ?? DateTime.now,
       _paused = paused,
       super(
         id: pack.registryId,
         name: pack.name,
         shelf: PluginShelf.values.byName(pack.shelf),
         scopes: _layout.circle ? const {PluginScope.device, PluginScope.circle} : const {PluginScope.device},
         requirements: _layout.circle
             ? 'Each member installs and enables this version. Circle admins approve the exact file in Circle settings → Plugins.'
             : null,
       ) {
    // Every list is made here, once: the registry reads a plugin's lists when it takes it and matches plugins with
    // identical(), so each getter hands back these same instances.

    _actionsById = {for (final a in pack.rules.actions) a.id: a};
    _ownTabs = {for (final i in _layout.tabs) _layout.ids[i]};
    _tuned = List.unmodifiable(<TunedClassifier>[if (pack.sortsTexts) _classify]);
    _sections = List.unmodifiable([for (final (i, s) in pack.rules.sections.indexed) _section(i, s)]);
    _slots = List.unmodifiable(<SlotFill>[
      if (pack.rules.card != null)
        Slots.underMessage.fill((_, place, prefs) {
          final detail = cardFor(place.facts, place.tags);
          return [if (detail != null) PortableCard(name: name, detail: detail)];
        }),
      for (final slot in pack.tool?.slots ?? const <ToolSlot>[])
        switch (slot) {
          ToolSlot.list => Slots.listHeader.fill(_toolActions),
          ToolSlot.composer => Slots.composer.fill(_toolActions),
          ToolSlot.workspace => Slots.workspaceMenu.fill(_toolActions),
          ToolSlot.channel => Slots.workspaceHeader.fill(_toolActions),
          ToolSlot.call => Slots.callControls.fill(_toolActions),
          ToolSlot.space => Slots.spaceHeader.fill((place, prefs) => core.packHostSpace(place.voice, place.inCall) ? _toolActions(place, prefs) : const []),
        },
      if (_layout.menu)
        Slots.conversationMenu.fill(
          (place, prefs) => _offered('list.conversation.menu', place.facts, place.tags, prefs, section: place.section, hasSection: true),
        ),
      if (_layout.header)
        Slots.conversationHeader.fill(
          (place, prefs) => _offered('conversation.header', place.facts, place.tags, prefs, section: place.section, hasSection: true),
        ),
      if (_layout.message)
        Slots.messageMenu.fill((place, prefs) => _offered('conversation.message.menu', place.facts, place.tags, prefs, hasSection: false)),
    ]);
    _incoming = List.unmodifiable(<IncomingRule>[if (_layout.incoming) _incomingRule]);
    _settings = pack.core == CoreFeature.torrents && source == PluginSource.reviewed && approval != null
        ? TorrentsPlugin.settings
        : List.unmodifiable([for (final (i, s) in pack.settings.indexed) _setting(i, s)]);
    _adds = List.unmodifiable(packAdds(pack));
    _reaches = List.unmodifiable(packReaches(pack));
  }

  static void _toTheApp(PackPlugin plugin, Object error) => PluginRegistry.instance.failed(plugin, error);

  final PluginPack pack;
  late final _program = PackProgram.of(pack);
  String get digest => _program.digest;
  bool matchesCircle(Map? grant) => core.pluginCircleGrant(
    on: grant?['on'] == true, digest: grant?['digest'] is String ? grant!['digest'] as String : null, installed: digest,
  );
  @override
  final PluginSource source; // reviewed or dev, never builtIn
  final PackApproval? approval; // non-null for a reviewed pack

  /// Where what it throws, and what its host refuses, is told: the registry it is in. InstalledPlugins and tryPack pass
  /// `(p, e) => registry.failed(p, e)`; PluginRegistry.instance.failed where none is given.
  final void Function(PackPlugin plugin, Object error) onError;

  /// What happened to it, told to its owner: 'paused' once, `'refused <verb>'` each time. InstalledPlugins keeps only
  /// the pause (a refusal reaches it as an error, through [onError]). Called synchronously from whatever is asking it,
  /// often a build, so its listener only records (B.9.2).
  final void Function(PackPlugin plugin, String what)? onTrouble;

  final Future<bool> Function(String url)? _openLink;
  final DateTime Function() _now;

  /// The clock its time is measured by, and its host's limits (gated_host.dart): the injected one in a test.
  DateTime Function() get clock => _now;

  final core.PackHostLayout _layout;
  late final Map<String, PackAction> _actionsById;
  late final Set<String> _ownTabs;
  late final List<TunedClassifier> _tuned;
  late final List<ListSection> _sections;
  late final List<SlotFill> _slots;
  late final List<IncomingRule> _incoming;
  late final List<PluginSetting> _settings;
  late final List<String> _adds;
  late final List<PluginReach> _reaches;

  /// The section ids of its own tabs: the only sections its `move` may file a conversation in (gated_host.dart).
  Set<String> get ownTabs => _ownTabs;

  // --- pausing (A.10.9) -------------------------------------------------------------------------------------------

  // Set only by the local installer after checking this copy's consent.
  bool effectsGranted = false;
  bool _paused;
  var _compiled = false;
  core.PackCost? _cost;
  bool get paused => _paused;

  void unpause() {
    _paused = false;
    _cost = null;
  }

  // --- what it is -------------------------------------------------------------------------------------------------

  @override
  String get description => pack.description;
  @override
  LucideIcon get icon => Lucide.all[pack.symbol] ?? pluginIcon;

  @override
  List<TunedClassifier> get tuned => _tuned; // one classifier: A.8.2
  @override
  List<ListSection> get sections => _sections; // A.8.3, A.8.4
  @override
  List<SlotFill> get slots => _slots;
  @override
  List<IncomingRule> get incoming => _incoming; // A.8.6: one rule
  @override
  List<PluginSetting> get settings => _settings; // A.7
  @override
  String get hue => pack.hue;
  @override
  String get tagline => pack.tagline;
  @override
  List<String> get adds => _adds;
  @override
  List<PluginReach> get reaches => _reaches;
  @override
  String? get developer => pack.developer;
  @override
  String? get version => pack.version;
  @override
  Uint8List? get iconPng => pack.icon;
  @override
  List<String> get labels => pack.labels;

  @override
  String toString() => 'PackPlugin($id ${pack.version}, ${source.name})';

  final _answers = Expando<({bool contacts, List<core.PackTag> choices, core.PackResult result})>();

  /// A trial owns a temporary settings store. The core orders the defaults and explicit choices.
  MemoryStore trialChoices(Map<String, String> prefs, bool switchesOn) {
    final choices = core.packHostDefaults(
      id: pack.id, switchKey: PluginRegistry.switchKey(this), toggles: _layout.toggles, enabled: switchesOn,
      prefs: [for (final e in prefs.entries) (name: e.key, value: e.value)],
    );
    return MemoryStore({for (final field in choices) field.name: field.value});
  }

  List<core.PackTag> _choices(PluginPrefs prefs) => [
    for (final key in _layout.settings)
      if (prefs.get(key) case final value?) (name: key, detail: value),
  ];

  List<core.PackResult> _ask(List<core.PackText> texts, List<core.PackTag> choices, {core.PackPlace? at}) {
    List<core.PackResult>? ask(Uint8List? bytes) => core.packRun(digest: digest, package: bytes, choices: choices, texts: texts, at: at);
    return _program.read(ask) ?? const [];
  }

  /// The list classifies its next slice together. Only the answer for the same text and choices is reused.
  List<List<Tag>> classifyMany(List<MessageFacts> facts, PluginPrefs prefs) {
    List<List<Tag>> empty() => List.filled(facts.length, const []);
    final batch = core.packBatch(paused: _paused, compiled: _compiled, count: facts.length);
    if (batch == core.PackBatch.skip) return empty();
    if (batch == core.PackBatch.warm) {
      return [_classify(facts.first, prefs), ...classifyMany(facts.sublist(1), prefs)];
    }
    final texts = facts.map(packText).toList(), choices = _choices(prefs);
    final start = _now().microsecondsSinceEpoch;
    final got = _ask(texts, choices);
    final took = _now().microsecondsSinceEpoch - start;
    final charge = core.packHostCharge(
      expected: facts.length, seen: [for (final r in got) r.seen], compiled: _compiled,
      had: _cost, at: start, took: took,
    );
    if (charge == null) return empty();
    if (charge.cost case final measured?) {
      var cost = measured;
      if (cost.again) {
        final again = _now().microsecondsSinceEpoch;
        _ask(texts, choices);
        cost = core.packCost(had: cost, at: start, took: _now().microsecondsSinceEpoch - again, count: charge.count, again: again);
      }
      _cost = cost;
      if (cost.pause) {
        _paused = true;
        onTrouble?.call(this, 'paused');
        return empty();
      }
    }
    _compiled = true;
    for (var i = 0; i < got.length; i++) {
      _answers[facts[i]] = (contacts: texts[i].contacts, choices: choices, result: got[i]);
    }
    return [
      for (final answer in got) [for (final tag in answer.tags) Tag(tag.name, tag.detail)],
    ];
  }

  List<Tag> _classify(MessageFacts facts, PluginPrefs prefs) => classifyMany([facts], prefs).single;

  core.PackResult? _show(MessageFacts facts, TagSet tags, PluginPrefs prefs, {String? menu, String? place}) {
    if (_paused) return null;
    final text = packText(facts), choices = _choices(prefs);
    final cached = _answers[facts];
    final plan = core.packReuse(
      plugin: id, contacts: text.contacts, choices: choices,
      given: (tags: [for (final tag in tags.names) (name: tag, detail: tags.detail(tag))], menu: menu, place: place),
      cached: cached == null ? null : (contacts: cached.contacts, choices: cached.choices, tags: cached.result.tags),
    );
    if (plan.reuse) return cached!.result;
    final result = _ask([text], choices, at: (tags: plan.tags, menu: menu, place: place)).firstOrNull;
    if (result != null && plan.store) {
      _answers[facts] = (contacts: text.contacts, choices: choices, result: result);
    }
    return result;
  }

  ListSection _section(int index, PackSection s) => ListSection(
    id: _layout.ids[index],
    label: s.label,
    icon: Lucide.all[s.icon]!,
    takes: (facts, tags, prefs) => _show(facts, tags, prefs)?.sections.contains(s.key) ?? false,
    leavesMain: s.leavesMain,
    filter: _layout.filters.contains(index),
    hidden: false,
    row: s.row == null
        ? null
        : (facts, tags, prefs) {
            final row = _show(facts, tags, prefs)?.rows.where((r) => r.section == s.key).firstOrNull;
            if (row == null) return null;
            PluginAction? button(core.PackOffer? offer) => offer == null ? null : _action(offer, facts, prefs);
            return RowLook(
              value: row.value,
              caption: row.caption,
              face: row.face == null ? null : RowFace(name: row.face!, color: row.color!),
              end: button(row.end),
              word: button(row.word),
              tap: button(row.tap),
            );
          },
  );

  String? cardFor(MessageFacts facts, TagSet tags) => _show(facts, tags, PluginPrefs.none)?.card;

  /// Only the installed, signed copy can launch Uplink's own page. This
  /// check is repeated on each use, including while the page is still open.
  bool _canOpenUsernames() {
    if (source != PluginSource.reviewed || pack.tool?.usernameInput == null || !pack.permissions.contains(PackPermission.usernames)) return false;
    final installed = InstalledPlugins.instance;
    final entry = installed.storeOf(pack.id);
    return installed.loaded &&
        entry != null &&
        identical(entry.plugin, this) &&
        entry.running &&
        entry.problem == null &&
        entry.revoked == null &&
        entry.approval?.plugin == pack.id &&
        entry.approval?.version == pack.version &&
        entry.approval?.sha256 == entry.sha256 &&
        digest == entry.sha256 &&
        !installed.isRevoked(pack.id, entry.sha256);
  }

  List<PluginAction> _toolActions(Object place, PluginPrefs prefs) {
    final session = prefs is PluginSession ? prefs : null;
    final step = core.packHostTool(step: _layout.tool, paused: _paused, session: session != null);
    if (step == core.PackToolStep.blocked) return const [];
    final space = switch (place) {
      CallPlace(:final space) || SpacePlace(:final space) => space,
      _ => '',
    };
    final grant = step == core.PackToolStep.call ? CallMediaRuntime.current?.bind(this, space, session!) : null;
    if (!core.packHostOffered(step, grant != null)) return const [];
    bool active() => core.packHostAction(paused: _paused, device: session!.deviceActive, grant: grant?.active());
    return [
      PluginAction(
        label: name,
        icon: icon,
        run: (host) {
          if (!active()) return;
          // Only this fixed host renderer may be presented. No pack can supply
          // a WidgetBuilder or get the original host through its session.
          final gated = GatedHost(host, plugin: this, thread: -1);
          final progress = ProgressHost.forPlugin(this);
          final usernames = _canOpenUsernames();
          final planner = PortableToolPage(
            pack: pack,
            media: grant,
            active: usernames ? () => active() && _canOpenUsernames() : active,
            openUsernames: usernames ? (name, allowed) => CollectibleNamesPage(initialName: name, stillAllowed: allowed) : null,
            copy: (text) {
              if (active()) gated.copy(text, say: 'Copied');
            },
          );
          final live = LiveHost.forPlugin(this);
          if (live != null) {
            host.present(
              (_) => LivePage(runtime: live, icon: iconPng, offline: planner, active: () => active() && LiveHost.forPlugin(this) == live),
            );
            return;
          }
          host.present(
            (_) => progress == null
                ? planner
                : ProgressPage(
                    tracker: progress.tracker,
                    changes: progress,
                    planner: planner,
                    active: () => active() && ProgressHost.forPlugin(this) == progress,
                  ),
          );
        },
      ),
    ];
  }

  // --- buttons (A.8.5) ---------------------------------------------------------------------------------------------

  /// Its buttons for [slot] that are offered for [facts], in the pack's order.
  List<PluginAction> _offered(String slot, MessageFacts facts, TagSet tags, PluginPrefs prefs, {String? section, required bool hasSection}) {
    final answer = _show(facts, tags, prefs, menu: slot, place: core.packHostMenu(hasSection, section));
    return [
      if (answer != null)
        for (final offer in answer.offers) ?_action(offer, facts, prefs),
    ];
  }

  PluginAction? _action(core.PackOffer offer, MessageFacts facts, PluginPrefs prefs) {
    final a = _actionsById[offer.action];
    if (a == null) return null;
    return PluginAction(
      label: a.label,
      icon: Lucide.all[a.icon]!,
      run: (host) async {
        if (!core.packHostAction(paused: _paused, device: prefs is PluginSession ? prefs.deviceActive : null, grant: null)) return;
        final text = packText(facts);
        core.PackPress? check(Uint8List? bytes) => core.packButton(digest: digest, package: bytes, offer: offer, text: text);
        final command = _program.read(check);
        if (command != null) await _run(command, host, facts.thread);
      },
    );
  }

  Future<void> _run(core.PackPress command, PluginHost host, int thread) async {
    try {
      final gated = GatedHost(host, plugin: this, thread: thread, openLink: _openLink);
      final value = command.value;
      switch (command.verb) {
        case core.PackVerb.say:
          gated.say(value);
        case core.PackVerb.copy:
          gated.copy(value, say: command.say ?? 'Copied');
        case core.PackVerb.write:
          gated.write(value);
        case core.PackVerb.read:
          await gated.markRead(thread);
        case core.PackVerb.move:
          gated.move(thread, value.isEmpty ? null : value);
        case core.PackVerb.link:
          await gated.openLink(value);
      }
    } catch (e) {
      onError(this, e);
    }
  }

  // --- texts as they come (A.8.6) ----------------------------------------------------------------------------------

  /// Its one incoming rule: what to do with a text that landed in [section], from every rule of the pack's for that
  /// section whose switch is on and whose condition holds.
  List<IncomingAction> _incomingRule(MessageFacts facts, TagSet tags, String? section, PluginPrefs prefs) {
    if (section == null) return const [];
    final answer = _show(facts, tags, prefs, place: section);
    return [if (answer?.read == true) const MarkRead(), if (answer?.mute == true) const MuteNotification()];
  }

  // --- its settings (A.7) ------------------------------------------------------------------------------------------

  PluginSetting _setting(int index, PackSetting s) {
    final icon = s.icon == null ? null : Lucide.all[s.icon];
    switch (s.type) {
      case 'toggle':
        var hint = s.hint;
        // A computer or a paired iPhone never runs a pack's incoming rules (ListPlugins._arrived): its switch says so.
        if (_layout.phoneOnly.contains(index)) {
          hint = [?hint, 'Switch it on in Uplink on your phone: it does nothing here.'].join(' ');
        }
        return PluginSetting.toggle(key: s.key!, label: s.label, hint: hint, fallback: s.fallback, icon: icon);
      case 'choice':
        return PluginSetting.choice(key: s.key!, label: s.label, hint: s.hint, icon: icon, options: s.options, choice: s.choice!);
      case 'words':
        return PluginSetting.words(key: s.key!, label: s.label, hint: s.hint, icon: icon, placeholder: s.placeholder);
      case 'heading':
        return PluginSetting.heading(label: s.label, hint: s.hint);
      default:
        return PluginSetting.note(label: s.label, hint: s.hint, icon: icon);
    }
  }
}
