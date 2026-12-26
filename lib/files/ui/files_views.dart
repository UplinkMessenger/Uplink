// The three ways to see a drive (Column, Grid and Activity), the switch between them and the folder trail above.
// Part of lib/files/ui/files_screen.dart, which keeps the state.
part of 'files_screen.dart';

enum _FilesView {
  columns('Column', Lucide.panelLeft),
  grid('Grid', Lucide.layoutGrid),
  activity('Activity', Lucide.clock);

  const _FilesView(this.label, this.icon);
  final String label;
  final LucideIcon icon;
}

class _ViewSwitcher extends StatelessWidget {
  const _ViewSwitcher({required this.view, required this.onChanged});

  final _FilesView view;
  final ValueChanged<_FilesView> onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth - 10) / 3;
      return GlacierSegmentedControl(
        key: const ValueKey('files-view'),
        size: GlacierSegmentedSize.md,
        ariaLabel: 'File view'.t,
        fullWidth: true,
        value: view.name,
        onValueChange: (v) => onChanged(_FilesView.values.byName(v)),
        options: [
          for (final mode in _FilesView.values)
            GlacierSegmentedOption(
              value: mode.name,
              label: Semantics(
                label: mode.label.t,
                excludeSemantics: true,
                child: SizedBox(
                  width: width - 10,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (width >= 123) ...[
                          AppIcon(mode.icon, size: 16, wash: false).onActivation(context, ControlEffect.fileMode, mode == view),
                          const SizedBox(width: 6),
                        ],
                        Text(mode.label.t),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

// Consecutive uploads by the same person in the same folder share an event header. Limit the number of
// cards per event so one large upload doesn't build thousands of children in a single list item.
typedef _UploadGroup = ({SpaceFile first, SpaceFile? second, bool startsDay});

List<_UploadGroup> _groupUploads(List<SpaceFile> files) {
  final groups = <_UploadGroup>[];
  for (var i = 0; i < files.length; i++) {
    final first = files[i];
    final startsDay = i == 0 || !_sameDay(files[i - 1].when, first.when);
    SpaceFile? second;
    if (i + 1 < files.length) {
      final next = files[i + 1];
      if (first.by == next.by && first.folder == next.folder && _sameDay(first.when, next.when)) {
        second = next;
        i++;
      }
    }
    groups.add((first: first, second: second, startsDay: startsDay));
  }
  return groups;
}

extension _FileViews on _FilesSpaceScreenState {
  // The top-level folders serve as filters in the gallery and in place of Activity's rail on phones.
  // Deeper down, show the path and keep child folders in the scrolling content.
  bool _showTabs(_FilesView view, bool narrow, bool searching) =>
      !_hasSidebar &&
      !searching &&
      _neighbors.isNotEmpty &&
      SpaceFile.folderNames(_folder).length <= 1 &&
      (view == _FilesView.grid || (view == _FilesView.activity && narrow));

  Widget _folderTrail(Tokens t, _FilesView view, bool tabs) {
    final folder = _folder;
    final paths = tabs
        ? _neighbors
        : folder == null
        ? const <String>[]
        : SpaceFile.folderLine(folder);
    return SizedBox(
      height: t.lenOf('2.5rem'),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        primary: false,
        padding: EdgeInsets.zero,
        itemCount: paths.length + 1 + (_kind == null ? 0 : 1),
        itemBuilder: (context, index) {
          if (index == 0) {
            return _FolderChip(
              key: const ValueKey('folder-all'),
              label: view == _FilesView.activity
                  ? 'Recent files'
                  : tabs || _mine
                  ? 'All files'
                  : 'Files',
              chosen: folder == null && _kind == null,
              icon: view == _FilesView.activity
                  ? Lucide.clock
                  : tabs
                  ? Lucide.layoutGrid
                  : Lucide.folder,
              onPressed: () => _go(null),
            );
          }
          final kind = _kind;
          if (kind != null) {
            return _FolderChip(key: const ValueKey('files-type-clear'), label: kind.plural, icon: Lucide.x, chosen: true, onPressed: () => _go(null));
          }
          final path = paths[index - 1];
          final active = path == folder;
          final chip = _FolderChip(
            key: ValueKey(tabs && !active ? 'folder-tile-$path' : 'crumb-$path'),
            label: SpaceFile.folderName(path),
            chosen: active,
            icon: active ? Lucide.folderOpen : Lucide.folder,
            onPressed: () => _go(path),
            onLongPress: () => _folderMenu(path),
          );
          if (tabs) return chip;
          return Row(
            children: [
              AppIcon(Lucide.chevronRight, size: 14, color: t.color('app-ink-3'), wash: false),
              chip,
            ],
          );
        },
      ),
    );
  }

  Widget _noItems(Tokens t, bool searching) => Center(
    child: Padding(
      padding: EdgeInsets.all(t.space(3)),
      child: Text(
        searching
            ? 'Nothing here matches "$_query".'
            : _kind != null
            ? 'No files of this type.'
            : _driveRoot
            ? 'No files yet'
            : _folder == null
            ? 'No files at the top of the space. Add files while it is shown and they go here.'
            : 'This folder is empty. Add files or folders while it is open and they go in it.',
        textAlign: TextAlign.center,
        style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')),
      ),
    ),
  );

  FolderRow _folderRow(FilesSpace space, String path, {bool searching = false, bool selected = false}) => FolderRow(
    key: ValueKey('folder-$path'),
    name: SpaceFile.folderName(path),
    holds: _holds(space, path),
    where: searching ? folderWhere(path) : null,
    selected: selected,
    onPressed: () => _go(path),
    onMenu: () => _folderMenu(path),
  );

  Widget _columns(Tokens t, FilesSpace space, bool searching, double bottom) {
    final here = _folder;
    final parent = here == null ? null : SpaceFile.folderParent(here);
    final sidebar = _hasSidebar && !searching;
    final children = here != null && !searching ? _subfolders : const <String>[];
    final requested = space.files[_selectedId];
    final selected = requested != null && (searching || _kind != null ? _sorted.contains(requested) : _driveRoot || requested.folder == here)
        ? requested
        : _sorted.firstOrNull;
    if ((sidebar ? children : _neighbors).isEmpty && selected == null) return _noItems(t, searching);
    return LayoutBuilder(
      builder: (context, box) {
        final stacked = box.maxWidth < (sidebar ? 560 : 740);
        final preview = selected != null && (!stacked || box.maxHeight >= 300);
        final rule = BorderSide(color: t.color('app-rule'), width: t.len('glacier-hairline'));
        final panes = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!sidebar && _neighbors.isNotEmpty)
              Expanded(
                flex: 26,
                child: _BrowserPane(
                  title: searching || parent == null ? 'Folders' : SpaceFile.folderName(parent),
                  child: ListView.builder(
                    key: const PageStorageKey('files-folders'),
                    primary: false,
                    padding: EdgeInsets.only(bottom: bottom),
                    itemCount: _neighbors.length,
                    itemBuilder: (context, i) {
                      final path = _neighbors[i];
                      return _folderRow(space, path, searching: searching, selected: path == here);
                    },
                  ),
                ),
              ),
            Expanded(
              flex: 32,
              child: _BrowserPane(
                title:
                    _kind?.plural ??
                    (searching
                        ? 'Files'
                        : here == null
                        ? (_driveRoot ? 'All files' : 'Top level')
                        : SpaceFile.folderName(here)),
                menu: here == null || searching || box.maxWidth >= 700 ? null : () => _folderMenu(here),
                child: children.isEmpty && _sorted.isEmpty
                    ? SingleChildScrollView(child: _noItems(t, searching))
                    : TravelScope(child: GlideScope(whole: true, group: (here, _kind, searching), order: [for (final path in children) path, for (final file in _sorted) file.id], child: ListView.builder(
                        key: const ValueKey('files-list'),
                        primary: false,
                        padding: EdgeInsets.only(bottom: bottom),
                        itemCount: children.length + _sorted.length,
                        itemBuilder: (context, i) {
                          if (i < children.length) return GlideRow(id: children[i], child: _folderRow(space, children[i]));
                          final file = _sorted[i - children.length];
                          final active = preview && file.id == selected.id;
                          return GlideRow(id: file.id, child: FileRow(
                            key: ValueKey('file-${file.id}'),
                            file: file,
                            store: _store,
                            selected: active,
                            showFolder: searching || _driveRoot,
                            onPressed: () => !preview || active ? _openFile(file) : _selectFile(file),
                            onMenu: () => _menu(file),
                          ));
                        },
                      ))),
              ),
            ),
          ],
        );
        if (!preview) return panes;
        final inspector = Container(
          key: const ValueKey('files-inspector'),
          decoration: stacked ? BoxDecoration(border: Border(top: rule)) : null,
          // The next file's preview comes from the way you went down or up the list.
          child: Passage(place: selected.id, at: _sorted.indexOf(selected), axis: Axis.vertical, reach: 12, child: _inspector(t, selected, stacked, bottom, box.maxHeight)),
        );
        return stacked
            ? Column(
                children: [
                  Expanded(child: panes),
                  Expanded(child: inspector),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 56, child: panes),
                  Expanded(flex: 44, child: inspector),
                ],
              );
      },
    );
  }

  Widget _inspector(Tokens t, SpaceFile f, bool stacked, double bottom, double height) {
    final author = _mine ? 'You' : fileWho(f);
    final folder = f.folder;
    final location = folder == null ? _c.name : folderWhere(folder);
    void save() => fileAction(context, _c, f, _store, (path) => FilePlatform.save(path, f.name, f.mime), doneWords: true);
    void share() => shareAsLink(context, _c, [f], store: _store, title: f.name);
    final muted = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'));
    final ink = pageText(t, t.fontSize('sm'), color: t.color('app-ink'));
    Widget property(String label, Widget value) => Padding(
      padding: EdgeInsets.only(top: t.space(2)),
      child: Row(
        children: [
          if (!stacked)
            SizedBox(
              width: t.lenOf('5.5rem'),
              child: Text(label, style: muted),
            ),
          Expanded(child: value),
        ],
      ),
    );
    final image = GlacierPressable(
      key: ValueKey('preview-${f.id}'),
      onPressed: () => _openFile(f),
      onLongPress: () => _menu(f),
      semanticLabel: 'Open ${f.name}',
      builder: (context, state) => ClipRRect(
        borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : t.radius('lg')),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (f.kind == FileKind.image && FileKind.drawsAsPicture(f.name, f.mime))
              InspectorPicture(key: ValueKey((f.id, f.name)), channel: _c, file: f, store: _store)
            else
              FileTilePicture(file: f),
            PositionedDirectional(
              top: 8,
              end: 8,
              child: _Corner(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: AppIcon(Lucide.maximize, size: 15, color: t.color(state.pressed ? 'app-accent' : 'app-ink')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          f.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: pageText(t, t.fontSize(stacked ? 'md' : 'lg'), weight: 'semibold'),
        ),
        SizedBox(height: t.space(1)),
        Text([f.kind.label, fileSize(f.size), if (_store.downloading(f) == null && _store.cachedSeen(f) != null) 'On this device'.t].join(' · '), style: muted),
        SizedBox(height: t.space(2)),
        LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              if (FilePlatform.canSave)
                if (box.maxWidth >= 201)
                  Flexible(
                    child: _ToolButton(icon: LucideMore.download, label: saveFileLabel, onPressed: save),
                  )
                else
                  IconTap(icon: LucideMore.download, label: saveFileLabel, box: 38, size: 18, onPressed: save),
              if (box.maxWidth >= 266) ...[
                SizedBox(width: t.space(2)),
                Flexible(
                  child: _ToolButton(icon: Lucide.link, label: 'Share', semanticLabel: 'Share as a link', onPressed: share),
                ),
              ] else
                IconTap(icon: Lucide.link, label: 'Share as a link', box: 38, size: 18, onPressed: share),
              IconTap(icon: Lucide.ellipsis, label: 'More for ${f.name}', box: 38, size: 18, onPressed: () => _menu(f)),
            ],
          ),
        ),
        if (!stacked) ...[SizedBox(height: t.space(3)), Container(height: t.len('glacier-hairline'), color: t.color('app-rule'))],
        property(
          'Added by',
          Row(
            children: [
              _Author(file: f, name: author, size: 20),
              SizedBox(width: t.space(2)),
              Expanded(
                child: Text(author, style: ink, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
        property('Added', Text(messageWhen(f.when), style: ink)),
        property(
          'Location',
          GlacierPressable(
            semanticLabel: 'Open $location',
            onPressed: () => _go(folder),
            builder: (context, state) => Row(
              children: [
                AppIcon(Lucide.folder, size: 16, color: t.color('app-ink-2')),
                SizedBox(width: t.space(2)),
                Expanded(
                  child: Text(
                    location,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final gap = t.space(stacked ? 3 : 4);
    return SingleChildScrollView(
      key: PageStorageKey('inspector-${f.id}'),
      primary: false,
      padding: EdgeInsetsDirectional.fromSTEB(gap, gap, gap, gap + bottom),
      child: stacked
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 43,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: (height / 2 - 2 * gap - bottom).clamp(80, double.infinity)),
                    child: AspectRatio(aspectRatio: 1, child: image),
                  ),
                ),
                SizedBox(width: gap),
                Expanded(flex: 57, child: text),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 270),
                  child: AspectRatio(aspectRatio: 1.8, child: image),
                ),
                SizedBox(height: gap),
                text,
              ],
            ),
    );
  }

  Widget _folderTiles(Tokens t, FilesSpace space, bool searching) => SliverPadding(
    padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
    sliver: SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 288,
        mainAxisExtent: t.lenOf('3.75rem'),
        mainAxisSpacing: t.space(2),
        crossAxisSpacing: t.space(2),
      ),
      itemCount: _subfolders.length,
      itemBuilder: (context, i) {
        final path = _subfolders[i];
        return FolderTile(
          key: ValueKey('folder-tile-$path'),
          name: searching ? folderWhere(path) : SpaceFile.folderName(path),
          holds: _holds(space, path),
          onPressed: () => _go(path),
          onMenu: () => _folderMenu(path),
        );
      },
    ),
  );

  Widget _grid(Tokens t, FilesSpace space, bool searching, double bottom) => Passage(place: FilesSort.of(AppState.maybeOf(context)?.choice('files_sort', 'newest')), dissolve: true, reach: 0, child: CustomScrollView(
    key: const ValueKey('files-grid'),
    slivers: [
      if (_subfolders.isNotEmpty && (searching || _folder != null)) _folderTiles(t, space, searching),
      if (_sorted.isEmpty && (_subfolders.isEmpty || (_folder == null && !searching)))
        SliverFillRemaining(hasScrollBody: false, child: _noItems(t, searching)),
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), bottom),
        sliver: SliverLayoutBuilder(
          builder: (context, box) => SliverGrid.builder(
            gridDelegate: _tiles(t, box.crossAxisExtent),
            itemCount: _sorted.length,
            itemBuilder: (context, i) {
              final f = _sorted[i];
              return FileTile(key: ValueKey('tile-${f.id}'), channel: _c, file: f, store: _store, onPressed: () => _openFile(f), onMenu: () => _menu(f));
            },
          ),
        ),
      ),
    ],
  ));

  Widget _feed(Tokens t, FilesSpace space, bool searching, double bottom) {
    final here = _folder;
    final parent = here == null ? null : SpaceFile.folderParent(here);
    return LayoutBuilder(
      builder: (context, box) {
        final rail = !_hasSidebar && !searching && box.maxWidth >= 700 && _neighbors.isNotEmpty;
        final gap = t.space(rail ? 5 : 3);
        // All currently visible groups use the same typography. Resolve it
        // once per layout and reuse it for uploads and hover events.
        final ink = pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'));
        final muted = pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'));
        final detail = pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'));
        final stream = CustomScrollView(
          key: const ValueKey('files-activity'),
          primary: false,
          slivers: [
            if (_subfolders.isNotEmpty && (searching || here != null)) _folderTiles(t, space, searching),
            if (_activity.isEmpty && _subfolders.isEmpty)
              SliverFillRemaining(hasScrollBody: false, child: _noItems(t, searching))
            else if (_activity.isEmpty && here == null && !searching)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text('No uploads yet', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
                ),
              ),
            SliverPadding(
              padding: EdgeInsetsDirectional.fromSTEB(gap, t.space(1), gap, bottom),
              sliver: SliverList.builder(
                itemCount: _activity.length,
                itemBuilder: (context, index) => _event(t, _activity[index], box.maxWidth < 470, ink, muted, detail),
              ),
            ),
          ],
        );
        if (!rail) return stream;
        return Row(
          children: [
            SizedBox(
              width: (box.maxWidth * .23).clamp(184, 300),
              child: ColoredBox(
                color: t.color('app-paper-2'),
                child: _BrowserPane(
                  title: parent == null ? 'Folders' : SpaceFile.folderName(parent),
                  child: ListView.builder(
                    key: const PageStorageKey('activity-folders'),
                    primary: false,
                    padding: EdgeInsets.only(bottom: bottom),
                    itemCount: _neighbors.length,
                    itemBuilder: (context, i) => _folderRow(space, _neighbors[i], selected: here == _neighbors[i]),
                  ),
                ),
              ),
            ),
            Expanded(child: stream),
          ],
        );
      },
    );
  }

  Widget _event(Tokens t, _UploadGroup group, bool narrow, TextStyle ink, TextStyle muted, TextStyle detail) {
    final first = group.first;
    final who = _mine ? 'You' : fileWho(first);
    final folder = first.folder;
    final where = folder == null ? _c.name : folderWhere(folder);
    final amount = group.second == null ? '1 file' : '2 files';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (group.startsDay)
          Padding(
            padding: EdgeInsets.only(top: t.space(2), bottom: t.space(3)),
            child: Row(
              children: [
                Text(dayHeading(first.when), style: ink),
                SizedBox(width: t.space(3)),
                Expanded(
                  child: Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
                ),
              ],
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Author(file: first, name: who, size: narrow ? 28 : 32),
            SizedBox(width: t.space(narrow ? 2 : 3)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: GlacierPressable(
                          onPressed: () => _go(folder),
                          semanticLabel: '$who added $amount to $where',
                          builder: (context, state) => Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: who, style: ink),
                                TextSpan(
                                  text: ' added $amount to ',
                                  style: detail,
                                ),
                                TextSpan(
                                  text: where,
                                  style: ink,
                                ),
                              ],
                            ),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      SizedBox(width: t.space(2)),
                      Text(clock(first.when), style: muted),
                    ],
                  ),
                  for (final file in [first, ?group.second])
                    Padding(
                      padding: EdgeInsets.only(top: t.space(2)),
                      child: FileRow(
                        key: ValueKey('file-${file.id}'),
                        file: file,
                        store: _store,
                        onPressed: () => _openFile(file),
                        onMenu: () => _menu(file),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: t.space(5)),
      ],
    );
  }
}

class _BrowserPane extends StatelessWidget {
  const _BrowserPane({required this.title, required this.child, this.menu});
  final String title;
  final Widget child;
  final VoidCallback? menu;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: BorderDirectional(
          end: BorderSide(color: t.color('app-rule'), width: t.len('glacier-hairline')),
        ),
      ),
      child: Column(
        children: [
          SizedBox(
            height: t.lenOf('2.5rem'),
            child: Row(
              children: [
                SizedBox(width: t.space(3)),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3'), tracking: .4),
                  ),
                ),
                if (menu != null) IconTap(icon: Lucide.ellipsis, label: 'More for $title', box: 32, size: 16, onPressed: menu),
                SizedBox(width: t.space(2)),
              ],
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _Author extends StatelessWidget {
  const _Author({required this.file, required this.name, required this.size});
  final SpaceFile file;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => Told(
    listenable: ProfilePictures.instance,
    of: () => ProfilePictures.instance.of(file.by),
    builder: (context, picture) =>
        faceOfPicture(context, picture, size) ??
        Avatar(
          people: [Person(address: 'space:${file.by}', name: name)],
          size: size,
          presence: false,
        ),
  );
}
