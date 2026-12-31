import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show GestureBinding, PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey, KeyDownEvent, KeyUpEvent, HardwareKeyboard, KeyRepeatEvent, Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../motion/motion.dart';
import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../kit/graphite.dart';
import '../../kit/message_menu.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../sms.dart';
import '../dialup/dialup.dart';
import '../look/interaction_motion.dart';
import 'buttons.dart';
import 'dates.dart';

/// Only the name and subtitle open the header menu. Measure the title at
/// activation so resizing or toggling either sidebar keeps the menu aligned.
class ChatTitleMenu extends StatelessWidget {
  const ChatTitleMenu({super.key, required this.onOpen, this.onMenu, required this.child});
  final VoidCallback? onMenu;
  final ValueChanged<Offset> onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    void open() {
      final box = context.findRenderObject() as RenderBox;
      final overlay = Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject() as RenderBox;
      onOpen(overlay.globalToLocal(RightClick.point ?? box.localToGlobal(Offset(0, box.size.height + 4))));
    }
    return MenuTarget(open: onMenu ?? open, child: GlacierPressable(
      onPressed: open,
      builder: (context, state) => chatTitleSurface(t, state, child, focusOffset: 2),
    ));
  }
}

/// Desktop actions open at their button or pointer. Touch layouts retain the
/// sheet unless a caller explicitly supplies a position or a secondary click.
Future<void> showChoices(BuildContext context, {List<Choice> selectionExtras = const [], Offset? anchor, bool? anchorRight, bool profile = false, bool stagger = false, String? title, Widget? header, required List<Choice> choices, Widget Function(Widget sheet)? frame}) {
  final selection = RightClick.selected;
  final multiple = RightClick._multiple;
  final clicked = RightClick.take();
  if (selection != null && clicked != null && !profile) {
    choices = [
      copyChoice('Copy selection', selection),
      if (!multiple) ...choices else ...selectionExtras,
    ];
    title = null;
    header = null;
  }
  final desktop = context.tokens.desktopMenus;
  final point = anchor ?? RightClick.inOverlay(context, clicked);
  if (desktop || (point != null && frame == null && !isBevelChrome(context.tokens))) {
    final origin = _MenuOrigin.capture(context, point: point, anchorRight: anchorRight);
    return _pushMenu<void>(context, origin, (context) {
      if (desktop && (profile || frame != null)) {
        return SizedBox(
          width: context.tokens.lenOf('21.5rem'),
          child: _ChoiceSheet(stagger: false, title: title, header: header, choices: choices, frame: frame, anchored: true),
        );
      }
      return _ChoiceMenu(title: title, header: header, choices: choices);
    }, beside: desktop && profile);
  }
  return showPanel<void>(context, (_) => _ChoiceSheet(
    stagger: stagger, title: title, header: header, choices: choices, frame: frame,
  ));
}

/// Only a secondary click or menu key uses the full list. Keep the touch
/// layout and selection-specific commands on the ordinary choices path.
Future<void> showMessageChoices(BuildContext context, {
  String? title,
  MessageReactions? header,
  required List<List<Choice>> sections,
}) {
  final groups = [for (final i in core.menuSections([for (final group in sections) group.length])) sections[i]];
  final choices = groups.expand((group) => group).toList();
  if (!RightClick.pending || RightClick.selected != null || (!context.tokens.desktopMenus && isBevelChrome(context.tokens))) {
    return showChoices(context, title: title, header: header, choices: choices);
  }
  final origin = _MenuOrigin.capture(context, point: RightClick.inOverlay(context, RightClick.take()));
  return _pushMenu<void>(context, origin, (_) => _ChoiceMenu(header: header, choices: choices, messageGroups: groups));
}

/// A compact menu anchored to its trigger on both desktop and touch.
Future<T?> showAnchoredMenu<T>(BuildContext trigger, WidgetBuilder builder) =>
    _pushMenu<T>(trigger, _MenuOrigin.capture(trigger), builder);

/// Forms need room for editing. Pickers and call controls belong beside their
/// trigger instead. Both use the original bottom sheet on touch layouts.
Future<T?> showPanel<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool popover = false,
  bool localOnTouch = false,
  bool dismissible = true,
  int slideMs = 220,
  Color? scrim,
}) {
  // Touch pickers can belong to the current chat navigator.
  final nav = Navigator.of(context, rootNavigator: context.tokens.desktopMenus || !localOnTouch);
  return nav.push<T>(panelRoute<T>(context, builder, popover: popover, dismissible: dismissible, slideMs: slideMs, scrim: scrim));
}

