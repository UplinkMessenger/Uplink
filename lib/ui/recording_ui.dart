/// What a call shows of a recording, and the recordings kept on this device (lib/voice/recorder.dart; Matt, 2026-11-19:
/// "a "record call" plugin where it records the call to an MP4 with multiple named audio tracks").
///
/// The consent prompt is drawn whatever plugins are on: everyone in a call being recorded is told, and asked
/// whether their voice may be in it; until they say yes it is not.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../analytics/analytics.dart';
import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../files/file_platform.dart';
import '../files/files_store.dart';
import '../kit/settings_kit.dart';
import '../kit/settings_type.dart';
import '../voice/channels.dart';
import '../plugins/record_call.dart';
import '../plugins/scribe.dart' show ScribePlugin;
import '../voice/recorder.dart';
import '../voice/scribe.dart';
import '../voice/voice.dart';
import 'common.dart';
import 'followed_topics.dart';
import 'recording_float.dart' show LevelMeter, showRecordingMixer, showRecordingPlayback;
import 'video_screen.dart';
import '../l10n/words.dart';

/// Reserve layout space for recording without covering call controls or shared screens.
class RecordingStudio extends StatefulWidget {
  const RecordingStudio({super.key, required this.visible, required this.enabled, required this.child});
  final bool visible, enabled;
  final Widget child;

  @override
  State<RecordingStudio> createState() => _RecordingStudioState();
}

class _RecordingStudioState extends State<RecordingStudio> {
  bool compact = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final wide = box.maxWidth >= 820;
    final side = wide && !compact;
    final visible = widget.visible;
    final t = context.tokens;
    final panel = DecoratedBox(
      key: const ValueKey('recording-studio'),
      decoration: BoxDecoration(color: t.color('app-paper'), border: BorderDirectional(
        start: side ? BorderSide(color: t.color('app-rule')) : BorderSide.none,
        bottom: side ? BorderSide.none : BorderSide(color: t.color('app-rule')),
      )),
      child: SafeArea(bottom: side, child: SingleChildScrollView(
        primary: false,
        child: RecordingBanner(enabled: widget.enabled, side: side,
            toggle: wide ? () => setState(() => compact = !compact) : null),
      )),
    );
    return Flex(direction: side ? Axis.horizontal : Axis.vertical, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (visible && !side) ConstrainedBox(constraints: BoxConstraints(maxHeight: box.maxHeight * .36), child: panel),
      Expanded(key: const ValueKey('studio-call'), child: MediaQuery.removePadding(context: context, removeTop: visible && !side, child: widget.child)),
      if (visible && side) SizedBox(width: 286, child: panel),
    ]);
  });
}

/// Transport, track levels and participation controls for the current call.
class RecordingBanner extends StatefulWidget {
  const RecordingBanner({super.key, this.enabled = false, this.side = false, this.toggle});
  final VoidCallback? toggle;
  final bool enabled, side;

  static const red = Color(0xFFDD3A30);

  /// Whether there is anything to show for [s].
  static bool shows(VoiceSession s) => s.recording != null || s.recordingsByOthers.isNotEmpty || CallRecorder.instance.finishing;

  @override
  State<RecordingBanner> createState() => _RecordingBannerState();

  /// Stops this device's recording and says it was saved, with a way to the recordings; or that it couldn't be.
  static Future<void> _stop(BuildContext context) async {
    final r = await CallRecorder.instance.stop();
    if (!context.mounted) return;
    if (r == null) {
      toast(context, 'The recording couldn\'t be saved');
      return;
    }
    toast(context, CallRecorder.instance.savedTo ?? 'Recording saved', action: GlacierToastAction(label: 'Open', onPress: () => push(context, (_) => const RecordingsScreen())));
  }
}

class _RecordingBannerState extends State<RecordingBanner> {
  static const red = RecordingBanner.red;

