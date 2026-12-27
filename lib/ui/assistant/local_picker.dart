// Picks and downloads the models Ollama runs on this computer, for the assistant's chat and its settings.
// The list of models and the downloads are in lib/claude/local_models.dart.
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../claude/local_models.dart';
import '../../inbox/inbox.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';

Future<void> showLocalPicker(
  BuildContext context,
  InboxPick pick,
  ModelLibrary library,
) {
  library.refresh();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close'.t,
    barrierColor: context.tokens.sheetScrim,
    pageBuilder: (_, _, _) => SafeArea(
      minimum: const EdgeInsets.all(12),
      child: Center(child: _Picker(pick, library)),
    ),
  );
}

class _Picker extends StatefulWidget {
  const _Picker(this.pick, this.library);
  final InboxPick pick;
  final ModelLibrary library;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  String? confirm;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink'), muted = t.color('app-ink-2');
    final lib = widget.library;
    void close() => Navigator.of(context).pop();
    Widget action(String label, VoidCallback onTap) => GlacierPressable(
      semanticLabel: label,
      onPressed: onTap,
      builder: (_, state) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: t.color(
            state.pressed || state.focused
                ? 'app-paper-3'
                : 'app-paper-2',
          ),
        ),
        child: Text(
          label,
          style: pageText(t, 13, weight: 'semibold', color: ink),
        ),
      ),
    );
    Widget row(LocalModel model) {
      final tag = model.tag;
      final ready = lib.installed.contains(tag);
      final active = tag == lib.pulling;
      final controls = core.screenModelControls(
        ready: ready, active: active, picked: tag == widget.pick.value, checking: lib.checking, confirm: confirm == tag,
      );
      final selected = controls.selected;
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: ink.withValues(alpha: .10))),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    model.name,
                    style: pageText(t, 15, weight: 'semibold', color: ink),
                  ),
                ),
                if (selected)
                  AppIcon(Lucide.check, size: 18, color: ink)
                else if (ready)
                  action('Use'.t, () {
                    widget.pick.pick(tag);
                    close();
                  })
                else if (active)
                  action('Cancel'.t, lib.api.cancel)
                else if (controls.download)
                  action('Download'.t, () => setState(() => confirm = tag)),
              ],
            ),
            const SizedBox(height: 4),
            Text(model.description, style: pageText(t, 13, color: muted)),
            const SizedBox(height: 6),
            Text(
              [
                model.size,
                if (ready) selected ? 'Selected'.t : 'Installed'.t,
                if (active) lib.progress,
              ].join('  ·  '),
              style: pageText(t, 12, weight: 'medium', color: muted),
            ),
            if (controls.confirmation)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    action('Download {size}'.tf({'size': model.size}), () {
                      setState(() => confirm = null);
                      lib.refresh(tag);
                    }),
                    action('Cancel'.t, () => setState(() => confirm = null)),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(maxWidth: 510, maxHeight: 650),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      decoration: BoxDecoration(
        color: t.color('app-paper'),
        borderRadius: BorderRadius.circular(20),
      ),
      child: ListenableBuilder(
        listenable: lib,
        builder: (_, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.pick.title,
                    style: pageText(t, 20, weight: 'semibold', color: ink),
                  ),
                ),
                action('Close'.t, close),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Ollama · Download sizes are estimates. Large models need more RAM.'.t,
              style: pageText(t, 13, color: muted),
            ),
            const SizedBox(height: 12),
            if (lib.error case final message?)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      message,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: pageText(t, 13, color: muted),
                    ),
                  ),
                  action('Retry'.t, () => lib.refresh()),
                ],
              ),
            Expanded(
              child: ListView(children: [for (final m in localModels) row(m)]),
            ),
          ],
        ),
      ),
    );
  }
}