/// A trigger outside the navigator can retain the route to toggle its own panel.
PageRoute<T> panelRoute<T>(
  BuildContext context,
  WidgetBuilder builder, {
  bool popover = false,
  bool dismissible = true,
  int slideMs = 220,
  Color? scrim,
}) {
  final touch = !context.tokens.desktopMenus;
  if (!touch && popover) {
    final point = RightClick.inOverlay(context, RightClick.take());
    return _menuRoute<T>(context, _MenuOrigin.capture(context, point: point), builder);
  }

  final motion = UiMotion.of(context);
  return PageRouteBuilder<T>(
    opaque: false,
    barrierDismissible: dismissible,
    barrierColor: scrim ?? context.tokens.sheetScrim,
    transitionDuration: motion.time(touch ? slideMs : 120),
    reverseTransitionDuration: motion.time(touch ? 180 : 90),
    pageBuilder: (context, _, _) => builder(context),
    transitionsBuilder: (context, a, _, child) {
      if (!touch) return FadeTransition(opacity: a, child: child);
      return SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(a.drive(CurveTween(curve: Curves.easeOutCubic))),
        child: child,
      );
    },
  );
}

Alignment panelAlignment(BuildContext context) => context.tokens.desktopMenus ? Alignment.center : Alignment.bottomCenter;

/// Pickers with a grid already manage their own scrolling.
class PopoverBody extends StatelessWidget {
  const PopoverBody({super.key, required this.child, this.scroll = false, this.width});
  final double? width;
  final Widget child;
  final bool scroll;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (!t.desktopMenus) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), MediaQuery.paddingOf(context).bottom + t.space(3)),
          child: child,
        ),
      );
    }
    return Container(
      key: const ValueKey('action-popover'),
      width: width ?? t.lenOf('25rem'),
      clipBehavior: Clip.antiAlias,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(t.radius('xl')),
        border: Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')),
      ),
      decoration: BoxDecoration(
        color: t.color('app-paper-2'),
        borderRadius: BorderRadius.circular(t.radius('xl')),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: scroll ? SingleChildScrollView(child: child) : child,
    );
  }
}

/// Explicit secondary clicks and ordinary button presses are tracked separately.
abstract final class RightClick {
  static Offset? _at;
  static String? _selectedText;
  static int? _selectedPointer;

  static bool _multiple = false;

  static void selecting(int pointer, String text, {required bool multiple}) {
    _multiple = multiple;
    _selectedPointer = pointer;
    _selectedText = text;
  }

  static Offset? get point => pending ? _at : null;

  /// Pointer positions are in window coordinates. Menus use the navigator's
  /// layout coordinates, below any title strip and inside the app scale.
  static Offset? inOverlay(BuildContext context, Offset? point) {
    if (point == null) return null;
    final overlay = Navigator.of(context, rootNavigator: true).overlay?.context.findRenderObject();
    return overlay is RenderBox ? overlay.globalToLocal(point) : point;
  }

  static String? get selected => pending ? _selectedText : null;
  static bool get pending => _at != null && _when != null &&
      core.menuPress(false, DateTime.now().difference(_when!).inMicroseconds);

  /// Menu key and explicit secondary activations work even in isolated views.
  static void openAt(Offset point, VoidCallback open, {bool keyboard = false}) {
    if (keyboard) _selectedText = null;
    _at = point;
    _when = DateTime.now();
    open();
  }

  static Offset? _primary;
  static DateTime? _primaryWhen;

  /// Desktop popovers can be launched from a row as well as a standalone icon.
  /// A keyboard command must not reuse the previous pointer position.
  static Offset? recentPress(BuildContext context) {
    if (!context.tokens.desktopMenus || _primaryWhen == null ||
        !core.menuPress(true, DateTime.now().difference(_primaryWhen!).inMicroseconds)) {
      return null;
    }
    return inOverlay(context, _primary);
  }

  static DateTime? _when;
  static bool _watching = false;