  /// The time said moves on each second while this device records (nothing else says a second has passed).
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    CallRecorder.instance.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    CallRecorder.instance.removeListener(_changed);
    _tick?.cancel();
    super.dispose();
  }

  /// The recorder changed: [_tick] runs while this device records, and not otherwise.
  void _changed() {
    final on = CallRecorder.instance.since != null;
    if (on) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  void _stop(BuildContext context) => RecordingBanner._stop(context);

  @override
  Widget build(BuildContext context) {
    final v = Voice.instance;
    final s = v.session;
    if (s == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([s, CallRecorder.instance]),
      builder: (context, _) {
        final t = context.tokens;
        final rec = CallRecorder.instance;
        final lines = <Widget>[];
        final ink = t.color('app-ink');
        final muted = t.color('app-ink-3');
        final side = widget.side;
        Widget button(String label, LucideIcon icon, VoidCallback run, {bool primary = false}) {
          final color = primary ? const Color(0xFFFFFFFF) : ink;
          return GlacierPressable(
            semanticLabel: label,
            onPressed: run,
            builder: (context, state) => Container(
              constraints: const BoxConstraints(minHeight: 38),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: primary ? (state.pressed || state.hovered ? const Color(0xFFAE2822) : const Color(0xFFC8322B))
                    : t.color(state.pressed || state.hovered ? 'app-paper-3' : 'app-paper-2'),
                borderRadius: BorderRadius.circular(t.radius('md')),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
                AppIcon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Flexible(child: Text(label, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: color))),
              ]),
            ),
          );
        }
        Widget wrap(List<Widget> children) => Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: children);
        Widget note(String text) => Text(text, style: pageText(t, t.fontSize('sm'), color: muted));
        final mine = s.recording != null;
        final library = IconTap(icon: Lucide.folderOpen, label: 'Saved recordings', box: 40,
            onPressed: () => push(context, (_) => const RecordingsScreen()));
        final toggle = IconTap(icon: side ? Lucide.chevronRight : Lucide.panelLeft,
            label: side ? 'Compact studio' : 'Expand studio', box: 38, onPressed: widget.toggle);
        if (side) {
          lines.add(Row(children: [
            const AppIcon(Lucide.audioLines, size: 20, color: red),
            const SizedBox(width: 10),
            Expanded(child: Text('Recording Studio', style: pageText(t, t.fontSize('lg'), weight: 'bold', color: ink))),
            if (widget.toggle != null) toggle,
          ]));
        }
        if (rec.finishing || rec.starting) {
          lines.add(Text(rec.finishing ? 'Saving the recording…' : 'Starting recording…',
              key: ValueKey(rec.finishing ? 'recording-saving' : 'recording-starting'), style: pageText(t, t.fontSize('sm'), color: ink)));
        } else if (mine) {
          final since = rec.since;
          final clock = since == null ? '0:00' : _clock(DateTime.now().difference(since));
          lines.add(Container(
            key: const ValueKey('recording-mine'),
            child: wrap([
              Row(mainAxisSize: side ? MainAxisSize.max : MainAxisSize.min, children: [
                const AppIcon(Lucide.circleDot, size: 16, color: red),
                const SizedBox(width: 6),
                Text(clock, style: pageText(t, side ? 30 : 15, weight: 'bold', color: ink)
                    .copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                if (rec.recordingVideo) ...[const SizedBox(width: 6), AppIcon(Lucide.video, size: 16, color: muted)],
              ]),
              if (!side && widget.toggle != null) toggle,
              button('Mixer', Lucide.slidersHorizontal, () => unawaited(showRecordingMixer(context))),
              button('Stop', Lucide.square, () => _stop(context), primary: true),
              IconTap(icon: Lucide.flag, label: 'Add marker', box: 38, onPressed: () {
                final at = rec.mark();
                if (at != null) toast(context, 'Marked at ${_clock(Duration(seconds: at.floor()))}');
              }),
            ]),
          ));
          if (side) {
            lines.add(note(rec.recordingVideo ? 'Recording voice and video' : 'Recording voice only'));
            if (rec.markers.isNotEmpty) lines.add(note('Markers · ${rec.markers.map((m) => _clock(Duration(seconds: m.floor()))).join(' · ')}'));
            for (final track in rec.tracks) {
              lines.add(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(track.live ? track.name : '${track.name} · inactive', style: pageText(t, t.fontSize('sm'), color: track.live ? ink : muted)),
                const SizedBox(height: 6),
                LevelMeter(vertical: false, listenable: rec.meter,
                  read: () => (track.live ? rec.meter.now[track.key] : null) ?? (peak: 0.0, rms: 0.0)),
              ]));
            }
          }
        } else if (widget.enabled) {
          if (side) {
            lines.add(Text(s.channel.name, style: pageText(t, t.fontSize('xl'), weight: 'bold', color: ink)));
            lines.add(note('Each person chooses whether to join the recording. Every voice gets its own track.'));
          }
          Future<void> start(bool video) async {
            final message = await RecordCallPlugin.startRecording(video);
            if (context.mounted) toast(context, message);
          }
          lines.add(wrap([
            SizedBox(width: side ? double.infinity : null, child: button('Record audio', Lucide.circleDot, () => start(false), primary: true)),
            if (CallRecorder.videoSupported) SizedBox(width: side ? double.infinity : null, child: button('Record video', Lucide.video, () => start(true))),
            if (!side && widget.toggle != null) toggle,
            if (!side) library,
          ]));
          if (side) lines.add(note(s.channel.circle == null ? 'Saved on this device' : 'Saved here and in circle Files when available'));
        }
        if (side && (widget.enabled || mine)) {
          lines.add(Container(height: 1, color: t.color('app-rule')));
          lines.add(button('Saved recordings', Lucide.folderOpen, () => push(context, (_) => const RecordingsScreen())));
        }
        if (!side && widget.toggle != null && !mine && !widget.enabled) lines.add(toggle);
        var consentIndex = side ? 1 : 0;
        for (final e in s.recordingsByOthers.entries) {
          final who = v.nameOf(e.value);
          final yes = s.agreed.contains(e.key), no = s.declined.contains(e.key);
          // A recording that takes pictures asks for both at once, and says both afterwards (GMFB-42); the yes covers
          // the picture only where this was the question (VoiceSession.pictured).
          final video = s.takesVideo(e.key);
          final what = (yes ? s.pictured.contains(e.key) : video) ? 'voice and video' : 'voice';
          final are = what == 'voice' ? 'is' : 'are', not = what == 'voice' ? 'isn\'t' : 'aren\'t';
          final ask = !yes && !no;
          lines.insert(consentIndex++, Semantics(liveRegion: true, child: Container(
            key: ValueKey('recording-${ask ? 'ask' : 'other'}-${e.key}'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ask ? '$who is recording this call. Include your $what?' : '$who is recording · your $what ${yes ? are : not} in it',
                  style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
              const SizedBox(height: 8),
              wrap([
                if (!no) button('Leave me out', Lucide.x, () => s.answerRecording(e.key, false)),
                if (!yes) button('Include me', Lucide.check, () => s.answerRecording(e.key, true)),
              ]),
            ]),
          )));
        }
        if (lines.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: side ? 16 : 10, vertical: side ? 12 : 6),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final line in lines) ...[
              if (line != lines.first) SizedBox(height: side ? 14 : 8),
              line,
            ],
          ]),
        );
      },
    );
  }

}

