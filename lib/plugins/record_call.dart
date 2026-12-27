/// Record call: a call recorded to one MP4, its first track everyone together and then a track of each voice, named
/// for them. The work is lib/voice/recorder.dart's; this puts it in a call's menu.
///
/// A plugin a whole circle can hold: in a circle's spaces it is there when the circle's owner or an admin has turned
/// it on (Circle settings › Plugins), for everyone in the circle; elsewhere when it is added here. Whatever is on,
/// everyone in a call being recorded is told and asked (lib/ui/calls/recording_ui.dart), and only voices whose own device
/// said yes are in it.
///
/// **In the space's header**: Record, and Stop in red while recording, beside the space's settings
/// while this device is in its call; the call's menu still has them and Recordings.
///
/// **Saved to the circle** ("allow for changing settings like save location (expect saving to have at least one file
/// space in a circle we'll save to a folder in a given space within the circle)"): a recording made in a circle's space
/// goes up into a folder of one of the circle's Files spaces, as well as staying on the device. Which space and which
/// folder are the circle's choice (Circle settings › Plugins › Record call, kept with the plugin in the manifest:
/// `space`, `folder`); until it chooses, the first Files space and a folder named Recordings. With no Files space, or
/// no right to add files there, it stays on the device and says why.
///
/// **With video** (GMFB-42: "capture the webcams and screenshares in the call, not just the audio tracks"): on a Mac
/// or a Windows PC the recording can have the call's cameras and shared screens in it as
/// one track of video (packages/uplink_voice/lib/recording_video.dart). Whether it does is chosen as it starts ([startChoices]): with
/// video where the device can, or the voices alone. Everyone is asked once, about both.
library;

import 'dart:io';

import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../art/app_icon.dart';
import '../circles/circles.dart';
import '../files/files_store.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../ui/calls/recording_ui.dart';
import '../voice/recorder.dart';
import '../voice/voice.dart';
import '../analytics/analytics.dart';

/// Where a circle's recordings go: one of its Files spaces, and a folder in it.
typedef RecordSaveTo = ({CircleSpace space, VoiceChannel channel, String folder});

/// Only the label is sent to participants. Recheck the actual circle and its manifest before upload.
typedef RecordDestination = core.PluginRecordingDestination;

class RecordCallPlugin extends UplinkPlugin {
  const RecordCallPlugin()
      : super(
          id: 'recordcall',
          name: 'Record call',
          home: FeatureHome.calls,
          shelf: PluginShelf.tools,
          scopes: const {PluginScope.device, PluginScope.circle},
        );

  /// The folder a circle's recordings go into until it names one.
  static const defaultFolder = 'Recordings';

  /// Where [c]'s recordings go: the Files space and folder it chose, else its first Files space and [defaultFolder];
  /// null where it has no Files space.
  static RecordSaveTo? saveToIn(Circle c) {
    final choices = c.manifest.plugins['recordcall'];
    final selected = choices?['space'], folder = choices?['folder'];
    final target = core.pluginRecordTarget(
      spaces: [for (final s in c.spaces) (seed: s.seed, files: s.kind == SpaceKind.files)],
      chosen: selected is String ? selected : null, folder: folder is String ? folder : null,
    );
    if (target == null) return null;
    final chosen = c.spaces[target.index];
    return (space: chosen, channel: c.channelOf(chosen), folder: target.folder);
  }

  static RecordDestination? destinationIn(Circle? circle, {required bool Function(VoiceChannel) canUpload}) {
    if (circle == null) return null;
    final to = saveToIn(circle);
    if (to == null) return null;
    final label = core.pluginRecordLabel(
      circle: circle.name, space: to.space.name, folder: to.folder, blend: to.channel.blend,
      allowed: !to.channel.blend && canUpload(to.channel),
    );
    if (label == null) return null;
    return (circle: circle.seed, space: to.space.seed, folder: to.folder, manifest: circle.manifest.said, label: label);
  }

  static Circle? _source(String id, String seed, {bool blend = false}) {
    final circle = Circles.instance.bySeed(id);
    if (circle == null) return null;
    return core.pluginRecordSource(seed: seed, blend: blend, spaces: [for (final s in circle.spaces) s.seed]) ? circle : null;
  }

