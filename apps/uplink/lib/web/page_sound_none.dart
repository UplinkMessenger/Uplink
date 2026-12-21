import 'dart:typed_data';

/// Not in a browser (lib/web/page_sound.dart): the device's own player has the sounds.
class PageSound {
  void ready() {}
  Future<void> play(Uint8List wav, {required bool loop, bool preview = false, String output = ''}) async {}
  void stop() {}
}
