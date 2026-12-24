# Uplink Studio

For a native Mac review copy, run `sh tool/design-studio/build-mac.sh`.
The script prints the path to a separate Uplink Design.app in `build/design/`.
That copy skips desktop updates on every launch, including launches from Finder.
The normal release command keeps its existing update settings.

With Flutter and Chrome installed, run `tool/design-studio/start.command` from the repository root.
Keep the terminal open. The launcher opens [Studio](http://127.0.0.1:7358/) in Chrome with Flutter hot reload.
Press Control-C in that terminal to stop it.

Use the scene menu or ⇧⌘K to jump to a screen. **Selectors** opens the network selector playground.
Use the reset button or ⇧⌘R to reopen a scene. For a specific starting screen, run

```sh
UPLINK_SCENE='Voice & video' tool/design-studio/start.command
```

Studio uses the app widgets in `lib/` and local sample data in `test/studio/`.
The desktop layout runs in Flutter web. The device list and mic meter use simulated inputs.
Use a native build to check hardware, calls, or OS integration.

## Stardust for Two

Build the [offline animation preview](../../build/stardust/index.html) from the repository root.

```sh
flutter test tool/design-studio/stardust/render_test.dart
node tool/design-studio/stardust/pack.mjs
```

**View current** shows Jewel with Float. The three pieces drift independently.
Move the pointer around the card to tilt it and steer its reflection.
**Back to Gemini** restores the selection. Drag the timeline to pause or tap the artwork
to replay. The preview uses Flutter renders with sample data and never sends or copies an invite.

## Motion studies

Open **Motion** in Studio or start at [Daily sweep](http://127.0.0.1:7358/?motion=metrics).
The numbered menu searches by screen or interaction. **Replay** runs the current study in place.
**Play all** steps through the screens. Click inside the app to pause the tour. The crosshair outlines the controls during playback.
Choose 1×, 0.5× or 0.25× to change playback speed. **Preview off** lets you compare the existing app.
Use the refresh button to reopen a scene after navigating away. Some studies fit a wider desktop layout
into small windows to keep the relevant side panels visible.

For a separate, local web review with the built-in plugins, run these commands from the repository root.

```sh
python3 tool/design-studio/run.py --build-motion
python3 -m http.server 7361 --bind 127.0.0.1 --directory build/motion-studio/web
```

Open [Uplink Motion](http://127.0.0.1:7361/), [play the tour](http://127.0.0.1:7361/?motion=metrics&play=all), or link to a target such as
[Quick replies](http://127.0.0.1:7361/?motion=suggestions) or
[Mic toggle](http://127.0.0.1:7361/?motion=microphone). Press Control-C to stop the server.

The [21 studies](../../test/studio/motion_studies.dart) keep their original review numbers.
[Control effects](../../apps/uplink/lib/ui/interaction_motion.dart) run on real interactions in the app.
To try them directly without the replay controls, open [Messages](http://127.0.0.1:7361/?scene=Messages)
or [TL;DR](http://127.0.0.1:7361/?scene=TL%3BDR).
System reduced motion and Uplink’s motion preferences take precedence over playback.

## Color studies

Open **Colors** in Studio, then choose one of 30 numbered studies. Use ⇧⌘[ and ⇧⌘] to step through the list. **Original** restores the sample account’s previous bubble choice and removes the overlay. The studies stay in Studio. They do not add presets to the shipping app.

Start on a particular design with `UPLINK_COLORS=3 tool/design-studio/start.command` or use `?colors=3` in the Studio URL. Edit [the catalog](../../test/studio/color_catalog.dart) to change individual colors, row marks, message outlines, composer edges and settings panels. [ColorStudy](../../test/studio/color_studies.dart) maps those choices onto the app’s surfaces.

Open [Color studies](colors/review.html) directly in a browser to see Messages, Circle and Settings with the same sample data for every design. **Compare** starts with the original on the left. Choose either title to change that side, click a screen to enlarge it, or star favorites and go to **All 30 → Saved**. Favorites stay in the current browser when local storage is available.

The browser preview reads local images from `build/color-studies/`. The [standalone copy](../../build/uplink-color-studies.html) includes all images in one file. To rebuild both from the repository root, use Flutter, Node and `cwebp`.

```sh
flutter test --no-pub test/studio/color_studies_test.dart test/studio/capture_colors.dart
node tool/design-studio/colors/pack.mjs
```

## Hot reload

The launcher watches Dart and CSS edits. If Flutter rejects a structural edit, Studio
restarts the preview and clears in-memory changes. Editing `test/studio/fixtures.dart`
or running `touch build/studio/restart` also starts a fresh preview.
The temporary Flutter project and its extra assets live under `build/studio/`.