  static RecordDestination? destinationFor(VoiceChannel from) {
    final id = from.circle;
    final circle = id == null ? null : _source(id, from.seed, blend: from.blend);
    return destinationIn(circle, canUpload: FilesStore.instance.canUpload);
  }

  /// Pin the audience to the one announced at start. Older clients can agree to capture only.
  static String? saveInCircle(Recording r, RecordDestination? approved) {
    if (approved == null) return 'Recording saved on this device only';
    final circle = _source(approved.circle, r.seed);
    final files = FilesStore.instance;
    if (circle == null || !core.pluginRecordApproved(approved, destinationIn(circle, canUpload: files.canUpload))) {
      return 'Kept on this device because the circle or its recording destination changed.';
    }
    final to = saveToIn(circle)!;
    final why = tooBigFor(files.of(to.channel).info, File(r.path).existsSync() ? File(r.path).lengthSync() : 0, to.space.name);
    if (why != null) return why;
    files.upload(to.channel, [r.path], folder: to.folder);
    return 'Saving to ${to.space.name} › ${to.folder}';
  }

  /// Why a recording of [size] bytes can't go into the Files space named [space], as far as is known of it ([info]:
  /// the most one file may be, and the room left); null where it can, or nothing is known yet. A recording with video
  /// is big, about half a gigabyte for half an hour (GMFB-42): said as the recording stops, in the same words that say
  /// where it went, rather than left as an upload that failed in a list nobody is looking at.
  static String? tooBigFor(FilesInfo? info, int size, String space) {
    if (info == null) return null;
    final why = core.pluginRecordLimit(size: size, maximum: info.maxFile, quota: info.quota, used: info.used);
    if (why == 'large') return 'Kept on this device: at ${fileSize(size)} it is too big for $space, where a file can be up to ${fileSize(info.maxFile)}.';
    if (why == 'full') return 'Kept on this device: $space has no room left for its ${fileSize(size)}.';
    return null;
  }

  /// The ways to start a recording, the one a plain press gives first (GMFB-42): where the device
  /// can take video ([video]: CallRecorder.videoSupported, a Mac), with it, or the voices alone; elsewhere the one
  /// way there has always been.
  static List<({String label, LucideIcon icon, bool video})> startChoices({required bool video, bool header = false}) => [
    for (final choice in core.pluginRecordChoices(video, header))
      switch (choice) {
        core.RecordingChoice.video => (label: 'Record voice and video', icon: Lucide.circleDot, video: true),
        core.RecordingChoice.audio => (label: 'Record voice only', icon: Lucide.mic, video: false),
        core.RecordingChoice.call => (label: 'Record this call', icon: Lucide.circleDot, video: false),
      },
  ];

  /// Starts a recording, with video where [video], and says how it went: why not, or what everyone is being asked.
  static Future<String> startRecording(bool video) async {
    final rec = CallRecorder.instance;
    final why = await rec.start(video: video);
    if (why != null) return why;
    Analytics.instance.capture(UsageEvent.recordingStarted, {'video': rec.recordingVideo});
    if (rec.recordingVideo) return 'Recording voice and video. Everyone is asked whether they may be in it.';
    if (video) return 'Recording voices only: the video couldn\'t be started. Everyone is asked whether their voice may be in it.';
    return 'Recording. Everyone is asked whether their voice may be in it.';
  }

  /// Its notes in a space's chat as cards: "started" on red, as it is going
  /// on; "stopped" with how long, how many voices and where it went.
  @override
  PluginChatCard? card(PluginChatNote note, {required bool mine}) {
    final notice = core.pluginRecordNotice(
      kind: note.kind, author: note.details['by'], video: note.details['video'],
      seconds: note.details['seconds'], voices: note.details['voices'],
    );
    if (notice == null) return null;
    final by = mine ? 'You' : notice.author ?? 'Someone';
    switch (notice.event) {
      case core.RecordingEvent.started:
        return PluginChatCard(
          icon: Lucide.circleDot,
          alert: true,
          title: notice.video ? '$by started recording, with video' : '$by started recording',
          detail: notice.video
              ? 'Everyone in the call is asked first. Only people who say yes are heard or seen in it.'
              : 'Everyone in the call is asked first. Only voices whose owners say yes are in it.',
        );
      case core.RecordingEvent.stopped:
        final saved = note.details['savedTo'] ?? '';
        return PluginChatCard(
          icon: Lucide.circleStop,
          title: '$by stopped recording',
          detail: saved,
          facts: [
            if (notice.seconds case final seconds?) (Lucide.clock, recordingLength(seconds)),
            if (notice.voices case final voices?) (Lucide.users, voices == 1 ? '1 voice' : '$voices voices'),
            if (notice.video) (Lucide.video, 'MP4, video and a track each') else (Lucide.audioLines, 'MP4, a track each'),
          ],
        );
    }
  }

