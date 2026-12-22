/// A Files space: its files, sealed end to end and kept on the relay
/// (lib/files/files_store.dart), with the space's chat a press away.
///
/// Column, Grid and Activity share navigation, search, transfers and file and folder actions.
/// Files picked or dropped here go into the current folder, even when the view includes files from deeper folders.
///
/// Folders nest: up to
/// eight deep, empty ones kept, each a path from the top (SpaceFile.cleanFolder). Back goes up a folder before it leaves
/// the space, and a search looks through the folder shown and every folder in it.
library;

import 'dart:async';
import 'dart:io' show File;
import 'dart:typed_data' show Uint8List;

import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../interaction_motion.dart';
import '../boned.dart';
import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../appearance/backgrounds.dart' show strongFill;
import '../../circles/circles.dart' show Circles;
import '../../files/browser_files.dart';
import '../../files/drive.dart';
import '../../files/file_platform.dart';
import '../../files/files_store.dart';
import '../../files/folder_sync.dart';
import '../../me/pictures.dart';
import '../../plugins/watch_together.dart';
import '../../sms.dart' show Person;
import '../../voice/watch_together.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../voice/channels.dart';
import '../held_space.dart';
import '../../voice/roles.dart';
import '../../voice/voice.dart';
import '../command_palette/command_palette.dart' show ChatSearch;
import '../shell.dart' show AppShell;
import '../circles/blend_ui.dart' show withBlendStrip;
import '../circles/circle_face.dart' show TitleBarMark;
import '../common.dart';
import '../skeleton.dart';
import '../watched.dart';
import '../dialup/bevel.dart';
import '../dialup/parts.dart' show DialupWell;
import '../dialup/retro_button.dart';
import '../flat_line.dart' show faceOfPicture;
import '../hangout_screen.dart' show HangoutChat, RolesScreen;
import '../space_invite.dart';
import 'deal_room.dart';
import 'file_badge.dart';
import 'file_preview.dart';
import 'folder_sync_entry.dart';
import 'send_to_chat.dart';
import 'tile_picture.dart';
import '../../l10n/words.dart';
import '../motion/fold_mark.dart';
import '../motion/motion.dart';

part 'files_views.dart';
part 'files_sidebar.dart';

/// The page of the Files space [channel]. It holds the space's room open while it shows, for its chat.
///
/// An account's own drive (My files; lib/files/drive.dart, GMFB-37) is shown by this same page: it has no room, so no
/// chat, invite or roles, and its words say whose it is.
class FilesSpaceScreen extends StatelessWidget implements UsagePage {
  const FilesSpaceScreen({super.key, required this.channel, this.store, this.above, this.sidebar, this.pickSources});

  /// Supplies browser selections to a Files space. Defaults to the tab's picker.
  final Future<List<FileSource>> Function()? pickSources;

  /// The shell's resizable list, only when My files is beside it.
  final ValueNotifier<Widget?>? sidebar;
  final VoiceChannel channel;

  /// Shown over the files, under the folders' row: My files' "Sync a folder" on a computer (GMFB-38).
  final Widget? above;

  /// The files store to show, the app's where null (a test gives its own).
  final FilesStore? store;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => '${channel.circle == null ? '' : 'circle/'}space/files';

  @override
  Widget build(BuildContext context) => _FilesPane(key: ValueKey((channel.seed, store)), page: this);
}

// Reusing the pane for another space must release the previous store hold,
// search and picker callbacks even when the containing route stays mounted.
class _FilesPane extends StatefulWidget {
  const _FilesPane({super.key, required this.page});
  final FilesSpaceScreen page;

  @override
  State<_FilesPane> createState() => _FilesSpaceScreenState();
}

class _FilesSpaceScreenState extends State<_FilesPane> with HoldsSpace<_FilesPane> {
  FilesStore get _store => widget.page.store ?? FilesStore.instance;
  VoiceChannel get _c => widget.page.channel;

  /// An account's own drive: no room is held or made for it.
  bool get _mine => Drive.isDrive(_c);

  /// "Sync a folder" for a Files space on a computer, as My files has (GMFB-38: "a Files space or the personal
  /// drive"): for someone who may add files here, or who chose a folder before and may want to stop. The app's own
  /// store only (a test's shows none), and never a chat's files.
  Widget? _spaceSync(bool canUpload) {
    if (_mine || widget.page.store != null || !FolderSync.here || _c.kind != SpaceKind.files) return null;
    final sync = FolderSync.forSpace(_c)..load();
    return canUpload || sync.root != null ? FolderSyncEntry(sync: sync) : null;
  }

  @override
  VoiceChannel? get spaceToHold => _mine ? null : _c;
  bool _chat = false;
  String _query = '';

  /// On a phone the search is a magnifier in the controls' row until pressed (Matt asked for the space to be "simpler
  /// and easier to digest": three stacked rows of controls took about 470 px before the first file).
  bool _searching = false;

  /// The folder shown, as its path; null for the space's top.
  String? _folder;
  FileKind? _kind;
  bool get _hasSidebar => _mine && widget.page.sidebar != null;

  /// The drive's All files shortcut includes nested files, even if the window is then narrowed.
  bool get _driveRoot => _mine && _folder == null;
  Object? _sidebarKey;

  /// The uploads under way when this space was opened: their rows are simply there. One that starts after opens its own.
  final _found = <String>{};
  String? _foundIn;

  StreamSubscription<List<String>>? _drops;

  /// Files dropped on the page, in a browser (lib/files/browser_files.dart).
  StreamSubscription<List<FileSource>>? _pageDrops;

  /// Whether this page is a browser's (FilesStore.browser): files come as [FileSource]s there, never as paths.
  bool get _inBrowser => _store.browser;

  /// True while files are dragged over the window or the page.
  ValueNotifier<bool> get _over => _inBrowser ? BrowserFiles.over : FilePlatform.over;

  @override
  void initState() {
    super.initState();
    unawaited(_store.open(_c));
    if (_inBrowser && FilePlatform.canDrop) {
      BrowserFiles.dropTarget(true);
      _pageDrops = BrowserFiles.dropped.listen(_addSources);
    } else if (FilePlatform.canDrop) {
      FilePlatform.dropTarget(true);
      _drops = FilePlatform.dropped.listen((paths) => _add([for (final p in paths) (path: p, owned: false)]));
    }
  }

  @override
  void dispose() {
    _store.close(_c);
    if (_inBrowser && FilePlatform.canDrop) {
      BrowserFiles.dropTarget(false);
    } else if (FilePlatform.canDrop) {
      FilePlatform.dropTarget(false);
    }
    _drops?.cancel();
    _pageDrops?.cancel();
    super.dispose();
  }

  // Keep the old grid preference. 'list' and first-time visits start in the column browser.
  _FilesView _localView = _FilesView.columns;
  _FilesView _view(AppState? app) => switch (app?.choice('files_view', _localView.name)) {
        'grid' => _FilesView.grid,
        'activity' => _FilesView.activity,
        null => _localView,
        _ => _FilesView.columns,
      };

  String? _selectedId;
  void _selectFile(SpaceFile file) => setState(() => _selectedId = file.id);

  FilesSort _sort(AppState? app) => FilesSort.of(app?.choice('files_sort', 'newest'));

  bool _picking = false;

  bool _mayAdd() {
    if (_store.canUpload(_c)) return true;
    toast(context, "Your role here can't add files.", tone: GlacierToastTone.danger);
    return false;
  }

  /// Upload: files chosen in the device's picker go up into the folder shown.
  Future<void> _pick() async {
    if (_picking || !_mayAdd()) return;
    if (!FilePlatform.canPick) {
      toast(context, 'Files can\'t be chosen on this device yet.');
      return;
    }
    final folder = _folder;
    final source = _store;
    final allowed = source.uploadPermission(_c);
    bool current() {
      if (!mounted) return false;
      if (!identical(source, _store) || !allowed()) {
        toast(context, 'You can no longer add files to ${_c.name}.', tone: GlacierToastTone.danger);
        return false;
      }
      if (_folder == folder && (folder == null || _store.of(_c).hasFolder(folder))) return true;
      toast(context, 'Upload cancelled because the folder changed.');
      return false;
    }

    _picking = true;
    try {
      if (_inBrowser) {
        final sources = await (widget.page.pickSources ?? BrowserFiles.pick)();
        if (sources.isNotEmpty && current()) _addSources(sources);
      } else {
        final files = await FilePlatform.pick();
        if (files.isEmpty) return;
        if (current()) {
          _add(files);
        } else {
          _discardCopies(files);
        }
      }
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t add that: $e', tone: GlacierToastTone.danger);
    } finally {
      _picking = false;
    }
  }