  /// Starts watching every press in the app; once is enough.
  static void watch() {
    if (_watching) return;
    _watching = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pressed);
    FocusManager.instance.addEarlyKeyEventHandler((event) {
      if (event is KeyDownEvent) {
        _primary = null;
        _at = null;
      }
      return KeyEventResult.ignored;
    });
  }

  static void _pressed(PointerEvent e) {
    if (e is! PointerDownEvent) return;
    if (e.pointer != _selectedPointer || e.buttons & kSecondaryMouseButton == 0) _selectedText = null;
    _selectedPointer = null;
    _primary = e.position;
    _primaryWhen = DateTime.now();
    if (e.kind == PointerDeviceKind.mouse && e.buttons & kSecondaryMouseButton != 0) {
      _at = e.position;
      _when = DateTime.now();
    } else {
      _at = null;
    }
  }

  /// Where the right click a menu is being asked for went down, once; null where the menu wasn't asked for by one just
  /// now.
  static Offset? take() {
    final at = _at, when = _when;
    _at = null;
    _selectedText = null;
    _multiple = false;
    if (at == null || when == null || !core.menuPress(false, DateTime.now().difference(when).inMicroseconds)) return null;
    return at;
  }
}

Choice? jumpToLatest(ScrollController scroll) {
  if (!scroll.hasClients || scroll.offset <= 1) return null;
  return Choice('Jump to latest', Lucide.arrowDown, () {
    if (scroll.hasClients) scroll.jumpTo(0);
  });
}

Choice copyChoice(String label, String text) => Choice(label, Lucide.copy, () {
  Clipboard.setData(ClipboardData(text: text));
});

/// Embedded targets keep a path back to all the enclosing message's actions.
class MessageMenuScope extends InheritedWidget {
  const MessageMenuScope({super.key, required this.open, required super.child});
  final VoidCallback open;

  static Choice? more(BuildContext context) {
    final menu = context.getInheritedWidgetOfExactType<MessageMenuScope>();
    if (menu == null) return null;
    final anchor = RightClick.point;
    return Choice('Message actions', Lucide.ellipsis, () {
      if (!context.mounted) return;
      if (anchor == null) return menu.open();
      RightClick.openAt(anchor, menu.open);
    });
  }

  @override
  bool updateShouldNotify(MessageMenuScope old) => old.open != open;
}

void linkMenu(BuildContext context, String url, {VoidCallback? open, String? message}) {
  final copy = copyChoice('Copy link address', url);
  showChoices(context, selectionExtras: [copy], choices: [
    Choice('Open link', Lucide.externalLink, open ?? () => Sms.instance.openLink(url)),
    copy,
    if (message != null && message != url) copyChoice('Copy message', message),
    ?MessageMenuScope.more(context),
  ]);
}

bool menuKey(KeyEvent event) => event is KeyDownEvent &&
    (event.logicalKey == LogicalKeyboardKey.contextMenu ||
     (event.logicalKey == LogicalKeyboardKey.f10 && HardwareKeyboard.instance.isShiftPressed));

/// A secondary action independent of the primary click and touch recognizers.
/// A focusable child can use the context key without an extra tab stop.
class MenuTarget extends StatelessWidget {
  const MenuTarget({super.key, required this.child, required this.open, this.focusable = false, this.mouse = true});
  final Widget child;
  final VoidCallback? open;
  final bool focusable, mouse;

  @override
  Widget build(BuildContext context) {
    final action = open;
    if (action == null) return child;
    return Focus(
      skipTraversal: !focusable,
      onKeyEvent: (node, e) {
        if (!menuKey(e)) return KeyEventResult.ignored;
        RightClick.openAt(node.rect.bottomLeft, action, keyboard: true);
        return KeyEventResult.handled;
      },
      child: !mouse ? child : GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: (d) => RightClick.openAt(d.globalPosition, action),
        child: child,
      ),
    );
  }
}

/// Hosted by EditableText's overlay. Its own toolbar owns dismissal.
Widget editingMenu(Offset at, List<Choice> choices, VoidCallback close, List<Choice> formats) =>
    _EditorMenu(at: at, choices: choices, close: close, formats: formats);

