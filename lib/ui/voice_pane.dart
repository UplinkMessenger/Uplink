import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaDeviceInfo;
import 'package:glacier/glacier.dart';

import 'boned.dart';
import '../app_state.dart';
import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../art/lucide_more.dart';
import '../kit/settings_kit.dart';
import '../kit/settings_icons.dart';
import '../kit/semantic_colors.dart';
import '../kit/settings_type.dart';
import '../sms.dart';
import '../voice/call_sound.dart';
import '../voice/channels.dart';
import '../voice/rtc.dart';
import '../voice/voice_fx.dart';
import '../voice/ducking.dart';
import '../voice/voice_settings.dart';
import 'voice_screen.dart' show VolumeSlider;
import 'common.dart';
import '../l10n/words.dart';
import '../net/net.dart';

/// Settings › Voice and video (Matt, 2026-11-15: "voice settings to change all kinds of things like bitrates and sound
/// input devices etc etc"): the microphone and the speaker, the sound's bit rate and stereo, what is done to the
/// microphone's sound, and the picture's quality. A device chosen is used in the call there is at once; the rest from
/// the next call joined.
class VoicePane extends StatefulWidget implements PaneFindable {
  const VoicePane({super.key, this.processing, this.shortcuts});
  final VoidCallback? processing;
  final VoidCallback? shortcuts;

  @override
  List<(String, String)> get findable => [
    ('Input'.t, 'Microphone'.t),
    if (!Sms.browser) ('Input level'.t, 'Microphone'.t),
    ('Test mic'.t, 'Microphone level'.t),
    if (CallSound.canChooseOutput) ('Output'.t, 'Speaker or headset'.t),
    ('Output level'.t, 'Volume'.t),
    if (RtcMedia.choosesCamera) ('Camera'.t, ''),
    ('Video quality'.t, 'Camera'.t),
    ('Noise suppression'.t, ''),
    ('Music mode'.t, ''),
    if (Ducking.here) ('Lower other sounds in calls'.t, ''),
    if (!Net.instance.directOffered) ('Straight to friends'.t, ''),
  ];

  @override
  State<VoicePane> createState() => _VoicePaneState();
}

class _VoicePaneState extends State<VoicePane> {
  List<MediaDeviceInfo> _inputs = const [], _outputs = const [], _cameras = const [];

  /// The kinds of device listed so far. A chosen one is named once its kind is: before, it was said not to be connected.
  final _listed = <String>{};

  Widget _named(String kind, List<MediaDeviceInfo> list, String id, String name) =>
      id.isEmpty || _listed.contains(kind) ? Text(_name(list, id, name)) : BonedText(name.isEmpty ? boneWords(16) : name, label: null);

  @override
  void initState() {
    super.initState();
    _devices();
  }

  /// Asks which noise suppression this device runs, then lists its microphones and speakers for the pickers.
  Future<void> _devices() async {
    // All at once, each shown as it answers.
    Future<void> list(String kind, void Function(List<MediaDeviceInfo>) keep) async {
      var found = const <MediaDeviceInfo>[];
      try {
        found = await RtcMedia.devices(kind);
      } catch (_) {}
      if (mounted) {
        setState(() {
          keep(found);
          _listed.add(kind);
        });
      }
    }

    await Future.wait([
      VoiceFx.modes().then((_) {
        if (mounted) setState(() => _asked = true);
      }),
      list('audioinput', (l) => _inputs = l),
      list('audiooutput', (l) => _outputs = l),
      list('videoinput', (l) => _cameras = l),
    ]);
  }

  /// The chosen device's name for its row: an empty [id] is the system's own; one found again by [name] (its id
  /// changed) is that one; one not there at all is unplugged, and a call uses the system's own until it is back.
  static String _name(List<MediaDeviceInfo> list, String id, String name) {
    if (id.isEmpty) return 'System default'.t;
    final c = DeviceChoice.resolve(id, name, list);
    if (c.missing) return name.isEmpty ? 'Not connected: using the system\'s own' : '$name is not connected: using the system\'s own';
    for (final d in list) {
      if (d.deviceId == c.id) return d.label.isEmpty ? 'A device' : d.label;
    }
    return 'A device';
  }

  /// DeepFilterNet is offered where this device runs it; RNNoise always (WebRTC's own stands in where it cannot run).
  /// In a browser neither: the page has the browser's own alone (callsInBrowser).
  bool _offered(NoiseMode m) => Sms.browser ? m == NoiseMode.off || m == NoiseMode.webrtc : m != NoiseMode.deepfilter || VoiceFx.available.contains(m);

