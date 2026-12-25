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
- **Four lengths.** 120 ms for a touch, 200 for something small, 280 for a row or a bar, 380 for a panel or a page. One-shots, stagger included, end within 600 ms. The few that may take longer are named under [The moments people wait for](#the-moments-people-wait-for) and [What a chat shows of the people in it](#what-a-chat-shows-of-the-people-in-it).
- **Tone before colour, and never a wobble.** Emphasis is light passing over a surface. No bounce, squash or spin.
- **Only one thing leads.** Everything else follows it on the same clock or stays still.
- **Nothing runs at rest.** A screen nobody is touching schedules no frames. Trace loops only while real work is pending. Two things keep moving all the same. The two stars of the invite pass do, at half the screen's rate and only where they are seen. The rail's Connect ring does, as Matt asked on 2026-12-25: every two and a half seconds the logo on it becomes the next app's, in 600 ms, and nothing is drawn between two changes or while Uplink is not the app being used.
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

## The moments people wait for

A few things are done rarely and matter when they are: calling someone, sending money, joining a circle, buying something. These may be bolder than the rest of the app, in one way only: **the thing itself is carried**, across pages if need be, from where it was to where it now lives. No confetti, no flash, no cheering.

| Moment | What is seen |
| --- | --- |
| Calling a friend | Their face leaves the chat's header, or the card that rang, and is the middle of the call. Rings go out from it for as long as it rings. When they answer, the face goes to their seat. |
| A video call left for another page | Its picture shrinks into the small one that floats, and grows back out of it. |
| Into a space's call, and out of any | It opens in a ring out of Join and closes into the button that ended it, which is the last of it to go. |
| Stardust, coins and tips | A coin leaves Send, goes over the chat and lands in the card that says so. Light runs on that card's edge until the payment has settled, and then closes. |
| A circle joined or made | It goes from its invite to its place on the rail, and its spaces come up after it. |
| Uplink opened on a Mac (`LaunchHandoff`) | The window's ground comes up round the small loading window, its logo sends out the line it sends when it is pressed, and the app is lit from there outwards as the line goes by. Nothing of either changes size (900 ms). |
| Something bought or raised a level | Stardust goes out of the balance and into the piece, which lights up. |
| Inviting a friend (Stardust for Two) | The pass has two stars, yours and your friend's. Your friend's comes out from behind yours, and light goes round the edge until it closes. When the link is copied or shared it leaves for that button and becomes the tick there. When a friend's code is used, it goes to their name. |

- **Four may last longer than 600 ms**: something sent over (1150 ms), what comes up behind a circle that has just been joined (about 1100 ms), Uplink opened on a Mac (900 ms, and the app is in full light after 780), and the invite pass as it opens (780 ms for the star, and the light closes at 1160). Nothing waits for them. The page underneath is ready and can be pressed from the first frame, but for the Mac's opening, which is over before a press.
- **It says what is true.** Something sets out when it was sent and not before. Its card is only closed once the payment is. Where the card it was to land in is not on the screen, what was sent fades on its way and does not land on nothing.
- **The card it lands in is then engraved** (1100 ms, `Engraved`): the lines of a banknote are drawn behind the amount, once, when the payment is known to have gone through. One that had gone through before the chat was opened has them already.
- **Each has a place at both ends.** Where one of the ends is not on the page there is no flight: the thing is simply there, or comes up where it stands.
- **It is rare or it is not here.** A thing done twenty times a day gets one of the five verbs in its usual size.

## What a chat shows of the people in it

These say something true about who is there and how much was said. None of them runs at rest.

| Where | What is seen |
| --- | --- |
| A photo opened (`PictureLight`) | The dark round it takes the photo's own colours, from the side they are on. It comes with the photo and goes with it. |
| A day with five messages or more (`DayChapter`) | The date stands large, with a line of when in the day people wrote. The line rises once, as it comes into sight. |
| A long chat on a computer (`ChatSpine`) | In place of the scroll bar, the whole chat as a line that is thick where there was much talk. Under the pointer it opens and names the month. |
| A poll (`Standing`) | Its bars are the people who chose each answer. Someone who changes their mind walks across (380 ms). Only polls asked since this came show who chose what; the older ones were answered without being told. |
| A gathering | A poster with the number needed, filled from the foot by the colours of those who are in (600 ms). |
| A thread's line | It lies on sheets, one more each time it has about doubled. They fan out a little under the pointer (280 ms), and nothing round them moves. |
| Send held down (`LoudSend`) | The words grow for as long as it is held, 1400 ms to the loudest. They are sent as loud as they got and stand that large on both sides. Slid away, nothing is sent; slid onto the clock, they are sent later. |
| A friend has the chat open too (`BothHere`) | A faint light from each side. It takes 1800 ms to come, so that it is never seen arriving, and 1200 to answer their typing. |

- **`BothHere` is the slowest thing in the app and the faintest.** It is a change of light in the room. It is at most 17% of someone's colour and is out before the head and foot of the page. It goes both ways or not at all: with Settings › Privacy & security › Both here off, or shown as Invisible, nothing is told and nothing is seen.
- **Loudness goes with the words** as an iPhone's Loud and Slam do, so an Uplink from before plays the effect. It is offered to friends on Uplink alone.

## Building blocks

Screens can import [motion.dart](../../lib/ui/motion/motion.dart) for the shared building blocks.
[Control effects and Studio previews](../../lib/ui/look/interaction_motion.dart) share the same
[timing and reduced motion settings](../../lib/ui/motion/pace.dart). Use one of these before writing a new controller.

Inside the motion library, import the specific implementation you need. The files group related behavior.

| File | Responsibility |
| --- | --- |
| [pace.dart](../../lib/ui/motion/pace.dart) | Timing, curves and motion preferences |
| [lifted.dart](../../lib/ui/motion/lifted.dart) | Compositing, transforms and settling the animation clock |
| [fold.dart](../../lib/ui/motion/fold.dart) | Expanding and collapsing items and lists |
| [settle.dart](../../lib/ui/motion/settle.dart) | Moving rows and tiles after a layout change |
| [passage.dart](../../lib/ui/motion/passage.dart) | Entering, leaving and carrying items between pages |
| [travel.dart](../../lib/ui/motion/travel.dart) | Shared transitions and sending items across a page |
| [light.dart](../../lib/ui/motion/light.dart) | Highlights, images, theme changes and ringing |
| [trace.dart](../../lib/ui/motion/trace.dart) | Progress, selection, copy feedback and message ticks |
| [roll.dart](../../lib/ui/motion/roll.dart) | Changing counts, digits and icons |

The three screen-specific widgets still use explicit imports. Use `fold.dart` for `FoldMark`, `trace.dart` for `MessageTicks`, and `roll.dart` for `RailCount`.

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
| `LogoChange` (`lib/ui/look/logo_pieces.dart`) | An app's logo in lines that becomes another's, in eight pieces. `ConnectLogos` is the Connect ring's, in the apps' own colours. Its logos stand alone, with no link before or between them. |
| `PictureIn` | A picture that had to be waited for. One that was there at once is simply there. |
| `PickTick`, `PickMark` | A choice being made: the tick of a chosen colour, person or answer. |
| `CopyAnswer`, `CopyMark` | A Copy that says it was done. Copy buttons and Copy rows have it already. |
| `RollText`, `RollFigure`, `RailCount` | A count, an amount of money, a badge. |
| `MessageTicks` | Sent and delivered. |
| `LightPass` | Pointing at a message somebody jumped to, or one that was edited while it was on the screen. |
| `Toned` | An ink that eases to its next colour with the mark behind it. |
| `Leaving`, `CarriedIn` | One thing carried from the page it was on to its place on the next. Put `Leaving` round it where it is, `CarriedIn` round it where it goes, and give both the same id from `Places`. |
| `Rises` | The parts of a page that come up after what leads. With `after`, only where that has just arrived. |
| `Door` | Something gone into and out of in the same place on the screen, such as a call. It opens out of one place and closes into another. |
| `sendOver`, `Lands`, `Settled` | Something sent across the page: `sendOver` flies it, `Lands` keeps back what it is to become, and `Settled` is the card it lands in, with light on its edge until it is `done`. |
| `StardustPass`, `PassGives` | The invite pass, and any button on it that gives the link or the code away. `StardustPass.give` sends the friend's star to a place outside the pass. |
| `RingOut` | Rings going out from a face while it rings. It is a loop, so it is for nothing else. |
| `SteadyClock` | The clock under `Door`. It waits for the first frame of what comes next and does not skip ahead after a slow one. |
| `ThemeWash` | A change of theme, from where it was pressed. |
| `Posed` | Anything else that moves, turns, grows or fades. Say how it is held at each moment of a clock; nothing is built or painted on the way. |
| `Apart`, `ApartPaint` | Something that has to be painted at every frame. It gets a layer of its own while it runs, so its neighbours do not. |
| `clock.land(time)` | In place of `forward`, for a clock on the arriving curve. |

Things to keep in mind:

- What is on its way out cannot be pressed, focused or read by a screen reader. Tests that check something is gone need to let the leaving finish first.
- A test that presses something in a list which has just opened needs to let it open first.
- A mark or row can be taken out of the tree in the middle of a movement. Measure it while it stands, not as it goes.
- A `setState` below a `LayoutBuilder` lays that whole box out again and paints the layer it is in. Do not call it at every frame, and where something below one must, put a `RepaintBoundary` round the `LayoutBuilder`.
- `test/ui/common/hover_ground_test.dart` holds the hover to what is said above.
- `test/ui/wallet/stardust_pass_test.dart` holds the invite pass to what is said above.
- `test/ui/chat/both_here_test.dart` holds the light two people share to what is said above.
- `test/ui/motion/key_moments_test.dart` holds the moments people wait for to what is said above.
- `test/ui/motion/motion_cost_test.dart` holds the building blocks to this, and that they still move.

## Filming a movement

`node tool/motion/film.mjs <name>` runs the real screens with sample people and writes `build/motion/<name>.gif` (real speed, then a quarter, marked by the green line along the foot) and an MP4. The films are in `test/motion/`. With `--cost` it takes no pictures and lists what the frames of each film built, laid out and painted.
