// Run with tool/design-studio/start.command. This entry point never boots the
// desktop account, phone, updater, real network adapters or messaging service.
import 'dart:async';
import 'dart:math' as math;
import 'package:ghost_messaging/ui/calls/recording_ui.dart';
import 'package:ghost_messaging/ui/calls/call_layouts.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:ghost_messaging/ui/common/common.dart' show RightClick;

import 'package:flutter/material.dart' hide Badge;
import 'package:flutter/services.dart';
import 'package:ghost_messaging/appearance/accent.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/notes/notes_doc.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/plugins/pack/installed.dart' show InstalledPlugins;
import 'package:ghost_messaging/ui/chat/chat_settings.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/settings/feedback_screen.dart';
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/people/new_group.dart';
import 'package:ghost_messaging/ui/chat/notes_screen.dart';
import 'package:ghost_messaging/ui/people/profile.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart';
import 'package:ghost_messaging/ui/space_designs/telegram.dart';
import 'package:ghost_messaging/ui/common/text_scale.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart' show TldrDashboard;
import 'package:ghost_messaging/ui/calls/voice_screen.dart';
import 'package:ghost_messaging/ui/shell/window_chrome.dart';
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart';
import 'package:glacier/glacier.dart';

import '../themes_test.dart' show ThemeScreen, themeScreens;
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/arrange_spaces.dart';
import 'package:ghost_messaging/files/ui/my_files.dart';
import 'package:ghost_messaging/web/settings.dart' show browserSettings;
import 'fixtures.dart';
import 'color_picker.dart';
import 'color_studies.dart';
import 'network_selector.dart';
import 'motion_bench.dart';

Future<AccentSheets> loadStyles() async {
  final sheets = AccentSheets([
    await rootBundle.loadString(glacierTokensAsset),
    for (final asset in ['ink.css', 'app.css']) await rootBundle.loadString('assets/css/$asset', cache: false),
  ]);
  installSettingsStyles(sheets.base);
  return sheets;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  RightClick.watch();
  // Keep the standalone review on built-in plugins and in-memory fixtures.
  if (const bool.fromEnvironment('STUDIO_MOTION')) InstalledPlugins.instance = InstalledPlugins(storeAllowed: false);
  final data = StudioData();
  await data.start();
  addInboxSettings();
  SettingsSources.add(browserSettings);
  NotesDoc.startApp(data.state);
  runApp(Studio(data, await loadStyles()));
}

typedef Scene = ({String group, String name, Widget Function() build, ThemeScreen? sample});
const primary = 'Messages';