/// The editor keeps focus and its selected range while the toolbar is open.
/// Consume navigation before the field can interpret Enter as Send.
class _EditorMenu extends StatefulWidget {
  const _EditorMenu({required this.at, required this.choices, required this.close, required this.formats});
  final List<Choice> formats;
  final Offset at;
  final List<Choice> choices;
  final VoidCallback close;

  @override
  State<_EditorMenu> createState() => _EditorMenuState();
}

class _EditorMenuState extends State<_EditorMenu> {
  int _index = -1;
  bool _formatting = false;

  void _toggleFormat() => setState(() {
    _formatting = !_formatting;
    _index = -1;
  });

  late final _format = Choice('Format', Lucide.chevronRight, _toggleFormat);
  late final _back = Choice('Back', Lucide.chevronLeft, _toggleFormat);
  List<Choice> get _items => _formatting
      ? [...widget.formats, _back]
      : [...widget.choices, if (widget.formats.isNotEmpty) _format];

  void _choose(Choice item) {
    if (item != _format && item != _back) widget.close();
    item.onPress();
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_key);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    super.dispose();
  }

  KeyEventResult _key(KeyEvent event) {
    if (event is KeyUpEvent || !mounted) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final items = _items;
    final count = items.length;
    if (key == LogicalKeyboardKey.arrowLeft && _formatting ||
        key == LogicalKeyboardKey.arrowRight && !_formatting && _index == count - 1 && widget.formats.isNotEmpty) {
      _toggleFormat();
    } else if (key == LogicalKeyboardKey.escape) {
      widget.close();
    } else if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      final down = key == LogicalKeyboardKey.arrowDown;
      setState(() => _index = core.menuNext(index: _index, count: count, down: down));
    } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (_index >= 0 && _index < count) {
        _choose(items[_index]);
      } else {
        widget.close();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    return CustomSingleChildLayout(
      delegate: _MenuAt(_MenuOrigin(overlay.globalToLocal(widget.at)), context.tokens.space(2), _menuInsets(context)),
      child: _ChoiceMenu(choices: _items, close: widget.close, active: _index, choose: _choose),
    );
  }
}

/// Scrollable rows shared by the action menu and the text editor.
class _ChoiceMenu extends StatelessWidget implements UsagePage {
  const _ChoiceMenu({this.title, this.header, required this.choices, this.close, this.active = -1, this.choose, this.messageGroups});
  final List<List<Choice>>? messageGroups;
  final ValueChanged<Choice>? choose;
  final int active;
  final VoidCallback? close;
  final String? title;
  final Widget? header;
  final List<Choice> choices;

