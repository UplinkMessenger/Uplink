import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' show DraftChanges, draftCanLoad, draftChanges, draftCopyAt;

import '../../art/app_icon.dart';
import '../../kit/graphite.dart';
import '../../l10n/words.dart';
import '../../plugins/portable_sync.dart';
import '../common/common.dart';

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

/// The copy of a draft that what is being written goes on from.
class _Copy {
  _Copy(this.kept);
  DraftCopy? kept;
}

class _SyncedDraftState extends State<SyncedDraft> {
  late PortableSync sync;
  String _account = '', _last = '';
  var _copy = _Copy(null);
  Timer? _timer;

  /// What was written is kept one after the other, as each goes on from the copy before.
  Future<void> _saving = Future.value();

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    sync = widget.sync ?? PortableSync.instance;
    sync.addListener(_updated);
    _last = widget.controller.text;
    _account = sync.account;
    final drafts = sync.draftsFor(widget.chat);
    final at = draftCopyAt(_last, [for (final d in drafts) d.text]);
    _copy = _Copy(at == null ? null : drafts[at]);
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(SyncedDraft oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.chat != widget.chat ||
        !identical(sync, widget.sync ?? PortableSync.instance)) {
      oldWidget.controller.removeListener(_changed);
      // A pending timer and the choice it replaces belong to the old store,
      // even when a replacement store happens to use the same account.
      sync.removeListener(_updated);
      _flush(oldWidget.chat);
      _bind();
    }
  }

  DraftChanges _changes({String? text, bool editing = false}) => draftChanges(
    enabled: sync.enabled(PortableTopic.drafts), same: _account == sync.account,
    editing: editing, changed: text != null && text != _last, empty: (text ?? _last).isEmpty,
  );

  void _updated() {
    if (_changes().reset) {
      _timer?.cancel();
      _timer = null;
      _copy = _Copy(null);
      _account = sync.account;
      _last = widget.controller.text;
    }
    if (mounted) setState(() {});
  }

  void _changed() {
    final plan = _changes(text: widget.controller.text, editing: widget.editing());
    if (plan.remember) _last = widget.controller.text;
    if (plan.wait case final delay?) {
      _timer?.cancel();
      _timer = Timer(Duration(milliseconds: delay), () => _flush(widget.chat));
      setState(() {});
    }
  }

  void _flush(String chat) {
    if (_timer == null) return;
    _timer?.cancel();
    _timer = null;
    if (_changes().save) {
      final (it, owner, text) = (_copy, sync, _last);
      _saving = _saving.then((_) async {
        try {
          it.kept = await owner.saveDraft(chat, text, previous: it.kept);
        } catch (_) {
          // It is still in the composer, and goes with the next change.
        }
      });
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
    if (!_changes(editing: widget.editing()).offer) {
      return const SizedBox.shrink();
    }
    final chat = widget.chat;
    final owner = sync;
    final drafts = sync.draftsFor(chat);
    if (drafts.isEmpty) return const SizedBox.shrink();
    void open() {
      showChoices(
        context,
        title: 'Synced drafts',
        choices: [
          for (final d in drafts) ...[
            Choice(d.text, Lucide.pencil, () {
              if (!mounted || !draftCanLoad(
                enabled: sync.enabled(PortableTopic.drafts),
                same: identical(sync, owner) && chat == widget.chat && _account == sync.account,
                editing: widget.editing(),
                empty: _last.isEmpty,
                stillThere: sync.draftsFor(chat).contains(d),
              )) {
                return;
              }
              _copy = _Copy(d);
              _last = d.text;
              widget.restore(d.text);
              setState(() {});
            }),
            Choice('Discard draft', Lucide.trash2, () {
              if (mounted &&
                  identical(sync, owner) &&
                  chat == widget.chat &&
                  sync.draftsFor(chat).contains(d)) {
                sync.saveDraft(chat, '', previous: d).ignore();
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
