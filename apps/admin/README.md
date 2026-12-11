# Uplink Admin

An Uplink account's circles and spaces, looked after from a window of their own, with Uplink's own screens: circles
the account owns or helps run, its own spaces, and spaces websites made with the SDK (`<uplink-chat>`), by their link
and owner's key. The desktop side of the SDK's dashboard (satellite.im/sdk/admin), and more.

```
cd apps/admin
flutter run -d macos
flutter test                    # --update-goldens writes test/shots/admin-*.png
```

## What it does

- **Overview**: how many circles, spaces and people, who is here now and who is banned; a card for each circle and
  space.
- **People**: everyone seen in the circles it looks after, found by name or id. Each one's circles and roles, and
  kicking, banning and unbanning them in one circle or banning them from every one at once ("Ban from all").
- **A circle**: Uplink's circle settings (`CircleSettingsPage`, embedded: overview, roles and permissions, plugins,
  members with kicks and bans, invites, the welcome, paid entry, spaces, leaving or deleting it), and its spaces' chats,
  where messages are deleted and people muted as in Uplink.
- **A space of the account's own**: its people, roles and bans (`RolesScreen`), who may post (everyone, comments only,
  only roles), the link and the HTML to put it on a website, and its chat.
- **A space made with the SDK**: the same, opened as its owner by the key the site made it with, plus the name posts
  from here go under and forgetting it on this computer.

Which circles count (`managedCircles`, lib/admin_model.dart): those it owns, those whose owner made it an admin, and
those where a role lets it change the circle, its spaces or its roles. Not one where it may only invite.

## A device of the account

It signs in as Uplink does on a second computer (`SignInScreen`: username and password, recovery words, or a code
the phone scans), and becomes another device of the account. It keeps a folder of its own, never Uplink's, so the two
never read or delete each other's:

- macOS `~/Library/Application Support/Uplink Admin`
- Windows `%APPDATA%\Uplink Admin`
- Linux `$XDG_DATA_HOME/uplink-admin` (`~/.local/share/uplink-admin`)

`UPLINK_ADMIN_DIR` names another (a second copy, a test). The account's keys are kept in a file there
(`StandaloneCalls(keychain: false)`), as Uplink keeps them on Windows and Linux; the per-device folders Uplink keeps
elsewhere (`keptDir`) go under `kept/` in it (`keptBase`, lib/net/kept_files_io.dart). The SDK spaces, owners' keys
and all, are in `sdk-spaces.json`, readable only by the computer's person (mode 600).

It starts only what looking after circles needs (lib/boot.dart): the relay, the account's spaces and circles, the
profile and the account. Not friends, direct messages, the Claude chat, notes or files: those are Uplink's, and a
second device answering them would answer twice.

## Where it sits

Like Uplink Relay (apps/relay), a Flutter app of its own depending on the app (`ghost_messaging`) by path, so its
screens are Uplink's own code rather than copies. It doesn't run `desktopMain`, which needs Uplink's native code (the
Keychain, its window channels); it boots as Uplink does on its own (lib/main.dart), with a restart and a way to open
links of its own.

The app's stylesheets, words, art and fonts are reached through `assets`, a link to the app's own folder. A Windows
checkout makes links only where Git's `core.symlinks` is on; a build there without it needs the folder copied in.

Not yet: a release script (tool/release*.mjs build Uplink and Uplink Relay, not this), and a web build to put this in
place of satellite.im/sdk/admin (the SDK spaces' file and `places.dart` are the computer's; a browser's store would
stand in for them).
