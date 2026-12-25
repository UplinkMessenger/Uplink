# Assets

Files the app carries. Each folder is listed in [pubspec.yaml](../pubspec.yaml), and a file in one that isn't listed doesn't ship. Most pictures and sounds are made by a script in [UplinkMessenger/design](https://github.com/UplinkMessenger/design) from artwork kept there, so change them there rather than here.

| Folder | What it holds |
| --- | --- |
| [art](art/) | The mascot, the logo and backgrounds |
| [cosmetics](cosmetics/) | Shop items: frames, decorations and profile effects |
| [effects](effects/) | Effects a message can set off. [Its own guide](effects/README.md) lists them |
| [emoji](emoji/) | The emoji sets and their licenses |
| [stickers](stickers/), [legacy](legacy/) | Sticker packs. `legacy` keeps the old ones, for messages already sent |
| [sounds](sounds/), [soundboard](soundboard/), [callsign](callsign/) | Notification sounds, the soundboard and callsign notes |
| [fonts](fonts/) | Typefaces |
| [css](css/) | The colors of each theme, read by Glacier |
| [l10n](l10n/) | The app's words, one file per language. `app_en.arb` is written by [tool/l10n.dart](../tool/l10n.dart) |
| [dev](dev/) | The last test results, shown in developer mode |
