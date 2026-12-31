import 'dart:async' show Timer;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../gm/connection.dart';
import '../../kit/settings_type.dart';
import '../../ui/settings/settings.dart';
import '../../ui/shell/shell.dart';
import '../../ui/tldr/tldr_dashboard.dart' show TldrSwitch;
import '../../ui/shell/update_banner.dart';
import '../desk.dart';
import '../gm_web.dart';
import '../link/link.dart' show PhoneLink;
import 'desk_settings.dart';
import 'wizard.dart';

/// The Mac's frame, with a phone paired or on its own: the app's one frame (lib/ui/shell/shell.dart), as the phone has it, with what is the
/// Mac's own handed to it.
///
/// The list, the pane beside it, the navigation pill at the list's foot and every page are the phone's own screens;
/// what they ask is answered through the link to the phone (lib/desktop/remote.dart). This used to be a list of the
/// Mac's own, which read the conversations a second way and had fallen behind the phone's (no swiping, no choosing
/// several, no deleting). The Mac's own are three: how the phone is connected, kept with the list; what the pane
/// says with nothing open; and its sections of Settings (desk_settings.dart), which is otherwise the phone's too.
class DeskShell extends StatefulWidget {
  const DeskShell({super.key});

  @override
  State<DeskShell> createState() => _DeskShellState();
}

class _DeskShellState extends State<DeskShell> {
  /// The computer's own sections of Settings, made once the link is in reach.
  DeskSettings? _settings;

  // The two sources handed to Settings, and taken out of it again when this goes.
  List<SettingsSection> _first() => _settings!.first();
  List<SettingsSection> _after() => _settings!.after();

  /// Whether the line under the list's search says that the phone can't be reached: at once where it can't as the window
  /// opens, or where it no longer has this pairing, and no longer as soon as it is back. One lost is looked for again
  /// after 200 ms and mostly found, so for that the line waits a second ([_coming]): the list would jump down and up.
  bool _away = false;
  Timer? _coming;

  /// With no phone linked there is nothing to be connected to (lib/desktop/main.dart).
  late final PhoneLink _link;
  bool get _awayNow => _link.via == null && _link.phone != null;

  void _linkSaid() {
    if (!_awayNow || _link.refused) {
      _coming?.cancel();
      _coming = null;
      // Drawn with what the link just said (build).
      _away = _awayNow;
    } else if (!_away) {
      _coming ??= Timer(const Duration(seconds: 1), () {
        _coming = null;
        setState(() => _away = true);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_settings != null) return;
    // Heard before the frame hears it (build), which is then drawn with what is found here.
    _link = DeskScope.of(context).link..addListener(_linkSaid);
    _away = _awayNow;
    // The Mac's own sections stand in Settings while a phone is paired: the phone before the app's own, what is
    // the Mac app's after them.
    final scope = DeskScope.of(context);
    final settings = _settings = DeskSettings(link: scope.link, calls: scope.calls, updates: scope.updates, envPeers: scope.envPeers);
    GoogleMessagesConnection.desktop = GmWeb.instance;
    SettingsSources.add(_first, first: true, watch: settings.watch);
    SettingsSources.add(_after, of: settings.aside);
  }

  @override
  void dispose() {
    SettingsSources.remove(_first);
    SettingsSources.remove(_after);
    GoogleMessagesConnection.desktop = null;
    _coming?.cancel();
    _link.removeListener(_linkSaid);
    _settings?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // How the phone is connected is said in Settings › Your phone, not under the list's search: the line is there
    // only while the phone can't be reached, which needs saying where you are.
    final scope = DeskScope.of(context);
    return ListenableBuilder(
      listenable: scope.link,
      builder: (context, _) => AppShell(
        status: _away && _awayNow ? LinkStatus(link: scope.link, waiting: scope.calls.waiting) : null,
        nothing: (context) => const _Nothing(),
        // Each page that opens in the pane asks for a look for a newer version, as on the phone.
        paneObservers: _observers,
      ),
    );
  }

  final _observers = [UpdateWatch()];
}

/// The pane before a conversation is chosen.
class _Nothing extends StatelessWidget {
  const _Nothing();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final scope = DeskScope.of(context);
    return ColoredBox(
      color: t.color('glacier-bg'),
      child: Center(
        child: ListenableBuilder(
          listenable: scope.link,
          builder: (context, _) => Column(mainAxisSize: MainAxisSize.min, children: [
            PaneLogo(width: t.lenOf('15.5rem'), color: t.color('app-ink')),
            SizedBox(height: t.space(2)),
            Text('Choose a conversation', style: pageText(t, t.fontSize('lg'), weight: 'semibold', color: t.color('app-ink-2'))),
            SizedBox(height: t.space(1)),
            Text(
              scope.link.phone == null ? '' : 'Paired with ${scope.link.phone!.name}. What you send goes through it, sealed between the two.',
              textAlign: TextAlign.center,
              style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')),
            ),
            // Turned on, the TL;DR dashboard is the pane in place of all this (lib/ui/tldr/tldr_dashboard.dart).
            SizedBox(height: t.space(5)),
            const TldrSwitch(),
          ]),
        ),
      ),
    );
  }
}
