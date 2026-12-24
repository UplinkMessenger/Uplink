// Local website demo. Use the app's own views and Studio's in-memory phone,
// networks, files and hangout rooms. Do not start the real app entry point.
import 'dart:js_interop';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/appearance/accent.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/notes/notes_doc.dart';
import 'package:ghost_messaging/plugins/pack/installed.dart'
    show InstalledPlugins;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/common.dart' show RightClick;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/common/text_scale.dart';
import 'package:ghost_messaging/ui/shell/window_chrome.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'fixtures.dart';

@JS('tourReady')
external void tourReady(JSFunction select);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  RightClick.watch();
  InstalledPlugins.instance = InstalledPlugins(storeAllowed: false);
  final data = StudioData();
  await data.start();
  // The Studio file space has no chat history. Give the roster the same
  // in-memory route as the other fixtures so it never waits for a relay.
  Voice.instance.testRoute = data.room.route;
  Circles.instance.noteSeen(data.circle, {
    for (final i in [0, 1, 2, 4, 5]) 'p$i': names[i],
  });
  final theme = Uri.base.queryParameters['theme'];
  if (theme == 'light' || theme == 'dark') {
    data.state.setTheme(theme!);
  } else {
    data.state.setLook(Look.orbit);
  }
  addInboxSettings();
  NotesDoc.startApp(data.state);
  final styles = AccentSheets([
    await rootBundle.loadString(glacierTokensAsset),
    for (final asset in ['ink.css', 'app.css'])
      await rootBundle.loadString('assets/css/$asset'),
  ]);
  installSettingsStyles(styles.base);
  runApp(Tour(data, styles));
}

class Tour extends StatefulWidget {
  const Tour(this.data, this.styles, {super.key});
  final StudioData data;
  final AccentSheets styles;
  @override
  State<Tour> createState() => _TourState();
}

class _TourState extends State<Tour> {
  final shell = GlobalKey<AppShellState>();
  void select(String view) {
    final s = shell.currentState;
    if (s == null) return;
    final data = widget.data;
    switch (view) {
      case 'dark':
      case 'light':
        data.state.setLook(Look.ghost);
        data.state.setTheme(view);
      case 'orbit':
        data.state.setLook(Look.orbit);
      case 'messages':
        s.goHome();
        s.openThread(1, [Person.from(person(0))]);
      case 'spaces':
        s.openSpace(data.room.channel);
      case 'files':
        s.openSpace(data.files);
        s.closeCircleMembers();
      case 'voice':
        s.closeCircleMembers();
        s.show(SampleCall(data, () => select('spaces')));
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      select(Uri.base.queryParameters['view'] ?? 'messages');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        tourReady(((JSString view) => select(view.toDart)).toJS);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.data.state;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      builder: (context, child) => ListenableBuilder(
        listenable: app,
        builder: (context, _) => AppScope(
          state: app,
          child: GlacierTheme(
            sheet: widget.styles.of(app),
            attrs: ghostAttrs(
              app,
              MediaQuery.sizeOf(context).width < 700 ? 'mobile' : 'desktop',
            ),
            typography: ghostTypography(app.emoji),
            child: AppTextScale(
              child: InkOverrides(
                child: GlacierToastProvider(child: UnderStrip(child: child!)),
              ),
            ),
          ),
        ),
      ),
      home: AppShell(key: shell),
    );
  }
}

// Same call view as Studio. All media controls only change local preview state.
class SampleCall extends StatefulWidget {
  const SampleCall(this.data, this.leave, {super.key});
  final StudioData data;
  final VoidCallback leave;
  @override
  State<SampleCall> createState() => _SampleCallState();
}

class _SampleCallState extends State<SampleCall> {
  final levels = ValueNotifier<Map<String, double>>({'p0': 0.58});
  final since = DateTime.now().subtract(const Duration(minutes: 14));
  bool muted = false, deaf = false, video = false;
  @override
  void dispose() {
    levels.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TelegramCall(
    call: SpaceCall(
      channel: widget.data.room.channel,
      room: widget.data.room,
      levels: levels,
      changes: levels,
      people: [
        SpacePerson(
          id: 'me',
          name: names[3],
          me: true,
          muted: muted,
          video: video,
        ),
        for (final i in [0, 1, 2, 4])
          SpacePerson(id: 'p$i', name: names[i], muted: i == 1),
      ],
      since: since,
      muted: muted,
      deafened: deaf,
      video: video,
      onMute: () => setState(() => muted = !muted),
      onDeafen: () => setState(() => deaf = !deaf),
      onVideo: () => setState(() => video = !video),
      onLeave: widget.leave,
      chatBuilder: ({double bottom = 0}) =>
          HangoutChat(room: widget.data.room, bottom: bottom),
    ),
  );
}
