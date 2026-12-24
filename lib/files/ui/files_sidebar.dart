// The folders and file types of a drive in the app's sidebar, beside the open Files page on a wide window.
// Part of lib/files/ui/files_screen.dart, which hands it to the sidebar only once the page is laid out.
part of 'files_screen.dart';

extension _DriveNavigation on _FilesSpaceScreenState {
  // The two panes have separate navigators. Publish the current drive only after layout, when
  // updating the sidebar cannot invalidate its sibling mid-build. Only the file page opens the store.
  void _publishSidebar(FilesSpace space, bool canFolder) {
    final link = widget.page.sidebar;
    if (!_mine || link == null) {
      _sidebarKey = null;
      return;
    }
    final key = (link, space.files, space.info, _folder, _kind, canFolder);
    if (_sidebarKey == key) return;
    _sidebarKey = key;
    final route = ModalRoute.of(context);
    void returnToFiles() {
      if (route != null && route.isActive && !route.isCurrent) {
        Navigator.of(context).popUntil((r) => r == route);
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _sidebarKey != key) return;
      link.value = _DriveSidebar(
        key: ValueKey(_c.seed),
        space: space,
        snapshot: space.files,
        folder: _folder,
        kind: _kind,
        onBrowse: (folder, kind) {
          returnToFiles();
          _go(folder, kind: kind);
        },
        onMenu: (folder) {
          returnToFiles();
          _folderMenu(folder);
        },
        onLinks: () {
          returnToFiles();
          openDealLinks(context, _c, store: _store);
        },
        onNewFolder: !canFolder || SpaceFile.folderNames(_folder).length >= SpaceFile.maxDepth
            ? null
            : () {
                returnToFiles();
                _newFolder();
              },
      );
    });
  }
}

class _DriveSidebar extends StatefulWidget {
  const _DriveSidebar({
    super.key,
    required this.space,
    required this.snapshot,
    required this.folder,
    required this.kind,
    required this.onBrowse,
    required this.onMenu,
    required this.onLinks,
    required this.onNewFolder,
  });

  final FilesSpace space;
  final Map<String, SpaceFile> snapshot;
  final String? folder;
  final FileKind? kind;
  final void Function(String?, FileKind?) onBrowse;
  final ValueChanged<String> onMenu;
  final VoidCallback onLinks;
  final VoidCallback? onNewFolder;

  @override
  State<_DriveSidebar> createState() => _DriveSidebarState();
}

class _DriveSidebarState extends State<_DriveSidebar> {
  final _expanded = <String>{};
  final _children = <String?, List<String>>{};
  final _types = <FileKind, int>{};
  final _visible = <String>[];

  @override
  void initState() {
    super.initState();
    _index();
  }

  @override
  void didUpdateWidget(_DriveSidebar old) {
    super.didUpdateWidget(old);
    if (old.snapshot != widget.snapshot) {
      _index();
    } else if (old.folder != widget.folder) {
      _reveal();
    }
  }

  // Build this once per files snapshot. A folder disclosure only walks visible branches.
  void _index() {
    _children.clear();
    for (final path in widget.space.folders) {
      (_children[SpaceFile.folderParent(path)] ??= []).add(path);
    }
    for (final paths in _children.values) {
      paths.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    }
    _types.clear();
    for (final file in widget.snapshot.values) {
      _types.update(file.kind, (n) => n + 1, ifAbsent: () => 1);
    }
    _expanded.removeWhere((p) => !_children.containsKey(p));
    _reveal();
  }

  void _reveal() {
    final folder = widget.folder;
    if (folder != null) _expanded.addAll(SpaceFile.folderLine(folder));
    _flatten();
  }