  /// The noise suppression chosen, marked where this device will use another in its place (VoiceSettings.noiseOn).
  /// Not marked until the device has been asked what it runs.
  String _noiseName(VoiceSettings v) {
    // A browser runs its own alone, whatever was chosen on another device.
    if (Sms.browser) return v.noiseOn(const {}).label;
    final used = v.noiseOn(VoiceFx.available);
    return used == v.noise || !_asked ? v.noise.label : '${v.noise.label} (Standard here)';
  }

  bool _asked = false;

  // A device chosen: kept and used in the call there is (Voice.useInput), and in the test running here too.
  static Future<void> _useInput(String id, {String name = ''}) async {
    await Voice.instance.useInput(id, name: name);
    await AudioTest.running?.setInput(id, name: name);
  }

  static Future<void> _useOutput(String id, {String name = ''}) async {
    await Voice.instance.useOutput(id, name: name);
    await AudioTest.running?.setOutput(id, name: name);
  }

  /// The choice of a device: the system's own first, then each in [list], the one in use ticked. [use] is handed the
  /// id chosen (empty for the system's own).
  /// The Mac lists the system's own as a device of its own ("default"): offered once, as the first choice.
  void _pick(String title, List<MediaDeviceInfo> list, String current, Future<void> Function(String id, {String name}) use, {LucideIcon icon = Lucide.mic}) {
    showChoices(context, title: title, choices: [
      Choice(current.isEmpty ? "✓  ${'System default'.t}" : 'System default'.t, Lucide.laptop, () => use('').then((_) => setState(() {}))),
      for (final d in list)
        if (d.deviceId != 'default')
          Choice('${d.deviceId == current ? '✓  ' : ''}${d.label.isEmpty ? 'A device' : d.label}', icon, () => use(d.deviceId, name: d.label).then((_) => setState(() {}))),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    final v = VoiceSettings.of(app);
    final voice = Voice.instance;
    Widget icon(LucideIcon i) => AppIcon(i, size: 18);
    // Each change is kept, and what can change in a call there is changes now (Voice.settingsChanged).
    void set(String key, String value) {
      app.set(key, value);
      unawaited(voice.settingsChanged());
    }

    void flag(String key, bool on) {
      app.setFlag(key, on);
      unawaited(voice.settingsChanged());
    }

    final gap = SizedBox(height: settingsSectionGap(context.tokens));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PaneSection(
        title: 'Microphone',
        footer: !Sms.browser && v.inputVolume > 100 ? const Tr('Input is boosted above 100%.') : null,
        children: [
          SettingRow(icon: icon(Lucide.mic), label: 'Input', value: _named('audioinput', _inputs, v.input, v.inputName), onPress: () => _pick('Microphone', _inputs, v.input, _useInput)),
          if (!Sms.browser) _Level(label: 'Input level', value: v.inputVolume, onChanged: (p) => set('voice_in_volume', '$p')),
          const AudioTest(),
        ],
      ),
      if (Sms.browser) ...[gap, SettingsCallout(child: const Text(callsInBrowser))],
      gap,
      PaneSection(
        title: 'Speaker & video',
        footer: Sms.browser ? const Tr('How loud everyone is in a call. A browser plays nobody louder than they arrive.') : v.outputVolume > 100 ? const Tr('Output is boosted above 100%.') : null,
        children: [
          // A browser that can't send a page's sound to a speaker of its choosing (Safari) plays through the computer's.
          if (CallSound.canChooseOutput)
            SettingRow(icon: icon(LucideMore.headphones), label: 'Output', value: _named('audiooutput', _outputs, v.output, v.outputName), onPress: () => _pick('Speaker or headset', _outputs, v.output, _useOutput)),
          _Level(label: 'Output level', value: v.outputVolume, most: Sms.browser ? 100 : VoiceSettings.maxVolume, onChanged: (p) => set('voice_out_volume', '$p')),
          // The camera, beside them (GMFB-68, Matt: "There is no way to switch or select a video device in the app or
          // actively during a call"). A phone's two are changed between in the call (Flip camera).
          if (RtcMedia.choosesCamera)
            SettingRow(icon: icon(Lucide.video), label: 'Camera', value: _named('videoinput', _cameras, v.camera, v.cameraName), onPress: () => _pick('Camera', _cameras, v.camera, Voice.instance.useCamera, icon: Lucide.video)),
          SettingRow(
            icon: icon(Lucide.video),
            label: 'Video quality',
            value: Text(VoiceSettings.videoLabel(v.video)),
            onPress: () => showChoices(context, title: 'Video quality', choices: [
              for (final q in VoiceSettings.videoChoices)
                Choice('${q == v.video ? '✓  ' : ''}${VoiceSettings.videoLabel(q)} · up to ${switch (q) { 480 => '1.5', 720 => '4', 1080 => '12', _ => '25' }} Mb/s', Lucide.video, () => set('voice_video', '$q')),
            ]),
          ),
        ],
      ),
      // Where this build has no Direct route to switch in Settings › Routes (the iPhone, a browser), the one part of it
      // that still counts: whether a call may go straight to a friend's device (GMFB-123; Matt, 2026-12-04, of a
      // call-only switch there: "Yes, add it"). Off, every call is through the relay alone.
      gap,
      PaneSection(
        title: 'In calls',
        children: [
          SettingRow(
            icon: icon(Lucide.audioLines),
            label: 'Noise suppression',
            value: Text(v.music ? 'Off in Music mode' : _noiseName(v)),
            disabled: v.music,
            onPress: () => showChoices(context, title: 'Noise suppression', choices: [
              for (final m in NoiseMode.values)
                if (_offered(m))
                  Choice('${m == v.noise ? '✓  ' : ''}${m.label} · ${m.hint}', Lucide.waves, () => set('voice_noise_mode', m.name)),
            ]),
          ),
          SettingRow(
            label: 'Music mode',
            hint: v.music ? const Tr('510 kb/s stereo. Use headphones.') : null,
            control: GlacierSwitch(checked: v.music, onCheckedChange: (on) => flag('voice_music', on), ariaLabel: 'Music mode'),
          ),
          if (widget.processing != null)
            SettingRow(
              icon: icon(Lucide.slidersHorizontal),
              label: 'Audio processing',
              value: Text(v.music ? 'Music mode'.t : '${v.audioKbps} kb/s'),
              onPress: widget.processing,
            ),
          if (widget.shortcuts != null)
            SettingRow(icon: icon(LucideMore.keyboard), label: 'Push to talk', onPress: widget.shortcuts),
          if (Ducking.here)
            SettingRow(
              key: const ValueKey('duck-others'),
              icon: icon(LucideMore.volumeX),
              label: 'Lower other sounds in calls',
              // On Windows the switch reaches Uplink's own sounds alone: other apps follow Windows' own setting, which
              // only Windows changes (lib/voice/ducking.dart).
              hint: Text(Ducking.windows
                  ? 'Windows turns other apps down in calls by its own setting. Off keeps Uplink\'s own sounds as loud as they were.'.t
                  : 'Your Mac turns other apps down while you\'re in a call. Off keeps music, games and videos close to as loud as they were.'.t),
              control: GlacierSwitch(
                checked: v.duckOthers,
                onCheckedChange: (on) {
                  flag('voice_duck_others', on);
                  unawaited(Ducking.apply(duckOthers: on));
                },
                ariaLabel: 'Lower other sounds in calls',
              ),
            ),
          // Windows' own setting, one press away: Sound's Communications tab, where "Do nothing" keeps other apps as loud.
          if (Ducking.windows)
            SettingRow(
              key: const ValueKey('windows-sound-settings'),
              icon: icon(Lucide.externalLink),
              label: 'Open Windows\' sound settings',
              hint: const Tr('On the Communications tab, "Do nothing" keeps music, games and videos as loud as they were.'),
              onPress: () => unawaited(Ducking.openWindowsSettings()),
            ),
        ],
      ),
      if (!Net.instance.directOffered) ...[
        gap,
        PaneSection(
          title: 'Calls with friends',
          description: const Tr('On, a call can go straight to a friend\'s device where the relay can\'t connect it, and that friend learns your device\'s network address. Off, every call goes through the relay alone. Anyone who isn\'t your friend always reaches you through the relay, so they never learn it.'),
          children: [
            SettingRow(
              key: const ValueKey('voice-direct-friends'),
              icon: icon(Lucide.link2),
              label: 'Straight to friends',
              control: GlacierSwitch(
                checked: Net.instance.directChosen,
                ariaLabel: 'Straight to friends',
                onCheckedChange: (on) async {
                  await Net.instance.setDirect(on);
                  if (mounted) setState(() {});
                },
              ),
            ),
          ],
        ),
      ],
      if (voice.session != null) ...[gap, SettingsCallout(child: const Tr('Volume, noise suppression and devices change now; the rest from the next call you join.'))],
    ]);
  }
}

