/// Whether a device signs in to a network with a sign-in the account keeps (lib/inbox/curl_sync.dart does it).
///
/// The rules alone: what is known goes in and what to do comes out, with no network, storage, clock or screen, so that
/// they can be written in another language as they are. `test/sign_in_vectors.json` is what any such copy is held to.
library;

/// What a device does with a sign-in the account keeps.
enum SyncedUse {
  /// Nothing, for now or for good.
  leave,

  /// Signs in with it, switching the network on first where it is off.
  signIn,

  /// Makes the network ready and asks the person for the passcode that goes with it.
  askPasscode,
}

/// A sign-in that was tried on this device and did not work: which one (its fingerprint), how many times, and when last,
/// in milliseconds. Kept as `mark:times:at`.
class FailedSignIn {
  const FailedSignIn(this.mark, this.times, this.at);
  final String mark;
  final int times, at;

  static FailedSignIn read(String words) {
    final p = words.split(':');
    if (p.length != 3) return const FailedSignIn('', 0, 0);
    return FailedSignIn(p[0], int.tryParse(p[1]) ?? 0, int.tryParse(p[2]) ?? 0);
  }

  String get words => '$mark:$times:$at';

  /// How long after each failure the next try waits: five tries in all, over about a day.
  static const waits = [Duration(minutes: 5), Duration(minutes: 30), Duration(hours: 3), Duration(hours: 20)];

  /// Whether it is time to try again: never once every wait has been used.
  bool due(int now) => times > 0 && times <= waits.length && now - at >= waits[times - 1].inMilliseconds;
}

/// What a device that is not signed in to the network, nor signing in, does with a sign-in made at [at] whose cookies
/// have the fingerprint [mark].
SyncedUse syncedUse({
  required String mark,
  required int at,
  required int now,

  /// An Android phone, which takes the network's switch from the person's other devices too.
  required bool phone,

  /// The network is on here; it can be switched on here (this build has it, or can fetch what it runs on); it is one that
  /// signs in here whether it was switched on or not (Discord); it asks for a passcode besides (X).
  required bool on,
  required bool canConnect,
  required bool always,
  required bool passcode,

  /// It was switched off by the person, here or on another device. False where the app settled it off by itself, as it
  /// does every network a device finds no session of at its first start.
  required bool switchedOff,

  /// The person has it on on another device; and when they switched it on, 0 where they did not since the list of what is
  /// on began.
  required bool asked,
  required int askedAt,

  /// The fingerprints of what this device last signed in with, and last tried; when the last it dealt with was made; and
  /// the last that failed.
  required String done,
  required String tried,
  required int applied,
  required FailedSignIn failed,
}) {
  // Left off, but not where a phone's person switched it on again since, by signing in to it on another device: the
  // switch here cannot follow by itself (PluginSync leaves off what has to be fetched).
  if (switchedOff && !(phone && askedAt > 0)) return SyncedUse.leave;
  // These very cookies signed in with here before, and since signed out of: not again, whatever time they carry. Only
  // another sign-in, made somewhere since, is tried. (Tried alone, from a build that kept nothing else, was set before
  // the sign-in was asked for and stayed whether it worked or not: it is one that worked only where it was applied too.)
  if (done == mark) return SyncedUse.leave;
  if (tried == mark && at <= applied) return SyncedUse.leave;
  // Tried and not signed in: again later, a few times, further apart each time.
  if (failed.mark == mark && !failed.due(now)) return SyncedUse.leave;
  // Nothing newer than what was last signed in with: it likely ran out here the same way.
  if (applied > 0 && at <= applied) return SyncedUse.leave;
  // Switched on by itself on a phone alone. A passcode is asked for only there: elsewhere the person starts it.
  final byItself = phone && asked && canConnect;
  if (passcode) return byItself ? SyncedUse.askPasscode : SyncedUse.leave;
  return on || byItself || always ? SyncedUse.signIn : SyncedUse.leave;
}
