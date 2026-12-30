part of 'tldr_dashboard.dart';

/// Only scroll as far as needed. Both a newly added widget and the daily
/// brief can be above, below, or already inside the visible part of the grid.
void _revealWidget(BuildContext target) {
  final scroll = Scrollable.of(target);
  final item = target.findRenderObject()! as RenderBox;
  final viewport = scroll.context.findRenderObject()! as RenderBox;
  final top = item.localToGlobal(Offset.zero, ancestor: viewport).dy;
  if (top >= 0 && top + item.size.height <= viewport.size.height) return;
  scroll.position.ensureVisible(item,
      alignment: top <= 0 || item.size.height >= viewport.size.height ? 0 : 1,
      duration: UiMotion.of(target).time(200), curve: Curves.easeOut);
}

extension _WidgetLabels on TldrWidget {
  String get label => switch (this) {
    TldrWidget.brief => 'Daily brief'.t,
    TldrWidget.mentions => 'Mentions'.t,
    TldrWidget.unread => 'Unread'.t,
    TldrWidget.dms => 'Latest DMs'.t,
    TldrWidget.upcoming => 'Up next'.t,
    TldrWidget.circles => 'Circles'.t,
    TldrWidget.chats => 'Group chats'.t,
    TldrWidget.missed => 'Unread threads'.t,
    TldrWidget.recent => 'Recent conversations'.t,
    TldrWidget.needsReply => 'Needs a reply'.t,
    TldrWidget.live => 'Live now'.t,
    TldrWidget.favorites => 'Favorites'.t,
    TldrWidget.trending => 'Trending topics'.t,
    TldrWidget.media => 'Shared media'.t,
    TldrWidget.followUps => 'Follow-ups'.t,
    TldrWidget.activity => 'Activity pulse'.t,
    TldrWidget.drafts => 'Drafts'.t,
    TldrWidget.decisions => 'Decisions & action items'.t,
    TldrWidget.feed => 'Custom feed'.t,
    TldrWidget.handoffs => 'Handoffs'.t,
    TldrWidget.buriedMentions => 'Buried mentions'.t,
    TldrWidget.linkEchoes => 'Link echoes'.t,
    TldrWidget.planChanges => 'Change of plans'.t,
    TldrWidget.seatingChart => 'Seating chart'.t,
    TldrWidget.replyBranches => 'Reply branches'.t,
    TldrWidget.callRewind => 'Call rewind'.t,
    TldrWidget.topicTides => 'Topic tides'.t,
    TldrWidget.contextZoom => 'Context zoom'.t,
    TldrWidget.frontPage => 'Front page'.t,
    TldrWidget.walletBalances => 'Wallet balances'.t,
    TldrWidget.walletActions => 'Wallet shortcuts'.t,
  };

  LucideIcon get icon => switch (this) {
    TldrWidget.brief => Lucide.sparkles,
    TldrWidget.mentions => Lucide.atSign,
    TldrWidget.unread => LucideMore.chartColumn,
    TldrWidget.dms => LucideMore.messageCircle,
    TldrWidget.upcoming => Lucide.calendarDays,
    TldrWidget.circles => Lucide.circleDot,
    TldrWidget.chats => Lucide.users,
    TldrWidget.missed => Lucide.mail,
    TldrWidget.recent => Lucide.clock,
    TldrWidget.needsReply => Lucide.messageSquare,
    TldrWidget.live => Lucide.mic,
    TldrWidget.favorites => Lucide.pin,
    TldrWidget.trending => Lucide.flame,
    TldrWidget.media => Lucide.image,
    TldrWidget.followUps => Lucide.bell,
    TldrWidget.activity => Lucide.activity,
    TldrWidget.drafts => Lucide.penLine,
    TldrWidget.decisions => Lucide.listChecks,
    TldrWidget.feed => Lucide.listFilter,
    TldrWidget.handoffs => Lucide.route,
    TldrWidget.buriedMentions => Lucide.atSign,
    TldrWidget.linkEchoes => Lucide.link,
    TldrWidget.planChanges => Lucide.history,
    TldrWidget.seatingChart => Lucide.users,
    TldrWidget.replyBranches => Lucide.gitBranch,
    TldrWidget.callRewind => Lucide.play,
    TldrWidget.topicTides => Lucide.waves,
    TldrWidget.contextZoom => Lucide.zoomIn,
    TldrWidget.frontPage => Lucide.bookOpenText,
    TldrWidget.walletBalances => LucideMore.wallet,
    TldrWidget.walletActions => Lucide.repeat,
  };
}

