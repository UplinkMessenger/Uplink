import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../sms.dart';
import '../../app/sounds.dart';

/// Keep frequent alerts one tap away. Only the selected group's WAV files
/// are fetched, which matters on the web.
class SoundPreviews extends StatefulWidget {
  const SoundPreviews({super.key, this.motion = SoundMotion.bounce});
  final SoundMotion motion;

  @override
  State<SoundPreviews> createState() => _SoundPreviewsState();
}

class _SoundPreviewsState extends State<SoundPreviews> {
  static const _groups = {
    'Messages': {
      UiSound.messageIn: 'New message',
      UiSound.notification: 'Activity',
      UiSound.messageFailed: 'Problems',
    },
    'Calls': {
      UiSound.ringIn: 'Incoming call',
      UiSound.ringOut: 'Outgoing call',
      UiSound.connected: 'Connected',
      UiSound.disconnected: 'Disconnected',
      UiSound.userJoined: 'Someone joined',
      UiSound.userMoved: 'Switched calls',
    },
    'Controls': {
      UiSound.mute: 'Mute',
      UiSound.unmute: 'Unmute',
      UiSound.deafen: 'Deafen',
      UiSound.undeafen: 'Undeafen',
      UiSound.pushToTalkOn: 'Push to talk on',
      UiSound.pushToTalkOff: 'Push to talk off',
      UiSound.streamStarted: 'Screen sharing started',
      UiSound.streamEnded: 'Screen sharing stopped',
    },
  };

  String _group = 'Messages';

  @override
  void dispose() {
    Sounds.instance.stopPreview();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return PaneSection(
      title: 'Preview sounds',
      children: [
        if (Sms.callsHere)
          Padding(
            padding: EdgeInsets.symmetric(vertical: t.space(2)),
            child: GlacierSegmentedControl(
              fullWidth: true,
              value: _group,
              ariaLabel: 'Preview sounds'.t,
              size: GlacierSegmentedSize.sm,
              onValueChange: (v) {
                Sounds.instance.stopPreview();
                setState(() => _group = v);
              },
              options: [
                for (final label in _groups.keys)
                  GlacierSegmentedOption(
                    value: label,
                    label: Text(label.t, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
              ],
            ),
          ),
        for (final e in _groups[Sms.callsHere ? _group : 'Messages']!.entries)
          _SoundRow(key: ValueKey((widget.motion, e.key)), sound: e.key, label: e.value.t),
      ],
    );
  }
}

class _SoundRow extends StatefulWidget implements PaneRow {
  const _SoundRow({super.key, required this.sound, required this.label});
  final UiSound sound;
  final String label;

  @override
  State<_SoundRow> createState() => _SoundRowState();
}

class _SoundRowState extends State<_SoundRow> {
  late final _peaks = Sounds.instance.waveform(widget.sound);

  @override
  Widget build(BuildContext context) {
    final s = Sounds.instance;
    final t = context.tokens;
    final sound = widget.sound;
    final enabled = s.enabled(sound);
    final canPlay = sound.loud || s.quiet > 0;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4, horizontal: t.space(2)),
      child: Row(
        children: [
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: s.previewing,
              builder: (context, current, _) {
                final playing = current == sound;
                return GlacierPressable(
                  key: ValueKey('preview-${sound.file}'),
                  semanticLabel: '${playing ? 'Stop'.t : 'Preview'.t} ${widget.label}',
                  onPressed: canPlay ? () => s.preview(sound) : null,
                  builder: (context, state) {
                    final lit = playing || state.pressed;
                    final ink = t.color(lit ? 'app-accent' : 'app-ink-2');
                    return GlacierFocusRing(
                      visible: state.focused,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 46),
                        child: LayoutBuilder(
                          builder: (context, constraints) => Row(
                            children: [
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: lit ? ink.withValues(alpha: .15) : t.color('app-paper-3'),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: AppIcon(
                                    playing ? Lucide.square : Lucide.play,
                                    color: canPlay ? ink : t.color('app-ink-4'),
                                    size: 15,
                                    wash: false,
                                  ),
                                ),
                              ),
                              SizedBox(width: t.space(3)),
                              Expanded(
                                child: Text(
                                  widget.label,
                                  style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color(enabled ? 'app-ink' : 'app-ink-3')),
                                ),
                              ),
                              SizedBox(width: t.space(2)),
                              FutureBuilder<List<double>>(
                                future: _peaks,
                                builder: (context, snapshot) => CustomPaint(
                                  size: Size(math.min(108, constraints.maxWidth * .26), 24),
                                  painter: _Wave(
                                    snapshot.data ?? const [],
                                    ink.withValues(
                                      alpha: lit
                                          ? 1
                                          : enabled && canPlay
                                          ? .55
                                          : .2,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          SizedBox(width: t.space(3)),
          GlacierSwitch(
            key: ValueKey('enable-${sound.file}'),
            size: settingsDesktop(t) ? GlacierSwitchSize.sm : GlacierSwitchSize.md,
            checked: enabled,
            ariaLabel: widget.label,
            onCheckedChange: (v) => s.setEnabled(sound, v),
          ),
        ],
      ),
    );
  }
}

class _Wave extends CustomPainter {
  const _Wave(this.peaks, this.color);
  final List<double> peaks;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;
    final step = size.width / peaks.length;
    final paint = Paint()
      ..color = color
      ..strokeWidth = step * .62
      ..strokeCap = StrokeCap.round;
    final mid = size.height / 2;
    for (var i = 0; i < peaks.length; i++) {
      final x = step * (i + .5), h = math.sqrt(peaks[i]) * (mid - 1);
      canvas.drawLine(Offset(x, mid - h), Offset(x, mid + h), paint);
    }
  }

  @override
  bool shouldRepaint(_Wave old) => old.peaks != peaks || old.color != color;
}
