/// The reminder to back up an account. Sign-up no longer shows the recovery words
/// (lib/standalone/welcome.dart); instead the conversations list reminds (lib/ui/chat/conversations.dart, `secure-notice`)
/// until the account is secured one of two ways:
///
/// - **The recovery words backed up** ([wordsBackedUpKey]): shown on this device (Settings › Me › Show recovery words,
///   ShowWordsScreen) or written down and checked (CreateAccountScreen), as the old reminder counted them seen.
/// - **A password set** (Account.noPasswordYet false): Settings › Me › Set a password. An account made with a password
///   (a browser's, or one made from Settings › Me) has one from the start, and is never reminded.
///
/// **When**: [remindEvery] after the account is made at sign-up ([startSecureReminder]), then at most once every
/// [remindEvery] after Later ([secureReminderLater]). An account made before this (no date kept, and no record of its
/// words being seen) is reminded at once, then the same.
///
/// Both marks are this device's own (AppState and the account's store are kept per device): a password set or words
/// seen on another device of the account does not stop the reminder here until it is done here too.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart';

import '../../account/account.dart';
import '../../analytics/analytics.dart';
import '../../app_state.dart';

/// Set once the recovery words have been shown on this device (or written down and checked): the account is backed up.
const wordsBackedUpKey = 'words_backed_up';

/// When the reminder is next due, in milliseconds since the epoch: set at sign-up and by Later.
const secureRemindAtKey = 'secure_remind_at';

/// How long the reminder waits: after sign-up, and after each Later.
final remindEvery = Duration(milliseconds: core.entryRemindAt(0));

/// Whether this device's account has neither a password of its person's nor its words backed up. Account.noPasswordYet
/// is true only for a signed-in account made with no password typed; a test gives its own.
@visibleForTesting
bool Function() accountWithoutPassword = () => Account.instance.noPasswordYet;

/// The words were shown here, or written down and checked: no reminder again.
void wordsBackedUp(AppState app) {
  if (!app.flag(wordsBackedUpKey, fallback: false)) {
    Analytics.instance.capture(UsageEvent.backupCompleted, {'method': 'words_shown'});
  }
  app.setFlag(wordsBackedUpKey, true);
}

/// An account just made at sign-up: the first reminder [remindEvery] from [now].
void startSecureReminder(AppState app, {DateTime? now}) => _remindFrom(app, now ?? DateTime.now());

/// Later: asked again [remindEvery] from [now], not before.
void secureReminderLater(AppState app, {DateTime? now}) => _remindFrom(app, now ?? DateTime.now());

void _remindFrom(AppState app, DateTime now) => app.set(secureRemindAtKey, '${core.entryRemindAt(now.millisecondsSinceEpoch)}');

/// Whether the list shows the reminder at [now]: an account with no password and its words not backed up, once its
/// date has come (at once where none is kept).
bool secureReminderDue(AppState app, {DateTime? now}) {
  return core.entryReminder(
    now: (now ?? DateTime.now()).millisecondsSinceEpoch,
    at: app.choice(secureRemindAtKey, ''),
    noPassword: accountWithoutPassword(),
    backedUp: app.flag(wordsBackedUpKey, fallback: false),
  );
}
