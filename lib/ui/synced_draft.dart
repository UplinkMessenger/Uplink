import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../kit/graphite.dart';
import '../l10n/words.dart';
import '../plugins/portable_sync.dart';
import 'common.dart';

/// A remote draft never replaces typed text, or sends a typing signal.
/// Loading a copy is explicit, especially after a concurrent edit.
class SyncedDraft extends StatefulWidget {
  const SyncedDraft({
    super.key,
    required this.chat,
    required this.controller,
    required this.editing,
    required this.restore,
    this.sync,
  });
  final String chat;
  final TextEditingController controller;
  final bool Function() editing;
  final ValueChanged<String> restore;
  final PortableSync? sync;

  @override
  State<SyncedDraft> createState() => _SyncedDraftState();
}

class _SyncedDraftState extends State<SyncedDraft> {
  PortableSync get sync => widget.sync ?? PortableSync.instance;
  String _account = '', _last = '';
  DraftCopy? _loaded;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _bind();
    sync.addListener(_updated);
  }

  void _bind() {
    _last = widget.controller.text;
    _account = sync.account;
    _loaded = sync
        .draftsFor(widget.chat)
        .where((d) => d.text == _last)
        .firstOrNull;
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(SyncedDraft oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.chat != widget.chat) {
      oldWidget.controller.removeListener(_changed);
      _flush(oldWidget.chat);
      _bind();
    }
  }

  void _updated() {
    if (_account != sync.account || !sync.enabled(PortableTopic.drafts)) {
      _timer?.cancel();
      _timer = null;
      _loaded = null;
      _account = sync.account;
      _last = widget.controller.text;
    }
    if (mounted) setState(() {});
  }

  void _changed() {
    if (widget.editing() || widget.controller.text == _last) return;
    _last = widget.controller.text;
    if (!sync.enabled(PortableTopic.drafts) || _account != sync.account) return;
    _timer?.cancel();
    _timer = Timer(
      Duration(milliseconds: _last.isEmpty ? 0 : 450),
      () => _flush(widget.chat),
    );
    setState(() {});
  }

  void _flush(String chat) {
    if (_timer == null) return;
    _timer?.cancel();
    _timer = null;
    if (_account == sync.account && sync.enabled(PortableTopic.drafts)) {
      _loaded = sync.saveDraft(chat, _last, previous: _loaded);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    sync.removeListener(_updated);
    _flush(widget.chat);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!sync.enabled(PortableTopic.drafts) ||
        widget.editing() ||
        _last.isNotEmpty) {
      return const SizedBox.shrink();
    }
    final chat = widget.chat;
    final drafts = sync.draftsFor(chat);
    if (drafts.isEmpty) return const SizedBox.shrink();
    void open() {
      showChoices(
        context,
        title: 'Synced drafts',
        choices: [
          for (final d in drafts) ...[
            Choice(d.text, Lucide.pencil, () {
              if (!mounted ||
                  widget.editing() ||
                  _last.isNotEmpty ||
                  chat != widget.chat ||
                  !sync.draftsFor(chat).contains(d)) {
                return;
              }
              _loaded = d;
              _last = d.text;
              widget.restore(d.text);
              setState(() {});
            }),
            Choice('Discard draft', Lucide.trash2, () {
              if (mounted &&
                  chat == widget.chat &&
                  sync.draftsFor(chat).contains(d)) {
                sync.saveDraft(chat, '', previous: d);
              }
            }, danger: true),
          ],
        ],
      );
    }

    return GlacierPressable(
      haptic: null,
      onPressed: open,
      onLongPress: context.tokens.desktopMenus ? open : null,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('Resume a synced draft'.t),
        ),
      ),
    );
  }
}
