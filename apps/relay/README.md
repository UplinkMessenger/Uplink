# Uplink Relay

The relay Uplink hosts, with a window of its own, that runs without Uplink open (docs/CIRCLE_RELAYS.md, section 7). It
lives in the menu bar on the Mac and the tray on Windows and Linux, keeps running with its window closed, and starts
with the computer where the person chooses.

```
cd apps/relay
flutter run -d macos
flutter test
```

## Where it sits

`apps/relay/` is a Flutter app of its own, with its own pubspec, depending on the app (`ghost_messaging`) and the relay
(`relay/`) by path. It runs the same `RelayHost` Uplink does (lib/relay_host/relay_host_io.dart), and will show the same
Host Relay wizard and dashboard, from the same code rather than a copy.

The cost: depending on the whole app brings the app's plugins (WebRTC, media_kit and the rest) and its 34 MB of assets
into this build, though it uses none of them. When the stages are merged, moving lib/relay_host and the Host Relay
screens into a package of their own (`packages/relay_host`, say) that both the app and this depend on drops them. That
is a move of files the other stages are editing now, so it waits.

## One relay, two programs

Uplink and Uplink Relay run the same relay: the same key (`relay-key.json`) and folder (`relay/` in the folder Uplink
keeps everything in, `~/Library/Application Support/Ghost Messaging/relay` on the Mac), so moving it from one to the
other changes nothing for its circles. Only one runs it at a time. lib/relay_host/handover.dart has the whole of it:

- `run.lock`, held with the system's lock by whichever runs the hub; a crash lets it go.
- `home.json`, which of the two the person chose (Uplink until they choose). Only that one starts it.
- `handover.json`, the choices (door, port, public relay, link helpers) and pass phrase handed to the other as it
  moves, read once.

Moving it to the window: Uplink Relay writes `home.json`, waits up to 15 s for the lock; Uplink, at its next look (2 s),
hands over and stops. Moving it back is the same the other way; Uplink, open with its relay on, starts it by itself.
Pausing in the window lets the lock go but keeps the window as home, so Uplink doesn't take it.

## Its own

- Bundle id `com.infamousvague.uplinkrelay` (Uplink's is `com.infamousvague.ghostmessaging.mac`), so its Keychain
  items and its one copy are its own.
- Its choices in `Uplink Relay/choices.json` beside Uplink's folder (`UPLINK_RELAY_DIR` to move it), its pass phrase
  in `secrets.json` there for now (the folder is closed to other accounts, and the relay's key is beside it in plain
  text already); the Keychain and its kin with the release build.
- One copy at a time: `app.lock` in its own folder; a second copy asks the first to open its window and ends.
- Not sandboxed on the Mac, as Uplink is not: it shares Uplink's folder. `LSUIElement`: no Dock icon.

## Where stage 1's wizard and dashboard go

lib/ui/relay_window.dart, `RelayHome.body`: today the relay's own controls and an empty "Set up and dashboard" section
(`host-relay-slot`). Once stage 1 is merged, replace that section with its wizard until the relay is set up here and its
dashboard after, each given `shell.host` (a `RelayHosting`, the same object Settings › Host Relay is given in Uplink).
The window already has what the Settings kit needs: Glacier's theme with the app's stylesheets (loaded from
`packages/ghost_messaging/assets/css/`) and `installSettingsStyles`, and the app's fonts under their own names.

## Windows and Linux

The Dart is the same; what they still need is building and trying on each:

- Windows: the tray's `.ico` is in assets; the Run key is launch_at_startup's; the window and file are named Uplink
  Relay, the binary still `uplink_relay.exe`. Not built yet: built in glyph like Uplink's, or on a Windows machine.
  An installer, and the Windows firewall's question the first time the local network's door opens, are still to do.
- Linux: tray_manager (nativeapi) needs `libayatana-appindicator3-dev` to build and a panel with an indicator area to
  show; the autostart file goes in `~/.config/autostart`. Application id `com.infamousvague.uplinkrelay`. Not built
  yet.
- Both: the app's own folder on Linux is under `~/Library/Application Support` as Uplink's is
  (DeskStore.defaultDir); Uplink Relay follows it so the relay's folder is the same.