class _EditBar extends StatelessWidget {
  const _EditBar({required this.add, required this.undo, required this.reset, required this.cancel, required this.save});
  final VoidCallback? add, undo;
  final VoidCallback reset, cancel, save;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return LayoutBuilder(builder: (context, box) {
      final compact = box.maxWidth < 440;
      return Row(children: [
        if (box.maxWidth > 780) ...[
          Expanded(child: Tr('Drag headers to move and corners to resize', maxLines: 2, overflow: TextOverflow.ellipsis,
              style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')))),
          const SizedBox(width: 12),
        ],
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: (box.maxWidth - (compact ? 198 : 340)).clamp(40, 196)),
          child: _Action(key: const ValueKey('tldr-add'), icon: Lucide.plus, words: 'Add widget'.t,
            iconOnly: box.maxWidth < 310, onPressed: add),
        ),
        IconTap(key: const ValueKey('tldr-undo'), icon: Lucide.undo2, label: 'Undo', box: 38, size: 18, onPressed: undo),
        IconTap(key: const ValueKey('tldr-reset'), icon: Lucide.rotateCcw, label: 'Reset layout', box: 38, size: 18, onPressed: reset),
        if (box.maxWidth <= 780) const Spacer(),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 116),
          child: _Action(key: const ValueKey('tldr-cancel'), icon: Lucide.x, words: 'Cancel'.t, iconOnly: compact, onPressed: cancel)),
        const SizedBox(width: 6),
        ConstrainedBox(constraints: BoxConstraints(maxWidth: compact ? 70 : 130),
          child: _Pill(key: const ValueKey('tldr-save'), words: 'Save'.t, ink: t.color('app-ink'), primary: true, onPressed: save)),
      ]);
    });
  }
}

/// All pointer deltas are relative to the board. Scrolling at an edge must
/// keep the same spot on the dragged widget under the pointer.
class _GridDrag {
  _GridDrag(this.pointer, this.slot, this.resize, this.origin, this.position);
  final int pointer;
  final TldrSlot slot;
  final bool resize;
  final Offset origin;
  Offset position;
  Offset delta = Offset.zero;
  TldrLayout? preview;
  (int, int)? step;
}

// Keep layout, borders and focus nodes in place when only the contents
// change. Individual slots still receive the latest widgets and callbacks.
class _GridContents extends InheritedWidget {
  const _GridContents({required this.panels, required super.child});
  final Map<String, Widget> panels;

  @override
  bool updateShouldNotify(_GridContents oldWidget) => panels != oldWidget.panels;
}

class _TldrGrid extends StatefulWidget {
  const _TldrGrid({required this.layout, required this.children, required this.onChanged, required this.configure, required this.reveal});
  final TldrLayout layout;
  final Map<String, Widget> children;
  final ValueChanged<TldrSlot> configure;
  final ValueChanged<TldrLayout>? onChanged;
  final String? reveal;

  @override
  State<_TldrGrid> createState() => _TldrGridState();
}

class _TldrGridState extends State<_TldrGrid> {
  static const gap = 12.0;
  static const row = 60.0;
  _GridDrag? _drag;
  EdgeDraggingAutoScroller? _auto;
  final _keys = <String, GlobalKey>{};
  double _pitch = 0;
  late bool _stacked, _rtl;
  late int _minWidth;