  @override
  String get usagePage => Analytics.instance.named('menu', title);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    void dismiss() => close != null ? close!() : Navigator.of(context).pop();
    // Embedded controls such as a screen picker or safety number need more
    // room than a list of commands. The overlay still bounds narrow windows.
    final width = t.lenOf(header != null && t.desktopMenus ? '25rem' : '18rem');
    final groups = messageGroups;
    // An edited message may already use "Show original" for its edit history.
    final plan = core.menuButtons([
      for (final c in choices)
        (selected: c.selected == true, original: c.label == 'Show original', reminder: c.reminderAt != null),
    ], groups != null);
    final initial = plan.initial == null ? null : choices[plan.initial!];
    final hasHistory = plan.history;
    Widget row(int _, Choice c) {
      final label = groups != null && !hasHistory && c.label == 'Show untranslated' ? 'Show original'.t : c.label.t;
      return UsageName(c.label, child: GlacierPressable(
        key: ValueKey('choice-${c.label}'),
        selected: c.selected,
        autofocus: close == null && identical(c, initial),
        onPressed: () {
          if (choose != null) return choose!(c);
          dismiss();
          c.onPress();
        },
        semanticLabel: label,
        builder: (context, state) {
          if (groups != null) {
            return messageActionRow(t, state, label, icon: c.icon, mark: c.mark, hint: c.hint?.t,
              danger: c.danger, tip: c is StardustTipChoice);
          }
          final ink = c.danger ? t.danger : t.color('app-ink');
          return Container(
            margin: EdgeInsets.symmetric(horizontal: t.space(1)),
            padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1) + 2),
            decoration: BoxDecoration(color: state.focused || state.pressed || (active >= 0 && active < choices.length && identical(c, choices[active])) ? t.color('app-paper-3') : null, borderRadius: BorderRadius.circular(t.radius('md'))),
            child: Row(children: [
              c.mark ?? AppIcon(c.icon, size: 16, color: ink),
              SizedBox(width: t.space(2)),
              Flexible(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink)),
                  if (c.hint != null) Text(c.hint!.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                ]),
              ),
            ]),
          );
        },
      ));
    }

    final menu = groups != null ? MessageActionList(
      reactions: header as MessageReactions?,
      hasReminders: plan.reminders,
      sections: [for (final group in groups) choiceRows(group, dismiss, row).toList()],
    ) : ConstrainedBox(
      constraints: BoxConstraints(minWidth: t.lenOf('12rem'), maxWidth: width),
      child: Container(
        key: const ValueKey('choice-menu'),
        decoration: BoxDecoration(
          color: t.color('app-paper-2'),
          borderRadius: BorderRadius.circular(t.radius('lg')),
          border: Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')),
          boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(t.radius('lg')),
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(vertical: t.space(1)),
            child: IntrinsicWidth(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (title != null)
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(1), t.space(3), t.space(1)),
                    child: Text(title!.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.35)),
                  ),
                // Reaction rows may contain a horizontal viewport. Give it
                // a width before IntrinsicWidth measures the other choices.
                if (header != null) SizedBox(width: width, child: header),
                ...choiceRows(choices, dismiss, row),
              ]),
            ),
          ),
        ),
      ),
    );
    return FocusTraversalGroup(
      child: Focus(
        skipTraversal: true,
        onKeyEvent: (node, e) {
          if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
          final key = e.logicalKey;
          if (key == LogicalKeyboardKey.escape) {
            dismiss();
          } else if (key == LogicalKeyboardKey.arrowDown) {
            FocusManager.instance.primaryFocus?.nextFocus();
          } else if (key == LogicalKeyboardKey.arrowUp) {
            FocusManager.instance.primaryFocus?.previousFocus();
          } else {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        },
        child: menu,
      ),
    );
  }
}

EdgeInsets _menuInsets(BuildContext context) => MediaQuery.paddingOf(context) + MediaQuery.viewInsetsOf(context);

/// Take the measurements before pushing a route changes the current focus.
class _MenuOrigin {
  const _MenuOrigin(this.point, {this.control, this.alignRight = false});
  final Offset? point;
  final Rect? control;
  final bool alignRight;

  factory _MenuOrigin.capture(BuildContext context, {Offset? point, bool? anchorRight}) {
    if (point != null) return _MenuOrigin(point, alignRight: anchorRight ?? false);
    final recent = RightClick.recentPress(context);
    final focus = FocusManager.instance.primaryFocus;
    final button = GlacierPressable.activating ?? (recent == null && focus is! FocusScopeNode ? focus?.context : null);
    final box = button != null && button.mounted ? button.findRenderObject() : null;
    if (box is RenderBox && box.attached && box.hasSize && !box.size.isEmpty) {
      final rect = Rect.fromPoints(
        RightClick.inOverlay(context, box.localToGlobal(Offset.zero))!,
        RightClick.inOverlay(context, box.localToGlobal(box.size.bottomRight(Offset.zero)))!,
      );
      // Align the trailing edges so header menus open into their own pane.
      final right = anchorRight ?? (Directionality.of(context) == TextDirection.ltr);
      return _MenuOrigin(right ? rect.bottomRight : rect.bottomLeft, control: rect, alignRight: right);
    }
    return _MenuOrigin(recent, alignRight: anchorRight ?? false);
  }
}

Future<T?> _pushMenu<T>(BuildContext context, _MenuOrigin origin, WidgetBuilder builder, {bool beside = false}) =>
    Navigator.of(context, rootNavigator: true).push<T>(_menuRoute<T>(context, origin, builder, beside: beside));

PageRoute<T> _menuRoute<T>(BuildContext context, _MenuOrigin origin, WidgetBuilder builder, {bool beside = false}) {
  final still = Pace.still(context);
  return PageRouteBuilder<T>(
    opaque: false,
    barrierDismissible: true,
    barrierColor: const Color(0x00000000),
    transitionDuration: still ? Duration.zero : const Duration(milliseconds: Pace.small),
    reverseTransitionDuration: still ? Duration.zero : const Duration(milliseconds: Pace.touch),
    pageBuilder: (context, _, _) => CustomSingleChildLayout(
      delegate: _MenuAt(origin, context.tokens.space(2), _menuInsets(context), beside: beside),
      child: _OutOfOrigin(child: builder(context)),
    ),
    transitionsBuilder: (context, a, _, child) => _MenuOpening(at: origin.point, by: a, child: child),
  );
}

