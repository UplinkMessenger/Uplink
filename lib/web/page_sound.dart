/// The app's sounds (lib/app/sounds.dart) played by the page itself, in a browser (GMFB-168). Everywhere else they go to the
/// device's own player on "ghost/sound", and there is nothing here to play them with.
library;

export 'page_sound_none.dart' if (dart.library.js_interop) 'page_sound_web.dart';
