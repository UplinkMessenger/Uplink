# Message effects

## Where the set comes from

| App | What it has | Here |
| --- | --- | --- |
| iMessage | Eight screen effects: Echo, Spotlight, Balloons, Confetti, Love, Lasers, Fireworks, Celebration. Four bubble effects: Slam, Loud, Gentle, Invisible Ink | All twelve. An iPhone sending one to a non-iPhone writes "(sent with Lasers)" after the words: that is read, played, and not shown |
| Google Messages | Screen effects on a phrase, such as "It's snowing", "I love you", "Happy birthday", "Congratulations", "Wow", "Kisses", "Thank you", "Good night", "Good morning", "Get well soon", "Bye bye", "I'm hungry", "Sorry", "Party time" | One for each. Google has not published its list, so these are the widely reported ones |
| Samsung Messages | No keyword effects of its own | Nothing to match |
| Uplink | | `ghosts`, for "Boo" and Halloween |

An effect plays once when a message that sets it off arrives or is sent while the conversation is open, and again
from the message's long-press menu ("Play effect"). Settings › Look › Message effects turns them all off, and so does
Android's "Remove animations". The other person sees an effect only if their own app plays one for the same words.

## The effects' sprites

A sheet is a square picture named for its effect (`balloons.png`) with about twelve sprites on a clear background:
ghost characters in the top row, props under them.

