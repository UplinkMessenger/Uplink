part of 'chat_rail.dart';

/// A long chat's scroll bar on a computer: the whole of it, from the oldest message held at the top to the newest at
/// the foot, as fine lines at the window's edge. A line is longer where more was said. Under the pointer they come out
/// over the chat with the month they are of, and photos from along the way; pressed or drawn along, the chat goes
/// there.
///
/// A place on it is half its date and half its number among the messages, so a busy week has room to be found in and a
/// silent half year does not take most of the bar.
class ChatSpine {
  ChatSpine._(this.marks, this.of);

  /// [marks] newest first, as the map has them.
  factory ChatSpine(List<RailMark> marks) {
    final n = marks.length, of = Float64List(n);
    if (n > 1) {
      final now = marks.first.at, whole = math.max(1, now - marks.last.at);
      var most = 0.0;
      for (var i = 0; i < n; i++) {
        // Never back down: two messages can be held a little out of their order.
        of[i] = most = math.max(most, (.5 * (now - marks[i].at) / whole + .5 * i / (n - 1)).clamp(0.0, 1.0));
      }
    }
    return ChatSpine._(marks, of);
  }

  final List<RailMark> marks;

  /// Where each message is: 0 the newest, 1 the oldest.
  final Float64List of;

  /// Fewer messages than this, or less than this many screens of them, and the ordinary bar does.
  static const fewest = 60, screens = 3.0;

  /// The room the lines have at rest, and what a pointer may move in once they are out.
  static const rest = 12.0, out = 92.0;

  /// How far over the chat they come, and the space between two of them.
  static const wide = 440.0, gap = 7.0;

  /// The message at [place], parts of one counted: 39.5 is half way from the fortieth to the next.
  double at(double place) {
    if (of.length < 2) return 0;
    var lo = 0, hi = of.length - 1;
    while (lo < hi - 1) {
      final mid = (lo + hi) >> 1;
      of[mid] <= place ? lo = mid : hi = mid;
    }
    final step = of[hi] - of[lo];
    return lo + (step <= 0 ? 0 : ((place - of[lo]) / step).clamp(0.0, 1.0));
  }

  /// Where [line] is, a message and parts of one.
  double placeOf(double line) {
    if (of.isEmpty) return 0;
    final low = line.floor().clamp(0, of.length - 1), high = math.min(of.length - 1, low + 1);
    return of[low] + (of[high] - of[low]) * (line - low).clamp(0.0, 1.0);
  }

  /// How much was said along it, in [count] parts from the newest: 0 to 1, the fullest part 1.
  Float64List levels(int count) {
    final bins = core.railDensity(positions: of, quiet: [for (final m in marks) m.quiet], count: count);
    final sum = Float64List.fromList([for (final n in bins) n.toDouble()]);
    final most = sum.fold(1.0, math.max);
    for (var i = 0; i < sum.length; i++) {
      sum[i] = math.sqrt(sum[i] / most);
    }
    return sum;
  }

  /// What a place is called: its month in a chat of many months, its day in one of days, else its time.
  ({String title, String under}) named(double place) {
    final d = DateTime.fromMillisecondsSinceEpoch(marks[at(place).round().clamp(0, marks.length - 1)].at);
    final scale = core.railScale(marks.first.at, marks.last.at);
    if (scale == 'month') return (title: monthName(d), under: '${d.year}');
    if (scale == 'day') return (title: dayHeading(d).split(',').first, under: longDay(d));
    return (title: clock(d), under: longDay(d));
  }
}

class _SpineBar extends StatefulWidget {
  const _SpineBar({super.key, required this.marks, required this.view, required this.moves, required this.onGo, required this.onWheel, this.photos, this.person, this.whole});
  final List<RailMark> marks;

  /// Which messages are on the screen, and what is told when that changes.
  final (double, double) Function() view;
  final Listenable moves;

  /// To [line]: from a press, or as the pointer is drawn along.
  final void Function(double line, {required bool press}) onGo;
  final void Function(PointerScrollEvent e) onWheel;
  final Map<int, Future<Uint8List?> Function()> Function()? photos;

  /// Whose light it is drawn in, in a chat with one person.
  final Person? person;

  /// Reads in what of the chat is not held yet.
  final Future<void> Function()? whole;

  @override
  State<_SpineBar> createState() => _SpineBarState();
}

class _SpineBarState extends State<_SpineBar> with TickerProviderStateMixin {
  late ChatSpine _spine = ChatSpine(widget.marks);
  late final _open = AnimationController(vsync: this, duration: const Duration(milliseconds: Pace.medium), reverseDuration: const Duration(milliseconds: Pace.small));

  /// The bar makes room at its top for what was read in: from how much larger it is drawn, and how far that has gone.
  late final _fit = AnimationController(vsync: this, duration: const Duration(milliseconds: Pace.large), value: 1);
  double _zoom = 1;
  final _y = ValueNotifier<double?>(null);
  bool _held = false, _over = false, _asked = false;
  Timer? _wait;
  double _tall = 0;
  List<({double place, Future<Uint8List?> bytes})> _photos = const [];

