/// A look of one's own as a file (GMFB-41, from the Uplink gap review: "Custom themes as a file you can import/share
/// (colours and fonts)"): a `.uplinklook`, JSON, made in Settings › Appearance and taken in there
/// (lib/ui/look/custom_theme_editor.dart). It holds what a look's code holds (lib/appearance/custom_theme.dart) said in words anyone
/// can read and change, and the custom CSS that was in use beside it, if any (lib/appearance/custom_css.dart):
///
///     {
///       "ghostlook": 1,
///       "name": "Harbour",
///       "dark": true,
///       "colours": {"background": "#0B0B0C", "surface": "#1E1F24", "text": "#F4F1EA", "accent": "#0C7F7A"},
///       "font": "readable",
///       "css": ":root { --glacier-radius-md: 2px; }"
///     }
///
/// Read back strictly ([LookFile.read]): the colours as #RRGGBB, a name a look may have, a face among the app's own
/// (one a newer build knows and this one doesn't is passed over, and said), and CSS only as text. The CSS is never run
/// here: as written in the editor, it is checked declaration by declaration when it is used.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:convert';
import 'dart:ui' show Color;

import 'custom_css.dart';
import 'custom_theme.dart';

class LookFile {
  const LookFile({required this.theme, this.css, this.passedOver = const []});

  final CustomTheme theme;

  /// The custom CSS that came with it; null where none did.
  final String? css;

  /// What was in the file and is not taken, in a few words each (a face this build hasn't got).
  final List<String> passedOver;

  /// The file's ending: .uplinklook, the app's own name (GMFB-114); one saved before ends .ghostlook and is taken all
  /// the same, a look being known by what is in it. Its version is under "ghostlook" still, so an app from before can
  /// take in a look saved now.
  static const ending = 'uplinklook', version = 1;

  /// The most a look's file is read to: a look and the most custom CSS kept, with room to spare.
  static const mostBytes = CustomCss.mostText * 4 + 4096;

  /// [theme] as a file's text, with [css] where it is given and not blank.
  static String write(CustomTheme theme, {String? css}) {
    final raw = core.lookExport((name: theme.name, dark: theme.dark, font: theme.font,
        paper: theme.paper.toARGB32(), surface: theme.surface.toARGB32(), ink: theme.ink.toARGB32(), accent: theme.accent.toARGB32()), css);
    return const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
  }

  static String fileName(CustomTheme theme) => core.lookFilename(theme.name);

  static ({LookFile? file, String? problem}) read(String text) {
    final read = core.lookImport(text);
    final c = read.colours;
    if (c == null) {
      final why = switch (read.problem) {
        'newer' => 'That look was made by a newer version of the app. Update to take it in.',
        'missing' => 'That look is missing its name or colours',
        'colour' => 'A colour in that look isn\'t written as #RRGGBB',
        'control' => 'That look\'s name can\'t be shown',
        'name' => 'That look has no name',
        'long' => 'The name is too long',
        _ => 'That file isn\'t a look',
      };
      return (file: null, problem: why);
    }
    final theme = CustomTheme(name: c.name, dark: c.dark, paper: Color(c.paper), surface: Color(c.surface),
        ink: Color(c.ink), accent: Color(c.accent), font: c.font);
    if (theme.problem case final problem?) return (file: null, problem: problem);
    return (file: LookFile(theme: theme, css: read.css, passedOver: [
      if (read.unknownFont) 'Its font isn\'t one this version has, so it is drawn in the app\'s own.',
      if (read.clipped) 'Only the first ${CustomCss.mostText} characters of its CSS are kept.',
    ]), problem: null);
  }
}