List<Scene> catalog(StudioData data) {
  final all = <Scene>[];
  void add(String group, String name, Widget Function() build, {ThemeScreen? sample}) =>
      all.add((group: group, name: name, build: build, sample: sample));
  void shell(String name, void Function(AppShellState shell) show) => add('Uplink', name, () => _Frame(show));
  shell(primary, (s) => s.openThread(1, [Person.from(person(0))]));
  add('Playground', selectorScene, () => const SelectorPlayground());
  shell('TL;DR', (s) => s.show(const TldrDashboard()));
  shell('Circle roster', (s) => s.openSpace(data.room.channel));
  shell('Orbit Labs', (s) => s.openWorkspace(data.discord, data.discord.workspaces.first));
  shell('Pins beside chat', (s) {
    final n = data.slack;
    s.openWorkspace(n, n.workspaces.first);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!s.mounted) return;
      final handle = GlobalKey();
      const id = 'T1-C2';
      s.show(
        InboxChatScreen(key: handle, network: n, chatId: id),
        showing: 'inbox:slack:$id',
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (handle.currentContext case final ctx?) {
          openWorkspaceAside(ctx, WorkspacePinsPage(network: n, chatId: id), 'pins:$id');
        }
      });
    });
  });
  shell('Archive', (s) => s.go('archive'));
  shell('New message', (s) => s.compose());
  shell('New group', (s) => s.show(const NewGroupScreen()));
  shell('New space', (s) => s.show(const NewChannelScreen()));
  shell('New circle', (s) => s.show(const NewCircleScreen()));
  shell('People', (s) => s.contacts());
  shell('Profile', (s) => s.show(const ProfileScreen()));
  shell('Voice channels', (s) => s.go('voice'));
  shell('Files & folders', (s) => s.show(FilesSpaceScreen(channel: data.files)));
  shell(
    'Notes',
    (s) => s.show(
      const NotesScreen(
        thread: 20,
        people: [Person(address: 'notes', name: 'Notes')],
      ),
    ),
  );
  shell('Wallet', (s) => s.openWallet());
  shell('Chat settings', (s) => s.show(ChatSettingsScreen(thread: 1, people: [Person.from(person(0))])));
  shell('Feedback', (s) => s.show(const FeedbackScreen()));
  shell('Settings', (s) => s.settings());
  add('Uplink', 'Recording Studio', () => _Call(data, studio: true));
  add('Uplink', 'Voice call', () => _Call(data));
  shell('My files', (s) => s.show(MyFilesScreen(drive: () async => data.files)));
  shell('Plugins', (s) => s.plugins());
  shell('Slack', (s) => s.openWorkspace(data.slack, data.slack.workspaces.first));
  void page(String group, String name, Widget Function() build) => add(group, name, () => _Frame((s) => s.show(build())));
  final seed = data.circle.seed;
  for (final section in CircleSettingsSection.values) {
    page('Circle settings', section.label, () => CircleSettingsPage(seed: seed, section: section));
  }
  page('Circles', 'Space settings', () => SpaceSettingsPage(seed: seed, spaceSeed: data.room.channel.seed));
  page('Circles', 'Arrange spaces', () => ArrangeCircleSpacesScreen(seed: seed));
  page('Circles', 'New circle space', () => NewCircleSpaceScreen(circle: data.circle));
  for (final n in [data.discord, data.slack]) {
    final ws = n.workspaces.first;
    page(n.name, 'Channels', () => WorkspaceChannelsPage(network: n, workspace: ws.id));
    page(n.name, 'Members', () => WorkspaceMembersPage(network: n, workspace: ws.id));
    page(n.name, 'Search', () => WorkspaceSearchPage(network: n, workspace: ws.id));
    page(n.name, 'Emoji', () => WorkspaceEmojiPage(network: n, workspace: ws.id));
  }
  final model = SettingsModel(data.state);
  try {
    for (final s in settingsSectionsOn(SettingsWhere.computer)) {
      if (!settingsHere(s, model) || s.id == 'privacy') continue;
      add(s.listed ? 'Settings' : 'Settings pages', s.label, () => _Frame((shell) => shell.settings(s.id)));
    }
  } finally {
    model.dispose();
  }
  for (final screen in themeScreens) {
    // Some tests drive a tester pointer or prepare a plugin asynchronously.
    // Only ordinary widget factories belong in a live window.
    if ((kIsWeb && (screen.name.startsWith('files') || screen.name.startsWith('plugin-submit') || screen.name.startsWith('market-review'))) ||
        screen.ready != null ||
        screen.name.contains('circles-tab') ||
        screen.name == 'contacts-friends') {
      continue;
    }
    final title = screen.name.replaceAll('-', ' ');
    add('Screens', title[0].toUpperCase() + title.substring(1), screen.build, sample: screen);
  }
  return all;
}

