import 'package:flutter/widgets.dart';
import '../art/app_icon.dart';
import '../art/lucide.g.dart';

/// Every icon Settings draws, by the name the web app imports it under from `@glacier/icons` (a proxy over
/// lucide-react), plus the app's own back arrow (art/Icons.tsx `ArrowLeft`).
enum SettingsGlyph {
  arrowLeft,
  bell,
  bookOpen,
  calendarDays,
  check,
  chevronRight,
  circleUser,
  contact,
  fileCode,
  flaskConical,
  folder,
  folderOpen,
  folderInput,
  hardDriveDownload,
  hardDriveUpload,
  info,
  mic,
  puzzle,
  search,
  shapes,
  sparkles,
  sunMoon,
  terminal,
  userGroup,
  // Meetings' row: the people in a meeting (Matt, 2026-10-24: "use a different icon for meetings"), where it was the
  // ghost (GHST-110).
  users,
  // Sounds' row (Matt, 2026-10-27: "build ... the sounds settings"): a speaker.
  volume,
  x,
}

/// The one way Settings draws an icon: a [SettingsGlyph] at a size, in the colour the surrounding [IconTheme] or
/// [color] gives it, as an `<svg>` on the page takes `currentColor`.
///
/// Each is the web's own drawing: the kit's lucide paths ([AppIcon]) with the wash the page gives its icons (a third
/// of the icon's ink inside its body, app.css "Icons are outlines, with a wash inside"), chosen in [_kit] and nowhere
/// else; and the back arrow, which is the app's own (art/Icons.tsx `ArrowLeft`, [AppIcons.arrowLeft]).
///
/// [strokeWidth] is the JSX's: almost every icon in Settings is written with none and so is Lucide's own 2; the tick
/// on a choice card asks for 2.5. The back arrow is the app's own stroke and is 2.4 whatever is asked.
class SettingsIcon extends StatelessWidget {
  const SettingsIcon(this.glyph, {super.key, this.size = 16, this.color, this.strokeWidth});

  final SettingsGlyph glyph;

  /// The side of the icon's square in logical pixels: the `size` the web passes its icon.
  final double size;
  final Color? color;

  /// The stroke the web asks for on its 24-unit grid; Lucide's own 2 when null.
  final double? strokeWidth;

  @override
  Widget build(BuildContext context) {
    final kit = _kit(glyph);
    return AppIcon(kit, size: size, strokeWidth: strokeWidth ?? (glyph == SettingsGlyph.arrowLeft ? 2.4 : 2), color: color);
  }
}

/// The kit's icon for [glyph] (the back arrow is Lucide's here, where Ghost.md draws its own).
LucideIcon _kit(SettingsGlyph glyph) => switch (glyph) {
      SettingsGlyph.arrowLeft => Lucide.arrowLeft,
      SettingsGlyph.bell => Lucide.bell,
      SettingsGlyph.bookOpen => Lucide.bookOpen,
      SettingsGlyph.calendarDays => Lucide.calendarDays,
      SettingsGlyph.check => Lucide.check,
      SettingsGlyph.chevronRight => Lucide.chevronRight,
      SettingsGlyph.circleUser => Lucide.circleUser,
      SettingsGlyph.contact => Lucide.contactRound,
      SettingsGlyph.fileCode => Lucide.fileCode,
      SettingsGlyph.flaskConical => Lucide.flaskConical,
      SettingsGlyph.folder => Lucide.folder,
      SettingsGlyph.folderOpen => Lucide.folderOpen,
      SettingsGlyph.folderInput => Lucide.folderInput,
      SettingsGlyph.hardDriveDownload => Lucide.hardDriveDownload,
      SettingsGlyph.hardDriveUpload => Lucide.hardDriveUpload,
      SettingsGlyph.info => Lucide.info,
      SettingsGlyph.mic => Lucide.mic,
      SettingsGlyph.puzzle => Lucide.puzzle,
      SettingsGlyph.search => Lucide.search,
      SettingsGlyph.shapes => Lucide.shapes,
      SettingsGlyph.sparkles => Lucide.sparkles,
      SettingsGlyph.sunMoon => Lucide.sunMoon,
      SettingsGlyph.terminal => Lucide.terminal,
      SettingsGlyph.userGroup => Lucide.userGroup,
      SettingsGlyph.users => Lucide.users,
      SettingsGlyph.volume => Lucide.volume2,
      SettingsGlyph.x => Lucide.x,
    };

/// The Graphite mockup's strokes on Lucide's 24-unit grid. In the shared
/// icon pack some of these names refer to filled shapes, including the
/// triangular carets. Keep other themes and service marks on their own art.
LucideIcon settingsOutline(LucideIcon icon) => _outlines[icon.name] ?? icon;

