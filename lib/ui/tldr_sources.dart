part of 'tldr_dashboard.dart';

/// Edit only the conversations the person touches. Closing the drawer without
/// saving leaves the recap alone, even if the channel list changed meanwhile.
class _Sources extends StatefulWidget {
  const _Sources({required this.day});
  final TldrDay day;

  @override
  State<_Sources> createState() => _SourcesState();
}

class _SourcesState extends State<_Sources> {
  final _changes = <String, bool>{};
  String _query = '';

  bool _checked(TldrSource source) => _changes[source.id] ?? widget.day.shown(source);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final day = widget.day;
    return ListenableBuilder(listenable: day, builder: (context, _) {
      final items = day.sources.where((s) => s.name.toLowerCase().contains(_query)).toList()
        ..sort((a, b) => a.dm == b.dm ? a.name.toLowerCase().compareTo(b.name.toLowerCase()) : a.dm ? 1 : -1);
      final all = items.every(_checked);
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: t.space(5), vertical: t.space(3)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (day.sources.length > 8 || _query.isNotEmpty) ...[
            GlacierInput(type: GlacierInputType.search, placeholder: 'Search'.t, ariaLabel: 'Search'.t,
                onChange: (value) => setState(() => _query = value.trim().toLowerCase())),
            SizedBox(height: t.space(2)),
          ],
          Flexible(child: items.isEmpty
              ? Padding(padding: EdgeInsets.all(t.space(3)), child: Tr('Nothing found', style: pageText(t, t.fontSize('sm'))))
              : ListView.builder(
                  shrinkWrap: true, primary: false, padding: EdgeInsets.zero, itemCount: items.length,
                  itemBuilder: (context, index) {
                    final source = items[index];
                    return Padding(
                      key: ValueKey('tldr-source-${source.id}'),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: GlacierSwitch(
                        checked: _checked(source),
                        onCheckedChange: (on) => setState(() => _changes[source.id] = on),
                        label: Row(children: [
                          AppIcon(source.dm ? LucideMore.messageCircle : Lucide.hash,
                              size: 16, wash: false, color: t.color('app-ink-3')),
                          SizedBox(width: t.space(2)),
                          Expanded(child: Text(ownWords(source.name.replaceFirst(RegExp(r'^#'), '')),
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink')))),
                        ]),
                      ),
                    );
                  },
                )),
          SizedBox(height: t.space(2)),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            if (items.isNotEmpty)
              Flexible(child: _Action(icon: all ? Lucide.x : Lucide.checkCheck,
                  words: all ? 'Deselect all'.t : 'Select all'.t, onPressed: () => setState(() {
                    for (final source in items) {
                      _changes[source.id] = !all;
                    }
                  })))
            else
              const Spacer(),
            _Pill(key: const ValueKey('tldr-sources-save'), words: 'Save'.t, ink: t.color('app-ink'), primary: true,
                onPressed: () {
                  day.setSources(_changes);
                  Navigator.of(context).pop();
                }),
          ]),
        ]),
      );
    });
  }
}
