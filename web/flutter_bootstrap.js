// What starts Flutter's engine and then the app, for Uplink in a browser. `flutter build web` writes this
// file into the build with the two pieces in double braces filled in (its own loader, and what it built).
//
// Two things are said here that Flutter would otherwise decide for itself:
//
// - Fonts for letters the app's own fonts have no shape for (Chinese, Arabic, Devanagari, mathematics, …) are asked
//   of a folder beside the page, never of fonts.gstatic.com, which is where Flutter asks by default, so nothing is
//   told to anyone about who is reading what. tool/build/build-web.mjs puts Google's Noto pieces there, under the names the
//   engine asks for, where tool/web/fallback-fonts.mjs --fetch has brought them to the computer building it; a build
//   without them draws such letters as boxes. Emoji are the app's own fonts (lib/web/emoji.dart).
// - No service worker is set up. Flutter's is on its way out, and what is kept and what is asked for again is the
//   relay's to say (services/relay/lib/web_app.dart).
{{flutter_js}}
{{flutter_build_config}}

// Keep the browser's editing menu on native inputs and Flutter's web editor.
// The rest of the Flutter view supplies its own secondary actions.
document.addEventListener('contextmenu', (event) => {
  const path = event.composedPath();
  if (path.some(el => el.isContentEditable || el.tagName === 'INPUT' || el.tagName === 'TEXTAREA')) return;
  if (path.some(el => el.tagName === 'FLUTTER-VIEW')) event.preventDefault();
});

_flutter.loader.load({
  config: {
    fontFallbackBaseUrl: 'fallback-fonts/',
  },
});

// What the app asks for as it starts: the list of its fonts, each of them, its stylesheets and the list of its assets,
// a few at a time, once its own JavaScript has come and run. They are asked for here, with the engine and that script
// (load has just asked for both), and each answer is handed over the first time the app asks for the file, as Flutter
// does with window.fetch and the address alone. An answer that never came, or said no, is not kept: the app asks
// again. tool/build/build-web.mjs writes the list in, from what it built; where it is empty nothing is changed.
const early = [];
if (early.length) {
  const fetch = window.fetch;
  const address = (url) => {
    try {
      return new URL(url, document.baseURI).href;
    } catch {
      return null;
    }
  };
  const answers = new Map(early.map((url) => [address(url), fetch.call(window, url)]));
  for (const answer of answers.values()) answer.catch(() => {});
  window.fetch = (...request) => {
    const url = request.length === 1 && typeof request[0] === 'string' ? address(request[0]) : null;
    const answer = answers.get(url);
    if (!answer) return fetch.apply(window, request);
    answers.delete(url);
    if (!answers.size) window.fetch = fetch;
    const again = () => fetch.apply(window, request);
    return answer.then((response) => (response.ok ? response : again()), again);
  };
}