  // Only temporary copies made by the app belong to this picker. Never
  // remove an original from a desktop selection or drop.
  void _discardCopies(List<PickedFile> files) {
    for (final file in files) {
      if (file.owned) File(file.path).delete().ignore();
    }
  }

  /// Sends files picked or dropped up into the folder shown, where this person's role may add. The app's own copies
  /// ([PickedFile.owned]) and the person's own files go up apart, so the store knows which it was handed.
  void _add(List<PickedFile> picked) {
    if (picked.isEmpty || !mounted) return;
    if (!_mayAdd()) {
      _discardCopies(picked);
      return;
    }
    for (final owned in [true, false]) {
      final paths = [for (final p in picked) if (p.owned == owned) p.path];
      if (paths.isNotEmpty) _store.upload(_c, paths, folder: _folder, owned: owned);
    }
  }

  /// A browser's files picked or dropped, up into the folder shown, where this person's role may add.
  void _addSources(List<FileSource> picked) {
    if (picked.isEmpty || !mounted || !_mayAdd()) return;
    _store.uploadSources(_c, picked, folder: _folder);
  }

  void _openFile(SpaceFile f) {
    _selectFile(f);
    openSpaceFile(context, _c, f, store: widget.page.store);
  }

  void _menu(SpaceFile f) => showFileMenu(context, _c, f, store: _store, onOpen: () => _openFile(f), here: _folder);

  /// Shows [folder] (null for the top), and puts any search away.
  void _go(String? folder, {FileKind? kind}) => setState(() {
        _folder = folder;
        _kind = kind;
        _selectedId = null;
        _query = '';
        _searching = false;
      });

  /// A new folder in [parent] (the one shown where none is given), opened once it is made.
  void _newFolder([String? parent]) {
    final into = parent ?? _folder;
    if (SpaceFile.folderNames(into).length >= SpaceFile.maxDepth) {
      toast(context, 'Folders go at most ${SpaceFile.maxDepth} deep.');
      return;
    }
    askFileWords(context, title: 'New folder', hint: into == null ? 'At the top of the space.' : 'In ${SpaceFile.folderName(into)}.', then: (name) async {
      final ok = await _store.newFolder(_c, name, parent: into);
      if (!mounted) return;
      if (ok) {
        _go(SpaceFile.joinFolder(into, name));
      } else {
        toast(context, 'Couldn\'t make that folder.', tone: GlacierToastTone.danger);
      }
    });
  }

  /// What [path] holds, in words: "3 files · 1 folder", or "Empty".
  String _holds(FilesSpace space, String path) {
    final (n, m) = space.countsUnder(path);
    if (n == 0 && m == 0) return 'Empty';
    return [if (n > 0) '$n ${n == 1 ? 'file' : 'files'}', if (m > 0) '$m ${m == 1 ? 'folder' : 'folders'}'].join(' · ');
  }

  /// A folder's menu: open it, a folder in it, and rename, move and delete it, for whoever may.
  void _folderMenu(String path) {
    final space = _store.of(_c);
    final may = _store.canFolder(_c);
    final name = SpaceFile.folderName(path);
    showChoices(context, title: '$name\n${_holds(space, path)}', choices: [
      if (_folder != path) Choice('Open', Lucide.folderOpen, () => _go(path)),
      // Every file in it and in the folders under it, as one link (lib/ui/files_space/deal_room.dart).
      Choice('Share as a link', Lucide.link, () => shareAsLink(context, _c, [for (final f in space.files.values) if (f.folder == path || (f.folder ?? '').startsWith('$path/')) f], store: _store, title: name)),
      if (may && SpaceFile.folderNames(path).length < SpaceFile.maxDepth) Choice('New folder in it', Lucide.folderPlus, () => _newFolder(path)),
      if (may)
        Choice('Rename', Lucide.pencil, () => askFileWords(context, title: 'Rename folder', initial: name, then: (n) async {
              final to = SpaceFile.joinFolder(SpaceFile.folderParent(path), n);
              if (to == null || to == path) return;
              final why = _store.whyNotMoveFolder(_c, path, to);
              if (why != null) return _say(why);
              if (await _store.renameFolder(_c, path, n) && mounted) _follow(path, to);
            })),
      if (may) Choice('Move to folder', Lucide.folderInput, () => _moveFolder(path)),
      if (may) Choice('Delete', Lucide.trash2, () => _deleteFolder(path), danger: true),
    ]);
  }

  /// Asks before letting an unfinished upload go, saying what it holds.
  void _removePart(FilesPart p) {
    final by = _store.unfinishedBy(_c, p);
    showChoices(context, title: 'Unfinished upload · ${fileSize(p.have)} of ${fileSize(p.size)}${by == null ? '' : ', started by $by'}\nIt can\'t go on from here. Removing it frees its ${fileSize(p.size)}; add the file again to send it.', choices: [
      Choice('Remove it', Lucide.trash2, () async {
        if (!await _store.removeUnfinished(_c, p)) _say('It couldn\'t be removed just now. Try again in a moment.');
      }, danger: true),
    ]);
  }

  void _say(String words) {
    if (mounted) toast(context, words, tone: GlacierToastTone.danger);
  }

  /// After [from] moved to [to]: the folder shown follows it, where it was in it.
  void _follow(String from, String? to) {
    final f = _folder;
    if (f == null || !SpaceFile.inFolder(f, from)) return;
    final rest = f == from ? '' : f.substring(from.length + 1);
    _go(rest.isEmpty ? to : (to == null ? rest : '$to/$rest'));
  }

  /// Where [path] may go: the top, and every folder not in it (nor the one it is in already).
  void _moveFolder(String path) {
    final space = _store.of(_c);
    final parent = SpaceFile.folderParent(path);
    final name = SpaceFile.folderName(path);
    final places = [for (final d in space.folders) if (d != parent && !SpaceFile.inFolder(d, path)) d]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    Future<void> to(String? into) async {
      final dest = SpaceFile.joinFolder(into, name);
      final why = dest == null ? 'Couldn\'t move it there.' : _store.whyNotMoveFolder(_c, path, dest);
      if (why != null) return _say(why);
      if (await _store.moveFolder(_c, path, dest) && mounted) _follow(path, dest);
    }

    showChoices(context, title: 'Move $name to', choices: [
      if (parent != null) Choice('The top of the space', Lucide.layoutGrid, () => to(null)),
      for (final d in places) Choice(SpaceFile.folderName(d), Lucide.folder, () => to(d), hint: folderWhere(d)),
    ]);
  }

