/// Links opened into the computer's app: the invite page's Open in Uplink (website/public/join) opens
/// `ghostmsg://join/#c.…`, which the Mac hands over through its AppDelegate and Windows through the copy of the app
/// it starts (windows/runner/links.cpp), Linux through the copy of the app the desktop starts (linux/runner/links.cc)
/// and an iPhone through its scene (ios/Runner/SceneDelegate.swift), all on "ghost_desktop/links".
///
/// A circle's link, with the app set up: its invite raised (Join and Not now), as on a phone. Before that (the welcome,
/// pairing): held, and the circle joined and opened once the app is set up (lib/circles/pending_link.dart).
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../analytics/analytics.dart';
import '../circles/pending_link.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../friends/pending_add_link.dart';
import '../ui/people/add_me.dart' show askToAdd;
import '../ui/circles/circle_invite_card.dart' show openCircleLink;
import '../ui/common/common.dart' show toast;
import '../ui/network/relay_host_section.dart' show askToUseRelay;
import '../ui/shell/shell.dart';

/// Hears the links the system hands the app, and opens the circle each names.
class DeskLinks {
  DeskLinks._();

  static const _channel = MethodChannel('ghost_desktop/links');
  static bool _started = false;
  static int _version = 0;

  /// The app's own scheme, as the invite page writes it.
  static const scheme = 'ghostmsg://join/';

  /// The link in [url] as the app knows a circle's: `ghostmsg://join/#c.…` is `https://satellite.im/join/#c.…`.
  static String normalise(String url) => core.joinAddress(url);

  /// Whether [url] is someone's add-me link (lib/friends/add_link.dart), in the app's own scheme or the site's.
  static bool isAddLink(String url) => core.openText(url, core.OpenFrom.desktop).place == core.OpenPlace.add;

  /// The add-me link held from before the frame was up, and forgotten; null where none is. The frame asks once it is
  /// on the screen (lib/ui/shell/shell.dart), and asks to add them then.
  static String? takeHeldAdd() => PendingAddLink.take();

  /// Listens for links, and takes any the app was started with.
  static Future<void> start() async {
    if (_started) return;
    _started = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open' && call.arguments is String) await opened(call.arguments as String);
      return null;
    });
    try {
      final waiting = await _channel.invokeListMethod<String>('take');
      for (final url in waiting ?? const <String>[]) {
        await opened(url);
      }
    } catch (_) {
      // A build without the native half: no links come.
    }
  }

  /// [url] was opened into the app.
  static Future<void> opened(String url) async {
    final version = ++_version;
    final shell = AppShellState.live;
    final plan = core.deskExternal(url, shell != null && shell.mounted);
    if (plan.event case final kind?) {
      Analytics.instance.capture(UsageEvent.externalOpened, {'kind': kind});
    }
    switch (plan.action) {
      case core.DeskExternalAction.ignore:
        return;
      case core.DeskExternalAction.relay:
        await askToUseRelay(shell!.context, plan.link);
      case core.DeskExternalAction.add:
        askToAdd(shell!.context, plan.link);
      case core.DeskExternalAction.holdAdd:
        await PendingAddLink.hold(plan.link);
      case core.DeskExternalAction.holdCircle:
        await PendingCircleLink.hold(plan.link);
      case core.DeskExternalAction.circle:
        final live = shell!;
        if (!openCircleLink(live, plan.link, current: () => version == _version) && live.mounted) {
          toast(live.context, 'That circle link isn\'t complete. Ask for it again.');
        }
    }
  }
}
