import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:flutter/services.dart' show HardwareKeyboard, KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey, TextCapitalization, TextInputAction, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'markdown_field.dart';
import 'paste_images.dart';
import 'emoji_picker.dart' show showEmojiPicker, insertEmoji;
import '../look/interaction_motion.dart';
import 'composer_effects.dart';

import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../appearance/backgrounds.dart' show lookCorner, lookRim;
import '../dialup/dialup.dart';
import '../../art/app_icon.dart';
import '../common/common.dart' show Choice, editingMenu, RightClick, MenuTarget, showChoices, IconTap;
import '../shell/nav_bar.dart' show NavPill;
import '../shell/shell.dart' show pillScrolledScale;
import '../../chat/effects.dart' show BubbleEffect;
import '../settings/feedback_tab.dart' show FeedbackTab;
import '../calls/loud.dart' show LoudSend;
import '../inbox/github_suggestion.dart';
import '../../sms.dart' show Sms;
import '../../app/native_client.dart';
import 'text_select_gestures.dart';

/// The box a message is written in, everywhere one is: a conversation of texts (lib/ui/chat/thread.dart) and a chat on
/// Telegram or Bluesky (lib/ui/inbox/inbox_ui.dart), so the two read and work the same.
///
/// [plus] sits at its start and the buttons at its end, on the words' line: [ends] while it is empty, [below] once
/// there are words ([typing]), the one set fading into the other where they stand. The box doesn't grow as typing
/// starts, only as the words wrap or a new line is begun (GMFB-108, tintin: "message box scales weirdly when you
/// start typing"; it had grown by a row the buttons went down into).
///
/// The buttons are held to the box's bottom corners, so as the words take more lines they stay on the last one.
/// [field] keeps its place in the tree throughout, so the keyboard stays up.
class ComposerBox extends StatefulWidget {
  const ComposerBox({super.key, required this.field, required this.typing, this.plus, this.ends = const [], this.below = const [], this.ground, this.flush = false, this.asksFeedback = false, this.draft});
  final (TextEditingController, FocusNode)? draft;
  final Widget field;

  /// The box of a conversation's or a space's own page: feedback is asked for on a tab over it once a
  /// few messages have been sent ([FeedbackTab]). Not a box set in a card or a drawer (a profile's).
  final bool asksFeedback;

  /// The box's colour where it stands on something already the composer's grey (a profile card's drawer); the
  /// look's composer colour where null.
  final Color? ground;

  /// Without the small room it keeps at its sides, for a box set in a column whose edges it should meet (a profile
  /// card's, lined up with the choices under it).
  final bool flush;
  final bool typing;
  final Widget? plus;
  final List<Widget> ends;
  final List<Widget> below;

  static const move = Duration(milliseconds: 220);

  @override
  State<ComposerBox> createState() => _ComposerBoxState();
}

class _ComposerBoxState extends State<ComposerBox> {
  // Only animate the final action when exchanging button sets, never on entry.
  bool _hasSwitched = false;

  @override
  void didUpdateWidget(ComposerBox old) {
    super.didUpdateWidget(old);
    if (widget.typing != old.typing) _hasSwitched = true;
  }

