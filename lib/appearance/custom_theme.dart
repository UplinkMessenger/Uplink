import 'dart:math' as math;
import 'dart:ui' show Color;

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import 'looks.dart';

/// A look of the person's own (GMFB-41, from the Uplink gap review: "Customization: custom CSS-style themes"): four
/// colours, a name and whether it is dark, made in Settings › Appearance › Make your own look
/// (lib/ui/look/custom_theme_editor.dart). Not a stylesheet anyone writes: the four colours are made into the same block of
/// rules the app's own looks are (assets/css/app.css), so what it can change is only what a look can.
///
/// It is shared as a short code ([code]): `GT1` and the colours, the flag and the name as base64url bytes, or `GT2`
/// where it has a face of its own ([font]), said in the flag's other bits. A code pasted in is taken only as those
/// bytes ([CustomTheme.decode]): colours, a face among the app's own and a name, nothing that runs, and nothing
/// unreadable (words that can't be read against the page are refused). It is also kept in a file, with any custom CSS
/// (lib/appearance/look_file.dart).
class CustomTheme {
  const CustomTheme({required this.name, required this.dark, required this.paper, required this.surface, required this.ink, required this.accent, this.font});

  /// What it is called in the picker: at most [nameMost] bytes of UTF-8.
  final String name;

  /// Whether it is drawn in the dark theme's way (the system's light or dark setting is then not asked).
  final bool dark;

  /// The page; the cards, fields and someone else's bubbles on it; the words; and the accent, which your own bubbles,
  /// Send and what is chosen wear.
  final Color paper, surface, ink, accent;

  /// The face it draws in (GMFB-41, "Custom themes as a file you can import/share (colours and fonts)"): one of
  /// [fonts], all bundled with the app, so a look never asks for a download; null for the app's own (Inter). Stamped
  /// as `data-font` (assets/css/app.css), which the Readable font chosen in Appearance still draws over.
  final String? font;

  /// The faces a look can have, by id, with what Appearance calls each, in the order of their number in a code (one
  /// after the app's own, which is 0). An id is never taken out or moved: a code made with it would mean another face.
  static const fonts = {'arimo': 'Classic', 'readable': 'Readable', 'mono': 'Mono'};

  /// Each face's family in pubspec.yaml, for drawing a look small before it is used.
  static const fontFamilies = {'arimo': 'Arimo', 'readable': 'Atkinson Hyperlegible Next Variable', 'mono': 'JetBrains Mono Variable'};

  static const nameMost = 40;

  /// Where codes are kept ('custom_themes', a JSON list) and which is in use ('custom_theme', its code, or empty).
  static const savedPref = 'custom_themes', usedPref = 'custom_theme';

  /// The page attribute that names it to the stylesheet, as a look's name does.
  static const preset = 'custom';

  /// [font]: a face's id, or null for the app's own; left out, the face it has.
  CustomTheme copyWith({String? name, bool? dark, Color? paper, Color? surface, Color? ink, Color? accent, Object? font = _same}) => CustomTheme(
        name: name ?? this.name,
        dark: dark ?? this.dark,
        paper: paper ?? this.paper,
        surface: surface ?? this.surface,
        ink: ink ?? this.ink,
        accent: accent ?? this.accent,
        font: identical(font, _same) ? this.font : font as String?,
      );

  static const _same = Object();

  // A look is immutable. Reading its code or drawing a swatch needs only the first calculation.
  static final _details = Expando<core.ThemeDetails>();
  core.ThemeDetails get _info => _details[this] ??= core.themeDetails((
    name: name, dark: dark, paper: paper.toARGB32(), surface: surface.toARGB32(),
    ink: ink.toARGB32(), accent: accent.toARGB32(), font: font,
  ));

  Color get onAccent => Color(_info.onAccent);
  String get code => _info.code;
  String? get problem => switch (_info.problem) {
    'empty' => 'Give it a name',
    'font' => "That font isn't one of the app's",
    'length' => 'The name is too long',
    'paper' => "The words can't be read on the background",
    'surface' => "The words can't be read on the surface",
    _ => null,
  };

  static CustomTheme _from(core.ThemeColours look) => CustomTheme(
    name: look.name, dark: look.dark, paper: Color(look.paper), surface: Color(look.surface),
    ink: Color(look.ink), accent: Color(look.accent), font: look.font,
  );

  static CustomTheme? decode(String text) {
    final look = core.themeRead(text);
    return look == null ? null : _from(look);
  }

  @override
  bool operator ==(Object other) => other is CustomTheme && other.code == code;

  @override
  int get hashCode => code.hashCode;

  // --- the rules ----------------------------------------------------------------------------------------------------

  /// The page's `data-` attributes while it is the look in use: its brightness always, as a look with one half has,
  /// and its face where it has one of its own.
  Map<String, String> attrs({required String platform}) => {'platform': platform, 'theme': dark ? 'dark' : 'light', 'theme-preset': preset, 'font': ?font};