/// A volume, 0 to 200%, with its number: over 100 is boosted.
List<Widget> audioProcessing(BuildContext context, AppState app) {
  final v = VoiceSettings.of(app);
  Widget icon(LucideIcon i) => AppIcon(i, size: 18);
  void set(String key, String value) {
    app.set(key, value);
    unawaited(Voice.instance.settingsChanged());
  }
  void flag(String key, bool on) {
    app.setFlag(key, on);
    unawaited(Voice.instance.settingsChanged());
  }
  return [
    PaneSection(
      description: v.music ? const Tr('Turn off Music mode to change these settings.') : null,
      children: [
          SettingRow(
            icon: icon(Lucide.audioLines),
            label: 'Bit rate',
            value: Text(v.music ? '510 kb/s in Music mode' : '${v.audioKbps} kb/s'),
            disabled: v.music,
            onPress: () => showChoices(context, title: 'Bit rate', choices: [
              for (final k in VoiceSettings.kbpsChoices) Choice('${k == v.audioKbps ? '✓  ' : ''}${VoiceSettings.kbpsLabel(k)}', Lucide.audioLines, () => set('voice_kbps', '$k')),
            ]),
          ),
          SettingRow(icon: icon(LucideMore.headphones), label: 'Stereo', hint: const Tr('Two channels; off sends one.'), disabled: v.music, control: GlacierSwitch(checked: v.sendStereo, disabled: v.music, onCheckedChange: (on) => flag('voice_stereo', on), ariaLabel: 'Stereo')),
          SettingRow(icon: icon(Lucide.volume2), label: 'Echo cancellation', hint: const Tr('Keeps your speaker out of your microphone. Off for headphones only.'), disabled: v.music, control: GlacierSwitch(checked: v.useEcho, disabled: v.music, onCheckedChange: (on) => flag('voice_echo', on), ariaLabel: 'Echo cancellation')),
          SettingRow(icon: icon(Lucide.slidersHorizontal), label: 'Automatic gain', hint: const Tr('Evens out how loud you are. Off keeps your own level.'), disabled: v.music, control: GlacierSwitch(checked: v.useGain, disabled: v.music, onCheckedChange: (on) => flag('voice_gain', on), ariaLabel: 'Automatic gain')),
      ],
    ),
  ];
}

