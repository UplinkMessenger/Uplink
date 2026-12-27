/// What a pack's button may ask of the app: the screen's own host, with every verb held to what the pack declared and
/// to the conversation the button was offered on. A refused call does nothing, and is told to the pack's registry and
/// to whoever keeps its errors, so a developer sees what their pack tried.
library;

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../sms.dart';
import '../plugin.dart';
import 'format.dart';
import 'pack_plugin.dart';

/// How often a pack has spoken and copied lately. One GatedHost is made per press, so these live with the pack's
/// plugin, as an Expando keeps them, not with the host.
final Expando<core.PackRecent> _lately = Expando('pack lately');

/// Made for one press of one button of [plugin]'s (PackPlugin._run): each verb goes on to [inner] only where the pack
/// lists its permission, within its limits, and for the conversation the button was offered on.
class GatedHost implements PluginHost {
  GatedHost(this.inner, {required this.plugin, required this.thread, Future<bool> Function(String url)? openLink}) : _openLink = openLink;
  final PluginHost inner;
  final PackPlugin plugin;
  final int thread;                                   // the conversation the action was offered on
  final Future<bool> Function(String url)? _openLink;

  core.PackGranted? _gate(core.PackVerb verb, {int? target, String? value, String? say, int now = 0}) {
    final granted = core.packGate(
      gate: (
        verb: verb, permissions: [for (final PackPermission permission in plugin.pack.permissions) permission.wire],
        offered: thread, thread: target ?? thread, tabs: plugin.ownTabs.toList(),
        link: plugin.pack.links.firstOrNull, value: value, say: say,
      ),
      had: _lately[plugin], now: now,
    );
    if (granted?.recent case final recent?) _lately[plugin] = recent;
    return granted;
  }

  // Nothing else happens: the pack's registry hears of it (the Developer log, a pack in development's own list), and
  // its owner is told (InstalledPlugins does nothing more with a refusal: the error is its record).
  void _refuse(String verb) {
    plugin.onTrouble?.call(plugin, 'refused $verb');
    plugin.onError(plugin, StateError('$verb refused for ${plugin.id}'));
  }

  @override
  PluginPrefs get prefs => inner.prefs;

  /// Cut to 80; at most once every 1.5 s per pack, else dropped.
  @override
  void say(String words) {
    final granted = _gate(core.PackVerb.say, value: words, now: plugin.clock().millisecondsSinceEpoch);
    if (granted == null) return _refuse('say');
    inner.say(granted.value!);
  }

  /// Needs copy; cut to 200; at most 10 a minute per pack.
  @override
  void copy(String text, {String? say}) {
    final granted = _gate(core.PackVerb.copy, value: text, say: say, now: plugin.clock().millisecondsSinceEpoch);
    if (granted == null) return _refuse('copy');
    inner.copy(granted.value!, say: granted.say);
  }

  /// Refused: a pack's button never opens another conversation.
  @override
  void open(int thread) => _refuse('open');

  /// Needs markread; only the conversation it was offered on.
  @override
  Future<void> markRead(int thread) async {
    if (_gate(core.PackVerb.read, target: thread) == null) return _refuse('markread');
    await inner.markRead(thread);
  }

  /// Needs move; only the conversation it was offered on, into Messages (null) or one of the pack's own tabs.
  @override
  void move(int thread, String? section) {
    final granted = _gate(core.PackVerb.move, target: thread, value: section);
    if (granted == null) return _refuse('move');
    inner.move(thread, granted.value);
  }

  /// Needs write; cut to 300. Nothing is sent: it goes into what the person is writing.
  @override
  void write(String text) {
    final granted = _gate(core.PackVerb.write, value: text);
    if (granted == null) return _refuse('write');
    inner.write(granted.value!);
  }

  /// Refused: a pack has no pages of its own.
  @override
  void present(WidgetBuilder page) => _refuse('present');

  /// Refused: a pack never deletes.
  @override
  Future<void> deleteThread(int thread) async => _refuse('deleteThread');

  @override
  Future<void> reload() => inner.reload();

  /// Needs links; only the pack's one link; Sms.instance.openLink unless given.
  Future<void> openLink(String url) async {
    final granted = _gate(core.PackVerb.link, value: url);
    if (granted == null) return _refuse('link');
    await (_openLink ?? Sms.instance.openLink)(granted.value!);
  }
}
