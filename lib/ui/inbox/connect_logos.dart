/// What the rail's Connect ring shows (lib/ui/shell/nav_rail.dart): the logos of the apps it can bring in, one after the
/// other, each turning into the next (lib/ui/look/logo_pieces.dart).
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app/app_seen.dart';
import '../account/desk_setup_steps.dart' show setupApps;
import '../look/logo_pieces.dart';
import '../motion/motion.dart';
import '../people/me.dart' show NetworkMark;
import 'connect_apps.dart' show connectApps;

/// The logos of [connectApps], in its order, in the apps' own colours and a little larger than an icon of [size], which
/// they need to be read. There is always one more after this one, so it is the only thing on the rail that moves by
/// itself; it stands still while the app is not the one being used, or a page is over the whole of the rail. Where
/// there is to be no motion the next logo is simply there.
class ConnectLogos extends StatefulWidget {
  const ConnectLogos(this.size, {super.key});
  final double size;

  /// From one change to the next, and how long a change takes.
  static const every = Duration(milliseconds: 2500);
  static const change = 600;

  /// The ids of the apps shown, in turn: those the Connect window lists that have a logo in lines, or every known one
  /// before the networks have said what this computer can have.
  static List<String> get apps {
    final here = [for (final app in connectApps()) if (LogoLines.has(app.id)) app.id];
    return here.isNotEmpty ? here : [for (final app in setupApps) if (LogoLines.has(app.id)) app.id];
  }

  @override
  State<ConnectLogos> createState() => ConnectLogosState();
}

@visibleForTesting
class ConnectLogosState extends State<ConnectLogos> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, value: 1);
  late String _from = ConnectLogos.apps.first, _to = _from;
  Timer? _next;

  /// The app whose logo is shown, or on its way.
  String get app => _to;

  @override
  void initState() {
    super.initState();
    AppSeen.front.addListener(_wait);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _wait();
  }

  /// Waits for the next change, where there is anyone to see it.
  void _wait() {
    _next?.cancel();
    _next = AppSeen.front.value && TickerMode.valuesOf(context).enabled ? Timer(ConnectLogos.every, _change) : null;
  }

  void _change() {
    final apps = ConnectLogos.apps;
    final time = Pace.time(context, ConnectLogos.change);
    setState(() {
      _from = _to;
      _to = apps[(apps.indexOf(_to) + 1) % apps.length];
    });
    if (time == Duration.zero || _from == _to) {
      _clock.value = 1;
    } else {
      _clock
        ..duration = time
        ..forward(from: 0);
    }
    _wait();
  }

  @override
  void dispose() {
    AppSeen.front.removeListener(_wait);
    _next?.cancel();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens, ground = t.color('app-paper');
    return ApartPaint(
      clock: _clock,
      size: Size.square(widget.size * 20 / 17),
      painter: LogoChangePainter(LogoChange.of(_from, _to), _clock, NetworkMark.colorOn(t, _from, ground), NetworkMark.colorOn(t, _to, ground)),
    );
  }
}