class _Level extends StatelessWidget implements PaneRow {
  const _Level({required this.label, required this.value, required this.onChanged, this.most = VoiceSettings.maxVolume});
  final String label;
  final int value;

  /// The most it goes to, in percent.
  final int most;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SettingRow(
      label: label,
      layout: SettingRowLayout.adaptive,
      control: Row(children: [
        Expanded(child: VolumeSlider(value: value.clamp(0, most) / 100, max: most / 100, label: label, onChanged: (x) => onChanged((x * 100).round()))),
        SizedBox(width: t.space(3)),
        SizedBox(
          width: t.lenOf('3.5rem'),
          child: Text('$value%', textAlign: TextAlign.end, style: pageText(t, t.fontSize('sm'), weight: value > 100 ? 'bold' : 'regular', color: value > 100 ? t.colorOf('#e08a1e') : t.color('app-ink-3'))),
        ),
      ]),
    );
  }
}


/// Settings' audio test (GMFB-2, @kevin: "When testing voice calls it is difficult to diagnose issues without an in app
/// audio device test"): the microphone chosen, opened as a call opens it, with how loud it hears you; and, with
/// headphones, yourself played back through the speaker chosen. Not while in a call: the call has the microphone.
class AudioTest extends StatefulWidget implements PaneRow {
  const AudioTest({super.key});

  /// What the test is run with: the call's own media, alone ([RtcMedia] measures its microphone through its meter when
  /// nobody else is connected). A test gives its own.
  @visibleForTesting
  static RtcMedia Function(VoiceSettings settings)? make;

  /// The test running now, if one is: a device chosen while it runs is switched to in it at once.
  static RtcMedia? running;

  @override
  State<AudioTest> createState() => _AudioTestState();
}

class _AudioTestState extends State<AudioTest> {
  RtcMedia? _media;
  bool _starting = false, _hear = false;
  String? _problem;

