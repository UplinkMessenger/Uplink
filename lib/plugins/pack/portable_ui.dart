import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'checked.dart';

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../ui/common/common.dart' show GhostPage, Choice, showChoices;
import '../../voice/soundboard.dart';
import '../../voice/spotify_queue.dart';
import 'call_media.dart';
import 'format.dart' show PackProgram;

/// Message content stays intact. The attribution, layout and typography
/// belong to the app, including when a computed detail contains a URL.
class PortableCard extends StatelessWidget {
  const PortableCard({super.key, required this.name, required this.detail});
  final String name, detail;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      margin: EdgeInsets.only(top: t.space(1)),
      padding: EdgeInsets.all(t.space(3)),
      decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('md'))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2')),
          ),
          Text(
            detail,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: pageText(t, t.fontSize('sm'), weight: 'semibold'),
          ),
        ],
      ),
    );
  }
}

/// Without a host callback this is an isolated preview in the review,
/// submission and development screens. It cannot copy to the real clipboard.
class PortableToolPage extends StatefulWidget {
  const PortableToolPage({super.key, required this.pack, this.active, this.copy, this.media, this.openUsernames});

  /// Supplied by a verified installation only. The destination replaces this
  /// tool on its route, with no result channel back to the pack.
  final Widget Function(String name, bool Function() stillAllowed)? openUsernames;
  final CallMediaGrant? media;
  final PluginPack pack;
  final bool Function()? active;
  final ValueChanged<String>? copy;

  @override
  State<PortableToolPage> createState() => _PortableToolPageState();
}

/// A mirror of this one page. Close it and its typed fields go with it.
class _Page {
  _Page(PluginPack pack) : tool = pack.tool!, _program = PackProgram.of(pack) {
    _update();
  }
  final PluginTool tool;
  final PackProgram _program;
  core.PackPage? _view;
  core.PackPlayer? _player;

  void _update({core.PackField? edit, int? press}) {
    core.PackPage? ask(Uint8List? bytes) => core.packPage(
      digest: _program.digest,
      package: bytes,
      kept: _view?.kept ?? const [],
      edit: edit,
      press: press,
      player: _player,
    );
    _view = _program.read(ask);
  }

  void updateMusic(MusicSnapshot s) {
    final next = (title: s.title, artist: s.artist, playing: s.playing, live: s.live, waiting: s.waiting);
    if (next == _player) return;
    _player = next;
    _update();
  }

  void edit(String key, String value) => _update(edit: (name: key, value: value));
  String? press(int index) {
    _update(press: index);
    return _view?.copy;
  }

  String preview(int index) => _view?.previews[index] ?? '';
  Map<String, String> get lines => {for (final line in _view?.lines ?? const <core.PackField>[]) line.name: line.value};
}

class _PortableToolPageState extends State<PortableToolPage> {
  late final session = _Page(widget.pack);
  String? preview;
  bool get active => widget.active?.call() ?? true;