const _outlines = <String, LucideIcon>{
  'message-circle': LucideIcon('message-circle', ['M2.992 16.342a2 2 0 0 1 .094 1.167l-1.065 3.29a1 1 0 0 0 1.236 1.168l3.413-.998a2 2 0 0 1 1.099.092a10 10 0 1 0-4.777-4.719'], []),
  'bell': LucideIcon('bell', ['M10.268 21a2 2 0 0 0 3.464 0m-10.47-5.674A1 1 0 0 0 4 17h16a1 1 0 0 0 .74-1.673C19.41 13.956 18 12.499 18 8A6 6 0 0 0 6 8c0 4.499-1.411 5.956-2.738 7.326'], []),
  'headphones': LucideIcon('headphones', ['M3 14h3a2 2 0 0 1 2 2v3a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-7a9 9 0 0 1 18 0v7a2 2 0 0 1-2 2h-1a2 2 0 0 1-2-2v-3a2 2 0 0 1 2-2h3'], []),
  'palette': LucideIcon('palette', ['M12 22a1 1 0 0 1 0-20a10 9 0 0 1 10 9a5 5 0 0 1-5 5h-2.25a1.75 1.75 0 0 0-1.4 2.8l.3.4a1.75 1.75 0 0 1-1.4 2.8z', 'M13 6.5a0.5 0.5 0 1 0 1 0a0.5 0.5 0 1 0 -1 0', 'M17 10.5a0.5 0.5 0 1 0 1 0a0.5 0.5 0 1 0 -1 0', 'M6 12.5a0.5 0.5 0 1 0 1 0a0.5 0.5 0 1 0 -1 0', 'M8 7.5a0.5 0.5 0 1 0 1 0a0.5 0.5 0 1 0 -1 0'], []),
  'shield-check': LucideIcon('shield-check', ['M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z', 'm9 12l2 2l4-4'], []),
  'link': LucideIcon('link', ['M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71', 'M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71'], []),
  'route': LucideIcon('route', ['M3 19a3 3 0 1 0 6 0a3 3 0 1 0 -6 0', 'M9 19h8.5a3.5 3.5 0 0 0 0-7h-11a3.5 3.5 0 0 1 0-7H15', 'M15 5a3 3 0 1 0 6 0a3 3 0 1 0 -6 0'], []),
  'sliders-horizontal': LucideIcon('sliders-horizontal', ['M10 5H3m9 14H3M14 3v4m2 10v4m5-9h-9m9 7h-5m5-14h-7m-6 5v4m0-2H3'], []),
  'chevron-right': LucideIcon('chevron-right', ['m9 18l6-6l-6-6'], []),
  'chevron-down': LucideIcon('chevron-down', ['m6 9l6 6l6-6'], []),
  'puzzle': LucideIcon('puzzle', ['M15.39 4.39a1 1 0 0 0 1.68-.474a2.5 2.5 0 1 1 3.014 3.015a1 1 0 0 0-.474 1.68l1.683 1.682a2.414 2.414 0 0 1 0 3.414L19.61 15.39a1 1 0 0 1-1.68-.474a2.5 2.5 0 1 0-3.014 3.015a1 1 0 0 1 .474 1.68l-1.683 1.682a2.414 2.414 0 0 1-3.414 0L8.61 19.61a1 1 0 0 0-1.68.474a2.5 2.5 0 1 1-3.014-3.015a1 1 0 0 0 .474-1.68l-1.683-1.682a2.414 2.414 0 0 1 0-3.414L4.39 8.61a1 1 0 0 1 1.68.474a2.5 2.5 0 1 0 3.014-3.015a1 1 0 0 1-.474-1.68l1.683-1.682a2.414 2.414 0 0 1 3.414 0z'], []),
  'users': LucideIcon('users', ['M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2M16 3.128a4 4 0 0 1 0 7.744M22 21v-2a4 4 0 0 0-3-3.87', 'M5 7a4 4 0 1 0 8 0a4 4 0 1 0 -8 0'], []),
  'shield': LucideIcon('shield', ['M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z'], []),
  'audio-lines': LucideIcon('audio-lines', ['M2 10v3m4-7v11m4-14v18m4-13v7m4-10v13m4-8v3'], []),
  'mic': LucideIcon('mic', ['M12 19v3m7-12v2a7 7 0 0 1-14 0v-2', 'M12 2h0q3 0 3 3v7q0 3 -3 3h0q-3 0 -3 -3v-7q0 -3 3 -3Z'], []),
  'video': LucideIcon('video', ['m16 13l5.223 3.482a.5.5 0 0 0 .777-.416V7.87a.5.5 0 0 0-.752-.432L16 10.5', 'M4 6h10q2 0 2 2v8q0 2 -2 2h-10q-2 0 -2 -2v-8q0 -2 2 -2Z'], []),
  'panel-left': LucideIcon('panel-left', ['M5 3h14q2 0 2 2v14q0 2 -2 2h-14q-2 0 -2 -2v-14q0 -2 2 -2Z', 'M9 3v18'], []),
  'play': LucideIcon('play', ['M5 5a2 2 0 0 1 3.008-1.728l11.997 6.998a2 2 0 0 1 .003 3.458l-12 7A2 2 0 0 1 5 19z'], []),
  'circle-stop': LucideIcon('circle-stop', ['M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0', 'M10 9h4q1 0 1 1v4q0 1 -1 1h-4q-1 0 -1 -1v-4q0 -1 1 -1Z'], []),
};
