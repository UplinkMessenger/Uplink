/// A circle's invite link held until the app is set up.
///
/// Two ways one comes to be held:
/// - opened while the app is still being set up (the welcome, on a phone or a computer), when there is
///   no list to show it in yet;
/// - copied by the invite page (website/public/join) as its Get the app button is pressed: read from the clipboard once, the
///   first time the app is set up on this install, where that is a circle's link.
///
/// Once the app is set up (the list on the screen, lib/ui/shell/shell.dart), the held link is taken: the circle joined and
/// opened, as the person asked by opening it or by getting the app for it.
library;

import 'package:flutter/services.dart';

import '../sms.dart';
import 'package:uplink_core/uplink_core.dart' as rust;

/// The one link held, kept in the app's prefs so it outlasts the app being closed mid-setup: [hold] it, [take] it.
class PendingCircleLink {
  PendingCircleLink._();

  /// The pref the held link is under; '' once taken.
  static const _key = 'pending_circle_link';

  /// Set once the clipboard has been looked at, so it is looked at only on a new install's first setup.
  static const _clipKey = 'pending_clip_checked';

  /// For a test: the prefs in place of the app's, and the clipboard's words in place of the system's.
  static Future<Map<String, String>> Function() readPrefs = () => Sms.instance.prefs();
  static Future<void> Function(String key, String value) writePref = (k, v) => Sms.instance.setPref(k, v);
  static Future<String?> Function() readClipboard = () async => (await Clipboard.getData(Clipboard.kTextPlain))?.text;

  /// What is held in memory too, for the moment between holding it and the pref being written.
  static String? _held;

  /// Holds the circle's link in [text] for when the app is set up; false where [text] has none.
  static Future<bool> hold(String text) async {
    // A circle's link, or a blend's invite (lib/circles/blend.dart): offered once the app is set up.
    final to = rust.openText(text, rust.OpenFrom.phone);
    final link = to.place == rust.OpenPlace.add ? null : to.pending;
    if (link == null) return false;
    _held = link;
    await writePref(_key, link);
    return true;
  }

  /// Signup and the shell share one install handoff. Never read unrelated
  /// clipboard text again, or let it override a link opened directly.
  static Future<String?> installInvite(Map<String, String> prefs, {required bool fresh}) async {
    final action = _plan(prefs, fresh);
    if (action.markChecked) await writePref(_clipKey, '1');
    if (!action.checkClipboard) return null;
    try {
      return await readClipboard();
    } catch (_) {
      return null;
    }
  }

  /// The link held, and forgotten: null where none is. On a new install's first setup, a circle's link on the
  /// clipboard (the invite page copies it) where none is held; the clipboard is looked at only that once, and only
  /// where this install is in no circle yet ([fresh]).
  static rust.PendingSpaceLink _plan(Map<String, String> prefs, bool fresh) =>
      rust.pendingSpaceLink(checked: prefs[_clipKey] == '1', fresh: fresh, held: _held, saved: prefs[_key]);

  static Future<String?> take({required bool fresh}) async {
    final prefs = await readPrefs();
    final clip = await installInvite(prefs, fresh: fresh);
    final link = _plan(prefs, fresh).link;
    _held = null;
    if (link != null) await writePref(_key, '');
    return link ?? rust.pendingSpaceInvite(clip ?? '');
  }
}
