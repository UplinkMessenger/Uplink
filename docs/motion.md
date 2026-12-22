# Motion in Uplink

Uplink moves so a person can tell where something came from, where it went and whether it worked. Nothing moves to decorate. If a movement can be removed without losing one of those three, remove it.

## Five verbs

| Verb | What it does | Where |
| --- | --- | --- |
| **Travel** | One mark shows what is selected. It moves to the next choice instead of going out in one place and coming on in another. | rail, conversations, spaces, every sidebar of sections, chips, suggestions |
| **Settle** | A new thing arrives 8 points short of its place and comes to rest. Its neighbours make room on the same clock. | messages, rows, people, files, seats in a call |
| **Unfold** | A thing opens from what was touched and leaves the way it came. | folders, groups, bars above the composer, rows under a switch, cards, panels |
| **Trace** | A thin line of light follows an edge while something is under way, and closes when it is done. | connecting, uploading, installing, paying, ringing, a tick on what is picked or copied |
| **Roll** | A number turns to its next value, up for more and down for less. | badges, balances, counts, votes, meters |

## Rules

- **One curve for arriving**, `Cubic(.16, 1, .3, 1)`. It leaves quickly and lands without a bounce. Leaving uses `Cubic(.4, 0, 1, 1)` and takes 60% of the time.
- **Four lengths.** 120 ms for a touch, 200 for something small, 280 for a row or a bar, 380 for a panel or a page. One-shots, stagger included, end within 600 ms.
- **Tone before colour, and never a wobble.** Emphasis is light passing over a surface. No bounce, squash or spin.
- **Only one thing leads.** Everything else follows it on the same clock or stays still.
- **Nothing runs at rest.** A screen nobody is touching schedules no frames. Trace loops only while real work is pending.
- **Interruptible.** A second tap starts from where the first had got to.
- **Move the picture, not the thing.** Rows take their final size on the first frame, and what moves is a finished picture in a layer of its own. It is painted as it sets out and as it lands, never between, and what is round it no more than that. At rest the layer is gone.
- **Stop when there is nothing left to see.** The arriving curve is within a quarter of a point of its end after four fifths of its time. The clock lands there.
- **Reduce motion means none.** The system setting and Settings › Appearance both cut every movement to its last frame. Dial-Up stays still.

## Pointing at something

There is one hover, and everything that can be pressed has it: a quiet ground in the shape of the thing itself. Between neighbours it is carried from the one to the next, its front edge first, as the mark of what is chosen is. Further away it goes out in one place and comes up in the other.

- **You get it for nothing.** `GlacierPressable` draws it. Do not add a fill, a lift, an underline or a brighter ink for `state.hovered`.
- **Something pressed that is not a `GlacierPressable`** (a face, a chip with gestures of its own) goes in a `HoverTarget`. `whole` is a row that keeps the ground while the pointer is on a button in it. `writing` is a box that is written in: it has the ground until it has the keyboard.
- **The shape is found**: the first decoration or clip that is most of the control. Where that is not the right one, say so with `HoverShape`. `HoverShape.none` is for lists where pointing chooses, since the choice is what is seen there, and for pictures and video.
- **Its tone comes from what it lies on**: light on the dark, dark on the light, and more of it on a solid button. A black call in a light theme needs nothing said.
- **The logo at the head of the rail is the one exception.** It is a bare mark with no shape for a ground to take, so `LogoSignal` answers instead: a line from the bubble's tail up both sides to its tip, and a press sends that line outwards. Nothing else gets an answer of its own.
- **`state.hovered` is for what a pointer brings out**: the More button of a row, a name too long for its place that moves. Never for a look.
- It is drawn in a layer of its own. What it is over is neither built, laid out nor painted for it, and at rest nothing runs.
- Reduce motion has it at once. Dial-Up's pieces answer in their own way and have none.

## Building blocks

They are in `apps/uplink/lib/ui/motion/`, beside the control effects in `lib/ui/control_motion.dart`. Use one of these before writing a new controller.

| Block | Use it for |
| --- | --- |
| `TravelScope`, `TravelMark` | A list or row where one thing is chosen. Put the scope round the list and a mark round each item. |
| `GlideScope`, `GlideRow` | A list whose rows change order or gain one. Say `whole` for a sort, where every row goes the whole way and none is news. |
| `SeatScope`, `Seat` | People or cards placed in both directions, who move up and change size when the plan changes. `outOf` is the place a new one opens from, such as a shared screen out of the tile of whoever shares it. |
| `Unfold` | Something that comes and goes. Give it a child, or null, and it does both ways. |
| `Comings` | A short column or row that gains and loses parts, such as the rows of a settings section. |
| `Fold` | The one render object under `Unfold` and an arriving message. Use it when you already hold the clock. |
| `Passage`, `Arrived` | A page that replaces another, going deeper or back; a page that only arrives. `toward` closes what leaves toward the side that took it, as the voice recorder does toward Send or the bin (`VoiceRoom`). |
| `TraceBorder`, `DrawnTick`, `DrawnSeal` | Work under way round an edge, and the mark it ends in. |
| `ShareRing`, `CountBars` | How much of a whole there is, as a ring; so many of so many, as bars. Both go on from where they stood. |
| `IconChange` | An icon that becomes another: mute and unmute, play and pause. Between an icon and the same one struck out, the line is drawn. `from` has it arrive as one icon and turn into the next. |
| `PictureIn` | A picture that had to be waited for. One that was there at once is simply there. |
| `PickTick`, `PickMark` | A choice being made: the tick of a chosen colour, person or answer. |
| `CopyAnswer`, `CopyMark` | A Copy that says it was done. Copy buttons and Copy rows have it already. |
| `RollText`, `RollFigure`, `RailCount` | A count, an amount of money, a badge. |
| `MessageTicks` | Sent and delivered. |
| `LightPass` | Pointing at a message somebody jumped to, or one that was edited while it was on the screen. |
| `Toned` | An ink that eases to its next colour with the mark behind it. |
| `ThemeWash` | A change of theme, from where it was pressed. |
| `Posed` | Anything else that moves, turns, grows or fades. Say how it is held at each moment of a clock; nothing is built or painted on the way. |
| `Apart`, `ApartPaint` | Something that has to be painted at every frame. It gets a layer of its own while it runs, so its neighbours do not. |
| `clock.land(time)` | In place of `forward`, for a clock on the arriving curve. |

Things to keep in mind:

- What is on its way out cannot be pressed, focused or read by a screen reader. Tests that check something is gone need to let the leaving finish first.
- A test that presses something in a list which has just opened needs to let it open first.
- A mark or row can be taken out of the tree in the middle of a movement. Measure it while it stands, not as it goes.
- A `setState` below a `LayoutBuilder` lays that whole box out again and paints the layer it is in. Do not call it at every frame, and where something below one must, put a `RepaintBoundary` round the `LayoutBuilder`.
- `test/hover_ground_test.dart` holds the hover to what is said above.
- `test/motion_cost_test.dart` holds the building blocks to this, and that they still move.

## Filming a movement

`node tool/motion/film.mjs <name>` runs the real screens with sample people and writes `build/motion/<name>.gif` (real speed, then a quarter, marked by the green line along the foot) and an MP4. The films are in `apps/uplink/test/motion/`. With `--cost` it takes no pictures and lists what the frames of each film built, laid out and painted.
