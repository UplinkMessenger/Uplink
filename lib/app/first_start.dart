/// What a new install is marked with at its first start, and texts passed by. These were the first-run walkthrough's
/// (lib/onboarding, removed 2026-12-12, Matt: "ship it with no walkthrough we don't need a walkthrough at all"; "yeah
/// let's remove it, we don't use it now anyways we just ask for a username"): lib/main.dart now calls them as the app
/// starts, and a new install goes straight to its username (lib/standalone/welcome.dart).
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

/// What an install is marked with as it gets past its start: one doing so for the first time (no 'onboarded' flag yet)
/// is to be asked for its username and password next ([accountDueKey]) and into the alpha testers' circle once it has
/// a name (lib/ui/circles/alpha_invite.dart); and a new install has nothing new to be told of, so its notes start
/// after the version it began with (lib/ui/shell/whats_new.dart). An install marked before is asked nothing again.
void startedFresh(AppState app) => _begin(app, started: true);

bool _begin(AppState app, {bool usable = false, bool pass = false, bool started = false}) {
  final screen = firstScreen((
    usable: usable,
    skipped: app.flag(textsSkippedKey, fallback: false),
    settingUp: app.flag('rcs_setup', fallback: false),
    onboarded: app.flag('onboarded', fallback: false),
    pass: pass,
    started: started,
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
/// ([accountDueKey]) that has no username yet ([named]).
bool usernameDue(AppState app, {required bool named}) => core.usernameDue(app.flag(accountDueKey, fallback: false), named);