  /// Deleting a folder: one with nothing in it goes at once; one with files or folders in it asks whether what it holds
  /// moves up a level or goes for everyone.
  void _deleteFolder(String path) {
    final space = _store.of(_c);
    final name = SpaceFile.folderName(path);
    final parent = SpaceFile.folderParent(path);
    final inside = space.filesUnder(path).toList();
    Future<void> remove({bool deleteFiles = false}) async {
      final ok = await _store.removeFolder(_c, path, deleteFiles: deleteFiles);
      if (!mounted) return;
      if (!ok) return _say('Couldn\'t delete $name.');
      if (_folder != null && SpaceFile.inFolder(_folder, path)) _go(parent);
    }

    if (inside.isEmpty && space.foldersUnder(path).isEmpty) {
      showChoices(context, title: 'Delete the folder $name? It holds nothing.', choices: [Choice('Delete folder', Lucide.trash2, () => remove(), danger: true)]);
      return;
    }
    final mayAll = inside.every((f) => _store.canChange(_c, f));
    final up = parent == null ? 'the top of the space' : SpaceFile.folderName(parent);
    showChoices(
      context,
      title: '$name holds ${_holds(space, path)}.${mayAll ? '' : ' Some of the files are someone else\'s, and only they or someone who manages files can move or delete them.'}',
      choices: [
        if (mayAll) Choice('Delete the folder, keep what\'s in it', Lucide.folderInput, () => remove(), hint: 'It all moves up to $up'),
        if (mayAll)
          Choice('Delete it and everything in it', Lucide.trash2, () {
            showChoices(context, title: 'Delete $name and ${inside.length} ${inside.length == 1 ? 'file' : 'files'} in it? ${_mine ? 'They go from every device of your account.' : 'They go for everyone in the space.'}', choices: [
              Choice('Delete everything', Lucide.trash2, () => remove(deleteFiles: true), danger: true),
            ]);
          }, danger: true),
      ],
    );
  }

  /// What is in the space isn't known yet: it is being read for the first time, or the relay isn't reached (it is asked
  /// again by itself as it comes). It said "No files yet" then, which nobody knew.
  static bool _unread(FilesSpace space) => !space.ready && space.files.isEmpty && (space.loading || (space.error?.offline ?? false));

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final app = AppState.maybeOf(context);
    return LayoutBuilder(builder: (context, box) => ListenableBuilder(
      // How far a transfer has got is drawn by its own row or bar alone ([_TransferRow], [_Coming]). Nothing here is
      // made of what is written in a space, of which there can be several a second (a chat shown here follows its own
      // room): of the spaces and this one's room, only the rest is listened to. What a circle allows is the circles' to
      // tell. My files read none of them.
      listenable: Listenable.merge([
        _store.changes,
        if (!_mine) ...[Voice.instance.shape, ?heldSpace?.shape, Circles.instance],
        if (FilePlatform.canDrop) _over,
      ]),
      builder: (context, _) {
        final room = heldSpace;
        final space = _store.of(_c);
        final count = space.files.length;
        final line = count == 0 && _unread(space) ? null : count == 0 ? 'No files yet' : '$count ${count == 1 ? 'file' : 'files'} · ${fileSize(space.bytes)}';
        final view = _view(app);
        final shell = t.attrs['platform'] == 'desktop' && !isBevelChrome(t) ? AppShell.maybeOf(context) : null;
        final headerSearch = (shell != null || box.maxWidth >= 700) && !isBevelChrome(t) && (count > 0 || space.hasFolders || _query.isNotEmpty);
        final actions = [
          if (!_chat && headerSearch && shell != null)
            IconTap(
              key: const ValueKey('files-search-open'),
              icon: Lucide.search,
              label: 'Search files',
              onPressed: () => shell.quickSwitch(search: ChatSearch.files(
                context, _c, _store, folder: _folder, kind: _kind, openFolder: _go,
              )),
            )
          else if (!_chat && headerSearch)
            Padding(
              padding: EdgeInsetsDirectional.only(end: t.space(2)),
              child: SizedBox(width: (box.maxWidth * .26).clamp(190, 340), child: _searchField(t)),
            ),
          // A deal room's links to this space's files (lib/ui/files_space/deal_room.dart), in My files too.
          if (!_chat && !_hasSidebar) IconTap(key: const ValueKey('files-deal-links'), icon: Lucide.link, label: 'Shared links', onPressed: () => openDealLinks(context, _c, store: _store)),
          if (!_mine) ...[
            IconTap(key: const ValueKey('files-chat'), icon: _chat ? Lucide.folder : LucideMore.messageCircle, label: _chat ? 'Show the files' : 'Chat', onPressed: () => setState(() => _chat = !_chat)),
            if (room == null || room.can(Perm.invite)) IconTap(icon: Lucide.userPlus, label: 'Invite people', onPressed: () => showSpaceInvite(context, _c)),
            if (room != null) IconTap(icon: Lucide.shieldCheck, label: 'Space settings', onPressed: () => push(context, (_) => RolesScreen(room: room, settings: true))),
          ],
        ];
        if (room?.putOut != null) {
          return GhostPage(title: _c.name, body: Padding(padding: EdgeInsets.all(t.space(4)), child: SettingsCallout(child: Text(room!.putOut!))));
        }
        // Back goes up a folder first, as a file browser's does; from the top it leaves the space.
        final up = !_chat && (_folder != null || _kind != null);
        return PopScope(
          canPop: !up,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && up) _go(_folder == null ? null : SpaceFile.folderParent(_folder!));
          },
          child: GhostPage(
            title: _c.name,
            subtitle: _chat ? 'Chat' : line ?? '',
            titleLeading: const TitleBarMark(icon: Lucide.folder, child: _SpaceMark(size: 18)),
            titleWidget: Row(children: [
              _SpaceMark(size: 32),
              SizedBox(width: t.space(2) + 2),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(_c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('lg'), weight: 'bold')),
                  if (!_chat && line == null)
                    BonedText('12 files · 48 MB', key: const ValueKey('files-line'), label: null, style: pageText(t, t.fontSize('xs')))
                  else
                    Text(_chat ? 'Chat' : line!, key: const ValueKey('files-line'), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                ]),
              ),
            ]),
            actions: actions,
            // A Files space shared with other circles says whose it is under its header too (lib/ui/circles/blend_ui.dart).
            body: withBlendStrip(
              room?.channel ?? _c,
              _chat
                  ? (room == null ? const SkeletonChat.lines() : HangoutChat(room: room))
                  : Stack(children: [
                      _body(context, t, app, space, view, box.maxWidth, headerSearch),
                      if (_over.value) const Positioned.fill(child: _DropHint()),
                    ]),
            ),
          ),
        );
      },
    ));
  }

  Object? _contentsKey;
  late List<String> _subfolders;
  late List<SpaceFile> _sorted;
  late List<String> _neighbors;
  List<_UploadGroup> _activity = const [];

  Widget _body(BuildContext context, Tokens t, AppState? app, FilesSpace space, _FilesView view, double width, bool headerSearch) {
    final d = isBevelChrome(t) ? DialupColors.of(t) : null;
    final sort = view == _FilesView.activity ? FilesSort.newest : _sort(app);
    final q = _query.trim().toLowerCase();
    final all = space.files.values;
    // The folder shown, where it is still there (someone else may have moved or deleted it): else the nearest one it
    // was in that is.
    var here = _folder;
    while (here != null && !space.hasFolder(here)) {
      here = SpaceFile.folderParent(here);
    }
    _folder = here;
    // The grid's top level is a gallery of everything. Activity and search include descendants at any depth.
    // Rebuild the indices when the snapshot or filter changes, never on every transfer tick.
    final searching = q.isNotEmpty;
    final kind = _kind;
    final key = (space.files, here, kind, q, sort, view);
    if (_contentsKey != key) {
      final recursive = _driveRoot || kind != null || searching || view == _FilesView.activity || (view == _FilesView.grid && here == null);
      final source = !recursive ? space.filesIn(here) : here == null ? all : space.filesUnder(here);
      _sorted = sort.apply(source.where((f) => (kind == null || f.kind == kind) &&
          (!searching || f.name.toLowerCase().contains(q) || f.byName.toLowerCase().contains(q))));
      if (kind != null) {
        _subfolders = const [];
      } else if (searching) {
        final folders = here == null ? space.folders : space.foldersUnder(here);
        _subfolders = folders.where((d) => SpaceFile.folderName(d).toLowerCase().contains(q)).toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      } else {
        _subfolders = space.subfolders(here);
      }
      _neighbors = searching || here == null ? _subfolders : space.subfolders(SpaceFile.folderParent(here));
      _activity = view == _FilesView.activity ? _groupUploads(_sorted) : const [];
      _contentsKey = key;
    }
    final going = [for (final x in _store.transfers) if (x.space.seed == _c.seed && x.up && !x.chat) x];
    if (_foundIn != _c.seed) {
      _foundIn = _c.seed;
      _found
        ..clear()
        ..addAll([for (final x in going) x.id]);
    }
    // Uploads the relay holds part of that nothing here is sending (FilesStore.unfinished): shown at the top of the space
    // wherever its list is, each holding its room until removed.
    final parts = _store.unfinished(_c);
    final canFolder = _store.canFolder(_c);
    final canUpload = _store.canUpload(_c);

    _publishSidebar(space, canFolder);
    final empty = kind == null && all.isEmpty && going.isEmpty && parts.isEmpty && !space.hasFolders && !_unread(space);
    final toolbar = _toolbar(t, app, view, sort, width, headerSearch, empty, canUpload, canFolder && SpaceFile.folderNames(here).length < SpaceFile.maxDepth);

    final err = space.error;
    final bottom = MediaQuery.paddingOf(context).bottom + t.space(2);
    Widget content;
    if (_unread(space)) {
      content = FilesBones(store: _store, grid: view == _FilesView.grid);
    } else if (empty) {
      content = _Empty(canUpload: canUpload, onUpload: _pick, drop: FilePlatform.canDrop, mine: _mine);
    } else {
      final transfers = [
        for (final x in going) Unfold(key: ValueKey('transfer-${x.id}'), onInsert: !_found.contains(x.id), from: Alignment.topCenter, child: _TransferRow(store: _store, transfer: x, onCancel: () => _store.cancel(x), onRetry: () => _store.retry(x))),
        for (final p in parts) _PartRow(key: ValueKey('part-${p.id}'), part: p, by: _store.unfinishedBy(_c, p), onRemove: _store.canRemoveUnfinished(_c, p) ? () => _removePart(p) : null),
      ];
      final body = switch (view) {
        _FilesView.columns => _columns(t, space, searching, bottom),
        _FilesView.grid => _grid(t, space, searching, bottom),
        _FilesView.activity => _feed(t, space, searching, bottom),
      };
      // Restore each folder's scroll position when switching back. Search results always start at the top.
      // A folder inside this one comes from the end, and the way back from the start. The columns move by themselves,
      // and a search is typed: those stand.
      final browser = Passage(
        place: view == _FilesView.columns ? view : (view, searching, here, kind),
        at: searching ? 0 : SpaceFile.folderNames(here).length + (kind == null ? 0 : .5),
        child: KeyedSubtree(
          key: searching ? ValueKey((view, here, kind, q)) : PageStorageKey((view, here, kind)),
          child: body,
        ),
      );
      // In columns the lists scroll independently. Keep upload controls across the full width in every view.
      content = transfers.isEmpty ? browser : LayoutBuilder(builder: (context, box) => Column(children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: box.maxHeight * .48),
          child: ListView(primary: false, shrinkWrap: true, padding: EdgeInsets.zero, children: transfers),
        ),
        Expanded(child: browser),
      ]));
    }
    if (!_unread(space)) {
      content = MenuTarget(
        open: () => showChoices(context, title: here ?? _c.name, choices: [
          if (canFolder && SpaceFile.folderNames(here).length < SpaceFile.maxDepth)
            Choice('New folder', Lucide.folderPlus, _newFolder),
          if (canUpload && FilePlatform.canPick) Choice('Upload files', Lucide.hardDriveUpload, _pick),
          if (!empty && view != _FilesView.activity && app != null)
            Choice('Sort by', Lucide.listFilter, () => _chooseSort(app, sort)),
          Choice('View', Lucide.layoutGrid, () => showChoices(context, title: 'View', choices: [
            for (final v in _FilesView.values)
              Choice(v.label, v == view ? Lucide.check : v.icon, () => _setView(app, v)),
          ])),
        ]),
        child: content,
      );
    }
    content = Arrived(waiting: _unread(space), child: content);
    if (d != null) content = ColoredBox(color: d.paper, child: content);

    final quota = space.info;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      d == null ? toolbar : ColoredBox(color: d.chrome, child: toolbar),
      ?(widget.page.above ?? _spaceSync(canUpload)),
      if (err != null)
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(1), t.space(3), t.space(2)),
          child: SettingsCallout(
            icon: AppIcon(err.offline ? Lucide.wifiOff : Lucide.circleAlert, size: 18),
            action: IconTap(icon: Lucide.refreshCw, label: 'Try again', size: 18, onPressed: () => unawaited(space.refresh())),
            child: Text(err.offline ? '${space.ready ? 'Showing what this device has. ' : ''}${err.message}' : err.message),
          ),
        ),
      Expanded(child: content),
      if (!_hasSidebar && quota != null && quota.quota > 0) _QuotaLine(used: quota.used, quota: quota.quota, bottom: MediaQuery.paddingOf(context).bottom),
    ]);
  }

  void _chooseSort(AppState? app, FilesSort sort) => showChoices(context, title: 'Sort files by', choices: [
          for (final s in FilesSort.values)
            Choice(s.label, s == sort ? Lucide.check : _sortIcon(s), () {
              app?.set('files_sort', s.name);
              setState(() {});
            }),
        ]);

  void _setView(AppState? app, _FilesView next) {
    setState(() => _localView = next);
    app?.set('files_view', next.name);
  }

  /// The sort control, which opens the orders to choose from: a button with the order's name, or [compact], an icon.
  Widget _sortButton(Tokens t, AppState? app, FilesSort sort, {bool compact = false}) {
    void pick() => _chooseSort(app, sort);
    if (compact) return IconTap(key: const ValueKey('files-sort'), icon: Lucide.listFilter, label: 'Sort by ${sort.label.toLowerCase()}', size: 18, onPressed: pick);
    return _ToolButton(key: const ValueKey('files-sort'), icon: Lucide.listFilter, label: sort.label, semanticLabel: 'Sort by ${sort.label.toLowerCase()}', onPressed: pick);
  }

  static LucideIcon _sortIcon(FilesSort s) => switch (s) {
        FilesSort.newest => Lucide.arrowDown,
        FilesSort.oldest => Lucide.arrowUp,
        FilesSort.name => Lucide.baseline,
        FilesSort.size => Lucide.hardDrive,
        FilesSort.type => Lucide.shapes,
      };

  Widget _searchField(Tokens t, {bool focus = false}) {
    final field = GlacierSearchField(
      key: const ValueKey('files-search'),
      placeholder: 'Search files'.t,
      value: _query,
      size: GlacierFieldSize.md,
      autoFocus: focus,
      onValueChange: (v) => setState(() => _query = v),
    );
    return isBevelChrome(t) ? DialupWell(child: field) : field;
  }

  Widget _toolbar(Tokens t, AppState? app, _FilesView view, FilesSort sort, double width, bool headerSearch, bool empty, bool canUpload, bool canFolder) {
    final narrow = width < 700;
    final searchOpen = _searching || _query.isNotEmpty;
    final switcher = _ViewSwitcher(
      view: view,
      onChanged: (next) => _setView(app, next),
    );
    final actions = [
      if (canFolder)
        if (narrow)
          IconTap(key: const ValueKey('folder-new'), icon: Lucide.folderPlus, label: 'New folder', size: 18, onPressed: _newFolder)
        else
          Expanded(child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: _ToolButton(key: const ValueKey('folder-new'), icon: Lucide.folderPlus, label: 'New folder', onPressed: _newFolder),
          )),
      if (!empty) ...[
        SizedBox(width: t.space(1)),
        if (narrow && searchOpen)
          IconTap(key: const ValueKey('files-upload'), icon: Lucide.hardDriveUpload, label: 'Upload files', size: 18, onPressed: canUpload ? _pick : null)
        else
          _UploadButton(onPressed: canUpload ? _pick : null),
      ],
    ];
    final folder = _folder;
    final tabs = _showTabs(view, narrow, _query.trim().isNotEmpty);
    final trail = _folderTrail(t, view, tabs);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), t.space(2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (narrow)
          switcher
        else
          Row(children: [
            SizedBox(width: (width * .57).clamp(370, 472), child: switcher),
            if (canFolder) SizedBox(width: t.space(2)) else const Spacer(),
            ...actions,
          ]),
        if (!empty || (narrow && canFolder)) ...[
          SizedBox(height: t.space(1)),
          Row(children: [
            if (!empty && !headerSearch && narrow && !searchOpen)
              IconTap(key: const ValueKey('files-search-open'), icon: Lucide.search, label: 'Search files', size: 18, onPressed: () => setState(() => _searching = true)),
            if (!empty && !headerSearch && (searchOpen || !narrow)) ...[
              Expanded(child: _searchField(t, focus: narrow && _query.isEmpty)),
              if (narrow)
                IconTap(
                  key: const ValueKey('files-search-close'), icon: Lucide.x, label: 'Close the search', size: 18,
                  onPressed: () => setState(() {
                    _searching = false;
                    _query = '';
                  }),
                ),
            ],
            if (!narrow) ...[
              if (!headerSearch) SizedBox(width: t.space(2)),
              Expanded(flex: 2, child: trail),
              if (folder != null) IconTap(icon: Lucide.ellipsis, label: 'Folder options', onPressed: () => _folderMenu(folder)),
            ],
            if (!empty && view != _FilesView.activity) _sortButton(t, app, sort, compact: narrow),
            if (narrow) ...[
              if (!searchOpen) const Spacer(),
              ...actions,
            ],
          ]),
          if (narrow && (folder != null || tabs || _kind != null)) trail,
        ],
      ]),
    );
  }
}