  /// Opens the microphone with the call settings chosen; says why under the test where it couldn't be opened.
  Future<void> _start() async {
    if (_media != null || _starting) return;
    setState(() {
      _starting = true;
      _problem = null;
    });
    final settings = VoiceSettings.of(AppState.of(context));
    final media = (AudioTest.make ?? (s) => RtcMedia(settings: s, light: true))(settings);
    try {
      await media.start();
      media.hearMyself = _hear;
      if (!mounted) return unawaited(media.stop());
      setState(() => _media = AudioTest.running = media);
    } catch (e) {
      unawaited(media.stop());
      if (mounted) setState(() => _problem = 'The microphone couldn\'t be opened: $e');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// Ends the test and lets the microphone go.
  Future<void> _stop() async {
    final media = _media;
    _media = null;
    if (identical(AudioTest.running, media)) AudioTest.running = null;
    if (mounted) setState(() {});
    await media?.stop();
  }

  @override
  void dispose() {
    if (identical(AudioTest.running, _media)) AudioTest.running = null;
    unawaited(_media?.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final inCall = Voice.instance.session != null;
    final media = _media;
    Widget icon(LucideIcon i) => AppIcon(i, size: 18);
    return PaneSection(
      description: inCall ? const Tr('Leave the call to test your microphone and speaker here.') : null,
      footer: _problem == null ? null : Text(_problem!, style: TextStyle(color: t.danger)),
      children: [
        SettingsFindableMark(
          name: 'Test mic'.t,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: settingsDesktop(t) ? 52 : 44),
            child: LayoutBuilder(builder: (context, box) => Row(children: [
              Expanded(child: _Meter(key: ObjectKey(media), media: media)),
              const SizedBox(width: 11),
              ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * .55), child: GlacierPressable(
                key: const ValueKey('audio-test'),
                onPressed: inCall || _starting ? null : media == null ? _start : _stop,
                semanticLabel: media == null ? 'Test mic'.t : 'Stop test'.t,
                builder: (context, state) => GlacierFocusRing(
                  visible: state.focused, radius: 7,
                  child: Container(
                    constraints: BoxConstraints(minHeight: settingsDesktop(t) ? 32 : 44),
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                    decoration: BoxDecoration(
                      color: t.color(state.hovered || state.pressed ? 'app-paper-3' : 'app-paper-2'),
                      border: Border.all(color: t.color('app-rule')), borderRadius: BorderRadius.circular(7),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      AppIcon(settingsOutline(media == null ? Lucide.play : Lucide.circleStop), size: 16, color: t.color('app-ink-2')),
                      const SizedBox(width: 6),
                      Flexible(child: Text(_starting ? 'Starting…'.t : media == null ? 'Test mic'.t : 'Stop test'.t,
                          style: pageText(t, 13, weight: 'medium', color: t.color(inCall || _starting ? 'app-ink-3' : 'app-ink')))),
                    ]),
                  ),
                ),
              )),
            ])),
          ),
        ),
        if (media != null) ...[
          // A browser plays only what it is given (lib/voice/call_sound.dart), and the test's copy is never given.
          if (!Sms.browser) SettingRow(
            icon: icon(LucideMore.headphones),
            label: 'Hear yourself',
            hint: const Tr('Your microphone through the speaker chosen. Use headphones, or the speaker feeds back into the microphone.'),
            control: GlacierSwitch(
              checked: _hear,
              ariaLabel: 'Hear yourself',
              onCheckedChange: (on) {
                setState(() => _hear = on);
                media.hearMyself = on;
              },
            ),
          ),
        ],
      ],
    );
  }
}

/// One bar per real microphone sample. The keyed meter drops its history
/// and detaches from the media as soon as the test stops.
class _Meter extends StatefulWidget {
  const _Meter({super.key, required this.media});
  final RtcMedia? media;

  @override
  State<_Meter> createState() => _MeterState();
}

class _MeterState extends State<_Meter> {
  final _levels = List<double>.filled(42, 0);

  @override
  void initState() {
    super.initState();
    _levels.last = _sample;
    widget.media?.levels.addListener(_record);
  }

  double get _sample => (widget.media?.levels.value['me'] ?? 0.0).clamp(0.0, 1.0);

  void _record() => setState(() {
    _levels.setRange(0, _levels.length - 1, _levels, 1);
    _levels.last = _sample;
  });

  @override
  void dispose() {
    widget.media?.levels.removeListener(_record);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final live = widget.media != null;
    final colour = live ? (t.isDark ? const Color(0xff78dba5) : const Color(0xff25754b)) : t.color('app-paper-3');
    return Semantics(
      key: const ValueKey('audio-test-level'),
      label: 'Microphone level'.t, value: '${(_levels.last * 100).round()}%',
      child: SizedBox(height: 29, child: LayoutBuilder(builder: (context, box) {
        final gap = (box.maxWidth / 84).clamp(0.0, 3.0);
        return Row(spacing: gap, children: [
          for (final sample in _levels)
            Expanded(child: Container(
              height: 29 * (live ? .15 + .82 * sample : .18),
              decoration: BoxDecoration(color: sample > .85 ? t.danger : colour, borderRadius: BorderRadius.circular(3)),
            )),
        ]);
      })),
    );
  }
}
