import 'package:uplink_core/uplink_core.dart' as core;

import '../platform_info.dart';

/// Whether this device's own picture reader opens a HEIC or HEIF (GMFB-60: ".heic files don't render an image
/// preview"). Flutter reads JPEG, PNG, GIF, WebP and BMP itself and hands anything else to the system's reader
/// (dart:ui's note on image formats): Android's ImageDecoder, which reads HEIF on every Android the app runs on (9 and
/// later), and Apple's ImageIO on an iPhone and a Mac. Windows reads one only with an extension from its store, and
/// Linux and most browsers not at all: there it stays a file to open elsewhere. A test puts its own answer here.
bool Function() readsHeic = () => PlatformInfo.isAndroid || PlatformInfo.isIOS || PlatformInfo.isMacOS;

/// What kind of file something is, by its type or its name's ending: what a Files space draws it as (its icon and
/// colour, lib/files/ui/file_badge.dart), how it is previewed, and how the list is filtered and sorted by type.
enum FileKind {
  image('Picture', 'Pictures'),
  video('Video', 'Videos'),
  audio('Audio', 'Audio'),
  pdf('PDF', 'PDFs'),
  doc('Document', 'Documents'),
  sheet('Spreadsheet', 'Spreadsheets'),
  slides('Slides', 'Slides'),
  archive('Archive', 'Archives'),
  code('Code', 'Code'),
  text('Text', 'Text'),
  other('File', 'Other files');

  const FileKind(this.label, this.plural);
  /// What one file of the kind is called, and what the filter calls them all.
  final String label;
  final String plural;

  /// Shown in the app itself: a picture zoomed, a video or sound played, words read.
  bool get previews => this == image || this == video || this == audio || this == text || this == code;

  /// The ending of [name], lower case, without the dot; empty where there is none.
  static String endingOf(String name) {
    final dot = name.lastIndexOf('.');
    return dot <= 0 || dot == name.length - 1 ? '' : name.substring(dot + 1).toLowerCase();
  }

  // A scroll or a sort asks repeatedly about the same few endings.
  static final _types = <(String, String, bool), core.FileType>{};

  static core.FileType _type(String name, String mime) {
    final key = (endingOf(name), mime, readsHeic());
    if (_types.length >= 512) _types.clear();
    return _types.putIfAbsent(key, () => core.fileType(name: name, mime: mime, heic: key.$3));
  }

  static String mimeOf(String name) => _type(name, '').mime;
  static bool drawsAsPicture(String name, [String mime = '']) => _type(name, mime).picture;
  static FileKind of(String name, [String mime = '']) => values[_type(name, mime).kind];
}

/// A size in words: "820 B", "14 KB", "2.1 MB", "1.4 GB".
String fileSize(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 1000 * 1000) return '${(bytes / 1000).round()} KB';
  if (bytes < 1000 * 1000 * 1000) {
    final mb = bytes / (1000 * 1000);
    return '${mb < 10 ? mb.toStringAsFixed(1) : mb.round()} MB';
  }
  return '${(bytes / (1000 * 1000 * 1000)).toStringAsFixed(1)} GB';
}
