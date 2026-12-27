/// Opening the app and recording the choices made at first start.
library;

import 'package:uplink_core/uplink_core.dart' show firstScreen;
import '../analytics/analytics.dart';
import '../app_state.dart';
import '../store_build.dart';
import 'package:uplink_core/uplink_core.dart' as core show usernameDue;
import '../app_version.dart' show appVersion;
import '../ui/shell/whats_new.dart' show changelogSeenKey;

/// Set at a new install's first start: the username and password are asked for next (lib/main.dart), once. An install
/// that started before 2026-11-20 is not asked; Settings › Me has the account for it.
const accountDueKey = 'account_due';

/// The choice that texts were passed by (lib/main.dart opens the app without them, until Settings › Texts).
const textsSkippedKey = 'texts_skipped';

bool _begin(AppState app, {bool usable = false, bool pass = false}) {
  final screen = firstScreen((
    usable: usable,
    skipped: app.flag(textsSkippedKey, fallback: false),
    settingUp: app.flag('rcs_setup', fallback: false),
    onboarded: app.flag('onboarded', fallback: false),
    pass: pass,
    started: false,
    store: StoreBuild.on,
    alpha: app.choice('alpha_invite', ''),
    seen: app.choice(changelogSeenKey, ''),
    version: appVersion,
  ));
  for (final change in screen.changes) {
    app.set(change.name, change.value);
  }
  if (screen.first) Analytics.instance.capture(UsageEvent.onboardingDone, {'replay': false, 'texts': 'skipped'});
  return screen.opens;
}

/// Texts passed by without being asked about: a phone that can't send texts has passed them by and goes straight on
/// to its username; texts are off until they are turned on in Settings › Texts.
void passTextsBy(AppState app) => _begin(app, pass: true);

/// As the app starts, and each time it comes back: whether it opens, which is when Uplink can send texts ([usable]) or
/// they were passed by. A phone that can't send them passes them by here ([passTextsBy]), a new install so marked; not
/// one part way through setting up RCS from Settings (lib/ui/inbox/rcs_setup.dart `rcs_setup`), whose steps carry on in
/// place of the app (lib/main.dart).
bool appOpens(AppState app, {required bool usable}) => _begin(app, usable: usable);

/// Whether the username comes before the app (lib/standalone/welcome.dart): an install marked new at its first start
/// ([accountDueKey]) that has no username yet ([named]). The mark stays on where the name was had by another way than that
/// page's end, so one signed in to an account isn't asked either.
bool usernameDue(AppState app, {required bool named}) =>
    core.usernameDue(app.flag(accountDueKey, fallback: false), named || app.choice('acct_address', '').isNotEmpty);