/// A space's files in bones while its list is read: its own rows, or its own tiles in the [grid].
class FilesBones extends StatelessWidget {
  const FilesBones({super.key, required this.store, this.grid = false, this.label = 'Loading files…'});
  final FilesStore store;
  final bool grid;
  final String label;

  static SpaceFile _file(int i) => SpaceFile(id: 'bone-$i', name: boneWords(20, i), size: 240000 + i * 91000, mime: 'application/octet-stream', sha: '', key: Uint8List(0), prefix: Uint8List(0), by: '', byName: boneWords(8, i), at: DateTime.now().millisecondsSinceEpoch - i * 86400000);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Boned(
      label: label,
      child: grid
          ? LayoutBuilder(builder: (context, box) => GridView.builder(
              key: const ValueKey('skeleton-files'),
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), 0),
              gridDelegate: _tiles(t, box.maxWidth - t.space(3) * 2),
              itemCount: 24,
              itemBuilder: (context, i) => FileTile(file: _file(i), store: store, onPressed: null, onMenu: null),
            ))
          : ListView.builder(
              key: const ValueKey('skeleton-files'),
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.all(t.space(3)),
              itemCount: 24,
              itemBuilder: (context, i) => FileRow(file: _file(i), store: store, onPressed: null, onMenu: null),
            ),
    );
  }
}