/// A menu opens from what was pressed: it comes out of the corner nearest to it, and goes back in the same way.
class _MenuOpening extends InheritedWidget {
  const _MenuOpening({required this.at, required this.by, required super.child});
  final Offset? at;
  final Animation<double> by;

  @override
  bool updateShouldNotify(_MenuOpening old) => at != old.at || by != old.by;
}

class _OutOfOrigin extends StatelessWidget {
  const _OutOfOrigin({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final opening = context.dependOnInheritedWidgetOfExactType<_MenuOpening>()!;
    return AnimatedBuilder(
      animation: opening.by,
      child: child,
      builder: (context, child) {
        final a = opening.by, box = context.findRenderObject();
        final p = a.status == AnimationStatus.reverse ? 1 - Pace.leave.transform(1 - a.value) : Pace.arrive.transform(a.value);
        // The first frame is not laid out yet, and is not seen either.
        var from = Alignment.topCenter;
        if (opening.at case final at? when a.value < 1 && box is RenderBox && box.hasSize) {
          final where = box.localToGlobal(Offset.zero) & box.size;
          from = Alignment(((at.dx - where.left) / where.width * 2 - 1).clamp(-1, 1), at.dy <= where.center.dy ? -1 : 1);
        }
        return Opacity(
          opacity: (p * 1.4).clamp(0, 1),
          child: Transform(
            alignment: from,
            transform: Matrix4.translationValues(0, from.y * 6 * (1 - p), 0)..scaleByDouble(.96 + .04 * p, .9 + .1 * p, 1, 1),
            child: child,
          ),
        );
      },
    );
  }
}

/// A button menu opens below its trigger and flips above when necessary.
/// A pointer menu opens at the pointer. Both stay inside the root overlay.
class _MenuAt extends SingleChildLayoutDelegate {
  _MenuAt(this.origin, this.edge, this.insets, {this.beside = false});
  final _MenuOrigin origin;
  final double edge;
  final EdgeInsets insets;
  final bool beside;
  static const gap = 5.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final available = BoxConstraints.loose(constraints.biggest).deflate(insets + EdgeInsets.all(edge));
    final control = origin.control;
    if (control == null || beside) return available;
    final above = control.top - insets.top;
    final below = constraints.maxHeight - insets.bottom - control.bottom;
    final room = math.max(above, below) - edge - gap;
    // In very short windows overlap the trigger instead of clipping the controls.
    return room >= 120 && room < available.maxHeight ? available.copyWith(maxHeight: room) : available;
  }

  @override
  Offset getPositionForChild(Size size, Size child) {
    final area = insets.deflateRect(Offset.zero & size).deflate(edge);
    final at = origin.point;
    if (at == null) return area.center - child.center(Offset.zero);
    final control = origin.control;
    final side = beside ? 28.0 : 0.0;
    var x = origin.alignRight ? at.dx - child.width - side : at.dx + side;
    if (x + child.width > area.right) x = (control?.right ?? at.dx) - child.width - side;
    if (x < area.left && origin.alignRight) x = (control?.left ?? at.dx) + side;
    var y = at.dy + (beside ? -26 : control == null ? 0 : gap);
    if (y + child.height > area.bottom + 0.001 && !beside) {
      final above = control == null ? at.dy : control.top - gap;
      if (above - area.top > area.bottom - y) y = above - child.height;
    }
    return Offset(
      x.clamp(area.left, math.max(area.left, area.right - child.width)),
      y.clamp(area.top, math.max(area.top, area.bottom - child.height)),
    );
  }

  @override
  bool shouldRelayout(_MenuAt old) => old.origin != origin || old.edge != edge || old.beside != beside || old.insets != insets;
}

/// One row of [showChoices]: its words, its icon, and what pressing it does; [danger] draws it as something that
/// removes or can't be undone.
class Choice {
  const Choice(this.label, this.icon, this.onPress, {this.danger = false, this.mark, this.hint, this.reminderAt, this.selected});
  final String label;
  final LucideIcon icon;
  final VoidCallback onPress;
  final bool danger;

