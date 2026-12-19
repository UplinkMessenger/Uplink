# Crystal Valley

Each transparent APNG loops every five seconds at 24 fps. The nameplate has
a clear text area for the wearer's display name. Uplink draws that text at
runtime. Each item is sold separately for 1,000 Stardust.

| Item | Shop ID | APNG master | App size |
| --- | --- | --- | --- |
| Profile picture border | `d:crystal-valley` | [avatar.apng](avatar.apng) · 768 × 768 | 384 × 384 |
| Nameplate | `np:crystal-valley` | [nameplate.apng](nameplate.apng) · 736 × 184 | 460 × 115 |
| Profile frame | `fr:crystal-valley` | [frame.apng](frame.apng) · 736 × 928 | 552 × 696 |

The `flutter` link points at the app's [cosmetic assets](../../../assets/cosmetics).
The profile preview reads those animated WebP files and their reduced-motion
PNG stills. Individual views play the APNG masters. The profile frame stretches
only its bare rails and the plate extends its dark middle for long names.

## Preview and export

Run `node tool/cosmetic_motion/serve.mjs` from the repository root and open
[the local preview](http://127.0.0.1:47831/). Half speed is available through
the server. The server changes frame timing only in the preview response.

To rebuild, use Node 22 or newer, FFmpeg and libwebp's `img2webp`. The first
command installs the canvas dependency in the ignored build directory.

```sh
npm install --prefix build/cosmetic_motion --ignore-scripts --no-fund --no-audit @napi-rs/canvas@0.1.80
node tool/cosmetic_motion/crystal-valley.mjs
node tool/cosmetic_motion/export.mjs
flutter test --no-pub test/crystal_valley_test.dart
```

## Art sources

The [approved sheet](design.png) supplies the pink flowers, pendants, crystals
and trim. The renderer moves the original blossoms and pendants over a
[clean underlay](underlay.png) that fills exposed gaps. It uses the website's
[wind and star functions](../../../site-src/redesigns/public/valley.js).
The shop banner uses [the Crystal Valley landscape](../../../site-src/redesigns/public/art/crystal-valley.webp).

The underlay was made with the built-in image generator in edit mode using
`design.png`. The exact prompt follows.

> Use case: precise-object-edit. Image 1 is the edit target, an animation texture atlas. Prepare the matching clean underlying layer for a puppet animation. Keep the original layout in the original 1536x1024 canvas exactly, matching all positions and proportions. Remove the word Echo and all its light and shadow from the nameplate, leaving a perfectly smooth, dark rich midnight blue interior with a few very subtle soft flowing blue silk light wisps at the panel's upper and lower edge. Remove the two hanging four-point star pendants only (one at top right of the large rectangle on the left, one at left end of the bottom right plate) while keeping the gold attachment rings above them. Restore the unbroken vertical metallic rail of the left frame and dark blue background behind those pendants. Remove the little pink flowers to reveal the leaves and bases of the crystals behind the flowers. Leave the entire crystals, their arrangement, lower foliage, the avatar's central star and all other details exactly intact. Preserve the thin iridescent delicate style of the original. Background stays dark navy. Do not add anything. No text.