  @override
  Widget build(BuildContext context) {
    final buttons = widget.typing ? widget.below : widget.ends;
    final plus = widget.plus;
    final box = plus is _ComposerAdd
        ? LayoutBuilder(builder: (context, size) {
            // Budget for the controls and a short draft. A narrow pane can be much smaller than the window.
            final t = context.tokens;
            final bevel = isBevelChrome(t);
            final buttonWidth = bevel ? 52.0 : plus.box;
            final minimum = buttonWidth * (1 + buttons.where((b) => b is! SizedBox).length) + t.lenOf('6rem') + (bevel ? 28 : 0);
            if (size.maxWidth >= minimum || !plus.stickers) return _box(context, plus, buttons);
            return _box(context, plus.compact(), [
              for (final b in buttons)
                if (b.key != const ValueKey('composer-stickers')) b,
            ]);
          })
        : _box(context, plus, buttons);
    final child = widget.asksFeedback ? FeedbackTab(child: box) : box;
    final draft = widget.draft;
    if (draft == null) return child;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GitHubSuggestion(controller: draft.$1, focus: draft.$2),
      child,
    ]);
  }

  Widget _box(BuildContext context, Widget? plus, List<Widget> buttons) {
    final t = context.tokens;
    if (isBevelChrome(t)) return _dialup(context, t, plus, buttons);
    final motion = UiMotion.of(context);
    final move = motion == UiMotion.off ? Duration.zero : ComposerBox.move;
    // Keep the same elements (including keyboard focus) for a steady row.
    final typing = widget.typing && !identical(widget.ends, widget.below);
    final gap = t.space(1);
    final words = t.space(3);
    // Each button stands in the middle of a line as high as the words' ([composerLine]), and that line at the box's foot.
    final line = composerLine(context).height;
    Widget onLine(List<Widget> buttons) => ConstrainedBox(
          constraints: BoxConstraints(minHeight: line),
          child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
        );
    final shape = t.raw('app-compose-shape');
    final styled = t.graphite || shape != null;
    final edge = styled ? t.colorOf('var(--app-control-rule, var(--app-graphite-edge))') : null;
    return _whole(Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.flush ? 0 : t.space(1)),
      child: Container(
        constraints: BoxConstraints(minHeight: line + t.lenOf('0.5rem')),
        padding: EdgeInsets.all(t.lenOf('0.25rem')),
        // Its corners under the look's radius scale, and a rule round it where the look draws them (Sharp's paper-2
        // field on white was 1.2:1 and all but vanished beside its ruled search field).
        decoration: BoxDecoration(
          color: widget.ground ?? t.color(styled ? 'app-graphite-compose' : 'app-paper-2'),
          border: edge == null ? lookRim(t) : switch (shape) {
            'line' => Border(bottom: BorderSide(color: edge, width: 2)),
            'top' => Border(top: BorderSide(color: edge)),
            _ => Border.all(color: edge),
          },
          borderRadius: BorderRadius.circular(styled ? t.lenOf('var(--app-compose-radius, 10px)') : lookCorner(t, '1.375rem', most: 1)),
          boxShadow: shape == 'lift' ? t.shadowOf('var(--app-compose-shadow)') : null,
        ),
        // Lay out both button groups before the field. The hint, draft and caret
        // have their final inset on the first frame, even with custom controls.
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (plus != null) _inOrder(1, onLine([plus])),
          SizedBox(width: plus == null ? words : gap),
          Expanded(key: const ValueKey('composer-field'), child: _inOrder(0, widget.field)),
          _inOrder(2, AnimatedSwitcher(
            duration: move,
            // The buttons going fade out in the first half and the ones coming in fade in over the second, so the
            // two sets are never drawn over each other.
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                alignment: Directionality.of(context) == TextDirection.ltr ? Alignment.centerRight : Alignment.centerLeft,
                scale: Tween(begin: motion == UiMotion.playful ? .82 : .94, end: 1.0).animate(animation),
                child: child,
              ),
            ),
            switchInCurve: const Interval(0.5, 1, curve: Curves.easeOut),
            switchOutCurve: const Interval(0.5, 1, curve: Curves.easeIn),
            layoutBuilder: (current, previous) => Stack(alignment: AlignmentDirectional.bottomEnd, children: [...previous, ?current]),
            child: KeyedSubtree(
              key: ValueKey(typing),
              child: onLine([
                if (buttons.isEmpty) SizedBox(width: words) else ...[
                  ...buttons.take(buttons.length - 1),
                  MotionCue(
                    cue: Cue.swap,
                    value: buttons.last.key,
                    onInsert: _hasSwitched,
                    delay: 100,
                    ms: 120,
                    child: buttons.last,
                  ),
                ],
              ]),
            ),
          )),
        ]),
      ),
    ));
  }

  // In a browser (lib/web) the page's tree for screen readers keeps its nodes in the order they are read, which Flutter
  // works out from where each one is, and the words go from beside the buttons to above them at the first letter
  // typed: the field's node then came before the + where it had come after, Flutter's engine moved the field's element
  // in the page to match, and moving it took the keyboard from it, a letter or two in. So there the composer is a part
  // of the tree of its own whose three parts are read in one order wherever they stand: the words, the +, the buttons.
  // Elsewhere nothing is added.
  static Widget _whole(Widget box) => NativeClient.current == NativeClient.browser ? Semantics(container: true, child: box) : box;
  static Widget _inOrder(double order, Widget part) => NativeClient.current == NativeClient.browser ? Semantics(container: true, sortKey: OrdinalSortKey(order), child: part) : part;
}

