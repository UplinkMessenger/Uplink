import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../net/net.dart';
import '../common/spinner.dart';

enum CodeStyle { split, connected, private }

/// One editable value for autofill, paste, keyboard navigation and screen
/// readers. Each cell also selects the corresponding digit for correction.
class VerificationCode extends StatefulWidget {
  const VerificationCode({
    super.key,
    required this.controller,
    required this.onSubmit,
    required this.onChanged,
    required this.busy,
    required this.invalid,
    this.digits,
    this.style = CodeStyle.split,
    this.label,
    this.autofocus = true,
  }) : assert(digits == null || (digits > 0 && digits <= maxDigits));

  final TextEditingController controller;
  final VoidCallback onSubmit;
  final VoidCallback onChanged;
  final bool busy, invalid, autofocus;
  final CodeStyle style;
  final String? label;

  /// Only an exact length can trigger automatic verification. For an
  /// unknown length the keyboard's Done action and a submit button remain.
  final int? digits;
  static const minDigits = 4, maxDigits = 10;

  /// Uplink's Verify service sends six digits. A custom relay can use
  /// any length from four to ten and doesn't advertise it to the client.
  static int? get smsDigits => core.relayOfficial(Net.instance.hubUrl) == null ? null : 6;

  @override
  State<VerificationCode> createState() => _VerificationCodeState();
}