/// A length as m:ss, or h:mm:ss from an hour.
String _clock(Duration d) {
  final m = d.inMinutes, s = d.inSeconds % 60;
  return m >= 60 ? '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}' : '$m:${s.toString().padLeft(2, '0')}';
}

/// The recordings kept on this device: played in the app's player (each voice a track to choose), shared, saved, sent
/// to the space they were made in, or deleted.
class RecordingsScreen extends StatelessWidget implements UsagePage {
  const RecordingsScreen({super.key});

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'recordings';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: Listenable.merge([CallRecorder.instance, CallScribe.instance]),
      builder: (context, _) {
        final kept = CallRecorder.instance.kept;
        return GhostPage(
          title: 'Recordings',
          body: kept.isEmpty
              ? ListView(padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(10), t.space(4), 0), children: [
                  SettingsEmpty(
                    icon: AppIcon(Lucide.circleDot, size: 28, color: t.color('app-ink-3')),
                    title: 'No recordings yet',
                    body: const Tr('Choose Record audio in a space call. Each voice is a track of its own, named, and only the voices of people who say yes are in it.'),
                  ),
                ])
              : ListView(padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8)), children: [
                  PaneSection(children: [
                    for (final r in kept)
                      SettingRow(
                        key: ValueKey('recording-${r.id}'),
                        icon: AppIcon(r.video ? Lucide.video : Lucide.audioLines, size: 18),
                        label: '${r.space.isEmpty ? 'A call' : r.space} · ${_date(r.at)}${r.mixedFrom == null ? '' : ' · mixed again'}${r.video ? ' · with video' : ''}',
                        hint: Text('${_clock(Duration(seconds: r.seconds))} · ${r.people.join(', ')}${r.markers.isEmpty ? '' : ' · marked at ${r.markers.map((m) => _clock(Duration(seconds: m.floor()))).join(', ')}'}${_wordsNote(r)}'),
                        pressIsMenu: true,
                        onPress: () => _actions(context, r),
                      ),
                  ]),
                ]),
        );
      },
    );
  }

  static String _date(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = d.hour, m = d.minute.toString().padLeft(2, '0');
    return '${d.day} ${months[d.month - 1]}, ${h % 12 == 0 ? 12 : h % 12}:$m ${h < 12 ? 'am' : 'pm'}';
  }

  /// What the row says of a recording's words: being written out, or there.
  static String _wordsNote(Recording r) {
    final w = CallScribe.instance.working[r.id];
    if (w != null) return ' · writing out the words, ${(w * 100).round()}%';
    return CallScribe.instance.of(r) != null ? ' · words' : '';
  }

  /// A recording pressed: what can be done with it.
  static void _actions(BuildContext context, Recording r) {
    final name = 'Recording ${r.space.isEmpty ? '' : '${r.space} '}${r.at.toIso8601String().substring(0, 16).replaceAll(':', '.')}.mp4';
    final space = [for (final c in Voice.instance.channels) if (c.seed == r.seed) c].firstOrNull;
    final room = space == null ? null : Voice.instance.hangoutFor(space);
    showChoices(context, title: r.space.isEmpty ? 'Recording' : r.space, choices: [
      // Every voice a track of the timeline and a strip of the mixer, to play and mix again (lib/voice/recording_playback.dart).
      // First, before the player (Matt, 2026-11-23: "i want to see the mixer when viewing sounds recordings but it
      // just loads the media player view").
      // One with video is played first, since only the player shows its picture (GMFB-42); the mixer has its voices.
      if (r.video) Choice('Play', Lucide.play, () => push(context, (_) => VideoScreen(path: r.path, title: r.space.isEmpty ? 'Recording' : r.space))),
      if (r.people.isNotEmpty) Choice('Open in the mixer', Lucide.slidersHorizontal, () => unawaited(showRecordingPlayback(context, r))),
      if (!r.video) Choice('Play', Lucide.play, () => push(context, (_) => VideoScreen(path: r.path, title: r.space.isEmpty ? 'Recording' : r.space))),
      // Scribe's (lib/plugins/scribe.dart): the words, where it is on for this recording.
      if (CallScribe.instance.of(r) != null)
        Choice('Read the words', Lucide.scrollText, () => push(context, (_) => TranscriptScreen(recording: r)))
      else if (ScribePlugin.onFor(r) && !CallScribe.instance.working.containsKey(r.id))
        Choice('Write out the words', Lucide.scrollText, () async {
          final (t, why) = await CallScribe.instance.transcribe(r);
          if (!context.mounted) return;
          if (t == null) {
            toast(context, why ?? 'The words couldn\'t be written out');
          } else {
            push(context, (_) => TranscriptScreen(recording: r));
          }
        }),
      if (room != null && room.mayWrite)
        Choice('Send to ${r.space.isEmpty ? 'the space' : r.space}', Lucide.send, () {
          final o = room.sendFiles([(path: r.path, owned: false)], FilesStore.instance, text: 'Recording of the call, ${_clock(Duration(seconds: r.seconds))}: ${r.people.join(', ')}');
          if (context.mounted) toast(context, o == null ? 'It couldn\'t be sent there' : 'Sending to ${r.space}');
        }),
      if (FilePlatform.canShare) Choice('Share', Lucide.share2, () => FilePlatform.share(r.path, name, 'video/mp4')),
      if (FilePlatform.canSave) Choice('Save a copy', Lucide.download, () => FilePlatform.save(r.path, name, 'video/mp4')),
      Choice('Delete', Lucide.trash2, () => showChoices(context, title: 'Delete this recording? It can\'t be undone.', choices: [Choice('Delete recording', Lucide.trash2, () => CallRecorder.instance.delete(r), danger: true)]), danger: true),
    ]);
  }
}