  /// Its block of rules, written as the app's looks are written (assets/css/app.css explains the two specificities):
  /// twelve greys from the page through the surface to the ink, and the rest at specificity 5 so it is above ink.css
  /// and below a bubble colour chosen in Appearance.
  String get css {
    // Where each grey stands between the surface (0) and the ink (1), after the page (1) and halfway (2).
    const steps = [0.08, 0.15, 0.24, 0.34, 0.46, 0.62, 0.72, 0.84];
    final greys = [paper, mix(paper, surface, 0.5), surface, for (final s in steps) mix(surface, ink, s), ink];
    final b = StringBuffer(":root[data-theme-preset='$preset'] {\n");
    for (var i = 0; i < greys.length; i++) {
      b.writeln('  --glacier-gray-${i + 1}: ${hex(greys[i])};');
    }
    b.writeln('}');
    String a(Color c, double alpha) => 'rgba(${(c.toARGB32() >> 16) & 0xFF}, ${(c.toARGB32() >> 8) & 0xFF}, ${c.toARGB32() & 0xFF}, $alpha)';
    final scrim = dark ? 'rgba(0, 0, 0, 0.62)' : a(ink, 0.40);
    b
      ..writeln(":root:root:root:root[data-theme-preset='$preset'] {")
      ..writeln('  --glacier-glass-thin: ${a(paper, 0.48)};')
      ..writeln('  --glacier-glass-regular: ${a(paper, 0.68)};')
      ..writeln('  --glacier-glass-thick: ${a(paper, 0.86)};')
      ..writeln('  --glacier-glass-border: ${a(ink, 0.12)};')
      ..writeln('  --glacier-glass-highlight: ${dark ? 'rgba(255, 255, 255, 0.10)' : 'rgba(255, 255, 255, 0.82)'};')
      ..writeln('  --glacier-surface-raised: ${hex(dark ? surface : paper)};')
      ..writeln('  --glacier-overlay: $scrim;')
      ..writeln('  --glacier-segment-track: ${a(surface, 0.72)};')
      ..writeln('  --glacier-slider-thumb: ${hex(dark ? ink : paper)};')
      ..writeln('  --app-ink-level: ${inkLevel.toStringAsFixed(3)};')
      ..writeln('  --app-raised: var(--app-gray-${dark ? 3 : 1});')
      ..writeln('  --app-scrim: $scrim;')
      ..writeln('  --app-mark: ${a(accent, 0.34)};')
      ..writeln('  --app-accent: ${hex(accent)};')
      ..writeln('  --app-on-accent: ${hex(onAccent)};')
      ..writeln('  --app-bubble-mine: ${hex(accent)};')
      ..writeln('  --app-on-bubble-mine: ${hex(onAccent)};')
      ..writeln('  --glacier-selection: ${a(accent, 0.24)};')
      ..writeln('  --glacier-focus-ring: ${hex(accent)};')
      ..writeln('  --app-unread: ${hex(accent)};')
      ..writeln('  --app-chosen: ${hex(accent)};')
      ..writeln('  --app-info: ${hex(accent)};')
      ..writeln('}');
    return b.toString();
  }

  /// The ink as a grey in sRGB, 0 to 1 (ink.css's `--app-ink-level`): the grey of the same luminance.
  double get inkLevel {
    final y = ink.computeLuminance();
    return y <= 0.0031308 ? y * 12.92 : 1.055 * math.pow(y, 1 / 2.4) - 0.055;
  }

  // --- in the app's choices -----------------------------------------------------------------------------------------

  /// The looks [app] has kept, in the order they were made.
  static List<CustomTheme> saved(AppState app) => core.themeSaved(app.choice(savedPref, '[]')).map(_from).toList();

  static final _using = Expando<({String code, CustomTheme? theme})>();
  static CustomTheme? used(AppState app) {
    final code = app.choice(usedPref, '');
    if (_using[app]?.code != code) _using[app] = (code: code, theme: code.isEmpty ? null : decode(code));
    return _using[app]!.theme;
  }

  static void _edit(AppState app, String code, {String? replacing, bool add = true, bool shared = false}) {
    final next = core.themeEdit(raw: app.choice(savedPref, '[]'), code: code, replacing: replacing, add: add, shared: shared);
    if (next != null) app.set(savedPref, next);
  }

  static void save(AppState app, CustomTheme theme, {CustomTheme? replacing}) {
    _edit(app, theme.code, replacing: replacing?.code);
    use(app, theme);
  }

  /// A look shared by another device leaves the local choice alone.
  static void keepSaved(AppState app, String code, bool on) => _edit(app, code, add: on, shared: true);

  static void remove(AppState app, CustomTheme theme) {
    if (used(app) == theme) use(app, null);
    _edit(app, theme.code, add: false);
  }

  static void use(AppState app, CustomTheme? theme) {
    final next = core.themeChoose(
      used: app.choice(usedPref, ''), next: theme?.code, ghost: app.look == Look.ghost,
      bubble: app.bubble, before: app.choice('bubble_before_look', 'white'),
    );
    if (next.before case final before?) app.set('bubble_before_look', before);
    if (next.used case final used?) app.set(usedPref, used);
    if (next.bubble case final bubble?) app.setBubble(bubble);
  }

  /// One of the app's looks chosen: any look of one's own goes first.
  static void chooseLook(AppState app, Look look) {
    use(app, null);
    app.setLook(look);
  }
}

/// [a] to [b] by [t], each channel in sRGB.
Color mix(Color a, Color b, double t) {
  final x = a.toARGB32(), y = b.toARGB32();
  int ch(int shift) => ((((x >> shift) & 0xFF) * (1 - t)) + (((y >> shift) & 0xFF) * t)).round().clamp(0, 255);
  return Color(0xFF000000 | ch(16) << 16 | ch(8) << 8 | ch(0));
}

/// [c] as it is written: `#RRGGBB`, in capitals.
String hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// WCAG's contrast between two colours, 1 to 21.
double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
}