  @override
  void didUpdateWidget(_TldrGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layout != widget.layout || widget.onChanged == null) _stop();
    _keys.removeWhere((k, _) => !widget.children.containsKey(k));
    if (widget.reveal != null && widget.reveal != oldWidget.reveal) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final target = _keys[widget.reveal]?.currentContext;
        if (target != null) _revealWidget(target);
      });
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _stop() {
    _auto?.stopAutoScroll();
    _auto = null;
    _drag = null;
  }

  Offset _local(Offset global) => (context.findRenderObject()! as RenderBox).globalToLocal(global);

  void _start(PointerDownEvent e, TldrSlot slot, bool resize) {
    if (_drag != null || e.buttons != kPrimaryButton) return;
    _drag = _GridDrag(e.pointer, slot, resize, _local(e.position), e.position);
    _auto = EdgeDraggingAutoScroller(Scrollable.of(context), velocityScalar: 22, onScrollViewScrolled: () {
      if (e.pointer == _drag?.pointer) _trackPointer();
    });
  }

  int _steps(TldrSlot s, double distance) {
    final list = widget.layout.slots;
    final start = core.pageItem([for (final b in list) b.key], s.key) ?? -1;
    final direction = distance.sign.toInt();
    var offset = distance.abs();
    var steps = 0;
    for (var i = start + direction; direction != 0 && i >= 0 && i < list.length; i += direction) {
      final height = list[i].h * row;
      if (offset < height / 2) break;
      steps += direction;
      offset -= height;
    }
    return steps;
  }

  void _update() {
    final drag = _drag;
    if (drag == null || !mounted) return;
    final delta = _local(drag.position) - drag.origin;
    if (drag.preview == null && delta.distance < 4) return;
    final dx = _stacked ? 0 : (delta.dx / _pitch * (_rtl ? -1 : 1)).round();
    final dy = _stacked && !drag.resize ? _steps(drag.slot, delta.dy) : (delta.dy / row).round();
    if (drag.step != (dx, dy)) {
      drag.step = (dx, dy);
      drag.preview = drag.resize
        ? widget.layout.resize(drag.slot, dx, dy, minimumWidth: _minWidth)
        : widget.layout.move(drag.slot, dx, dy, stacked: _stacked);
    } else if (drag.resize) {
      return;
    }
    setState(() => drag.delta = delta);
  }

  void _move(PointerMoveEvent e) {
    final drag = _drag;
    if (drag == null || drag.pointer != e.pointer) return;
    drag.position = e.position;
    _trackPointer();
  }

  // The auto-scroller stores its target in content coordinates. Refresh it
  // after each step so holding still at the edge keeps scrolling.
  void _trackPointer() {
    _update();
    final drag = _drag;
    if (drag == null || drag.preview == null) return;
    final extent = Scrollable.of(context).position.viewportDimension;
    _auto?.startAutoScrollIfNecessary(Rect.fromCenter(center: drag.position, width: 1, height: math.min(64, extent)));
  }

  void _finish(PointerEvent e, {bool cancel = false}) {
    if (e.pointer != _drag?.pointer) return;
    final result = _drag!.preview;
    setState(_stop);
    if (!cancel && result != null) widget.onChanged?.call(result);
  }

  // Only the two handles claim the pointer immediately. A swipe over the
  // middle of a card can still scroll the page, including in edit mode.
  Widget _handle(TldrSlot s, bool resize, Widget child) {
    final cursor = resize
        ? (_stacked ? SystemMouseCursors.resizeUpDown : _rtl ? SystemMouseCursors.resizeUpRightDownLeft : SystemMouseCursors.resizeUpLeftDownRight)
        : _drag?.slot == s ? SystemMouseCursors.grabbing : SystemMouseCursors.grab;
    return MouseRegion(
      cursor: cursor,
      child: Listener(
        key: ValueKey('tldr-${resize ? 'resize' : 'move'}-${s.key}'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _start(e, s, resize),
        onPointerMove: _move,
        onPointerUp: _finish,
        onPointerCancel: (e) => _finish(e, cancel: true),
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
            EagerGestureRecognizer.new, (_) {},
          )},
          child: child,
        ),
      ),
    );
  }

  void _options(TldrSlot slot) {
    final layout = widget.layout;
    final controls = core.tileControls((
      stacked: _stacked, rtl: _rtl, index: layout.slots.indexOf(slot), count: layout.slots.length,
      x: slot.x, y: slot.y, width: slot.w, height: slot.h, minWidth: _minWidth,
      minHeight: slot.id.minimum, maxHeight: TldrLayout.maxHeight,
    ));
    void apply(TldrLayout next) {
      if (mounted && widget.layout == layout) widget.onChanged?.call(next);
    }
    void size(int dx, int dy) => apply(layout.resize(slot, dx, dy, minimumWidth: _minWidth));
    void move(int dx, int dy) => apply(layout.move(slot, dx, dy, stacked: _stacked));
    showChoices(context, title: slot.title, choices: [
      Choice('Widget settings', Lucide.settings, () { if (mounted) widget.configure(slot); }),
      if (controls.up) Choice('Move up', Lucide.arrowUp, () => move(0, -1)),
      if (controls.down) Choice('Move down', Lucide.arrowDown, () => move(0, 1)),
      if (controls.left) Choice('Move left', Lucide.arrowLeft, () => move(_rtl ? 1 : -1, 0)),
      if (controls.right) Choice('Move right', Lucide.arrowRight, () => move(_rtl ? -1 : 1, 0)),
      if (controls.wider) Choice('Wider', Lucide.plus, () => size(1, 0)),
      if (controls.narrower) Choice('Narrower', Lucide.minus, () => size(-1, 0)),
      if (controls.taller) Choice('Taller', Lucide.plus, () => size(0, 1)),
      if (controls.shorter) Choice('Shorter', Lucide.minus, () => size(0, -1)),
    ]);
  }

  Widget _tile(TldrSlot slot, TldrSlot shown, bool held) {
    final id = slot.key;
    final editing = widget.onChanged != null;
    final t = context.tokens;
    final accent = slot.options.ink(t);
    final corner = BorderRadius.circular(lookCorner(t, '1.1rem'));
    final deck = slot.id == TldrWidget.brief && !editing;
    return RepaintBoundary(
      key: _keys.putIfAbsent(id, GlobalKey.new),
      child: Container(
        key: ValueKey('tldr-widget-$id'),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: deck ? null : slot.options.tone == WidgetTone.auto ? t.color('app-paper-2')
              : Color.alphaBlend(accent.withValues(alpha: .075), t.color('app-paper-2')), borderRadius: corner,
          boxShadow: held ? const [BoxShadow(color: Color(0x30000000), blurRadius: 18, offset: Offset(0, 5))] : null,
        ),
        foregroundDecoration: deck ? null : BoxDecoration(
          border: Border.all(color: editing ? accent.withValues(alpha: held ? 1 : .55) : slot.options.tone == WidgetTone.auto ? t.color('app-rule') : accent.withValues(alpha: .4), width: held ? 2 : 1),
          borderRadius: corner,
        ),
        child: Stack(fit: StackFit.expand, children: [
          ExcludeFocus(excluding: editing, child: ExcludeSemantics(excluding: editing, child:
            IgnorePointer(ignoring: editing, child: Builder(
              builder: (context) => context.dependOnInheritedWidgetOfExactType<_GridContents>()!.panels[id]!,
            )))),
          if (editing) ...[
            ColoredBox(color: t.color('app-paper-2').withValues(alpha: .32)),
            PositionedDirectional(start: 0, end: 0, top: 0, height: 44,
              child: DecoratedBox(
                decoration: BoxDecoration(color: t.color('app-paper-2'), border: Border(bottom: BorderSide(color: t.color('app-rule')))),
                child: Row(children: [
                  Expanded(child: _handle(slot, false, Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: Row(children: [
                      AppIcon(Lucide.gripVertical, color: accent, size: 20, wash: false),
                      const SizedBox(width: 4),
                      Expanded(child: Text(slot.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')))),
                    ]),
                  ))),
                  IconTap(key: ValueKey('tldr-options-$id'), box: 38, size: 16,
                    icon: Lucide.slidersHorizontal, label: "${'Widget settings'.t} · ${'Move or resize {widget}'.tf({'widget': slot.title})}", onPressed: () => _options(slot)),
                  IconTap(key: ValueKey('tldr-remove-$id'), box: 38, size: 17,
                    icon: Lucide.x, label: 'Remove {widget}'.tf({'widget': slot.title}),
                    onPressed: () => widget.onChanged?.call(widget.layout.removeSlot(id))),
                ]),
              ),
            ),
            PositionedDirectional(end: 0, bottom: 0, child: _handle(slot, true,
              SizedBox(height: 44, child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (_drag?.slot.key == id) Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(6)),
                  child: Text(_stacked ? '${shown.h}' : '${shown.w} × ${shown.h}', style: pageText(t, 12, color: accent, weight: 'semibold'))),
                SizedBox.square(dimension: 44, child: Center(child: Container(
                  width: 23, height: 23, alignment: Alignment.center,
                  decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(7)),
                  child: AppIcon(LucideMore.expand, size: 16, color: t.color('app-paper-2'), wash: false),
                ))),
              ])),
            )),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _GridContents(
    panels: widget.children,
    child: DrawnFor(
      // While editing every drag frame can change the preview.
      of: [widget.layout, context.tokens, if (widget.onChanged != null) Object()],
      builder: _grid,
    ),
  );

  Widget _grid(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final width = box.maxWidth;
    final pitch = (width + gap) / TldrLayout.columns;
    if (_drag != null && pitch != _pitch) _stop();
    _pitch = pitch;
    _stacked = width < 644 || widget.layout.slots.any((s) => s.w * _pitch - gap < 190);
    _minWidth = _stacked || _pitch * 3 - gap >= 190 ? 3 : 4;
    _rtl = Directionality.of(context) == TextDirection.rtl;
    final drag = _drag;
    final display = drag?.preview ?? widget.layout;
    final moving = drag != null && drag.preview != null && !drag.resize;
    final t = context.tokens;
    final children = <Widget>[];
    var cursor = 0;
    Widget? front;
    final byKey = {for (final b in widget.layout.slots) b.key: b};
    for (final s in display.slots) {
      final slot = byKey[s.key]!;
      final held = drag?.slot.key == s.key && drag?.preview != null;
      final w = _stacked ? width : s.w * _pitch - gap;
      final h = s.h * row - gap;
      final start = _stacked ? 0.0 : s.x * _pitch;
      final top = (_stacked ? cursor : s.y) * row;
      cursor += s.h;
      var x = start, y = top;
      if (held && moving) {
        children.add(PositionedDirectional(start: start, top: top, width: w, height: h,
            child: DecoratedBox(decoration: BoxDecoration(
              color: _accent(t, TldrKind.circle).withValues(alpha: .14),
              borderRadius: BorderRadius.circular(lookCorner(t, '1.1rem')),
            ))));
        final originalRow = _stacked ? widget.layout.slots.takeWhile((b) => b.key != s.key).fold(0, (n, b) => n + b.h) : slot.y;
        x = _stacked ? 0 : (slot.x * _pitch + drag.delta.dx * (_rtl ? -1 : 1)).clamp(0.0, math.max(0.0, width - w));
        y = math.max(0.0, originalRow * row + drag.delta.dy);
      }
      final tile = AnimatedPositionedDirectional(
        key: ValueKey(s.key), start: x, top: y, width: w, height: h,
        duration: drag == null || held ? Duration.zero : UiMotion.of(context).time(105),
        curve: Curves.easeOut, child: _tile(slot, s, held),
      );
      if (held) {
        front = tile;
      } else {
        children.add(tile);
      }
    }
    final height = (_stacked ? cursor : display.rows) * row - gap;
    return SizedBox(height: height, child: Stack(clipBehavior: Clip.none, children: [...children, ?front]));
  });
}