  /// The current option receives keyboard focus. Commands have no selection.
  final bool? selected;

  /// Drawn in the icon's place: a network's own mark (lib/ui/people/contacts.dart's "Message … with").
  final Widget? mark;

  /// A second line under the label.
  final String? hint;

  /// Present only for a follow-up time offered by a message plugin.
  final DateTime? reminderAt;
}

class StardustTipChoice extends Choice {
  const StardustTipChoice(VoidCallback onPress)
      : super('Tip stardust', Lucide.sparkles, onPress, mark: const StardustIcon(), hint: 'A tip for this message');
}

/// Keep consecutive reminder choices together wherever a message menu opens.
/// Each button still runs its own plugin action with the original timestamp.
Iterable<Widget> choiceRows(Iterable<Choice> choices, VoidCallback close, Widget Function(int, Choice) row) sync* {
  final list = choices.toList();
  for (final part in core.menuRows([for (final c in list) c.reminderAt != null])) {
    if (part.reminders) {
      yield _ReminderTimes([for (final i in part.indexes) list[i]], close);
    } else {
      final i = part.indexes.single;
      yield row(i, list[i]);
    }
  }
}

class _ReminderTimes extends StatelessWidget {
  const _ReminderTimes(this.times, this.close);
  final List<Choice> times;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final ink = t.color('app-ink');
    final heading = 'Remind me'.t;
    Widget button(Choice choice) {
      final at = choice.reminderAt!.toLocal();
      final date = DateTime(at.year, at.month, at.day);
      final day = date == today ? 'Today'.t : date == tomorrow ? 'Tomorrow'.t : monthDay(at);
      final time = use24 ? '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}' : clock(at);
      return UsageName(choice.label, child: GlacierPressable(
        key: ValueKey('choice-${choice.label}'),
        semanticLabel: '$heading, $day, $time',
        onPressed: () {
          close();
          choice.onPress();
        },
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused,
          radius: t.radius('md'),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: EdgeInsets.all(t.space(1)),
            decoration: BoxDecoration(
              color: state.pressed ? t.chosenWash : t.color('app-paper-3'),
              borderRadius: BorderRadius.circular(t.radius('md')),
            ),
            child: ExcludeSemantics(child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(day, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'))),
              Text(time, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
            ])),
          ),
        ),
      ));
    }

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          AppIcon(Lucide.bell, size: 16, color: ink),
          SizedBox(width: t.space(2)),
          Flexible(child: Text(heading, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink))),
        ]),
        SizedBox(height: t.space(2)),
        // Size the targets with the text so they wrap together on narrow screens.
        SizedBox(width: t.lenOf('18rem'), child: Wrap(spacing: t.space(1), runSpacing: t.space(1), children: [
          for (final c in times)
            SizedBox(width: MediaQuery.textScalerOf(context).scale(t.lenOf('5rem')), child: button(c)),
        ])),
      ]),
    );
  }
}

/// The sheet [showChoices] raises: a title or a header of its own, then the choices; a window of its own under
/// Dial-Up.
class _ChoiceSheet extends StatelessWidget implements UsagePage {
  const _ChoiceSheet({this.title, this.header, required this.choices, required this.stagger, this.frame, this.anchored = false});
  final bool anchored;
  final bool stagger;
  final String? title;
  final Widget? header;
  final List<Choice> choices;

