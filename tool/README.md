# Tools

Scripts that build, check, release and draw things for the app. None of it ships except the two helpers in `adapters`. Each file says at its top what it does and how to run it. Run them from the repository's root.

| Folder | What it holds |
| --- | --- |
| [build](build/) | Builds the native libraries, the network helpers, the relay and the web app |
| [release](release/) | `release-*` publishes a version. `deploy-*` changes a server |
| [ci](ci/) | What the workflows run, and their tests |
| [lib](lib/) | Code shared by the scripts |
| [dev](dev/) | `make doctor`, `make check` and `make dev` |
| [web](web/) | The browser app's sign-in worker, fonts and end-to-end test |
| [adapters](adapters/) | The Teams and Google Chat helpers, compiled from Dart |
| [net](net/) | Checks against the real relays, run by hand |
| [perf](perf/), [voicebench](voicebench/) | Speed comparisons, and calls between many copies of the app |
| [mms](mms/), [spotify](spotify/) | A stand-in for a carrier's picture messages, and silent checks of Spotify's sound in calls |
| [generators](generators/) | Makes icons, sounds, stickers and other assets |
| [art](art/) | The source pictures those generators read |
| [nameplates](nameplates/), [name_tags](name_tags/), [avatar_frames](avatar_frames/), [profile_frames](profile_frames/), [orbit_set](orbit_set/), [cosmetic_motion](cosmetic_motion/) | Draw the shop's cosmetics |
| [phosphor-own](phosphor-own/) | Our own icons, in Phosphor's style |
| [design-studio](design-studio/), [motion-lab](motion-lab/), [motion](motion/), [figma](figma/) | Try colors and animations, and copy screens to Figma |
