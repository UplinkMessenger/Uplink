// The catalog lives outside lib/. Only Studio installs these surface rules.
import 'dart:math' as math;
import 'dart:ui' show Color;

import 'package:glacier/glacier.dart' show TokenSheet;

part 'color_catalog.dart';

enum Mark { none, bar, line, frame }

enum Composer { box, pill, line, top, lift }

const _clear = -1;
String hex(int rgb) => rgb == _clear ? 'transparent' : '#${rgb.toRadixString(16).padLeft(6, '0')}';
Color _color(int rgb) => Color(0xff000000 | rgb);
int _mix(int a, int b, double amount) => Color.lerp(_color(a), _color(b), amount)!.toARGB32() & 0xffffff;
bool _dark(int rgb) => _color(rgb).computeLuminance() < .18;
double _contrast(int a, int b) {
  final x = _color(a).computeLuminance(), y = _color(b).computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

// A label can sit on the list, the search field, or a selected row. Pick
// its shade against all three. Light-on-dark navigation is independent of
// the reading pane, including in the split designs.
int _readable(int preferred, List<int> surfaces, {double minimum = 4.6}) {
  final end = _dark(surfaces.first) ? 0xffffff : 0x000000;
  for (int i = 0; i <= 100; i += 2) {
    final candidate = _mix(preferred, end, i / 100);
    if (surfaces.every((bg) => _contrast(candidate, bg) >= minimum)) return candidate;
  }
  return end;
}

class ColorStudy {
  const ColorStudy(
    this.name,
    this.intent, {
    required this.rail,
    required this.inbox,
    required this.page,
    required this.search,
    required this.selected,
    required this.received,
    required this.sent,
    required this.compose,
    required this.accent,
    required this.unread,
    this.ink,
    this.sentInk,
    this.aside,
    this.card,
    this.railEdge = _clear,
    this.rule = _clear,
    this.sideRule = _clear,
    this.receivedEdge = _clear,
    this.sentEdge = _clear,
    this.composeEdge = _clear,
    this.panelEdge = _clear,
    this.mark = Mark.none,
    this.rows = Mark.none,
    this.shape = Composer.box,
    this.round = .75,
    this.panels = false,
  });

  final String name, intent;
  final int rail, inbox, page, search, selected, received, sent, compose, accent, unread;
  final int? ink, sentInk, aside, card;
  final int railEdge, rule, sideRule, receivedEdge, sentEdge, composeEdge, panelEdge;
  final Mark mark, rows;
  final Composer shape;
  final double round;
  final bool panels;

  bool get dark => _dark(page);
  Map<String, String> attributes(String platform) => {
    'theme': dark ? 'dark' : 'light',
    'platform': platform,
    'desktop-layout': 'graphite',
  };
  String get mode => _dark(inbox) != dark || _dark(rail) != dark
      ? 'Split'
      : dark
      ? 'Dark'
      : 'Light';
  int get _pageInk => ink ?? (_dark(page) ? 0xf4f6f8 : 0x182028);
  int get _aside => aside ?? (_dark(inbox) == dark ? _mix(inbox, page, .45) : _mix(page, _pageInk, .045));
  int get _card => card ?? _mix(page, _pageInk, dark ? .075 : .055);
  int get _onSent => _readable(sentInk ?? (_dark(sent) ? 0xffffff : 0x111a21), [sent]);
  int get _action => _readable(accent, [page, _card], minimum: 3.1);
  int get _count => _readable(unread, [inbox], minimum: 3.2);
  int get _markInk => _readable(unread, [inbox, selected], minimum: 3.2);
  int get _sideInk => _dark(inbox) == dark
      ? _readable(_pageInk, [page, received, _card, _aside])
      : _dark(inbox)
      ? 0xf6f6f5
      : 0x171d21;
  int get _rowStroke => sideRule == _clear ? _mix(inbox, _sideInk, .15) : sideRule;

  Map<String, Object> describe() => {
    'name': name,
    'intent': intent,
    'mode': mode,
    'colors': {
      'Rail': hex(rail),
      'Inbox': hex(inbox),
      'Conversation': hex(page),
      'Search': hex(search),
      'Selection': hex(selected),
      'Received': hex(received),
      'Sent': hex(sent),
      'Composer': hex(compose),
      'Action': hex(_action),
      'Unread': hex(_count),
      'Members': hex(_aside),
      'Controls': hex(_card),
    },
    'lines': {
      'Rail': hex(railEdge),
      'Pane': hex(rule),
      'Search': hex(sideRule),
      'Inbox rows': rows == Mark.none ? 'transparent' : hex(_rowStroke),
      'Selection': mark == Mark.none ? 'transparent' : hex(_markInk),
      'Received': hex(receivedEdge),
      'Sent': hex(sentEdge),
      'Composer': hex(composeEdge),
      'Settings group': panels ? hex(panelEdge) : 'transparent',
    },
  };

  // One small overlay on the live app sheet. Each local GlacierScope needs
  // its own derived roles as var() resolves in the scope that declares it.
  TokenSheet apply(TokenSheet base) => TokenSheet.kept([...base.rules, ...TokenSheet.parse(css).rules]);

  String get css {
    final body = _readable(_pageInk, [page, received, _card, _aside]);
    final onAction = _readable(_dark(_action) ? 0xffffff : 0x13181d, [_action]);
    final thumb = _readable(_mix(page, body, .32), [page, if (panels) _card], minimum: 3.05);
    final composerRadius = switch (shape) {
      Composer.line || Composer.top => 0,
      Composer.pill => 26,
      Composer.lift => 16,
      Composer.box => (round * 14).round(),
    };
    final count = _count;
    final markInk = _markInk;

    String scope(int ground, int field, int active, int foreground, int line, List<int> extra) {
      final tones = [ground, field, active, ...extra];
      final text = _readable(foreground, tones, minimum: 7);
      final secondary = _readable(_mix(ground, text, .78), tones, minimum: 5.7);
      final hint = _readable(_mix(ground, text, .61), tones);
      final hover = _mix(ground, text, .09);
      final focus = _readable(accent, [ground, field], minimum: 3.2);
      final onFocus = _readable(_dark(focus) ? 0xffffff : 0x10141a, [focus]);
      return '''
        --app-paper: ${hex(ground)};
        --app-paper-2: ${hex(field)};
        --app-paper-3: ${hex(active)};
        --app-ink: ${hex(text)};
        --app-ink-2: ${hex(secondary)};
        --app-ink-3: ${hex(hint)};
        --app-ink-4: ${hex(_mix(ground, text, .46))};
        --app-rule: ${hex(line)};
        --app-raised: var(--app-paper-2);
        --app-header-tint: var(--app-paper);
        --app-row-hover: ${hex(hover)};
        --glacier-bg: var(--app-paper);
        --glacier-surface: var(--app-paper-2);
        --glacier-surface-raised: var(--app-paper-2);
        --glacier-text: var(--app-ink);
        --glacier-text-muted: var(--app-ink-2);
        --glacier-text-subtle: var(--app-ink-3);
        --glacier-hover: var(--app-row-hover);
        --glacier-active: var(--app-paper-3);
        --glacier-border-subtle: var(--app-rule);
        --glacier-border: ${hex(_mix(ground, text, .32))};
        --glacier-glass-border: var(--app-rule);
        --glacier-focus-ring: ${hex(focus)};
        --glacier-segment-track: var(--app-paper-2);
        --glacier-segment-thumb: var(--app-paper-3);
        --app-on-segment: var(--app-ink);
        --app-tab-track: var(--app-paper-2);
        --app-tab-active: ${hex(_mix(field, text, .17))};
        --app-tab-muted: var(--app-ink-2);
        --app-tab-ink: var(--app-ink);
        --app-tab-focus: ${hex(focus)};
        --app-tab-count-ink: ${hex(onFocus)};
      ''';
    }

    return '''
      :root {
        ${scope(page, _card, _mix(page, body, .14), body, rule, [received, _aside, compose])}
        --glacier-radius-scale: $round;
        --app-accent: ${hex(_action)};
        --app-channel-mark: var(--app-accent);
        --app-voice-mark: var(--app-ink-2);
        --app-on-accent: ${hex(onAction)};
        --glacier-accent-solid: var(--app-accent);
        --glacier-accent-contrast: var(--app-on-accent);
        --app-bubble-mine: ${hex(sent)};
        --app-on-bubble-mine: ${hex(_onSent)};
        --app-bubble-theirs: ${hex(received)};
        --app-sent-stroke: ${hex(sentEdge)};
        --app-received-stroke: ${hex(receivedEdge)};
        --app-graphite-selection: ${hex(selected)};
        --app-graphite-compose: ${hex(compose)};
        --app-graphite-aside: ${hex(_aside)};
        --app-graphite-edge: ${hex(composeEdge)};
        --app-compose-shape: ${shape.name};
        --app-compose-radius: ${composerRadius}px;
        --app-compose-shadow: 0px 3px 14px ${dark ? '#00000065' : '#20324725'};
        --app-graphite-unread: ${hex(count)};
        --app-graphite-count: ${hex(_dark(inbox) ? _mix(count, 0xffffff, .46) : _mix(count, 0x000000, .22))};
        --app-selection-mark: ${mark.name};
        --app-selection-stroke: ${hex(markInk)};
        --app-row-mark: ${rows.name};
        --app-row-stroke: ${hex(_rowStroke)};
        --app-settings-group: ${panels ? 'panel' : 'plain'};
        --app-card-rule: ${hex(panelEdge)};
      }
      .app-side, .settingsGraphiteList {
        ${scope(inbox, search, selected, _sideInk, sideRule, [])}
        --app-channel-mark: ${hex(markInk)};
        --app-voice-mark: var(--app-ink-2);
        --app-online: ${hex(_dark(inbox) ? 0x7ae4b5 : 0x007650)};
      }
      .app-side.app-rail {
        ${scope(rail, _mix(rail, _dark(rail) ? 0xffffff : 0x000000, .11), _mix(rail, _dark(rail) ? 0xffffff : 0x000000, .19), _dark(rail) ? 0xffffff : 0x141820, railEdge, [])}
        --app-rail-rule: ${hex(railEdge == _clear ? inbox : railEdge)};
      }
      .settingsGraphiteDetail {
        ${scope(page, _card, _mix(page, body, .14), body, rule, [])}
      }
      .setk__card {
        --glacier-border: ${hex(thumb)};
        --glacier-border-subtle: ${hex(panelEdge)};
      }
    ''';
  }
}
