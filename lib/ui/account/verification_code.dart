import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/settings_type.dart';
import '../../l10n/words.dart';

/// One editable value for autofill, paste, keyboard navigation and screen
/// readers. The cells are a visual representation of its text and selection.
class VerificationCode extends StatefulWidget {
  const VerificationCode({super.key, required this.controller, required this.onSubmit, required this.onChanged, required this.busy, required this.invalid});

  final TextEditingController controller;
  final VoidCallback onSubmit;
  final VoidCallback onChanged;
  final bool busy, invalid;

  // The relay accepts 4–10 digits from its configured SMS provider. Show the
  // usual six slots up front, expanding for longer codes without truncating.
  static const minDigits = 4, maxDigits = 10;

  @override
  State<VerificationCode> createState() => _VerificationCodeState();
}

class _VerificationCodeState extends State<VerificationCode> {
  final _focus = FocusNode();
  final _editable = GlobalKey<EditableTextState>();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _select(int slot, {bool menu = false}) {
    if (widget.busy) return;
    final length = widget.controller.text.length;
    // Tap a filled cell to replace it, or any empty one to keep typing.
    final selection = TextSelection(
      baseOffset: menu ? 0 : math.min(slot, length),
      extentOffset: menu ? length : math.min(slot + 1, length),
    );
    final field = _editable.currentState!;
    if (menu && length > 0) {
      // A filled selection needs EditableText to refresh the selection
      // overlay before it can present the clipboard menu.
      field.userUpdateTextEditingValue(
        widget.controller.value.copyWith(selection: selection), SelectionChangedCause.longPress,
      );
    } else {
      widget.controller.selection = selection;
    }
    field.requestKeyboard();
    if (menu) field.showToolbar();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = t.color('glacier-focus-ring');
    final clear = const Color(0x00000000);
    final input = Semantics(
      label: 'Code from the text'.t,
      child: DefaultTextEditingShortcuts(
        child: EditableText(
          key: _editable,
          controller: widget.controller,
          focusNode: _focus,
          autofocus: true,
          readOnly: widget.busy,
          autocorrect: false,
          enableSuggestions: false,
          rendererIgnoresPointer: true,
          showCursor: false,
          cursorColor: clear,
          backgroundCursorColor: clear,
          style: pageText(t, t.fontSize('xl'), color: clear),
          selectionControls: GlacierTextSelectionControls(color: accent),
          contextMenuBuilder: (context, editable) => GlacierTextSelectionToolbar(tokens: t, editable: editable),
          autofillHints: const [AutofillHints.oneTimeCode],
          keyboardType: TextInputType.number,
          keyboardAppearance: t.isDark ? Brightness.dark : Brightness.light,
          textInputAction: TextInputAction.done,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(VerificationCode.maxDigits)],
          onChanged: (_) => widget.onChanged(),
          onSubmitted: (_) => widget.onSubmit(),
        ),
      ),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.controller, _focus]),
        child: input,
        builder: (context, child) {
          final code = widget.controller.text;
          final count = math.max(6, code.length);
          final selection = widget.controller.selection;
          final cursor = selection.extentOffset.clamp(0, count - 1);
          Widget cell(int i) {
            final selected = !selection.isCollapsed && i >= selection.start && i < selection.end;
            final active = !widget.busy && _focus.hasFocus && (selection.isCollapsed ? i == cursor : selected);
            final color = widget.invalid ? t.color('glacier-danger-solid') : active ? accent : t.color('glacier-border-strong');
            return Expanded(
              child: Container(
                key: ValueKey('otp-digit-$i'),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.color(active && selected ? 'glacier-accent-soft' : 'glacier-surface'),
                  borderRadius: BorderRadius.circular(t.radius('lg')),
                  border: Border.all(color: color, width: active ? 2 : 1),
                  boxShadow: active ? [BoxShadow(color: color.withValues(alpha: .12), spreadRadius: 3)] : null,
                ),
                child: i < code.length
                    ? FittedBox(fit: BoxFit.scaleDown, child: Text(code[i], style: pageText(t, t.fontSize('2xl'), color: t.color('app-ink'), weight: 'semibold', mono: true)))
                    : active ? Container(width: 2, height: 24, color: color) : null,
              ),
            );
          }

          return LayoutBuilder(builder: (context, box) {
            final gap = (box.maxWidth / count * .16).clamp(4.0, 12.0);
            return MouseRegion(
              cursor: SystemMouseCursors.text,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapUp: (event) => _select((event.localPosition.dx * count / box.maxWidth).floor().clamp(0, count - 1)),
                onLongPress: () => _select(0, menu: true),
                onSecondaryTap: () => _select(0, menu: true),
                child: SizedBox(
                  height: (box.maxWidth / 6).clamp(48.0, 64.0),
                  child: Stack(fit: StackFit.expand, children: [
                    Center(child: child),
                    ExcludeSemantics(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (var i = 0; i < count; i++) ...[
                          if (i != 0) SizedBox(width: gap),
                          cell(i),
                        ],
                      ]),
                    ),
                  ]),
                ),
              ),
            );
          });
        },
      ),
    );
  }
}