  @override
  void didUpdateWidget(_SpineBar old) {
    super.didUpdateWidget(old);
    if (identical(old.marks, widget.marks)) return;
    final had = _spine;
    _spine = ChatSpine(widget.marks);
    if (_open.isDismissed || had.marks.isEmpty) return;
    final oldest = had.marks.last.identity, now = widget.marks.indexWhere((m) => m.identity == oldest);
    if (now > 0 && now < widget.marks.length - 1 && _spine.of[now] > 0) {
      _zoom = 1 / _spine.of[now];
      Pace.still(context) ? _fit.value = 1 : unawaited(_fit.forward(from: 0));
      _pick();
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _open.dispose();
    _fit.dispose();
    _y.dispose();
    super.dispose();
  }

  double get _scale => _zoom + (1 - _zoom) * Pace.arrive.transform(_fit.value);

  /// The newest line stands this far up from the foot, and the oldest this far down from the top, under the map's button.
  static const _foot = 14.0, _head = 54.0;
  double get _room => _tall - _foot - _head;
  double _yOf(double place) => _tall - _foot - place * _scale * _room;
  double _placeAt(double y) => _room <= 0 ? 0 : ((_tall - _foot - y) / _room / _scale).clamp(0.0, 1.0);

  /// What the label names: the place under the pointer, and once that has left, where it last was.
  double _named = 0;

  /// A few photos from along it, far enough from one another to be seen apart.
  void _pick() {
    final all = widget.photos?.call() ?? const {};
    final picked = <({double place, Future<Uint8List?> bytes})>[];
    var last = -1.0;
    for (final e in all.entries) {
      if (e.key < 0 || e.key >= _spine.of.length) continue;
      final place = _spine.of[e.key];
      if (last >= 0 && (place - last) * _room < 76) continue;
      last = place;
      picked.add((place: place, bytes: e.value()));
      if (picked.length == 6) break;
    }
    setState(() => _photos = picked);
  }

  void _show(bool on) {
    _wait?.cancel();
    if (on) {
      if (!_open.isForwardOrCompleted) {
        _pick();
        Pace.still(context) ? _open.value = 1 : unawaited(_open.forward());
      }
      // Stayed a moment, or pressed: the rest of the chat is read in, so that the bar is all of it.
      if (core.railHistoryDelay(_asked, widget.whole != null) case final delay?) {
        _wait = Timer(Duration(milliseconds: delay), _ask);
      }
    } else if (_open.isForwardOrCompleted) {
      Pace.still(context) ? _open.value = 0 : unawaited(_open.reverse());
    }
    setState(() {});
  }

  void _ask() {
    if (_asked || widget.whole == null) return;
    _asked = true;
    unawaited(widget.whole!().whenComplete(() => _asked = false));
  }

  void _go(double y, {required bool press}) {
    _y.value = y;
    final place = _placeAt(y);
    // All the way down is the newest message, and the chat follows what comes from there.
    widget.onGo(place <= .002 ? -.499 : _spine.at(place), press: press);
  }

  void _let() {
    if (!_held) return;
    _held = false;
    if (!_over) {
      _y.value = null;
      _show(false);
    }
  }

  @override
  Widget build(BuildContext context) => LitByPerson(person: widget.person ?? const Person(address: ''), builder: (context, light) {
    final t = context.tokens, ground = t.color('app-paper'), ink = t.color('app-ink');
    final color = widget.person == null || identical(light, PersonLight.plain) ? t.color('app-accent') : light.on(ground);
    final moves = Listenable.merge([widget.moves, _open, _fit, _y]);
    return LayoutBuilder(builder: (context, box) {
      _tall = box.maxHeight;
      return Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _SpinePainter(this, moves, ink: ink, color: color, ground: ground))))),
        if (_open.isForwardOrCompleted || _open.isAnimating)
          Positioned.fill(child: IgnorePointer(child: FadeTransition(
            opacity: _open,
            // Not with [widget.moves], which is told of while the list is laid out: too late to build anything.
            child: AnimatedBuilder(animation: Listenable.merge([_fit, _y]), builder: (context, _) {
              if (_y.value case final y?) _named = _placeAt(y);
              final here = _named, name = _spine.named(here);
              return Stack(clipBehavior: Clip.hardEdge, children: [
                for (final p in _photos)
                  Positioned(right: 74, top: _yOf(p.place) - 16, child: _SpinePhoto(key: ObjectKey(p.bytes), bytes: p.bytes)),
                Positioned(right: 124, left: 0, top: (_yOf(here) - 30).clamp(0.0, math.max(0.0, _tall - 72)), child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(name.title, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: Directionality.of(context), style: bigText(t, 40, 700, ink, height: 1)),
                  const SizedBox(height: 4),
                  Text(name.under, maxLines: 1, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-3'))),
                ])),
              ]);
            }),
          ))),
        // By a key: what comes and goes before it in this list must not take the pointer from it.
        Positioned(
          key: const ValueKey('chat-spine-hold'),
          right: 0, top: 0, bottom: 0, width: _open.isForwardOrCompleted ? ChatSpine.out : ChatSpine.rest,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (e) {
              _over = true;
              _y.value = e.localPosition.dy;
              // Not for a pointer on its way out of the window.
              _wait?.cancel();
              _wait = Timer(const Duration(milliseconds: 90), () => _show(true));
            },
            onHover: (e) {
              if (!_held) _y.value = e.localPosition.dy;
            },
            onExit: (_) {
              _over = false;
              if (_held) return;
              _y.value = null;
              _show(false);
            },
            child: Listener(
              onPointerSignal: (e) {
                if (e is PointerScrollEvent) widget.onWheel(e);
              },
              child: RawGestureDetector(
                key: const ValueKey('chat-spine'),
                behavior: HitTestBehavior.opaque,
                gestures: {
                  _MouseHold: GestureRecognizerFactoryWithHandlers<_MouseHold>(_MouseHold.new, (r) => r
                    ..onDown = (d) {
                      _held = true;
                      _show(true);
                      _ask();
                      _go(d.localPosition.dy, press: true);
                    }
                    ..onUpdate = ((d) => _go(d.localPosition.dy, press: false))
                    ..onEnd = ((_) => _let())
                    ..onCancel = _let),
                },
                child: Semantics(label: 'Timeline of this chat'.t, container: true, child: const SizedBox.expand()),
              ),
            ),
          ),
        ),
      ]);
    });
  });

  /// The place that is named: under the pointer, else where the chat is.
  double get _here => _y.value == null ? _place : _placeAt(_y.value!);

  /// Where the chat is: the middle of what is on the screen, and at either end that end.
  double get _place {
    final (lo, hi) = widget.view();
    final n = widget.marks.length;
    if (lo <= .01) return 0;
    if (hi >= n - .01) return 1;
    return _spine.placeOf((lo + hi) / 2 - .5);
  }
}

