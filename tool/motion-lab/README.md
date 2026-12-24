# Uplink motion lab

Open [index.html](index.html) directly in a browser. To bundle the preview with its fonts, icons, images and licenses, run `node tool/motion-lab/pack.cjs` from the repo. The resulting `build/uplink-motion-lab.html` also works offline. Everything in the preview uses sample data, including the call, recording and volume controls.

Choose any of the 19 studies, or use the sample conversation directly. **Replay** repeats one study from a fresh state. **Play all** runs the full sequence. Press Escape or interact with the conversation to take over. **Reset** restores the sample data and keeps the chosen motion style and speed.

In Uplink, go to **Settings → Appearance → Interface motion**. Subtle is the default. Playful increases the stretch of selected controls. Off keeps the state changes immediate. The app honors system reduced motion and keeps Dial-Up controls static. The lab starts in Off when the system requests reduced motion and allows an explicit preview at 1×, 0.5× or 0.25×.

## Controls

| Study | Try it | Implementation |
| --- | --- | --- |
| Segment selection | Jump between All and Groups, reverse quickly, then use the arrow keys. | [Segmented control](https://github.com/UplinkMessenger/glacier-flutter/blob/main/lib/src/components/segmented_control.dart) and [permission toggles](../../lib/ui/circles/perm_toggle.dart) |
| Field focus | Click Search and type. The outline shows focus and the text stays in place. | [Field core](https://github.com/UplinkMessenger/glacier-flutter/blob/main/lib/src/components/field_core.dart) and [composer](../../lib/ui/composer_box.dart) |
| Slider feedback | Open chat settings and drag the volume thumb. | [Shared slider](../../lib/ui/slider_track.dart) and [color picker](https://github.com/UplinkMessenger/glacier-flutter/blob/main/lib/src/components/color_picker.dart) |
| Settings switch | Toggle notifications or pinning. The thumb stretches briefly as it changes position. | [Switch](https://github.com/UplinkMessenger/glacier-flutter/blob/main/lib/src/components/switch.dart) |

## Conversation studies

- **Messages** covers sending, delivery ticks, quick actions, reactions, reply preview, photo zoom and voting in the Night Owls poll.
- **Composer** covers the send button, attachment tray and simulated voice notes.
- **Inbox** covers filtering, switching chats, marking conversations read and changing profile status.
- **Calls & settings** includes microphone mute and the settings switch.

The lab approximates Flutter motion with browser animations. The app uses [UiMotion](../../lib/ui/interaction_motion.dart) and opts in through [InkOverrides](../../lib/main.dart). The Glacier changes live in the `packages/glacier` submodule. Keep its revision together with the app changes when sharing a build.

Run the focused tests with `flutter test test/liquid_controls_test.dart test/interaction_motion_test.dart`.
