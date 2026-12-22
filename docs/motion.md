# Motion in Uplink

Uplink moves so a person can tell where something came from, where it went and whether it worked. Nothing moves to decorate. If a movement can be removed without losing one of those three, remove it.

## Five verbs

| Verb | What it does | Where |
| --- | --- | --- |
| **Travel** | One mark shows what is selected. It moves to the next choice instead of going out in one place and coming on in another. | rail, conversations, spaces, settings, command palette |
| **Settle** | A new thing arrives 8 points short of its place and comes to rest. Its neighbours make room on the same clock. | messages, rows, people, files |
| **Unfold** | A thing opens from what was touched and leaves the way it came. | folders, groups, bars above the composer, cards, panels |
| **Trace** | A thin line of light follows an edge while something is under way, and closes when it is done. | connecting, uploading, installing, paying, ringing |
| **Roll** | A number turns to its next value, up for more and down for less. | badges, balances, counts |

## Rules

- **One curve for arriving**, `Cubic(.16, 1, .3, 1)`. It leaves quickly and lands without a bounce. Leaving uses `Cubic(.4, 0, 1, 1)` and takes 60% of the time.
- **Four lengths.** 120 ms for a touch, 200 for something small, 280 for a row or a bar, 380 for a panel or a page. One-shots, stagger included, end within 600 ms.
- **Tone before colour, and never a wobble.** Emphasis is light passing over a surface. No bounce, squash or spin.
- **Only one thing leads.** Everything else follows it on the same clock or stays still.
- **Nothing runs at rest.** A screen nobody is touching schedules no frames. Trace loops only while real work is pending.
- **Interruptible.** A second tap starts from where the first had got to.
- **Paint, not layout, in long lists.** Rows take their final size on the first frame and only their paint moves.
- **Reduce motion means none.** The system setting and Settings › Appearance both cut every movement to its last frame. Dial-Up stays still.

The building blocks are in `apps/uplink/lib/ui/motion/`. They sit beside the control effects in `lib/ui/control_motion.dart`.

## Filming a movement

`node tool/motion/film.mjs <name>` runs the real screens with sample people and writes `build/motion/<name>.gif` (real speed, then a quarter, marked by the green line along the foot) and an MP4. The films are in `apps/uplink/test/motion/`.