extension on _ComposerBoxState {
  /// Dial-Up's composer, on the silver panel along the page's foot (GhostPage): one raised + at the left in place of
  /// a toolbar row (the design's critique: "Drop the toolbar row by default and put one '+' RetroButton left of the
  /// field"), a white box sunk into the panel that is never under 44 high and grows with the words, and the buttons
  /// at its right, raised, Send among them with its word on it (IconTap draws it so). Nothing moves: what is at the
  /// right is what [ComposerBox.ends] or, once there are words, [ComposerBox.below] holds, at once. The field keeps
  /// its place by its key, so the keyboard stays up as the buttons change.
  Widget _dialup(BuildContext context, Tokens t, Widget? plus, List<Widget> end) {
    final gap = SizedBox(width: t.space(1));
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space(1)),
      child: RetroIcons(
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (plus != null) ...[plus, gap],
          Expanded(
            key: const ValueKey('composer-field'),
            child: Padding(
              // On the buttons' line: they are 48 to the finger, their faces 40 inside that, the box 44.
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                // Where the look writes its chat on a ground of its own (Runestone's parchment, `.parchment` in
                // assets/css/app.css), what is typed is written on it too, as the game's own line is.
                child: GlacierScope(
                  classes: const {'parchment'},
                  child: Sunken(
                    small: true,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Align(alignment: AlignmentDirectional.centerStart, child: widget.field),
                  ),
                ),
              ),
            ),
          ),
          for (final b in end) ...[if (b is! SizedBox) gap, b],
        ]),
      ),
    );
  }
}

/// The tokens what is typed in a [ComposerBox]'s field is written in, for a page that makes the field's words itself
/// from its own ([t]): the page's, but under the bevelled chrome the field's own ground's, which a look may set apart
/// from its pages' (`.parchment`, as the box wraps its field in: Runestone types in dark ink on parchment). Made
/// once for each page's tokens.
Tokens composerTokens(Tokens t) => !isBevelChrome(t) || t.classes.contains('parchment') ? t : (_fieldTokens[t] ??= t.child(classes: const {'parchment'}));
final _fieldTokens = Expando<Tokens>('a composer field\'s tokens');

/// What the words' line of a [ComposerBox] is set in (type, strut, leading), shared by every field put in one, so the
/// words sit centred on the buttons' middle.
TextStyle composerTextStyle(Tokens page, {double? fontSize}) {
  final t = composerTokens(page);
  return pageText(t, fontSize ?? t.chatTextSize, color: t.color('app-ink'), height: 1.3);
}
StrutStyle composerStrutStyle(TextStyle style) => StrutStyle.fromTextStyle(style, forceStrutHeight: true, leadingDistribution: TextLeadingDistribution.even);

/// The side of a button of its own a chat puts in its composer (Stop, Save edit, Wallet), and the least height of the
/// box's one line: [composerButtons]' own on a computer, a little more to the finger on a phone.
double composerButtonSize(Tokens t) => t.lenOf(t.graphite && !t.touchLayout ? '2rem' : '2.25rem');

/// One line of a [ComposerBox], the words' and the buttons' alike: how high it is, and the room ([pad]) the words keep
/// above and below them, which puts the last line of any number on the buttons' middle. A line is as high as the
/// buttons, or as the words where they are set larger.
({double height, double pad}) composerLine(BuildContext context) {
  final t = context.tokens;
  final words = MediaQuery.textScalerOf(context).scale(t.chatTextSize) * 1.3;
  final height = math.max(composerButtonSize(t), words + 2 * t.lenOf('0.3rem'));
  return (height: height, pad: (height - words) / 2);
}
const composerLeading = TextHeightBehavior(leadingDistribution: TextLeadingDistribution.even);