  /// Round the whole sheet, outside its rounded edge, so what it draws past the edge is seen ([showChoices]).
  final Widget Function(Widget sheet)? frame;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => Analytics.instance.named('menu', title);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pad = MediaQuery.paddingOf(context);
    if (isBevelChrome(t)) return _dialup(context, t, pad);
    Widget entry(int i, Widget child) => stagger ? MotionCue(delay: 30 * i, ms: 150, child: child) : child;
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: anchored ? 1 : null,
      child: Padding(
        padding: anchored ? EdgeInsets.zero : EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), pad.bottom + t.space(3)),
        // A sheet's width, where the window is wider than a phone: not a band across the whole of it.
        // And no taller than the screen: a long list of choices scrolls inside the sheet.
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: t.lenOf('30rem'), maxHeight: MediaQuery.sizeOf(context).height - pad.top - pad.bottom - t.space(8)), child: (frame ?? (sheet) => sheet)(ClipRRect(
          borderRadius: BorderRadius.circular(t.radius(anchored ? 'lg' : 'xl')),
          child: ColoredBox(
            color: t.color('app-paper-2'),
            child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title != null)
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(4), t.space(4), t.space(2)),
                    // A message's own words are cut short by whoever asks; what a sheet explains is said whole.
                    child: Text(title!.t, maxLines: 14, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'), height: 1.4)),
                  ),
                ?header,
                ...choiceRows(choices, () => Navigator.of(context).pop(), (i, c) =>
                  entry(i, UsageName(c.label, child: GlacierPressable(
                      onPressed: () {
                        Navigator.of(context).pop();
                        c.onPress();
                      },
                      builder: (context, state) {
                        final ink = c.danger ? t.danger : t.color('app-ink');
                        return ColoredBox(
                          color: state.pressed ? t.color('app-paper-3') : const Color(0x00000000),
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(3)),
                            child: Row(children: [
                              c.mark ?? AppIcon(c.icon, size: 20, color: ink),
                              SizedBox(width: t.space(3)),
                              // A long line wraps rather than running off the sheet.
                              Flexible(
                                child: c.hint == null
                                    ? Text(c.label.t, style: pageText(t, t.fontSize('md'), weight: 'medium', color: ink))
                                    : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                        Text(c.label.t, style: pageText(t, t.fontSize('md'), weight: 'medium', color: ink)),
                                        Text(c.hint!.t, maxLines: 3, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
                                      ]),
                              ),
                            ]),
                          ),
                        );
                      },
                    )))),
                // Room at the foot for a frame's fittings there, clear of the last choice.
                if (!anchored) SizedBox(height: frame == null ? t.space(2) : t.space(5)),
              ],
            )),
          ),
        ))),
      ),
    );
  }

  /// Dial-Up's: the era's pop-up menu, a silver panel in a raised frame, each choice a row the height of a finger
  /// that turns navy with white words while pressed. The words are the window's black, a dangerous one red.
  Widget _dialup(BuildContext context, Tokens t, EdgeInsets pad) {
    final c = DialupColors.of(t);
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: anchored ? 1 : null,
      child: Padding(
        padding: anchored ? EdgeInsets.zero : EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), pad.bottom + t.space(3)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: t.lenOf('30rem'), maxHeight: MediaQuery.sizeOf(context).height - pad.top - pad.bottom - t.space(8)),
          child: (frame ?? (sheet) => sheet)(Bevel(
            padding: const EdgeInsets.all(2),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (title != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 10, 6),
                    child: Text(title!.t, maxLines: 14, overflow: TextOverflow.ellipsis, style: pageText(t, 14, color: c.onChrome, height: 1.35)),
                  ),
                if (title != null) _etch(c),
                ?header,
                ...choiceRows(choices, () => Navigator.of(context).pop(), (_, choice) =>
                  UsageName(choice.label, child: GlacierPressable(
                    onPressed: () {
                      Navigator.of(context).pop();
                      choice.onPress();
                    },
                    builder: (context, state) {
                      final ink = state.pressed ? c.onHighlight : (choice.danger ? t.danger : c.onChrome);
                      return ColoredBox(
                        color: state.pressed ? c.highlight : const Color(0x00000000),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            child: Row(children: [
                              choice.mark ?? AppIcon(choice.icon, size: 18, color: ink, wash: false),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                  Text(choice.label.t, style: pageText(t, 16, color: ink)),
                                  if (choice.hint != null) Text(choice.hint!.t, maxLines: 3, overflow: TextOverflow.ellipsis, style: pageText(t, 13, color: state.pressed ? c.onHighlight : c.inkSoft)),
                                ]),
                              ),
                            ]),
                          ),
                        ),
                      );
                    },
                  ))),
              ]),
            ),
          )),
        ),
      ),
    );
  }

  /// The era's etched line between a menu's parts: grey over white.
  static Widget _etch(DialupColors c) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Column(children: [SizedBox(height: 1, child: ColoredBox(color: c.shadow)), SizedBox(height: 1, child: ColoredBox(color: c.hi))]),
      );
}