  String? notice;
  String _username = '';
  Widget? _directory;
  AppState? _app;
  String? _account;
  bool _expired = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.openUsernames == null) return;
    final app = AppState.of(context);
    _app ??= app;
    _account ??= app.choice('acct_address', '');
    if (!identical(app, _app) || _account != app.choice('acct_address', '')) _expired = true;
  }

  void _openUsernames() {
    final open = widget.openUsernames;
    if (open == null || !active || _directory != null || widget.active == null) return;
    final app = AppState.of(context);
    bool allowed() => mounted && !_expired && active && identical(app, _app) && _account == app.choice('acct_address', '');
    if (!allowed()) return;
    // Pass only what the person typed, never a computed line or plugin state.
    final page = open(_username, allowed);
    setState(() => _directory = page);
  }

  bool busy = false;
  Listenable? _changes;
  core.PackPreviewState _preview = (playing: true, queue: const []);

  void _previewPress(core.PackPreviewPress press, [String? track]) {
    _preview = core.packHostPreview(before: _preview, press: press, track: track, limit: songsMost);
  }

  @override
  void initState() {
    super.initState();
    _changes = widget.media?.changes;
    _changes?.addListener(_changed);
  }

  final _edits = <String, String>{};

  // Keep just the latest value for each field until the preview is due or a button uses it.
  void _edit(String key, String text) {
    if (session.tool.usernameInput == key) _username = text;
    if (_edits.isEmpty) {
      WidgetsBinding.instance.scheduleFrameCallback((_) {
        if (mounted && _edits.isNotEmpty) setState(_apply);
      });
    }
    _edits[key] = text;
  }

  void _apply() {
    if (active) _edits.forEach(session.edit);
    _edits.clear();
    preview = null;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _edits.clear();
    _changes?.removeListener(_changed);
    super.dispose();
  }

  MusicSnapshot get snapshot =>
      widget.media?.snapshot ??
      MusicSnapshot(
        title: 'Studio session',
        artist: 'Sample artist',
        live: true,
        playing: _preview.playing,
        waiting: _preview.queue.length,
      );

  Future<void> _request(Future<String?> Function() request, String success) async {
    if (!mounted || !core.packHostPlayback(active, busy)) return;
    setState(() {
      busy = true;
      notice = null;
    });
    String? why;
    try {
      why = await request();
    } catch (_) {
      why = 'The call could not complete this action.';
    }
    if (mounted) {
      setState(() {
        busy = false;
        notice = why ?? success;
      });
    }
  }

  void _enqueue(int index, String shown) {
    if (_edits.isNotEmpty) setState(_apply);
    final grant = widget.media;
    final plan = core.packHostEnqueue(active: active, busy: busy, preview: session.preview(index), shown: shown, live: grant != null);
    switch (plan.step) {
      case core.PackQueueStep.stale:
        return;
      case core.PackQueueStep.invalid:
        setState(() => notice = pasteASong);
      case core.PackQueueStep.preview:
        setState(() {
          _previewPress(core.PackPreviewPress.add, plan.track);
          notice = 'Queue preview only';
        });
      case core.PackQueueStep.send:
        _request(() => grant!.add(shown), 'Added to the shared queue');
    }
  }

  void _confirmSharing(CallMediaGrant grant) {
    if (!core.packHostPlayback(grant.canStart, busy)) return;
    showChoices(
      context,
      title: 'Share Spotify audio with this call?',
      choices: [
        Choice(
          'Start sharing',
          Lucide.play,
          () {
            if (mounted && grant.canStart) _request(grant.start, 'Sharing Spotify audio until you stop or leave');
          },
          hint: 'People in the call will hear the Spotify app on this computer and speakers can control playback.',
        ),
        Choice('Cancel', Lucide.x, () {}),
      ],
    );
  }

  Widget _control(String label, LucideIcon icon, VoidCallback onPress, {String? key, bool pad = false}) {
    final t = context.tokens;
    return GlacierPressable(
      key: key == null ? null : ValueKey(key),
      semanticLabel: label,
      onPressed: onPress,
      builder: (context, state) => Container(
        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(pad ? 4 : 3)),
        decoration: BoxDecoration(
          color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
          borderRadius: BorderRadius.circular(t.radius('lg')),
          border: Border.all(color: t.color('app-ink').withValues(alpha: state.pressed ? 0.28 : 0.08)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: pad ? 20 : 16, color: t.color('app-ink')),
            SizedBox(width: t.space(2)),
            Flexible(
              child: Text(label, style: pageText(t, t.fontSize('sm'), weight: 'semibold')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pads() {
    final t = context.tokens;
    final grant = widget.media;
    final pads = session.tool.pads;
    final gap = t.space(2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: t.space(4)),
        Text(
          grant == null ? 'Sound preview · only on this device' : 'Play for the call',
          style: pageText(t, t.fontSize('md'), weight: 'semibold'),
        ),
        SizedBox(height: gap),
        LayoutBuilder(
          builder: (context, box) {
            final columns = box.maxWidth < 290
                ? 1
                : box.maxWidth < 490
                ? 2
                : 3;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (index, pad) in pads.indexed)
                  SizedBox(
                    width: (box.maxWidth - (columns - 1) * gap) / columns,
                    child: _control(
                      pad.label,
                      Lucide.megaphone,
                      () {
                        if (!active) return;
                        if (grant == null) {
                          Soundboard.instance.audition(pad);
                          setState(() => notice = 'Local preview · ${pad.label}');
                        } else {
                          final problem = grant.pad(index);
                          setState(() => notice = problem ?? 'Played ${pad.label}');
                        }
                      },
                      key: 'tool-pad-$index',
                      pad: true,
                    ),
                  ),
              ],
            );
          },
        ),
        if (grant != null) ...[
          SizedBox(height: gap),
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              _control(grant.quiet ? 'Unmute sounds here' : 'Mute sounds here', Lucide.megaphone, grant.mutePads),
              _control('−', Lucide.megaphone, () => grant.changeSoundVolume(-10)),
              Text('${grant.soundVolume}%', style: pageText(t, t.fontSize('sm'))),
              _control('+', Lucide.megaphone, () => grant.changeSoundVolume(10)),
            ],
          ),
        ],
      ],
    );
  }

  Widget _music() {
    final grant = widget.media;
    final t = context.tokens;
    final sound = snapshot;
    final attached = sound.live ? grant : null;
    final queue = attached?.queue ?? const <QueuedSong>[];
    final controls = core.packHostControls(live: sound.live, choose: attached?.canChoose, mine: attached?.mine ?? false, waiting: queue.length);
    final caption = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'));
    final gap = t.space(2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: t.space(4)),
        Text(
          grant == null ? 'Spotify · queue preview' : 'Spotify · shared queue',
          style: pageText(t, t.fontSize('md'), weight: 'semibold'),
        ),
        SizedBox(height: gap),
        if (sound.live) ...[
          Text(
            sound.title.isEmpty
                ? 'Waiting for a song'
                : [sound.title, if (sound.artist.isNotEmpty) sound.artist].join(' · '),
            style: caption,
          ),
          SizedBox(height: gap),
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              if (controls.choose) ...[
                _control(sound.playing ? 'Pause' : 'Play', sound.playing ? Lucide.pause : Lucide.play, () {
                  if (grant == null) {
                    setState(() => _previewPress(core.PackPreviewPress.toggle));
                  } else {
                    grant.toggle();
                  }
                }),
                _control('Skip', Lucide.play, () {
                  if (grant == null) {
                    setState(() => _previewPress(core.PackPreviewPress.skip));
                  } else {
                    grant.skip();
                  }
                }),
              ],
              if (grant != null) ...[
                _control('−', Lucide.megaphone, () => grant.changeVolume(-10)),
                Text('${grant.volume}%', style: caption),
                _control('+', Lucide.megaphone, () => grant.changeVolume(10)),
                if (controls.stop) _control('Stop sharing', Lucide.x, grant.stop),
              ],
            ],
          ),
          if (controls.warn)
            Text('Only people with permission to speak can choose music.', style: caption),
          if (grant == null)
            for (final (i, id) in _preview.queue.indexed) Text('${i + 1}. $id', style: caption)
          else
            for (final (i, song) in queue.indexed)
              Padding(
                padding: EdgeInsets.only(top: gap),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${i + 1}. ${song.song.shown}',
                        style: caption,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (controls.liftFrom case final first? when i >= first) _control('Up', Lucide.chevronUp, () => grant.moveUp(song)),
                    if (grant.mayRemove(song)) _control('Remove', Lucide.x, () => grant.remove(song)),
                  ],
                ),
              ),
        ] else if (grant != null && grant.canStart) ...[
          Text(
            'Starting shares audio from the Spotify app on this computer with the call. Only share music you have permission to share.',
            style: caption,
          ),
          SizedBox(height: gap),
          _control('Start sharing Spotify', Lucide.play, () => _confirmSharing(grant), key: 'call-music-start'),
        ] else
          Text('Waiting for someone with a supported desktop player to start sharing.', style: caption),
      ],
    );
  }

  void _press(int index) {
    if (!active) return setState(() {});
    if (_edits.isNotEmpty) _apply();
    final text = session.press(index);
    if (text != null) widget.copy?.call(text);
    setState(() => preview = widget.copy == null ? text : null);
  }

  @override
  Widget build(BuildContext context) {
    if (_directory case final page? when !_expired && active) return page;
    final t = context.tokens;
    final tool = session.tool;
    if (tool.music != null && active) session.updateMusic(snapshot);
    final queueValues = {
      for (final (i, b) in tool.buttons.indexed)
        if (b.enqueue) i: session.preview(i),
    };
    final caption = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'));
    final value = pageText(t, t.fontSize('md'), weight: 'semibold');
    return GhostPage(
      title: widget.pack.name,
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: EdgeInsets.all(t.space(4)),
            children: [
              if (_expired || !active)
                Text('This plugin is no longer active.'.t, style: caption)
              else ...[
                Text(
                  tool.usernameInput != null
                      ? widget.openUsernames == null
                            ? 'Preview only. Username lookup requires an approved plugin.'.t
                            : 'Uplink checks availability. This plugin receives no results.'.t
                      : tool.usesCall
                      ? widget.media == null
                            ? 'Preview only. Music uses sample data and sounds play locally.'
                            : 'Controls for this call. Closing the page clears the fields. Music continues until stopped.'
                      : widget.copy == null
                      ? 'Preview only. Copy buttons show the result here.'.t
                      : 'This plugin uses only what you enter here. Close it to clear the values.'.t,
                  style: caption,
                ),
                if (tool.pads.isNotEmpty) _pads(),
                if (tool.music != null) _music(),
                if (notice != null || busy)
                  Padding(
                    padding: EdgeInsets.only(top: t.space(2)),
                    child: Semantics(liveRegion: true, child: Text(busy ? 'Working…' : notice!, style: caption)),
                  ),
                for (final field in tool.inputs.entries) ...[
                  SizedBox(height: t.space(4)),
                  Text(field.key == tool.usernameInput ? 'Username'.t : field.value, style: value),
                  SizedBox(height: t.space(1)),
                  GlacierInput(
                    key: ValueKey('tool-input-${field.key}'),
                    ariaLabel: field.key == tool.usernameInput ? 'Username'.t : field.value,
                    autoCorrect: false,
                    maxLength: ToolSession.inputLimit,
                    onChange: (text) => _edit(field.key, text),
                  ),
                ],
                SizedBox(height: t.space(4)),
                if (tool.lines.isNotEmpty)
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
                    decoration: BoxDecoration(
                      color: t.color('app-paper-2'),
                      borderRadius: BorderRadius.circular(t.radius('lg')),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final line in session.lines.entries)
                          Padding(
                            padding: EdgeInsets.symmetric(vertical: t.space(2)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(line.key, style: caption),
                                Text(line.value, style: value),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                for (final (index, button) in tool.buttons.indexed)
                  Padding(
                    padding: EdgeInsets.only(top: t.space(2)),
                    child: GlacierPressable(
                      key: ValueKey('tool-button-$index'),
                      onPressed: () => button.enqueue ? _enqueue(index, queueValues[index]!) : _press(index),
                      builder: (context, state) => Container(
                        padding: EdgeInsets.all(t.space(3)),
                        decoration: BoxDecoration(
                          color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
                          borderRadius: BorderRadius.circular(t.radius('md')),
                        ),
                        child: Row(
                          children: [
                            AppIcon(
                              button.target == null ? Lucide.copy : Lucide.play,
                              size: 18,
                              color: t.color('app-ink'),
                            ),
                            SizedBox(width: t.space(2)),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(button.label, style: value),
                                  if (button.enqueue) ...[
                                    Text('Add to shared Spotify queue', style: caption),
                                    Text(
                                      songIn(queueValues[index]!).id ?? 'Enter a Spotify track link',
                                      style: caption,
                                      textDirection: TextDirection.ltr,
                                    ),
                                  ],
                                  if (button.target == null && widget.copy != null) ...[
                                    Text('Copies to clipboard'.t, style: caption),
                                    Text(session.preview(index), style: caption, textDirection: TextDirection.ltr),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (tool.usernameInput != null && widget.openUsernames != null)
                  Padding(
                    padding: EdgeInsets.only(top: t.space(3)),
                    child: _control('Look up in Uplink'.t, Lucide.search, _openUsernames, key: 'tool-username-open'),
                  ),
                if (preview != null) PortableCard(name: 'Clipboard preview'.t, detail: preview!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