SliverGridDelegate _tiles(Tokens t, double width) {
  final columns = (width / 244).round().clamp(2, 10);
  final gap = t.space(3);
  final tileWidth = (width - (columns - 1) * gap) / columns;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    mainAxisSpacing: gap,
    crossAxisSpacing: gap,
    mainAxisExtent: tileWidth * .59 + t.lenOf('3rem'),
  );
}

/// The Files space's own mark: a folder on amber, the colour a Files space wears everywhere (circle_face.dart).
class _SpaceMark extends StatelessWidget {
  const _SpaceMark({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => GlacierScope(
        attrs: const {'hue': 'amber'},
        child: Builder(builder: (context) {
          final t = context.tokens;
          final bevel = isBevelChrome(t);
          return Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bevel ? null : settingsHueWash(t), borderRadius: BorderRadius.circular(bevel ? 0 : size * 0.32)),
            child: AppIcon(Lucide.folder, size: size * 0.56, color: settingsHue(t)),
          );
        }),
      );
}

/// Who added a file, in words: "You", their name, or someone.
String fileWho(SpaceFile f) {
  final me = Voice.instance.me;
  if (me != null && f.by == me) return 'You';
  if (f.byName.isNotEmpty) return f.byName;
  return Voice.instance.nameOf(f.by);
}

/// A file in a browser column (selectable) or an activity card (opens directly).
class FileRow extends StatelessWidget {
  const FileRow({super.key, required this.file, required this.store, required this.onPressed, required this.onMenu, this.showFolder = false, this.selected});
  final SpaceFile file;
  final FilesStore store;
  final VoidCallback? onPressed;
  final VoidCallback? onMenu;
  final bool showFolder;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final coming = store.downloading(file);
    final here = coming == null && store.cachedSeen(file) != null;
    final detail = '${file.kind.label} · ${fileSize(file.size)}';
    return _BrowserEntry(
      name: file.name,
      label: '${file.name}, $detail${here ? ', on this device' : ''}',
      face: FileFace(file: file, size: selected == null ? 40 : 24),
      detail: selected == null ? detail : showFolder && file.folder != null ? folderWhere(file.folder!) : null,
      selected: selected,
      cached: here,
      coming: coming == null ? null : _Coming(store: store, transfer: coming),
      onPressed: onPressed,
      onMenu: onMenu,
    );
  }
}

/// A folder's path in words, from the top down: "Trip › Day 2".
String folderWhere(String path) => SpaceFile.folderNames(path).join(' › ');

class FolderRow extends StatelessWidget {
  const FolderRow({super.key, required this.name, required this.holds, required this.onPressed, required this.onMenu, this.where, this.selected = false});
  final String name;
  final String holds;
  final String? where;
  final bool selected;
  final VoidCallback onPressed;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) => _BrowserEntry(
    name: name,
    label: 'Folder $name, $holds',
    face: const _SpaceMark(size: 26),
    detail: where ?? holds,
    folder: true,
    selected: selected,
    onPressed: onPressed,
    onMenu: onMenu,
  );
}

class FolderTile extends StatelessWidget {
  const FolderTile({super.key, required this.name, required this.holds, required this.onPressed, required this.onMenu});
  final String name;
  final String holds;
  final VoidCallback onPressed;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) => _BrowserEntry(
    name: name,
    label: 'Folder $name, $holds',
    face: const _SpaceMark(size: 30),
    detail: holds,
    folder: true,
    onPressed: onPressed,
    onMenu: onMenu,
  );
}

/// Keep the revealed action mounted when it takes hover from its row.
/// The slot also catches a pointer entering from the trailing edge.
class _FileRowAction extends StatefulWidget {
  const _FileRowAction({required this.visible, required this.button, this.rest});
  final bool visible;
  final Widget button;
  final Widget? rest;

  @override
  State<_FileRowAction> createState() => _FileRowActionState();
}

class _FileRowActionState extends State<_FileRowAction> {
  bool _over = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: Focus(
      canRequestFocus: false,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: Center(child: widget.visible || _over || _focused ? widget.button : widget.rest),
    ),
  );
}

class _BrowserEntry extends StatelessWidget {
  const _BrowserEntry({
    required this.name, required this.label, required this.face, required this.detail,
    required this.onPressed, required this.onMenu, this.selected, this.folder = false, this.cached = false, this.coming,
  });
  final String name, label;
  final String? detail;
  final Widget face;
  final bool? selected;
  final bool folder, cached;
  final Widget? coming;
  final VoidCallback? onPressed, onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final card = selected == null;
    final bevel = isBevelChrome(t);
    final active = selected == true;
    return GlacierPressable(
      onPressed: onPressed,
      onLongPress: onMenu,
      semanticLabel: label,
      selected: selected,
      builder: (context, state) => Padding(padding: card ? EdgeInsets.zero : EdgeInsets.symmetric(horizontal: t.space(1), vertical: 1), child: TravelMark(
        on: active,
        color: t.color('app-accent').withValues(alpha: .14),
        radius: bevel ? 0 : t.radius('md'),
        child: Container(
        constraints: BoxConstraints(minHeight: t.lenOf('2.75rem')),
        padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(2), t.space(1), t.space(2)),
        decoration: BoxDecoration(
          color: !active && (state.pressed || state.hovered || state.focused) ? t.color('app-paper-3') : null,
          borderRadius: BorderRadius.circular(bevel ? 0 : t.radius(card ? 'lg' : 'md')),
          border: card ? Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')) : null,
        ),
        child: Row(children: [
          face,
          SizedBox(width: t.space(2)),
          Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: active ? 'semibold' : 'medium')),
            if (coming != null)
              Padding(padding: const EdgeInsets.only(top: 4), child: coming)
            else if (detail != null)
              Text(detail!, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ])),
          if (cached) ...[
            const SizedBox(width: 4),
            AppIcon(Lucide.circleCheck, size: 15, color: t.color('app-ink-3'), semanticLabel: 'On this device'),
          ],
          const SizedBox(width: 4),
          // Reserve the same slot for the resting chevron, the menu and an empty file end.
          // Inserting a 30px button on hover used to grow both the row and its text inset.
          SizedBox.square(
            dimension: card ? 30 : 24,
            child: _FileRowAction(
              visible: card || state.hovered || state.focused,
              button: IconTap(icon: Lucide.ellipsis, label: 'More for $name', box: card ? 30 : 24, size: 17, onPressed: onMenu),
              rest: folder ? AppIcon(Lucide.chevronRight, size: 14, color: t.color('app-ink-3'), wash: false) : null,
            ),
          ),
        ]),
      ))),
    );
  }
}