  void _flatten() {
    _visible.clear();
    void append(String? parent) {
      for (final path in _children[parent] ?? const <String>[]) {
        _visible.add(path);
        if (_expanded.contains(path)) append(path);
      }
    }

    append(null);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final quota = widget.space.info;
    final folder = widget.folder;
    final kind = widget.kind;
    Widget section(String label, [Widget? action]) => Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(1), t.space(1)),
      child: SizedBox(
        height: 32,
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3'), tracking: .3),
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
    return Column(
      key: const ValueKey('drive-sidebar'),
      children: [
        Expanded(
          child: TravelScope(child: GlideScope(order: [..._visible], child: CustomScrollView(
            primary: false,
            slivers: [
              SliverList.list(
                children: [
                  _DriveRow(
                    key: const ValueKey('drive-root'),
                    label: 'All files',
                    icon: AppIcon(Lucide.hardDrive, size: 19, color: t.color('app-ink-2')),
                    selected: folder == null && kind == null,
                    count: widget.snapshot.length,
                    onPressed: () => widget.onBrowse(null, null),
                  ),
                  _DriveRow(
                    key: const ValueKey('files-deal-links'),
                    label: 'Shared links',
                    icon: AppIcon(Lucide.link, size: 19, color: t.color('app-ink-2')),
                    onPressed: widget.onLinks,
                  ),
                  section(
                    'Folders',
                    widget.onNewFolder == null
                        ? null
                        : IconTap(
                            key: const ValueKey('drive-new-folder'),
                            icon: Lucide.folderPlus,
                            label: 'New folder',
                            size: 17,
                            box: 32,
                            onPressed: widget.onNewFolder,
                          ),
                  ),
                  if (_visible.isEmpty)
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                      child: Text('No folders yet', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
                    ),
                ],
              ),
              SliverList.builder(
                itemCount: _visible.length,
                itemBuilder: (context, i) {
                  final path = _visible[i];
                  final name = SpaceFile.folderName(path);
                  final open = _expanded.contains(path);
                  return GlideRow(key: ValueKey('drive-row-$path'), id: path, child: _DriveRow(
                    key: ValueKey('drive-folder-$path'),
                    label: name,
                    icon: const _SpaceMark(size: 24),
                    selected: path == folder,
                    count: widget.space.countsUnder(path).$1,
                    depth: SpaceFile.folderNames(path).length - 1,
                    disclosure: !_children.containsKey(path)
                        ? null
                        : IconTap(
                            key: ValueKey('drive-toggle-$path'),
                            icon: Lucide.chevronDown,
                            mark: FoldMark(folded: !open, size: 14, color: t.color('app-ink')),
                            label: open ? 'Collapse $name' : 'Expand $name',
                            box: 26,
                            size: 14,
                            onPressed: () => setState(() {
                              if (!_expanded.remove(path)) _expanded.add(path);
                              _flatten();
                            }),
                          ),
                    onPressed: () => widget.onBrowse(path, null),
                    onMenu: () => widget.onMenu(path),
                  ));
                },
              ),
              if (_types.isNotEmpty || kind != null)
                SliverList.list(
                  children: [
                    section('File types'),
                    for (final type in FileKind.values)
                      if (_types.containsKey(type) || kind == type)
                        _DriveRow(
                          key: ValueKey('drive-type-${type.name}'),
                          label: type.plural,
                          icon: FileBadge(kind: type, size: 24),
                          count: _types[type] ?? 0,
                          selected: type == kind,
                          onPressed: () => widget.onBrowse(null, type),
                        ),
                  ],
                ),
            ],
          ))),
        ),
        if (quota != null && quota.quota > 0) _QuotaLine(used: quota.used, quota: quota.quota, bottom: 0),
      ],
    );
  }
}

class _DriveRow extends StatelessWidget {
  const _DriveRow({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.selected = false,
    this.count,
    this.depth,
    this.disclosure,
    this.onMenu,
  });

  final String label;
  final Widget icon;
  final bool selected;
  final int? count, depth;
  final Widget? disclosure;
  final VoidCallback onPressed;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final badge = Text(
      '$count',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')),
    );
    return GlacierPressable(
      onPressed: onPressed,
      onLongPress: onMenu,
      selected: selected,
      semanticLabel: label,
      builder: (context, state) => Padding(padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1), child: TravelMark(
        on: selected,
        color: t.color('app-accent').withValues(alpha: .14),
        radius: isBevelChrome(t) ? 0 : t.radius('md'),
        child: Container(
        height: t.lenOf('2.375rem'),
        padding: EdgeInsetsDirectional.only(start: depth == null ? t.space(2) : depth! * 10.0, end: t.space(2)),
        decoration: BoxDecoration(
          color: !selected && (state.pressed || state.focused)
              ? t.color('app-paper-3')
              : null,
          borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : t.radius('md')),
        ),
        child: Row(
          children: [
            if (depth != null) SizedBox(width: 26, child: disclosure),
            SizedBox(width: 24, child: Center(child: icon)),
            SizedBox(width: t.space(2)),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('sm'), weight: selected ? 'semibold' : 'medium'),
              ),
            ),
            if (count != null)
              SizedBox(
                width: 38,
                child: onMenu == null ? Center(child: badge) : _FileRowAction(
                  visible: state.hovered || state.focused,
                  button: IconTap(icon: Lucide.ellipsis, label: 'More for $label', box: 30, size: 16, onPressed: onMenu),
                  rest: badge,
                ),
              ),
          ],
        ),
      ))),
    );
  }
}
