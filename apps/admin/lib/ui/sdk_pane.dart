import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/kit/settings_type.dart' show pageText;
import 'package:ghost_messaging/ui/common.dart' show Choice, showChoices, toast;
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/art/lucide.g.dart';

import '../sdk_spaces.dart';
import 'admin_kit.dart';
import 'pane_frame.dart';
import 'space_pane.dart';

/// A space made with the SDK, opened as its owner by the key it was made with: the same people, roles, bans and
/// chat as one of the account's own, and its website's side (who may post, the HTML for a page, the name posts from
/// here go under).
class SdkPane extends StatelessWidget {
  const SdkPane({super.key, required this.entry, required this.onGone});
  final SdkSpace entry;
  final VoidCallback onGone;

  @override
  Widget build(BuildContext context) {
    final room = entry.room();
    return RoomAdmin(
      room: room,
      icon: Lucide.code,
      hue: AdminHues.sdk,
      subtitle: 'Made with the SDK · ${entry.relay ?? Uri.parse(entry.hubUrl).host}',
      posting: [WhoPostsCard(room: room), EmbedCard(link: entry.link), _HereCard(entry: entry, onGone: onGone)],
    );
  }
}

/// How this computer holds the space: the name posts from here go under, and forgetting it here.
class _HereCard extends StatefulWidget {
  const _HereCard({required this.entry, required this.onGone});
  final SdkSpace entry;
  final VoidCallback onGone;

  @override
  State<_HereCard> createState() => _HereCardState();
}

class _HereCardState extends State<_HereCard> {
  late final _as = TextEditingController(text: widget.entry.as);

  @override
  void dispose() {
    _as.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final e = widget.entry;
    return AdminCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AdminCardHead(icon: Lucide.keyRound, hue: AdminHues.sdk, title: 'On this computer', subtitle: 'Opened as the owner, ${e.ownerId.substring(0, 12)}…'),
        Text('Post as', style: pageText(t, t.fontSize('sm'), weight: 'medium')),
        SizedBox(height: t.space(1)),
        Row(children: [
          Expanded(child: GlacierInput(key: const ValueKey('admin-sdk-as'), controller: _as, placeholder: 'Team', ariaLabel: 'Post as', onSubmitted: (_) => _rename())),
          SizedBox(width: t.space(2)),
          AdminButton(label: 'Save', onPressed: _rename),
        ]),
        SizedBox(height: t.space(4)),
        const AdminNote('The owner\'s key is kept in a file in Uplink Admin\'s folder that only you can read. Forgetting the space here takes it off this computer; the space and everything in it go on.', icon: Lucide.lock),
        SizedBox(height: t.space(3)),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AdminButton(
            key: const ValueKey('admin-sdk-forget'),
            label: 'Forget on this computer',
            icon: Lucide.trash2,
            hue: AdminHues.danger,
            onPressed: () => unawaited(showChoices(context, title: 'Forget ${e.space.name} on this computer? Keep its key somewhere else first if you want it back.', choices: [
              Choice('Forget', Lucide.trash2, () async {
                await SdkSpaces.instance.remove(e.id);
                widget.onGone();
              }, danger: true),
            ])),
          ),
        ),
      ]),
    );
  }

  Future<void> _rename() async {
    await SdkSpaces.instance.rename(widget.entry.id, _as.text);
    if (mounted) toast(context, 'Posts from here go under ${widget.entry.as}');
  }
}

/// Adding a space made with the SDK, by its link and its owner's key.
class AddSdkPane extends StatefulWidget {
  const AddSdkPane({super.key, required this.onAdded});
  final ValueChanged<String> onAdded;

  @override
  State<AddSdkPane> createState() => _AddSdkPaneState();
}

class _AddSdkPaneState extends State<AddSdkPane> {
  final _link = TextEditingController(), _key = TextEditingController(), _as = TextEditingController(text: 'Team'), _hub = TextEditingController();
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_link, _key, _as, _hub]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _add() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final id = await SdkSpaces.instance.add(_link.text, _key.text, as: _as.text, hub: _hub.text);
      _key.clear();
      widget.onAdded(id);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _problem = '${e.message}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget label(String words) => Padding(padding: EdgeInsets.only(top: t.space(4), bottom: t.space(1)), child: Text(words, style: pageText(t, t.fontSize('sm'), weight: 'medium')));
    return ListView(
      padding: EdgeInsets.all(t.space(6)),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const AdminPlaceHead(icon: Lucide.plus, hue: AdminHues.sdk, title: 'Add a space by its link', hint: 'A space a website made with the SDK: its chat, its people and its bans, looked after here.'),
              AdminCard(
                hue: AdminHues.sdk,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  label('The space\'s link'),
                  GlacierInput(key: const ValueKey('admin-add-link'), controller: _link, placeholder: 'https://satellite.im/join/#…', ariaLabel: 'The space\'s link', autoCorrect: false),
                  label('The owner\'s key'),
                  GlacierInput(key: const ValueKey('admin-add-key'), controller: _key, type: GlacierInputType.password, placeholder: '64 hex digits', ariaLabel: 'The owner\'s key', autoCorrect: false, onSubmitted: (_) => _add()),
                  SizedBox(height: t.space(1)),
                  const AdminNote('The key the space was made with (new Keys() in the SDK, or the dashboard\'s). It stays on this computer.'),
                  label('Post as'),
                  GlacierInput(key: const ValueKey('admin-add-as'), controller: _as, placeholder: 'Team', ariaLabel: 'Post as'),
                  label('Relay (only if the link names none and the space isn\'t on Uplink\'s)'),
                  GlacierInput(key: const ValueKey('admin-add-hub'), controller: _hub, placeholder: sdkDefaultHub, ariaLabel: 'Relay', autoCorrect: false),
                  if (_problem != null) ...[
                    SizedBox(height: t.space(3)),
                    AdminNote(_problem!, icon: Lucide.ban, hue: AdminHues.danger),
                  ],
                  SizedBox(height: t.space(5)),
                  Align(alignment: AlignmentDirectional.centerEnd, child: AdminButton(key: const ValueKey('admin-add-go'), label: _busy ? 'Adding…' : 'Add space', icon: Lucide.plus, filled: true, hue: AdminHues.sdk, onPressed: _busy ? null : _add)),
                ]),
              ),
            ]),
          ),
        ),
      ],
    );
  }
}