/// How far a file has got on its way down, drawn again by itself as it moves: its row or tile is not.
class _Coming extends StatelessWidget {
  const _Coming({required this.store, required this.transfer});
  final FilesStore store;
  final Transfer transfer;

  @override
  Widget build(BuildContext context) => Watched(
        listenable: store,
        of: () => [transfer.progress],
        builder: (context) => GlacierProgressBar(value: transfer.progress * 100, size: GlacierProgressBarSize.sm, ariaLabel: 'Coming down'),
      );
}

/// A file's tile in the grid: its picture or its kind's mark, its name and its size.
class FileTile extends StatelessWidget {
  const FileTile({super.key, required this.file, required this.store, required this.onPressed, required this.onMenu, this.channel});
  final SpaceFile file;

  /// The space the file is in, which its picture is brought down from; none in a skeleton's tile, which has none.
  final VoiceChannel? channel;
  final FilesStore store;
  final VoidCallback? onPressed;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    final d = bevel ? DialupColors.of(t) : null;
    final coming = store.downloading(file);
    return GlacierPressable(
      onPressed: onPressed,
      onLongPress: onMenu,
      semanticLabel: '${file.name}, ${file.kind.label}, ${fileSize(file.size)}',
      builder: (context, state) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(bevel ? 0 : t.radius('lg')),
              border: Border.all(color: d?.shadow ?? t.color(state.hovered ? 'app-ink-4' : 'app-rule'), width: bevel ? 1 : t.len('glacier-hairline')),
            ),
            child: Stack(fit: StackFit.expand, children: [
              if (channel case final c? when FileKind.drawsAsPicture(file.name, file.mime))
                TilePicture(channel: c, file: file, store: store)
              else
                FileTilePicture(file: file),
              if (coming != null)
                PositionedDirectional(start: t.space(2), end: t.space(2), bottom: t.space(2), child: _Coming(store: store, transfer: coming)),
              if (coming == null && store.cachedSeen(file) != null)
                PositionedDirectional(top: 6, end: 6, child: _Corner(child: Padding(padding: const EdgeInsets.all(3), child: AppIcon(Lucide.circleCheck, size: 14, color: t.color('app-ink-2'), wash: false, semanticLabel: 'On this device')))),
            ]),
          ),
        ),
        SizedBox(height: t.space(1) + 2),
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink'))),
            Text('${fileSize(file.size)} · ${listWhen(file.when)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ])),
          IconTap(icon: Lucide.ellipsis, label: 'More for ${file.name}', size: 18, box: 32, onPressed: onMenu),
        ]),
      ]),
    );
  }
}

/// A small mark over a tile's corner, on the page's paper (a square under Dial-Up), so it reads over any picture.
class _Corner extends StatelessWidget {
  const _Corner({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bevel ? DialupColors.of(t).paper : t.color('app-paper'),
        shape: bevel ? BoxShape.rectangle : BoxShape.circle,
        border: bevel ? Border.all(color: DialupColors.of(t).shadow) : null,
      ),
      child: child,
    );
  }
}


/// A file going up: its kind's mark, its name, how far it has got, and a way to stop it (or try again).
class _TransferRow extends StatelessWidget {
  const _TransferRow({required this.store, required this.transfer, required this.onCancel, required this.onRetry});
  final FilesStore store;
  final Transfer transfer;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Watched(
        listenable: store,
        of: () => [transfer.state, transfer.done, transfer.status, transfer.error, transfer.retryable],
        builder: _draw,
      );

  Widget _draw(BuildContext context) {
    final t = context.tokens;
    final x = transfer;
    final failed = x.state == TransferState.failed;
    final done = x.state == TransferState.done;
    final words = switch (x.state) {
      TransferState.queued => 'Waiting its turn',
      TransferState.running => x.status ?? '${fileSize(x.done)} of ${fileSize(x.size)}',
      TransferState.waiting => x.error ?? 'Waiting for the connection',
      TransferState.failed => x.error ?? 'Couldn\'t add it',
      TransferState.done => 'Added',
    };
    // The same margin and padding as a file's row (FileRow), so the face, name and buttons line up with the files under
    // it in every look: none under Dial-Up, whose rows run flat across the well.
    final bevel = isBevelChrome(t);
    final glyph = done ? Lucide.check : (failed ? Lucide.circleAlert : Lucide.arrowUpToLine);
    return MenuTarget(open: done ? null : () => showChoices(context, title: x.name, choices: [
      if (failed && x.retryable) Choice('Retry', Lucide.rotateCw, onRetry),
      if (!done) Choice('Cancel upload', Lucide.x, onCancel),
    ]), child: Container(
      margin: bevel ? EdgeInsets.zero : EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
      padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(2), t.space(1), t.space(2)),
      child: Row(children: [
        Stack(clipBehavior: Clip.none, children: [
          FileBadge(kind: FileKind.of(x.name, x.mime), size: 40),
          // Its state at a glance: the accent's disc with the glyph in the paper (danger's for a failure, green when
          // done); under Dial-Up a small square of the window's face in a line, not a disc cutting the tile's corner.
          bevel
              ? PositionedDirectional(
                  end: -2,
                  bottom: -2,
                  child: Container(
                    padding: const EdgeInsets.all(1),
                    decoration: BoxDecoration(color: DialupColors.of(t).chrome, border: Border.all(color: DialupColors.of(t).shadow)),
                    child: AppIcon(glyph, size: 12, color: failed ? t.danger : DialupColors.of(t).ink, wash: false),
                  ),
                )
              : PositionedDirectional(
                  end: -4,
                  bottom: -4,
                  child: AnimatedContainer(
                    duration: Pace.time(context),
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: failed ? t.danger : (done ? t.online : t.color('app-accent')),
                      shape: BoxShape.circle,
                      border: Border.all(color: t.color('glacier-bg'), width: 2),
                    ),
                    child: done
                        ? const DrawnTick(size: 11, color: Color(0xFFFFFFFF), width: 1.8)
                        : AppIcon(glyph, size: 11, strokeWidth: 2.6, color: failed ? const Color(0xFFFFFFFF) : t.color('app-on-accent'), wash: false),
                  ),
                ),
        ]),
        SizedBox(width: t.space(3)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink'))),
            if (x.state == TransferState.running && x.status == null)
              Padding(padding: const EdgeInsetsDirectional.only(top: 6, bottom: 4, end: 8), child: GlacierProgressBar(value: x.progress * 100, size: GlacierProgressBarSize.sm, ariaLabel: 'Going up')),
            Text(words, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: failed ? t.danger : t.color('app-ink-3'))),
          ]),
        ),
        // No Try again where trying again can never mend it (a file over the limit, a space without the room).
        if (failed && x.retryable) IconTap(icon: Lucide.rotateCw, label: 'Try again', size: 18, onPressed: onRetry),
        if (!done) IconTap(key: ValueKey('cancel-${x.id}'), icon: Lucide.x, label: 'Stop adding ${x.name}', size: 18, onPressed: onCancel),
      ]),
    ));
  }
}

/// An upload the relay holds part of that nothing on this device is sending (FilesStore.unfinished): how far it got,
/// who started it, when it last moved, and Remove where this device may let it go.
class _PartRow extends StatelessWidget {
  const _PartRow({super.key, required this.part, required this.by, required this.onRemove});
  final FilesPart part;
  final String? by;
  final VoidCallback? onRemove;