class _SpinePhoto extends StatelessWidget {
  const _SpinePhoto({super.key, required this.bytes});
  final Future<Uint8List?> bytes;

  @override
  Widget build(BuildContext context) => FutureBuilder(future: bytes, builder: (context, got) {
    final data = got.data;
    if (data == null || data.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image(image: ResizeImage(MemoryImage(data), width: 96), width: 32, height: 32, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
    );
  });
}

class _SpinePainter extends CustomPainter {
  _SpinePainter(this.bar, Listenable moves, {required this.ink, required this.color, required this.ground}) : super(repaint: moves);
  final _SpineBarState bar;
  final Color ink, color, ground;

  /// What was said along it, for as many lines as it had room for.
  Float64List? _levels;
  ChatSpine? _of;

  @override
  void paint(Canvas canvas, Size size) {
    final spine = bar._spine, count = math.max(0, (bar._room / ChatSpine.gap).floor() + 1);
    if (count < 2 || spine.of.length < 2) return;
    if (_levels?.length != count || _of != spine) {
      _levels = spine.levels(count);
      _of = spine;
    }
    final levels = _levels!, v = Pace.arrive.transform(bar._open.value), chat = bar._yOf(bar._place), here = bar._yOf(bar._here);
    if (v > 0) {
      final far = Rect.fromLTRB(math.max(0, size.width - ChatSpine.wide), 0, size.width, size.height);
      canvas.drawRect(far, Paint()..shader = ui.Gradient.linear(far.centerRight, far.centerLeft, [ground.withValues(alpha: .97 * v), ground.withValues(alpha: .88 * v), ground.withValues(alpha: 0)], const [0, .46, 1]));
    }
    final pen = Paint()..strokeCap = StrokeCap.round..strokeWidth = 1.5;
    for (var i = 0; i < count; i++) {
      final y = bar._yOf(i / (count - 1));
      if (y < -2) continue;
      // Round the pointer they reach out, and round where the chat is they are lit.
      final near = v * math.exp(-math.pow((y - here) / 24, 2)), lit = math.exp(-math.pow((y - chat) / 9, 2));
      final long = (1.5 + 5.5 * levels[i]) * (1 + 3.2 * v) + 15 * near;
      final x = size.width - 3 - 4 * v;
      pen.color = Color.lerp(ink.withValues(alpha: .2 + .16 * v), color, math.max(near * .9, lit))!;
      canvas.drawLine(Offset(x, y), Offset(x - long, y), pen);
    }
  }

  @override
  bool shouldRepaint(_SpinePainter old) => old.ink != ink || old.color != color || old.ground != ground || old.bar != bar;
}