/// A composer's words field as a screen reader finds it in a browser (lib/web), where an element of the page stands for
/// it: named by [hint], said to be enabled, and focused by what that element passes on when it is pressed or given the
/// keyboard, as a finger's press focuses it. A bare EditableText says none of the three, and Flutter's engine makes the
/// element of a field not said to be enabled a disabled one: with the page's tree for screen readers on, the field could
/// be read and never written in, and had no name. Elsewhere the tree is left as it has been.
Widget composerSemantics({required String hint, required VoidCallback onPress, required Widget child}) =>
    NativeClient.current == NativeClient.browser
        ? MergeSemantics(child: Semantics(enabled: true, label: hint, onTap: onPress, onFocus: onPress, child: child))
        : child;

/// The words drawn in an empty composer ([hint]): left out of a browser's tree, where [composerSemantics] names the field
/// by them; as they were elsewhere.
Widget composerHint(Widget hint) => NativeClient.current == NativeClient.browser ? ExcludeSemantics(child: hint) : hint;

/// The words' line of a [ComposerBox] where nothing more is wanted of it (a Telegram chat, a space's chat): the words,
/// [hint] while there are none, and Enter as Settings › Messages › Enter sends says. A conversation of texts has its
/// own, with more in it (lib/ui/chat/thread.dart).
class ComposerField extends StatefulWidget {
  const ComposerField({super.key, required this.controller, required this.focusNode, required this.hint, required this.onSubmitted, this.enterSends = false, this.fontSize, this.onEmoji, this.onAttach});
  final VoidCallback? onEmoji, onAttach;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final VoidCallback onSubmitted;
  final bool enterSends;
  final double? fontSize;

  @override
  State<ComposerField> createState() => _ComposerFieldState();
}

