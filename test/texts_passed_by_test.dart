import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/first_start.dart';
import 'package:ghost_messaging/ui/circles/alpha_invite.dart';
import 'package:ghost_messaging/ui/settings_panes.dart' show appVersion;
import 'package:ghost_messaging/ui/whats_new.dart' show changelogSeenKey;

/// The app no longer opens on the page that asks to be the phone's texting app (Matt, 2026-11-29: "i don't want to
/// show the text messaging section in the onboarding"): a phone that can't send texts is marked as having passed them
/// by, and as a new install is, so its username comes next.
void main() {
  test('a new phone passes texts by and is marked as a new install: its username next, the alpha invite due, no old notes', () {
    final app = AppState();
    passTextsBy(app);
    expect(app.flag(textsSkippedKey, fallback: false), isTrue);
    expect(app.flag('onboarded', fallback: false), isTrue);
    expect(app.flag(accountDueKey, fallback: false), isTrue);
    expect(app.choice(alphaInviteKey, ''), alphaInviteDue);
    expect(app.choice(changelogSeenKey, ''), appVersion);
  });

  test('a phone set up before, whose texts stopped working, passes them by and is asked nothing a new install is', () {
    final app = AppState()
      ..setFlag('onboarded', true)
      ..set(changelogSeenKey, '0.12.60');
    passTextsBy(app);
    expect(app.flag(textsSkippedKey, fallback: false), isTrue);
    expect(app.flag(accountDueKey, fallback: false), isFalse);
    expect(app.choice(alphaInviteKey, ''), isEmpty);
    expect(app.choice(changelogSeenKey, ''), '0.12.60');
  });

  // Matt, 2026-12-12: "ship it with no walkthrough we don't need a walkthrough at all": what lib/main.dart asks as the
  // app starts (appOpens, then usernameDue) decides between the username page and the app, with nothing before them.
  test('a new install that can\'t send texts opens at once, at its username, marked as new', () {
    final app = AppState();
    expect(appOpens(app, usable: false), isTrue, reason: 'no walkthrough holds it back');
    expect(usernameDue(app, named: false), isTrue, reason: 'the username page first');
    expect(app.flag(textsSkippedKey, fallback: false), isTrue, reason: 'texts off until Settings › Texts');
    expect(app.flag('onboarded', fallback: false), isTrue);
    expect(app.choice(alphaInviteKey, ''), alphaInviteDue);
    expect(app.choice(changelogSeenKey, ''), appVersion);
    expect(usernameDue(app, named: true), isFalse, reason: 'once it has one, the app');
  });

  test('an install set up before starts in the app, asked nothing again', () {
    final app = AppState()
      ..setFlag('onboarded', true)
      ..set(changelogSeenKey, '0.13.60');
    expect(appOpens(app, usable: false), isTrue);
    expect(usernameDue(app, named: false), isFalse);
    expect(app.choice(alphaInviteKey, ''), isEmpty);
    expect(app.choice(changelogSeenKey, ''), '0.13.60');
    final texting = AppState()..setFlag('onboarded', true);
    expect(appOpens(texting, usable: true), isTrue);
    expect(texting.flag(textsSkippedKey, fallback: false), isFalse, reason: 'texts that work are not passed by');
  });

  test('part way through setting up RCS, the app waits on those steps, not the username', () {
    final app = AppState()
      ..setFlag('onboarded', true)
      ..setFlag('rcs_setup', true);
    expect(appOpens(app, usable: false), isFalse);
    expect(app.flag(textsSkippedKey, fallback: false), isFalse);
  });
}