class Studio extends StatefulWidget {
  const Studio(this.data, this.sheet, {super.key});
  final StudioData data;
  final AccentSheets sheet;
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> {
  late AccentSheets styles = widget.sheet;
  late List<Scene> scenes = catalog(widget.data);
  bool reviewing = Uri.base.queryParameters.containsKey('motion') ||
      (const bool.fromEnvironment('STUDIO_MOTION') && !Uri.base.queryParameters.containsKey('scene'));
  late Scene active = firstScene();
  Scene firstScene() {
    final params = Uri.base.queryParameters;
    if (reviewing) return scenes.firstWhere((s) => s.name == initialStudy.scene);
    if (params['playground'] == 'networks') return selector;
    final requested = params['scene'] ?? const String.fromEnvironment('STUDIO_SCENE');
    return scenes.where((s) => s.name == requested).firstOrNull ?? scenes.first;
  }
  Scene get selector => scenes.firstWhere((s) => s.name == selectorScene);
  late AppState app = widget.data.state;
  final colors = StudySelection();
  void selectColor(ColorStudy? study) => setState(() => colors.select(study, app));
  void stepColor(int step) {
    final all = [null, ...studies];
    selectColor(all[(all.indexOf(colors.current) + step) % all.length]);
  }
  bool phone = false, switching = false;
  int revision = 0;
  String status = 'Live';
  @override
  void initState() {
    super.initState();
    final requested = Uri.base.queryParameters['colors'] ?? const String.fromEnvironment('STUDIO_COLORS');
    final index = int.tryParse(requested) ?? 0;
    if (index > 0 && index <= studies.length) colors.select(studies[index - 1], app);
    MacChrome.sayStrip(height: 44, dark: true);
    MacChrome.sayTitle('Uplink Studio');
    debugPrint('Studio ready · ${scenes.length} scenes');
  }

  @override
  void reassemble() {
    super.reassemble();
    scenes = catalog(widget.data);
    debugPrint('Studio updated · ${scenes.length} scenes · ${active.name}');
    unawaited(refresh());
  }

  Future<void> refresh() async {
    try {
      final next = await loadStyles();
      if (mounted) {
        setState(() {
          styles = next;
          status = 'Live';
        });
      }
    } catch (e) {
      if (mounted) setState(() => status = 'CSS error');
      debugPrint('Could not reload styles: $e');
    }
  }

  Future<void> showScene(Scene next) async {
    if (switching) return;
    setState(() => switching = true);
    await WidgetsBinding.instance.endOfFrame;
    try {
      await active.sample?.after?.call();
      await widget.data.seedCircle();
      final sample = next.sample;
      app = sample == null
          ? widget.data.state
          : (AppState()
              ..setTheme('dark')
              ..set(NavStyle.pref, NavStyle.rail.name));
      sample?.before?.call();
      sample?.choices?.call(app);
      colors.select(colors.current, app);
      active = next;
      revision++;
    } finally {
      if (mounted) setState(() => switching = false);
    }
  }

  Future<void> pick(BuildContext context) async {
    final selected = await showDialog<Scene>(context: context, builder: (_) => _Picker(scenes, active));
    if (selected != null && mounted) await showScene(selected);
  }

  Widget preview() {
    if (switching) return const ColoredBox(color: Color(0xff101010));
    return WidgetsApp(
      key: ValueKey(revision),
      debugShowCheckedModeBanner: false,
      color: const Color(0xff151515),
      pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder build) =>
          PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => build(context)),
      home: Builder(builder: (_) => active.build()),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    // Menus and profile cards use the root navigator. They need the same
    // theme, app state and coordinates as the scene that opened them.
    builder: (context, child) => ListenableBuilder(
      listenable: app,
      builder: (context, _) => AppScope(
        state: app,
        child: GlacierTheme(
          sheet: colors.current == null ? styles.of(app) : colors.sheet(styles.base),
          attrs: colors.current?.attributes(phone ? 'mobile' : 'desktop') ?? ghostAttrs(app, phone ? 'mobile' : 'desktop'),
          typography: ghostTypography(app.emoji),
          child: AppTextScale(
            child: InkOverrides(
              child: GlacierToastProvider(child: UnderStrip(child: child!)),
            ),
          ),
        ),
      ),
    ),
    theme: ThemeData.dark(useMaterial3: true).copyWith(
      scaffoldBackgroundColor: const Color(0xff080809),
      colorScheme: const ColorScheme.dark(primary: Color(0xffcad7ff), surface: Color(0xff202022)),
    ),
    home: Builder(
      builder: (context) => reviewing ? MotionBench(
        scene: active.name,
        open: (name) => showScene(scenes.firstWhere((s) => s.name == name)),
        onBrowse: () => pick(context),
        onExit: () => setState(() => reviewing = false),
        child: preview(),
      ) : CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true, shift: true): () => pick(context),
          const SingleActivator(LogicalKeyboardKey.keyR, meta: true, shift: true): () => showScene(active),
          const SingleActivator(LogicalKeyboardKey.bracketLeft, meta: true, shift: true): () => stepColor(-1),
          const SingleActivator(LogicalKeyboardKey.bracketRight, meta: true, shift: true): () => stepColor(1),
        },
        child: Scaffold(
          body: Column(
            children: [
              ColoredBox(
                color: const Color(0xff1c1c1e),
                child: SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      SizedBox(width: MacChrome.stripEnabled ? MacChrome.stripStart : 12),
                      const Icon(Icons.layers_outlined, size: 17, color: Color(0xffb8caff)),
                      const SizedBox(width: 7),
                      const Text('Uplink Studio', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(width: 16),
                      Flexible(
                        child: TextButton.icon(
                          key: const ValueKey('choose-scene'),
                          onPressed: () => pick(context),
                          icon: const Icon(Icons.grid_view_rounded, size: 15),
                          label: Text('${active.name}  ⌄', maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      if (MediaQuery.sizeOf(context).width > 570) ...[
                        const SizedBox(width: 8),
                        TextButton.icon(
                          key: const ValueKey('open-selectors'),
                          onPressed: () => showScene(active.name == selectorScene ? scenes.first : selector),
                          icon: Icon(active.name == selectorScene ? Icons.arrow_back : Icons.tune, size: 15),
                          label: Text(active.name == selectorScene ? 'Messages' : 'Selectors'),
                        ),
                      ],
                      if (MediaQuery.sizeOf(context).width > 760)
                        TextButton.icon(
                          onPressed: () => setState(() => reviewing = true),
                          icon: const Icon(Icons.animation, size: 16),
                          label: const Text('Motion'),
                        ),
                      StudyPicker(value: colors.current, onChanged: selectColor),
                      const Expanded(child: WindowDragArea(child: SizedBox.expand())),
                      if (MediaQuery.sizeOf(context).width > 850) ...[
                        const Icon(Icons.circle, size: 7, color: Color(0xff79d6a1)),
                        const SizedBox(width: 6),
                        Text('$status  ·  Mock data', style: const TextStyle(fontSize: 12, color: Color(0xffbdbdc2))),
                        const SizedBox(width: 12),
                      ],
                      IconButton(
                        icon: Icon(phone ? Icons.desktop_mac_outlined : Icons.phone_iphone, size: 17),
                        tooltip: phone ? 'Desktop width' : 'Phone width',
                        onPressed: () => setState(() => phone = !phone),
                      ),
                      IconButton(
                        icon: const Icon(Icons.remove, size: 16),
                        tooltip: 'Smaller text',
                        onPressed: () => app.setTextPercent(app.textPercent - 5),
                      ),
                      IconButton(
                        icon: const Icon(Icons.add, size: 16),
                        tooltip: 'Larger text',
                        onPressed: () => app.setTextPercent(app.textPercent + 5),
                      ),
                      IconButton(icon: const Icon(Icons.refresh, size: 18), tooltip: 'Reopen screen  ⇧⌘R', onPressed: () => showScene(active)),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: phone ? 412 : double.infinity),
                    child: LayoutBuilder(
                      builder: (context, box) => MediaQuery(
                        data: MediaQuery.of(context).copyWith(size: box.biggest),
                        child: preview(),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Picker extends StatefulWidget {
  const _Picker(this.items, this.active);
  final List<Scene> items;
  final Scene active;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final matches = widget.items.where((s) => '${s.group} ${s.name}'.toLowerCase().contains(query.trim().toLowerCase())).toList();
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 490,
        height: 530,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => query = v),
              onSubmitted: (_) {
                if (matches.isNotEmpty) Navigator.pop(context, matches.first);
              },
              decoration: InputDecoration(
                hintText: 'Find a screen  ·  ${widget.items.length} previews',
                prefixIcon: const Icon(Icons.search, size: 20),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 18),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: matches.isEmpty
                  ? const Center(child: Text('No screens found'))
                  : ListView.builder(
                      itemCount: matches.length,
                      padding: const EdgeInsets.all(8),
                      itemBuilder: (context, i) {
                        final s = matches[i];
                        return ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          selected: s.name == widget.active.name && s.group == widget.active.group,
                          selectedTileColor: Colors.white10,
                          leading: Icon(
                            s.group == 'Uplink'
                                ? Icons.window_outlined
                                : s.group == 'Settings'
                                ? Icons.tune
                                : Icons.crop_free,
                            size: 17,
                          ),
                          title: Text(s.name),
                          trailing: Text(s.group, style: const TextStyle(fontSize: 11, color: Colors.white54)),
                          onTap: () => Navigator.pop(context, s),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Frame extends StatefulWidget {
  const _Frame(this.show);
  final void Function(AppShellState) show;
  @override
  State<_Frame> createState() => _FrameState();
}

class _FrameState extends State<_Frame> {
  final shell = GlobalKey<AppShellState>();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && shell.currentState != null) {
        widget.show(shell.currentState!);
      }
    });
  }

  @override
  Widget build(BuildContext context) => AppShell(key: shell);
}

class _Call extends StatefulWidget {
  const _Call(this.data, {this.studio = false});
  final bool studio;
  final StudioData data;
  @override
  State<_Call> createState() => _CallState();
}

class _CallState extends State<_Call> {
  final levels = ValueNotifier<Map<String, double>>({'p0': 0.58});
  bool muted = false, deaf = false, video = false;
  CallRecorder? demo;
  Timer? clock;
  final random = math.Random(24);
  final samples = <String, List<double>>{};

  @override
  void initState() {
    super.initState();
    if (!widget.studio) return;
    video = true;
    final faces = {for (final i in [0, 1, 2, 3]) i: studioFace(i)!};
    CallPeople.debugPicture = (person) => Image.memory(faces[person.me ? 3 : int.parse(person.id.substring(1))]!, fit: BoxFit.cover);
    startDemo(46);
  }

  void startDemo(int seconds) {
    clock?.cancel();
    final voices = {'me': names[3], for (final i in [0, 1, 2]) 'p$i': names[i]};
    final rec = demo = CallRecorder.standing(names: voices, since: DateTime.now().subtract(Duration(seconds: seconds)),
        markers: seconds > 0 ? [22, 40] : []);
    samples.clear();
    void tick() {
      final at = samples['me']?.length ?? 0;
      for (final (i, id) in voices.keys.indexed) {
        final speaking = ((at + i * 24) % 94) < 29;
        final volume = id == 'me' && muted ? 0.0 : (speaking ? .2 + random.nextDouble() * .7 : random.nextDouble() * .025);
        (samples[id] ??= []).add(volume);
      }
    }
    for (var i = 0; i < seconds * 10; i++) { tick(); }
    rec.meter.seed(samples);
    clock = Timer.periodic(const Duration(milliseconds: 100), (_) {
      tick();
      rec.meter.seed(samples);
      levels.value = {for (final e in samples.entries) e.key: e.value.last};
    });
  }

  @override
  void dispose() {
    clock?.cancel();
    if (widget.studio) CallPeople.debugPicture = null;
    levels.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final call = SpaceCall(
      chatBelow: widget.studio,
      channel: widget.data.room.channel,
      room: widget.data.room,
      levels: levels,
      changes: levels,
      people: [
        SpacePerson(id: 'me', name: 'Jordan Lee', me: true, muted: muted, video: video),
        for (final i in widget.studio ? [0, 1, 2] : [0, 1, 2, 4]) SpacePerson(id: 'p$i', name: names[i], video: widget.studio, muted: !widget.studio && i == 1),
      ],
      since: DateTime.now().subtract(const Duration(minutes: 14)),
      muted: muted,
      deafened: deaf,
      video: video,
      onMute: () => setState(() => muted = !muted),
      onDeafen: () => setState(() => deaf = !deaf),
      onVideo: () => setState(() => video = !video),
      onLeave: () => context.findAncestorStateOfType<_StudioState>()?.showScene(catalog(widget.data).first),
      chatBuilder: ({double bottom = 0}) => HangoutChat(room: widget.data.room, bottom: bottom),
    );
    final page = TelegramCall(call: call);
    if (!widget.studio) return page;
    return RecordingStudio(chat: call.chat(), preview: demo, onPreviewStop: () {
      clock?.cancel();
      demo!.endForTest();
    }, onPreviewStart: () => setState(() => startDemo(0)), child: page);
  }
}