/// The keyboard is asked for on a press, and again on coming back to the app with the cursor in the field: Android hides
/// it on leaving while the field keeps its focus, and asking for focus it has does nothing.
class _ComposerFieldState extends State<ComposerField> with WidgetsBindingObserver {
  final _field = GlobalKey<EditableTextState>();
  final _undo = UndoHistoryController();
  // Where a finger went down on the field; lifted close by, it is a press that asks for the keyboard.
  Offset? _down;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _undo.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.focusNode.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _field.currentState?.requestKeyboard());
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final style = composerTextStyle(t, fontSize: widget.fontSize);
    final strut = composerStrutStyle(style);
    final line = composerLine(context);
    final controller = widget.controller, focusNode = widget.focusNode, hint = widget.hint, enterSends = widget.enterSends;
    // A finger down and up close by (a tap gesture here loses to the field's own).
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) => _down = e.position,
      onPointerUp: (e) {
        final down = _down;
        _down = null;
        if (down == null || (e.position - down).distance >= 18) return;
        focusNode.requestFocus();
        _field.currentState?.requestKeyboard();
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: line.height),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: line.pad),
            child: Stack(children: [
              if (controller.text.isEmpty) composerHint(IgnorePointer(child: Text(hint, style: style.copyWith(color: t.color('app-ink-3')), strutStyle: strut, textHeightBehavior: composerLeading))),
              composerSemantics(
                hint: hint,
                onPress: () {
                  focusNode.requestFocus();
                  _field.currentState?.requestKeyboard();
                },
                child: ComposerNewLine(controller: controller, child: TextSelectGestures(editableKey: _field, child: EditableText(
                inputFormatters: ComposerEffects.formatters(context, _field),
                key: _field,
                undoController: _undo,
                selectionControls: GlacierTextSelectionControls(color: t.color('app-accent')),
                contextMenuBuilder: (_, state) => composerMenu(state, _undo,
                    emoji: widget.onEmoji ?? () => showEmojiPicker(context, onPick: (e) => insertEmoji(controller, e)),
                    attach: widget.onAttach),
                // The words chosen by mouse as in any field (GMFB-99): the gestures round it take the pointer.
                rendererIgnoresPointer: true,
                controller: controller,
                focusNode: focusNode,
                style: style,
                strutStyle: strut,
                textHeightBehavior: composerLeading,
                cursorColor: t.color('app-ink'),
                backgroundCursorColor: t.color('app-ink-3'),
                // The look's highlight behind words chosen (GMFB-89: there was none).
                selectionColor: composerTokens(t).textSelection,
                minLines: 1,
                maxLines: 6,
                keyboardType: enterSends ? TextInputType.text : TextInputType.multiline,
                textInputAction: enterSends ? TextInputAction.send : TextInputAction.newline,
                onSubmitted: (_) => widget.onSubmitted(),
                onEditingComplete: enterSends ? () {} : null,
                textCapitalization: TextCapitalization.sentences,
              ))),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Use EditableText's own selection and undo stack. ContextMenuController
/// owns the overlay, so showing the menu never steals the draft's focus.
Widget composerMenu(EditableTextState editor, UndoHistoryController undo, {VoidCallback? emoji, VoidCallback? attach}) {
  final text = editor.widget.controller;
  final selection = text.selection;
  final range = selection.isValid && !selection.isCollapsed;
  const source = SelectionChangedCause.toolbar;
  final point = RightClick.take() ?? editor.contextMenuAnchors.primaryAnchor;
  final items = [
    if (undo.value.canUndo) Choice('Undo', Lucide.rotateCcw, undo.undo),
    if (undo.value.canRedo) Choice('Redo', Lucide.rotateCw, undo.redo),
    if (range) ...[
      Choice('Cut', Lucide.scissors, () => editor.cutSelection(source)),
      Choice('Copy', Lucide.copy, () => editor.copySelection(source)),
    ],
    Choice('Paste', Lucide.file, () => unawaited(ComposerEffects.pasting(() => PasteImages.paste(editor)))),
    if (text.text.isNotEmpty && (!range || selection.end - selection.start < text.text.length))
      Choice('Select all', Lucide.listChecks, () => editor.selectAll(source)),
    if (!range && emoji != null) Choice('Insert emoji', LucideMore.smile, emoji),
    if (!range && attach != null) Choice('Add an attachment', Lucide.plus, attach),
  ];
  final formats = <Choice>[
    if (range && text is MarkdownController && (text.dims?.call() ?? true)) ...[
      for (final (label, marker) in const [('Bold', '**'), ('Italic', '*'), ('Code', '`'), ('Strikethrough', '~~'), ('Spoiler', '||')])
        Choice(label, Lucide.type, () => text.wrapSelection(marker)),
      Choice('Quote', LucideMore.reply, text.quoteSelection),
    ],
  ];
  return editingMenu(point, items, editor.hideToolbar, formats);
}

Widget draftBar(BuildContext context, {required Widget child, required VoidCallback cancel, VoidCallback? jump, bool editing = false}) =>
    MenuTarget(open: () => showChoices(context, choices: [
      if (jump != null) Choice('Jump to original', Lucide.arrowUp, jump),
      Choice(editing ? 'Cancel edit' : 'Cancel reply', Lucide.x, cancel),
    ]), child: child);

/// Whether Up in a message box with [text] in it puts the writer's last message there to change (GMFB-137): only
/// with the box empty and no key held with it, so Up still moves through what is being written.
bool upEditsLast(String text) {
  if (text.isNotEmpty) return false;
  final keys = HardwareKeyboard.instance;
  return !keys.isShiftPressed && !keys.isMetaPressed && !keys.isControlPressed && !keys.isAltPressed;
}

/// Shift+Enter starts a new line in a composer on a keyboard, where Enter sends (GMFB-90, Matt, Mac 0.13.4: "Right now
/// shift enter sends a message but it should newline the text"): the field's Send action fires on any Enter the
/// platform passes on, so the key is taken first and the line put in here. Not while a word is still being composed (an
/// input method's Enter chooses it). Ignored where it is not Shift+Enter.
KeyEventResult composerNewLineKey(KeyEvent e, TextEditingController controller) {
  if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
  if (e.logicalKey != LogicalKeyboardKey.enter && e.logicalKey != LogicalKeyboardKey.numpadEnter) return KeyEventResult.ignored;
  final keys = HardwareKeyboard.instance;
  if (!keys.isShiftPressed || keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) return KeyEventResult.ignored;
  final v = controller.value;
  if (v.composing.isValid) return KeyEventResult.ignored;
  final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
  controller.value = TextEditingValue(
    text: v.text.replaceRange(sel.start, sel.end, '\n'),
    selection: TextSelection.collapsed(offset: sel.start + 1),
  );
  return KeyEventResult.handled;
}

/// [composerNewLineKey] round a composer's field: Shift+Enter in it is a new line, whatever Enter does.
class ComposerNewLine extends StatelessWidget {
  const ComposerNewLine({super.key, required this.controller, required this.child});
  final TextEditingController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, e) => composerNewLineKey(e, controller),
        child: ComposerEffects.composer(context, child),
      );
}

/// The room round every conversation's composer, the same for texts, Telegram, Signal and a space's chat, so the box
/// does not move when you go from one to another. [bottom] is what the page leaves under it (the screen's foot, where
/// the page does not).
///
/// Under the box, the room the dock keeps under itself (NavPill.inset; at its resting size on a computer, where it
/// rests smaller), so the composer stands as high above the screen's foot as the dock over the list does. On a phone
/// in the ghost look that took it from 25 to 34 points, the
/// dock's own. It was a small step, the same as its sides, and still is under Dial-Up, whose taskbar stands on the
/// screen's foot with no room under it at all. A whole number of points, so the box lands on the same pixel in every
/// conversation whatever sums the pages above it make.
EdgeInsets composerFootPadding(Tokens t, {double bottom = 0}) => t.graphite && !t.touchLayout ? EdgeInsets.fromLTRB(12, 8, 12, 12 + bottom) : EdgeInsets.fromLTRB(
      t.space(2),
      t.space(2),
      t.space(2),
      (isBevelChrome(t) ? t.space(2) : (NavPill.inset(t) * (Sms.computer ? pillScrolledScale : 1)).roundToDouble()) + bottom,
    );

/// [composerFootPadding] round the box a conversation is written in ([child]): over the keyboard while it is up, else
/// over the screen's own foot and [bottom], what the page keeps clear on top of that.
///
/// A phone tells how high its keyboard stands at every frame of its coming and going, and this alone reads it. [child]
/// is made by whoever draws the conversation, not in here, so such a frame moves the box and builds neither it nor the
/// messages over it.
class KeyboardFoot extends StatelessWidget {
  const KeyboardFoot({super.key, this.bottom = 0, required this.child});
  final double bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: composerFootPadding(context.tokens, bottom: keyboard > 0 ? keyboard : bottom + MediaQuery.paddingOf(context).bottom),
      child: child,
    );
  }
}