  static String recordingLength(int seconds) {
    final t = core.pluginRecordTime(seconds);
    if (t.seconds case final s?) return '$s s';
    if (t.hours == 0) return '${t.minutes} min';
    return t.minutes == 0 ? '${t.hours} h' : '${t.hours} h ${t.minutes} min';
  }

  @override
  String get description => 'Record a call to one file with a track for each voice, named. Only people who say yes are in it.';

  @override
  LucideIcon get icon => Lucide.circleDot;

  @override
  String get hue => 'coral';

  @override
  String get tagline => 'A track for each voice, named, in one MP4.';

  @override
  String get pitch => 'Record a call to one MP4: everyone together, then each voice on its own named track.';

  @override
  List<String> get adds => const [
        'Record and Stop in the space\'s header while you\'re in its call',
        'On Mac and Windows, the call\'s cameras and shared screens too, as one video',
        'In a circle, saved into a folder of one of its Files spaces',
        'Recording Studio beside the call, with live levels and markers',
        'Each person asked first; only those who say yes are in it',
        'Recordings kept on this device, to play, share or send to the space',
      ];

  @override
  List<PluginReach> get reaches => const [
        PluginReach(Lucide.mic, 'The voices in a call, on this device', 'Only of people whose own app said yes, and yours while you record.'),
        PluginReach(Lucide.hardDrive, 'Recordings kept on this device', 'In a circle, also saved to the Files space it chose, sealed for its members. Nothing else is uploaded unless you send it.'),
      ];

  @override
  List<SlotFill> get slots => [
        // In the space's header while in its call: Record, or Stop in red.
        Slots.spaceHeader.fill((place, prefs) {
          final rec = CallRecorder.instance;
          final menu = core.pluginRecordMenu(
            supported: CallRecorder.supported, voice: place.voice, inCall: place.inCall, finishing: rec.finishing, recording: rec.recording != null,
          );
          if (menu == 'none') return const [];
          return [
            // One button: the first way of starting, with video where the device can. The call's menu has the other.
            if (menu == 'start')
              for (final c in startChoices(video: CallRecorder.videoSupported, header: true)) PluginAction(label: c.label, icon: c.icon, run: (host) async => host.say(await startRecording(c.video)))
            else
              PluginAction(label: 'Stop recording', icon: Lucide.circleStop, danger: true, run: (host) async => host.say(_stopped(await rec.stop()))),
          ];
        }),
        Slots.callControls.fill((place, prefs) {
          final rec = CallRecorder.instance;
          final menu = core.pluginRecordMenu(
            supported: CallRecorder.supported, voice: null, inCall: true, finishing: rec.finishing, recording: rec.recording != null,
          );
          if (menu == 'none') return const [];
          return [
            if (menu == 'start')
              for (final c in startChoices(video: CallRecorder.videoSupported)) PluginAction(label: c.label, icon: c.icon, run: (host) async => host.say(await startRecording(c.video)))
            else if (menu == 'stop')
              PluginAction(
                label: 'Stop recording',
                icon: Lucide.circleStop,
                danger: true,
                run: (host) async {
                  host.say(_stopped(await rec.stop()));
                },
              ),
            PluginAction(label: 'Recordings', icon: Lucide.audioLines, run: (host) => host.present((_) => const RecordingsScreen())),
          ];
        }),
      ];

  /// What is said when a recording stops: where it went.
  static String _stopped(Recording? r) => r == null ? 'The recording couldn\'t be saved' : (CallRecorder.instance.savedTo ?? 'Recording saved in Recordings');

  @override
  PluginSettingsPage? get settingsPage => null;
}
