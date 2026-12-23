# Vendored Glacier (Flutter)

A copy of `packages/glacier` from InfamousVague/glyph (Ghost.md), taken from Ghost Keyboard's vendored copy (itself
Ghost.md at commit c10a10b, 2026-11-05), tests left out. Edit the kit upstream in Ghost.md and copy it back here,
rather than diverging.

Local addition (2026-12-23). The command palette takes an optional matcher
and exposes its keyword snippet formatter. Uplink supplies the native matcher
on desktop and mobile. The default remains the original Dart matcher. Copy
this extension upstream with the next sync.

Local addition (2026-11-18), optional and off unless an app sets it: `GlacierOverrides.segmentedSegment` with
`GlacierSegmentLook`, which lets an app draw each segment of a `GlacierSegmentedControl` itself in place of the track
and sliding thumb (Uplink's Dial-Up look draws them as push buttons). Copy it upstream with the next sync.

Local addition (2026-11-20), optional and off unless an app sets it: `GlacierTheme.resizeSettle`, a moment the
window's size must stand still before the tokens are worked out for it (Uplink's desktop app: the tokens,
and everything drawn from them, were made anew at every frame of a window being dragged larger or smaller;
docs/performance-audit.md, finding 8). Copy it upstream with the next sync.

Local addition (2026-11-23), in a browser only: the field core's semantics take the focus action as they take a tap
(`onFocus`, under `kIsWeb`). Flutter's engine gives a field the keyboard in a page with its tree for screen readers on
by focusing the field's element and saying so as the focus action; without it, a field the app had not focused itself
took what was typed into its element and the app heard nothing (Uplink's browser build). Copy it upstream
with the next sync.

Local addition (2026-11-27), optional and off unless a sheet sets it: `--glacier-text-shadow`, a `text-shadow` as CSS
writes one, which `Tokens.textAt` (and so `Tokens.text`) draws every word over (`Tokens.textShadows`). No sheet of the
kit's sets it, so nothing changes without one (Uplink's Runestone look: an old game's letters, each on a hard
black shadow one pixel down and right). Dark words (a luminance under 0.18) are drawn without it, since a dark shadow
only smudges them. A scope can take it off again with `none`. Copy it upstream with the next sync.

Local addition (2026-12-21): `Tokens.child` hands back the scope it already made for the same attributes and classes
of its own, for as long as its tokens stand and the sheet keeps its rules, no more than 256 at once (Uplink's sixth
performance audit: every face, file badge and circle mark mounted made a scope of its own, a pass over every rule of
the sheet with nothing remembered, for one of a dozen colours). Equal scopes resolve to equal values, so nothing is
drawn differently. And `Tokens.resolve` asks whether a word runs into a `var(` or `env(` only where one starts, of the
letter's own code, where it tried the pattern `[\w-]` before every character of the expression: the same answers.
Copy both upstream with the next sync.

Local addition (2026-12-21): `Tokens.len`, `color`, `oklch`, `duration` and `curve` keep their answers by the name
alone, a map for each kind, where every read wrote the kind and the name together into a new string to look its answer
up by; and `space` has the names of the kit's steps written once (Uplink's sixth performance audit: a widget reads
these at every build). `radius` and `fontSize` keep theirs by the step's own name, and `raw` by the name as it was given,
where each read put the whole name together first. The same answers, and the same errors. Copy it upstream with the next
sync.

Local addition (2026-12-21): `Tokens.textAt` (and so `Tokens.text`) hands back the style it already built for the same
asking (size, weight, face, colour, line, tracking, inherited or not), for as long as its tokens stand, no more than
512 at once; a style is two `TextStyle`s built and a line measured, and a widget asks for its own at every build. Its
line of `line-height: normal` is the face's as measured, so the styles are let go whenever the faces' measures are: when
a font arrives, which line_height.dart now counts (`normalLineGeneration`). Copy it upstream with the next sync.

Local addition (2026-12-21): a `GlacierProgressBar` of unknown length paints its moving fill from its clock, on a layer
of its own, where it built a widget at every tick (Uplink's sixth performance audit: under a `LayoutBuilder` each of
those had all round the bar laid out and painted again, a whole chat for a bar in one message). The same shapes in the
same places; a bar with a value is as it was. Copy it upstream with the next sync.