  /// How long ago [at] was, in words, to the minute, the hour or the day.
  static String _ago(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return d.inHours == 1 ? 'an hour ago' : '${d.inHours} hours ago';
    return d.inDays == 1 ? 'a day ago' : '${d.inDays} days ago';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    final p = part;
    final words = '${fileSize(p.have)} of ${fileSize(p.size)} · stopped ${_ago(p.at)}${by == null ? '' : ' · ${by == 'you' ? 'yours' : 'by $by'}'}';
    return Container(
      margin: bevel ? EdgeInsets.zero : EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
      padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(2), t.space(1), t.space(2)),
      child: Row(children: [
        const FileBadge(kind: FileKind.other, size: 40),
        SizedBox(width: t.space(3)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Unfinished upload', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink'))),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 6, bottom: 4, end: 8),
              child: GlacierProgressBar(value: p.size <= 0 ? 0 : (p.have / p.size * 100).clamp(0, 100).toDouble(), size: GlacierProgressBarSize.sm, ariaLabel: 'How much of it is up'),
            ),
            Text(words, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ]),
        ),
        if (onRemove != null) IconTap(key: ValueKey('remove-part-${p.id}'), icon: Lucide.trash2, label: 'Remove the unfinished upload', size: 18, onPressed: onRemove!),
      ]),
    );
  }
}

/// One step in the path, or a folder tab in the gallery.
class _FolderChip extends StatelessWidget {
  const _FolderChip({super.key, required this.label, required this.icon, required this.chosen, required this.onPressed, this.onLongPress});
  final String label;
  final LucideIcon icon;
  final bool chosen;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (isBevelChrome(t)) {
      return Padding(
        padding: EdgeInsetsDirectional.only(end: t.space(1)),
        child: RetroButton(onPressed: onPressed, onLongPress: onLongPress, icon: icon, label: label, toggled: chosen, faceHeight: 32),
      );
    }
    return Padding(
      padding: EdgeInsetsDirectional.only(end: t.space(1), top: t.space(1), bottom: t.space(1)),
      child: GlacierPressable(
        onPressed: onPressed,
        onLongPress: onLongPress,
        selected: chosen,
        semanticLabel: label,
        builder: (context, state) => Container(
          constraints: BoxConstraints(maxWidth: t.lenOf('14rem')),
          padding: EdgeInsets.symmetric(horizontal: t.space(2)),
          decoration: BoxDecoration(
            color: chosen || state.hovered || state.pressed || state.focused ? t.color('app-paper-3') : null,
            borderRadius: BorderRadius.circular(t.radius('md')),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            GlacierScope(
              attrs: const {'hue': 'amber'},
              child: Builder(builder: (context) => AppIcon(icon, size: 16, color: icon == Lucide.folder || icon == Lucide.folderOpen ? settingsHue(context.tokens) : t.color('app-ink-2'))),
            ),
            SizedBox(width: t.space(1) + 2),
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: chosen ? 'semibold' : 'medium'))),
          ]),
        ),
      ),
    );
  }
}

/// A small button with an icon and a word: the sort.
class _ToolButton extends StatelessWidget {
  const _ToolButton({super.key, required this.icon, required this.label, required this.onPressed, this.semanticLabel});
  final LucideIcon icon;
  final String label;
  final String? semanticLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (isBevelChrome(t)) return RetroButton(onPressed: onPressed, icon: icon, label: label, semanticLabel: semanticLabel, faceHeight: 36);
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: semanticLabel ?? label,
      builder: (context, state) => Container(
        height: t.lenOf('2.25rem'),
        padding: EdgeInsets.symmetric(horizontal: t.space(3)),
        decoration: BoxDecoration(
          color: state.pressed || state.hovered ? t.color('app-paper-3') : t.color('app-paper-2'),
          borderRadius: BorderRadius.circular(t.radius('full')),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(icon, size: 15, color: t.color('app-ink-2'), wash: false),
          SizedBox(width: t.space(1) + 2),
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink')))),
        ]),
      ),
    );
  }
}

/// Upload: the screen's one strong button.
class _UploadButton extends StatelessWidget {
  const _UploadButton({required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (isBevelChrome(t)) return RetroButton(key: const ValueKey('files-upload'), onPressed: onPressed, icon: Lucide.hardDriveUpload, label: 'Upload', primary: true, faceHeight: 36);
    final (fill, words) = strongFill(t);
    final off = onPressed == null;
    return GlacierPressable(
      key: const ValueKey('files-upload'),
      onPressed: onPressed,
      semanticLabel: 'Upload files',
      builder: (context, state) => Opacity(
        opacity: off ? 0.4 : 1,
        child: Container(
          height: t.lenOf('2.25rem'),
          padding: EdgeInsets.symmetric(horizontal: t.space(3) + 2),
          decoration: BoxDecoration(color: fill.withValues(alpha: state.buttonOpacity(.85)), borderRadius: BorderRadius.circular(t.radius('full'))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(Lucide.hardDriveUpload, size: 16, color: words, wash: false),
            SizedBox(width: t.space(2)),
            Text('Upload', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: words)),
          ]),
        ),
      ),
    );
  }
}

/// A space with no files yet: what goes here, and how.
class _Empty extends StatelessWidget {
  const _Empty({required this.canUpload, required this.onUpload, required this.drop, this.mine = false});
  final bool canUpload;
  final VoidCallback onUpload;
  final bool drop;

  /// An account's own drive (GMFB-37): it says whose devices see what is put here.
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(t.space(6)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          GlacierScope(
            attrs: const {'hue': 'amber'},
            child: Builder(builder: (context) {
              final t = context.tokens;
              return Container(
                width: 96,
                height: 96,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bevel ? null : settingsHueWash(t),
                  shape: bevel ? BoxShape.rectangle : BoxShape.circle,
                  border: bevel ? Border.all(color: DialupColors.of(t).shadow) : null,
                ),
                child: AppIcon(Lucide.folderOpen, size: 44, color: settingsHue(t)),
              );
            }),
          ),
          SizedBox(height: t.space(4)),
          Text('No files yet', style: pageText(t, t.fontSize('lg'), weight: 'semibold', color: t.color('app-ink'))),
          SizedBox(height: t.space(1)),
          Text(
            mine
                ? (drop ? 'Upload files, or drop them anywhere here. They show up on every device signed in to your account, and no one else can open them.' : 'Upload files to keep them on every device signed in to your account. No one else can open them.')
                : canUpload
                ? (drop ? 'Upload files, or drop them anywhere here. Everyone in the space can see and open them, and no one else can.' : 'Upload files for everyone in the space. Everyone in it can see and open them, and no one else can.')
                : 'Files added here show up for everyone in the space.',
            textAlign: TextAlign.center,
            style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'), height: 1.4),
          ),
          if (canUpload) ...[SizedBox(height: t.space(4)), _UploadButton(onPressed: onUpload)],
          SizedBox(height: t.space(3)),
          Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon(Lucide.lock, size: 12, color: t.color('app-ink-3'), wash: false),
            SizedBox(width: t.space(1)),
            Text('Sealed end to end', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ]),
        ]),
      ),
    );
  }
}

/// Over the space while files are dragged onto the window: where they go.
class _DropHint extends StatelessWidget {
  const _DropHint();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // Its edge is drawn from the top down both sides to meet at the foot, and what it says rises into place.
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Pace.time(context, Pace.large),
        curve: Pace.arrive,
        builder: (context, v, child) => Padding(
          padding: EdgeInsets.all(t.space(3)),
          child: CustomPaint(
            painter: EdgeDrawn(v, line: t.color('app-accent'), ground: t.color('glacier-bg').withValues(alpha: 0.88 * v), radius: isBevelChrome(t) ? 0 : t.radius('xl')),
            child: Center(child: Transform.translate(offset: Offset(0, Pace.rise * (1 - v)), child: child)),
          ),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(Lucide.hardDriveUpload, size: 40, color: t.color('app-accent')),
          SizedBox(height: t.space(2)),
          Text('Drop to add them here', style: pageText(t, t.fontSize('lg'), weight: 'semibold', color: t.color('app-ink'))),
        ]),
      ),
    );
  }
}

