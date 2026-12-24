import 'package:flutter/material.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:glacier/glacier.dart' show TokenSheet;

import 'color_studies.dart';

/// Keeps the sample account's own bubble choice when returning to Original.
/// Sheet changes also invalidate the preview after Studio's CSS hot reload.
class StudySelection {
  ColorStudy? current;
  AppState? _account;
  String? _previous;
  TokenSheet? _base, _preview;

  void select(ColorStudy? next, AppState app) {
    if (_account != app || next == null) {
      if (_previous case final value?) _account?.setBubble(value);
      _account = null;
      _previous = null;
    }
    if (next != null) {
      _account = app;
      _previous ??= app.bubble;
      app.setBubble('theme');
    }
    current = next;
    _preview = null;
  }

  TokenSheet sheet(TokenSheet base) {
    if (current == null) return base;
    if (_base != base) _preview = null;
    _base = base;
    return _preview ??= current!.apply(base);
  }
}

class StudyPicker extends StatelessWidget {
  const StudyPicker({required this.value, required this.onChanged, super.key});
  final ColorStudy? value;
  final ValueChanged<ColorStudy?> onChanged;

  @override
  Widget build(BuildContext context) {
    final all = [null, ...studies];
    final selected = all.indexOf(value);
    return PopupMenuButton<int>(
      key: const ValueKey('studio-colors'),
      tooltip: 'Color studies',
      initialValue: selected,
      onSelected: (index) => onChanged(all[index]),
      itemBuilder: (_) => [
        for (final (index, study) in all.indexed)
          PopupMenuItem(
            value: index,
            height: 42,
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Text(index == 0 ? '–' : '$index', style: const TextStyle(color: Colors.white60, fontSize: 12)),
                ),
                if (study != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Row(
                      children: [
                        for (final rgb in [study.rail, study.inbox, study.page, study.received, study.sent])
                          Container(color: Color(0xff000000 | rgb), height: 20, width: 10),
                      ],
                    ),
                  )
                else
                  const SizedBox(width: 50, child: Icon(Icons.restore, size: 18)),
                const SizedBox(width: 12),
                Expanded(child: Text(study?.name ?? 'Original', style: const TextStyle(fontSize: 14))),
                if (index == selected) const Icon(Icons.check, size: 16),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.palette_outlined, size: 17),
            if (MediaQuery.sizeOf(context).width > 920) ...[
              const SizedBox(width: 7),
              Text(value == null ? 'Colors' : '$selected · ${value!.name}', style: const TextStyle(fontSize: 13)),
            ],
          ],
        ),
      ),
    );
  }
}