The sheets and the scripts that cut them are in [UplinkMessenger/design](https://github.com/UplinkMessenger/design), which writes into a checkout of the app. There,

    python3 generators/effect_sprites.py ~/Desktop/ghost_messages_assets

keeps each sheet in `art/effects/` (a WebP that loses nothing drawn, with the background remover's faint halo
cleared, a quarter of the PNG's weight) and cuts it into the app's `assets/effects/<effect>-h1.webp…` (characters, 300 px) and
`<effect>-p1.webp…` (props, 200 px). The cutting goes by shape: what is solid is gathered into pieces that touch,
small pieces near a large one join it (a ghost and the dashes drawn round it), parts of a like size in one place of
the sheet's four-by-three are one sprite (three sound waves), and a speck on its own is dropped. A neighbour's corner
inside a sprite's box is masked out. `build/effect-sprites/<effect>.png` shows every cut, to look over after a run.
With no folder named, the sheets already in `art/effects/` are cut again. A character that moves (below) gets no
still: the app would never show it.

### The characters, moving

Each character uses a six-frame animation strip.
`<effect>_r1c<n> · <what it does>.png`: one motion (a wave, a sip, a wobble) drawn six times, three across and two
down, on a clear background. `r1c<n>` is the character's place on the effect's still sheet, which is cut as
`<effect>-h<n>.webp`.

    python3 generators/effect_anims.py ~/Desktop/Animated

finds each drawing by its shape (`effect_sprites.cut_grid`) and lays the six side by side as they stood in their
places: `assets/effects/<effect>-a<n>.webp`, with a picture of each strip in `build/effect-anims/` to look over. As
a character flies, the app shows the drawing its time has come to, eight a second (`EffectSprite`, `lib/chat/effects.dart`),
each character starting on a drawing of its own. Its still in `assets/effects/` is taken away. A character with no
sheet keeps its still: of the eighty, balloons' first and confetti's second are not drawn yet. 78 strips, 5.5 MB. The
sheets themselves (a quarter of a gigabyte) are not kept in the repository.

The app finds an effect's pictures by name (`EffectSprites.of`, `lib/chat/effects.dart`), decodes them the first time the
effect plays and keeps the last three effects' decoded. `_spritePlans` says how each effect's move: how many props
and characters, and whether they rise, fall or burst. Props are many and small (confetti and snow smaller still, and
tumbling); characters are few, large and slower. Under them stays what only the app can draw: the light of fireworks
and lasers, the spotlight, and Echo's copies of the message's own words. An effect whose pictures are missing is
drawn with shapes and emoji as before. `test/screens_test.dart` holds every effect to having characters and props,
and draws a frame of each with them (`build/shots/6-effect-*.png`).

To update an effect, replace its source sheet and rerun the sprite and sticker tools.

## How an overlay replaces the drawn effect

Until an overlay exists, the app draws each screen effect itself with shapes and emoji (`lib/chat/effects.dart`). To
replace one, add a file named for the effect's id to `assets/effects/` and rebuild. Nothing else changes: the app
looks for the file by name.

| | |
| --- | --- |
| File | `assets/effects/<id>.webp`, an **animated WebP with transparency** (ids below, exactly as written, e.g. `goodNight.webp`) |
| Canvas | 1080 × 2400 px, portrait. It is scaled to cover the conversation, so keep anything that matters inside the middle 1080 × 1800 |
| Background | Fully transparent. No backdrop, no floor shadow: the conversation shows through |
| Length | The "Length" in the tables. Plays once, no loop. The app fades the last 12% out, so the final frames can simply continue the motion |
| Frame rate | 30 fps is plenty. Aim for under 3 MB a file |
| Legibility | Messages are read through it: keep the densest moment short, and the centre lighter than the edges |
| Both themes | It plays over a near-white page and a near-black one. Give light shapes a soft coloured edge or glow so they show on white |

Echo and Spotlight depend on the message text and position. The app draws both effects.

## Screen effects

Words match whole words only ("boo" does not fire on "book"), in any letter case, anywhere in the message. Emoji set
an effect off only in a message of nothing but emoji. If a message matches several, the first in this table wins.

| Id | Effect | Like | Words | Emoji | Length |
| --- | --- | --- | --- | --- | --- |
| `balloons` | Balloons | iMessage | happy birthday, happy bday, happy b-day | 🎂 🎈 🥳 | 4.6 s |
| `confetti` | Confetti | iMessage, Google | congratulations, congrats, felicitations, well done, you did it, we did it | 🎉 🎊 🏆 | 3.6 s |
| `celebration` | Celebration | iMessage | happy lunar new year, happy chinese new year, gong xi fa cai, happy eid, eid mubarak | 🧧 🐉 🏮 | 4.2 s |
| `fireworks` | Fireworks | iMessage | happy new year, happy 4th, happy fourth of july, happy diwali | 🎆 🎇 🧨 | 4.2 s |
| `kisses` | Kisses | Google | kisses, xoxo, mwah | 💋 😘 😚 | 4.0 s |
| `hearts` | Hearts (Love) | iMessage, Google | i love you, love you, love u, happy valentine, happy anniversary, miss you | ❤️ 😍 🥰 💕 💖 💗 💘 💝 💞 | 4.0 s |
| `snow` | Snow | Google | it's snowing, let it snow, merry christmas, happy holidays, snow day | ❄️ ☃️ ⛄ 🎄 | 6.0 s |
| `lasers` | Lasers | iMessage | pew pew | | 3.0 s |
| `ghosts` | Ghosts | ours | boo, happy halloween, trick or treat, spooky | 👻 🎃 | 4.6 s |
| `wow` | Wow | Google | wow, woah, whoa | 🤩 🤯 😮 | 2.6 s |
| `thanks` | Thank you | Google | thank you so much, thanks so much, thank you very much, many thanks | 🙏 💐 | 4.2 s |
| `goodNight` | Good night | Google | good night, goodnight, sweet dreams, nighty night | 🌙 😴 💤 🌛 | 5.0 s |
| `goodMorning` | Good morning | Google | good morning, rise and shine | ☀️ 🌅 🌞 🌄 | 4.4 s |
| `getWell` | Get well soon | Google | get well soon, feel better soon, feel better | 🤒 🩹 🤧 | 4.4 s |
| `bye` | Bye bye | Google | bye bye, bye-bye, goodbye, see you later | 👋 | 3.6 s |
| `hungry` | Hungry | Google | i'm hungry, so hungry, i'm starving | 🍕 🍔 🌮 🤤 | 4.2 s |
| `sorry` | Sorry | Google | i'm sorry, so sorry, i apologize | 🥺 😢 😭 | 4.4 s |
| `party` | Party time | Google | party time, let's party | 🪩 🕺 💃 | 4.2 s |
| `echo` | Echo | iMessage | only "(sent with Echo)" from an iPhone, or Play effect | | 3.6 s |
| `spotlight` | Spotlight | iMessage | only "(sent with Spotlight)" from an iPhone, or Play effect | | 3.4 s |

A plain "thanks" sets nothing off on purpose: it is said too often to be an occasion.

## Bubble effects

How one message arrives, from an iPhone's "(sent with Slam)". They animate the bubble itself, so there is nothing to
generate.

| Effect | Set off by | What the bubble does |
| --- | --- | --- |
| Slam | (sent with Slam) | Drops in from large, lands hard and shudders |
| Loud | (sent with Loud) | Swells and shakes, then settles |
| Gentle | (sent with Gentle) | Arrives small and grows slowly to its size |
| Invisible Ink | (sent with Invisible Ink) | Blurred past reading until it is tapped |

## Adding an effect

In the core's `src/open_chat/words.rs`: a name in `ScreenEffect`, and its reaction, words and emoji in `EFFECTS`. In
`lib/chat/effects.dart`: a length in `_durations`, and something to draw until its overlay exists (a row in `_flights` is
enough for one made of emoji).
`test/chat/effects_test.dart` holds the triggers, and `test/screens_test.dart` draws a frame of each into
`build/shots/6-effect-*.png`.