/// How much of the space's room its files take.
class _QuotaLine extends StatelessWidget {
  const _QuotaLine({required this.used, required this.quota, required this.bottom});
  final int used, quota;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    final share = (used / quota).clamp(0.0, 1.0);
    final line = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), bottom + t.space(2)),
      child: Row(children: [
        AppIcon(Lucide.hardDrive, size: 14, color: t.color('app-ink-3'), wash: false),
        SizedBox(width: t.space(2)),
        RollText('${fileSize(used)} of ${fileSize(quota)}', value: used, key: const ValueKey('files-quota'), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        SizedBox(width: t.space(3)),
        // Dial-Up: the bar in a sunken white well, so its whole track shows on the grey (at 0 B there was no bar at all).
        Expanded(child: () {
          final bar = GlacierProgressBar(value: share * 100, size: GlacierProgressBarSize.sm, tone: share > 0.9 ? GlacierProgressBarTone.danger : GlacierProgressBarTone.accent, ariaLabel: 'Room used');
          return bevel ? DialupWell(child: Padding(padding: const EdgeInsets.all(2), child: bar)) : bar;
        }()),
      ]),
    );
    return bevel ? ColoredBox(color: DialupColors.of(t).chrome, child: line) : DecoratedBox(decoration: BoxDecoration(border: Border(top: BorderSide(color: t.color('app-rule'), width: t.len('glacier-hairline')))), child: line);
  }
}

// --- a file's menu ----------------------------------------------------------------------------------------------------

/// [f]'s menu: open, save, share; and rename, move and delete where this device may. [here] is the folder the screen
/// shows (where Move's new folder is made).
void showFileMenu(BuildContext context, VoiceChannel c, SpaceFile f, {required FilesStore store, VoidCallback? onOpen, String? here}) {
  final may = store.canChange(c, f);
  final mine = Drive.isDrive(c);
  showChoices(context, title: '${f.name}\n${fileSize(f.size)} · ${fileWho(f)} · ${listWhen(f.when)}', choices: [
    if (onOpen != null) Choice('Open', Lucide.eye, onOpen),
    // From an account's own drive into a chat (GMFB-37): the file is sent there as any file picked on this device is.
    // Not in a browser, where a file that came down is held in the tab and is no path to send from.
    if (mine && !store.browser) Choice('Send to a chat', Lucide.send, () => sendFileToChat(context, c, f, store: store)),
    // In a call with Watch together on: the file played on everyone's device, in step (lib/plugins/watch_together.dart).
    if ((f.kind == FileKind.video || f.kind == FileKind.audio) && WatchTogetherPlugin.onInCall())
      Choice('Watch together in the call', Lucide.film, () {
        WatchTogether.instance.start(f, c);
        watchNow(context);
      }),
    // A link anyone can open in a browser, which runs out or is turned off (lib/ui/files_space/deal_room.dart).
    Choice('Share as a link', Lucide.link, () => shareAsLink(context, c, [f], store: store, title: f.name)),
    if (FilePlatform.canReveal) if (store.cached(f) case final String path) Choice('Reveal in folder', Lucide.folder, () => FilePlatform.reveal(path)),
    if (FilePlatform.canSave) Choice(_saveWord, LucideMore.download, () => fileAction(context, c, f, store, (path) => FilePlatform.save(path, f.name, f.mime), doneWords: true)),
    if (FilePlatform.canShare) Choice('Share', Lucide.share2, () => fileAction(context, c, f, store, (path) => FilePlatform.share(path, f.name, f.mime))),
    if (may) Choice('Rename', Lucide.pencil, () => askFileWords(context, title: 'Rename', initial: f.name, then: (n) => store.rename(c, f, n))),
    if (may) Choice('Move to folder', Lucide.folderInput, () => _moveTo(context, c, f, store, here: here)),
    if (may)
      Choice('Delete', Lucide.trash2, () {
        showChoices(context, title: mine ? 'Delete ${f.name}? It goes from every device of your account.' : 'Delete ${f.name}? It goes for everyone in the space.', choices: [
          Choice('Delete', Lucide.trash2, () async {
            final ok = await store.delete(c, f);
            if (!ok && context.mounted) toast(context, 'Couldn\'t delete it.', tone: GlacierToastTone.danger);
          }, danger: true),
        ]);
      }, danger: true),
  ]);
}

String get _saveWord => FilePlatform.canShare ? 'Save' : 'Download';

/// Where [f] may go: the top, or any folder at any depth (each by its name, with where it is under it), or a new one in
/// the folder shown.
void _moveTo(BuildContext context, VoiceChannel c, SpaceFile f, FilesStore store, {String? here}) {
  final folders = store.of(c).folders.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  final into = here != null && SpaceFile.folderNames(here).length < SpaceFile.maxDepth ? here : null;
  Future<void> move(String? destination) async {
    final current = store.of(c).files[f.id];
    if (current == null || current.folder != f.folder || !await store.move(c, current, destination)) {
      if (context.mounted) toast(context, "Couldn't move that file.", tone: GlacierToastTone.danger);
    }
  }

  showChoices(context, title: 'Move ${f.name} to', choices: [
    if (f.folder != null) Choice('The top of the space', Lucide.layoutGrid, () => move(null)),
    for (final d in folders)
      if (d != f.folder) Choice(SpaceFile.folderName(d), Lucide.folder, () => move(d), hint: SpaceFile.folderParent(d) == null ? null : folderWhere(SpaceFile.folderParent(d)!)),
    Choice('New folder', Lucide.folderPlus, () => askFileWords(context, title: 'New folder', hint: into == null ? 'At the top of the space.' : 'In ${SpaceFile.folderName(into)}.', then: (name) async {
          final d = SpaceFile.joinFolder(into, name);
          if (d == null || !await store.newFolder(c, name, parent: into)) {
            if (context.mounted) toast(context, "Couldn't make that folder.", tone: GlacierToastTone.danger);
            return;
          }
          await move(d);
        })),
  ]);
}

/// Brings [f] down where it isn't here yet, then does [then] with its path, saying what went wrong where it did.
Future<void> fileAction(BuildContext context, VoiceChannel c, SpaceFile f, FilesStore store, Future<Object?> Function(String path) then, {bool doneWords = false}) async {
  final toastOf = GlacierToast.of(context);
  if (store.cached(f) == null) toastOf.toast(message: Text('Getting ${f.name}…'));
  try {
    final path = await store.fetch(c, f);
    final said = await then(path);
    if (doneWords && said is String) toastOf.toast(message: Text(said), tone: GlacierToastTone.success);
  } on FilesError catch (e) {
    if (e.status != -1) toastOf.toast(message: Text(e.message), tone: GlacierToastTone.danger);
  } catch (e) {
    toastOf.toast(message: Text('Couldn\'t: $e'), tone: GlacierToastTone.danger);
  }
}

/// Asks for a line of words (a name, a folder), then gives it to [then].
void askFileWords(BuildContext context, {required String title, String initial = '', String? hint, required void Function(String words) then}) {
  push<void>(context, (_) => _WordsPage(title: title, initial: initial, hint: hint, then: then));
}

/// The page [askFileWords] opens: one field and Done. An empty answer is not taken.
class _WordsPage extends StatefulWidget {
  const _WordsPage({required this.title, required this.initial, required this.then, this.hint});
  final String title;
  final String initial;
  final String? hint;
  final void Function(String words) then;

  @override
  State<_WordsPage> createState() => _WordsPageState();
}

class _WordsPageState extends State<_WordsPage> {
  late final _words = TextEditingController(text: widget.initial);

  @override
  void initState() {
    super.initState();
    // A file's name chosen up to its ending, so typing replaces the name and keeps the kind.
    final dot = widget.initial.lastIndexOf('.');
    _words.selection = TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : widget.initial.length);
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _done() {
    if (_words.text.trim().isEmpty) return;
    widget.then(_words.text.trim());
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: widget.title,
      body: ListView(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8)),
        children: [
          PaneSection(
            description: widget.hint == null ? null : Text(widget.hint!),
            children: [
              SettingRowBox(child: GlacierInput(controller: _words, ariaLabel: widget.title, autoFocus: true, autoCapitalize: TextCapitalization.sentences, size: GlacierFieldSize.md, onSubmitted: (_) => _done())),
            ],
          ),
          SizedBox(height: t.space(4)),
          PaneSection(children: [SettingRow(key: const ValueKey('file-words-save'), icon: AppIcon(Lucide.check, size: 18), label: 'Save', onPress: _done)]),
        ],
      ),
    );
  }
}