/// A recording's words: a line each, who and when, and the line summing it up where there is one.
class TranscriptScreen extends StatelessWidget implements UsagePage {
  const TranscriptScreen({super.key, required this.recording});
  final Recording recording;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'recordings/transcript';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final r = recording;
    final words = CallScribe.instance.of(r);
    final space = [for (final c in Voice.instance.channels) if (c.seed == r.seed) c].firstOrNull;
    final room = space == null ? null : Voice.instance.hangoutFor(space);
    return GhostPage(
      title: 'Words',
      actions: [
        if (words != null)
          IconTap(
            icon: Lucide.copy,
            label: 'Copy the words',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: words.text));
              toast(context, 'Words copied');
            },
          ),
        if (words != null && room != null && room.mayWrite)
          IconTap(
            icon: Lucide.send,
            label: 'Send the words to ${r.space}',
            onPressed: () {
              final file = r.path.replaceFirst(RegExp(r'\.mp4\$'), '.txt');
              final o = room.sendFiles([(path: file, owned: false)], FilesStore.instance, text: words.summary ?? 'The words of the call');
              toast(context, o == null ? 'They couldn\'t be sent there' : 'Sending to ${r.space}');
            },
          ),
      ],
      body: words == null
          ? const Center(child: Tr('No words written out yet.'))
          : ListView(padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8)), children: [
              if (words.summary != null) ...[SettingsCallout(child: Text(words.summary!)), SizedBox(height: t.space(4))],
              if (words.lines.isEmpty) const Tr('Nobody\'s words could be made out.'),
              for (final l in words.lines)
                Padding(
                  padding: EdgeInsets.only(bottom: t.space(3)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text('${l.who} · ${Transcript.clock(l.start)}', style: pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-ink-3')))),
                      if (space != null && r.people.isNotEmpty)
                        IconTap(icon: Lucide.bookmark, label: 'Follow this topic', onPressed: () => followMoment(context, r, l)),
                    ]),
                    SizedBox(height: t.space(1)),
                    Text(l.text, style: pageText(t, t.fontSize('md'))),
                  ]),
                ),
            ]),
    );
  }
}