class _VerificationCodeState extends State<VerificationCode> with WidgetsBindingObserver {
  final _focus = FocusNode();
  final _editable = GlobalKey<EditableTextState>();
  bool _reveal = false;
  bool get _private => widget.style == CodeStyle.private;
  bool get _masked => _private && !_reveal;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_hideOnBlur);
    // The lock may replace a keypad that already held the app's focus.
    if (_private && widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.busy) _focus.requestFocus();
      });
    }
  }

  void _hideOnBlur() {
    if (!_focus.hasFocus && _reveal) setState(() => _reveal = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _reveal) setState(() => _reveal = false);
  }

  @override
  void didUpdateWidget(VerificationCode old) {
    super.didUpdateWidget(old);
    if (widget.busy || widget.invalid) _reveal = false;
    if (widget.invalid && !widget.busy && (!old.invalid || old.busy)) {
      // A failed code stays visible. Typing or pasting replaces it immediately.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || widget.busy || !widget.invalid) return;
        final c = widget.controller;
        c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
        _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.dispose();
    super.dispose();
  }

  void _select(int slot, {bool menu = false}) {
    if (widget.busy) return;
    final length = widget.controller.text.length;
    final all = menu || widget.invalid;
    final selection = TextSelection(
      baseOffset: all ? 0 : math.min(slot, length),
      extentOffset: all ? length : math.min(slot + 1, length),
    );
    final field = _editable.currentState!;
    if (menu && length > 0) {
      field.userUpdateTextEditingValue(
        widget.controller.value.copyWith(selection: selection), SelectionChangedCause.longPress,
      );
    } else {
      widget.controller.selection = selection;
    }
    field.requestKeyboard();
    if (menu) field.showToolbar();
  }

  TextEditingValue _limit(TextEditingValue old, TextEditingValue next) {
    final count = widget.digits ?? VerificationCode.maxDigits;
    if (next.text.length <= count) return next;
    // Pasting a complete code over a partial one replaces it. Never
    // truncate an oversized paste and send a guessed prefix to the server.
    final s = old.selection;
    if (s.isValid && widget.digits != null && next.text.length - old.text.length + s.end - s.start == count &&
        next.text.startsWith(old.text.substring(0, s.start)) && next.text.endsWith(old.text.substring(s.end))) {
      return TextEditingValue(text: next.text.substring(s.start, s.start + count), selection: TextSelection.collapsed(offset: count));
    }
    return old;
  }

  void _changed(String text) {
    if (widget.busy) return;
    widget.onChanged();
    // Programmatic updates (including the SMS reader) have their own
    // submission path. Only user edits, paste and keyboard autofill come here.
    if (text.length == widget.digits) widget.onSubmit();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = t.color('glacier-focus-ring');
    const clear = Color(0x00000000);
    final input = Semantics(
      label: widget.label ?? 'Code from the text'.t,
      child: DefaultTextEditingShortcuts(
        child: EditableText(
          key: _editable,
          controller: widget.controller,
          focusNode: _focus,
          autofocus: widget.autofocus,
          readOnly: widget.busy,
          obscureText: _masked,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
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
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, TextInputFormatter.withFunction(_limit)],
          onChanged: _changed,
          onEditingComplete: () {},
          onSubmitted: (_) {
            if (widget.digits == null && !widget.busy) widget.onSubmit();
          },
        ),
      ),
    );

    final cells = Directionality(
      textDirection: TextDirection.ltr,
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.controller, _focus]),
        child: input,
        builder: (context, child) {
          final code = widget.controller.text;
          final count = widget.digits ?? math.max(6, code.length);
          final connected = widget.style == CodeStyle.connected;
          final split = widget.style == CodeStyle.split && count == 6;
          final selection = widget.controller.selection;
          final cursor = selection.extentOffset.clamp(0, count - 1);
          final border = t.color('glacier-border-strong');
          final danger = t.color('glacier-danger-solid');
          final radius = BorderRadius.circular(t.radius('lg'));
          Widget cell(int i) {
            final selected = !selection.isCollapsed && i >= selection.start && i < selection.end;
            final active = !widget.busy && _focus.hasFocus && (selection.isCollapsed ? i == cursor : selected);
            final filled = i < code.length;
            final color = widget.invalid ? danger : active ? accent : border;
            final fill = active || (_private && filled) ? t.color('glacier-accent-soft') : t.color('glacier-surface');
            final face = Container(
              key: ValueKey('otp-digit-$i'),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: fill,
                shape: _private ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: connected || _private ? null : radius,
                border: connected
                    ? Border(
                        left: i == 0 ? BorderSide.none : BorderSide(color: border),
                        bottom: active ? BorderSide(color: color, width: 3) : BorderSide.none,
                      )
                    : Border.all(color: color, width: active ? 2 : 1),
                boxShadow: active && !connected ? [BoxShadow(color: color.withValues(alpha: .12), spreadRadius: 3)] : null,
              ),
              child: filled
                  ? _masked
                      ? Container(width: 11, height: 11, decoration: BoxDecoration(color: t.color('app-ink'), shape: BoxShape.circle))
                      : FittedBox(fit: BoxFit.scaleDown, child: Text(code[i], style: pageText(t, t.fontSize('2xl'), color: t.color('app-ink'), weight: 'semibold', mono: true)))
                  : active ? Container(width: 2, height: 24, color: color) : null,
            );
            return Expanded(child: face);
          }

          return LayoutBuilder(builder: (context, box) {
            final gap = connected ? 0.0 : (box.maxWidth / count * .16).clamp(4.0, 12.0);
            final extra = split ? gap * 2 : 0.0;
            final stride = (box.maxWidth + gap - extra) / count;
            final row = Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < count; i++) ...[
                if (split && i == 3)
                  SizedBox(width: gap * 3, child: Center(child: Container(width: gap, height: 2, color: t.color('app-ink-2'))))
                else if (i != 0)
                  SizedBox(width: gap),
                cell(i),
              ],
            ]);
            return MouseRegion(
              cursor: SystemMouseCursors.text,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapUp: (event) {
                  final x = event.localPosition.dx;
                  final middle = box.maxWidth / 2;
                  final offset = x < middle ? math.min(x, middle - extra / 2) : math.max(x - extra, middle - extra / 2);
                  _select(((offset + gap / 2) / stride).floor().clamp(0, count - 1));
                },
                onLongPress: () => _select(0, menu: true),
                onSecondaryTap: () => _select(0, menu: true),
                child: SizedBox(
                  height: (box.maxWidth / 6).clamp(48.0, 64.0),
                  child: Stack(fit: StackFit.expand, children: [
                    Center(child: child),
                    ExcludeSemantics(
                      child: connected
                          ? Container(
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: widget.invalid ? danger : border)),
                              child: row,
                            )
                          : row,
                    ),
                    if (widget.busy && code.isNotEmpty)
                      Semantics(
                        label: 'Checking…'.t,
                        liveRegion: true,
                        excludeSemantics: true,
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: t.color('glacier-bg').withValues(alpha: .78), borderRadius: radius),
                          child: const Center(child: GhostSpinner()),
                        ),
                      ),
                  ]),
                ),
              ),
            );
          });
        },
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: _private
          ? Column(mainAxisSize: MainAxisSize.min, children: [
              cells,
              SizedBox(height: t.space(2)),
              GlacierPressable(
                onPressed: widget.busy ? null : () => setState(() => _reveal = !_reveal),
                semanticLabel: _reveal ? 'Hide code'.t : 'Show code'.t,
                builder: (context, state) => Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: EdgeInsets.symmetric(horizontal: t.space(3)),
                  decoration: BoxDecoration(
                    color: state.pressed || state.hovered ? t.color('app-paper-3') : null,
                    border: state.focused ? Border.all(color: accent) : null,
                    borderRadius: BorderRadius.circular(t.radius('lg')),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    AppIcon(_reveal ? Lucide.eyeOff : Lucide.eye, size: 16, color: t.color('app-ink-2')),
                    SizedBox(width: t.space(2)),
                    Text(_reveal ? 'Hide code'.t : 'Show code'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
                  ]),
                ),
              ),
            ])
          : cells,
    );
  }
}