/// Keep the plus turned while its sheet or system picker owns the interaction.
class _AttachmentButton extends StatefulWidget {
  const _AttachmentButton(this.open, this.box, this.ink);
  final FutureOr<void> Function()? open;
  final double box;
  final Color ink;

  @override
  State<_AttachmentButton> createState() => _AttachmentButtonState();
}

class _AttachmentButtonState extends State<_AttachmentButton> {
  bool _open = false;
  int _opens = 0;

  Future<void> _show() async {
    if (_open) return;
    setState(() {
      _open = true;
      _opens++;
    });
    try {
      await widget.open!();
    } finally {
      if (mounted) setState(() => _open = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final motion = UiMotion.of(context);
    return AnimatedRotation(
      turns: _open && !isBevelChrome(context.tokens) ? .125 : 0,
      duration: motion.time(),
      curve: motion.curve,
      child: IconTap(
        key: const ValueKey('composer-plus'),
        icon: Lucide.plus,
        label: 'Add an attachment',
        size: 19,
        box: widget.box,
        color: widget.ink,
        onPressed: widget.open == null ? null : _show,
      ).controlMotion(context, ControlEffect.attachment, value: _opens, active: widget.open != null),
    );
  }
}

/// The attachment picker and, where space is tight, the sticker picker share Add.
class _ComposerAdd extends StatelessWidget {
  const _ComposerAdd(this.attach, this.box, this.ink, this.menu, this.stickers, this.onSticker, {this.folded = false});
  final FutureOr<void> Function()? attach;
  final double box;
  final Color ink;
  final bool menu, stickers, folded;
  final VoidCallback? onSticker;

  _ComposerAdd compact() => _ComposerAdd(attach, box, ink, menu, stickers, onSticker, folded: true);

  @override
  Widget build(BuildContext context) {
    final open = folded && onSticker != null
        ? () => showChoices(context, choices: [
            if (attach != null) Choice('Add an attachment', Lucide.plus, () => attach!()),
            Choice('Stickers', Lucide.sticker, onSticker!),
          ])
        : attach;
    return MenuTarget(open: (menu || folded) && open != null ? () => open() : null, child: _AttachmentButton(open, box, ink));
  }
}

/// Keep Add and Send at opposite ends. Typing changes readiness without replacing
/// the tools or moving the caret. A custom [send] can save an edit or stop a task.
/// [onSendMenu] opens Send later on a long press or secondary click, [loud] says the words louder on the press.
({Widget plus, List<Widget> ends, List<Widget> below}) composerButtons(
  Tokens t, {
  required bool hasSomething,
  required FutureOr<void> Function()? onAttach,
  required VoidCallback? onSticker,
  required VoidCallback? onRecord,
  required VoidCallback? onSend,
  VoidCallback? onEmoji,
  bool emoji = false,
  Widget? send,
  VoidCallback? onSendMenu,
  (String Function(), void Function(BubbleEffect?))? loud,
  bool attachmentMenu = false,
  VoidCallback? onVault,
  List<Widget> extra = const [],
  bool stickers = true,
  bool voice = true,
}) {
  final box = t.lenOf(t.graphite ? '2rem' : '2.25rem');
  final ink = t.color('app-ink-2');
  Widget tap(LucideIcon icon, String label, VoidCallback? on, {String? key}) => IconTap(key: key == null ? null : ValueKey(key), icon: icon, label: label, size: 19, box: box, color: ink, onPressed: on);
  final ready = hasSomething ? onSend : null;
  final sendTap = send ?? IconTap(key: const ValueKey('composer-send'), icon: t.graphite ? Lucide.send : Lucide.arrowUp, label: 'Send', filled: true, size: 19, box: box, onPressed: ready);
  // Held, it says the words louder where they can be ([loud]: the words, and how they are sent), and Send later is
  // slid onto from there; else holding it is Send later. A mouse's other button is Send later in both.
  final hold = send != null || ready == null
      ? null
      : loud != null
      ? LoudSend(words: loud.$1, onSend: loud.$2, later: onSendMenu, child: sendTap)
      : onSendMenu != null
      ? GestureDetector(key: const ValueKey('composer-send-hold'), onLongPress: onSendMenu, child: sendTap)
      : null;
  final sendButton = hold == null ? sendTap : onSendMenu == null ? hold : MenuTarget(open: onSendMenu, child: hold);
  final actions = <Widget>[
    if (onVault != null) tap(_vaultSafe, 'Share secret', onVault, key: 'composer-vault'),
    ...extra,
    if (emoji) tap(LucideMore.smile, 'Emoji', onEmoji, key: 'composer-emoji'),
    if (stickers) tap(Lucide.sticker, 'Stickers', onSticker, key: 'composer-stickers'),
    if (!Sms.browser && voice) tap(Lucide.mic, 'Record a voice message', onRecord, key: 'composer-mic'),
    SizedBox(width: t.space(1)),
    sendButton,
  ];
  return (
    plus: _ComposerAdd(onAttach, box, ink, attachmentMenu, stickers, onSticker),
    ends: actions,
    below: actions,
  );
}

const _vaultSafe = LucideIcon('vault-safe', [
  'M5 3H19Q21 3 21 5V18Q21 20 19 20H5Q3 20 3 18V5Q3 3 5 3Z',
  'M6 20V22M18 20V22M17 9V14',
  'M13 11.5A3.5 3.5 0 1 1 6 11.5A3.5 3.5 0 1 1 13 11.5Z',
  'M9.5 8V10M6.5 13.25L8.2 12.25M12.5 13.25L10.8 12.25',
], []);
