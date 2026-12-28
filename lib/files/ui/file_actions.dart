/// Actions shared by the file list and preview. The caller supplies the
/// optional Open action so the menu never has to import either screen.
library;

import 'dart:async';

import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../app_state.dart';
import '../../appearance/backgrounds.dart' show strongFill;
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart' show pageText;
import '../../l10n/words.dart';
import '../../plugins/watch_together.dart';
import '../../ui/common/common.dart';
import '../../ui/plugins_page/torrents.dart' show openTorrents, torrentsEnabled;
import '../../ui/dialup/bevel.dart';
import '../../ui/dialup/retro_button.dart';
import '../../voice/channels.dart';
import '../../voice/voice.dart';
import '../../voice/watch_together.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../drive.dart';
import '../file_platform.dart';
import '../files_store.dart';
import 'deal_room.dart';
import 'send_to_chat.dart';
import 'transfer_actions.dart';

/// Who added a file, in words: "You", their name, or someone.
String fileWho(SpaceFile f) {
  final author = core.filesUploader(by: f.by, me: Voice.instance.me, authors: [(id: f.by, name: f.byName)]);
  if (author.mine) return 'You';
  return author.name ?? Voice.instance.nameOf(f.by);
}

/// A folder's path in words, from the top down: "Trip › Day 2".
String folderWhere(String path) => SpaceFile.folderNames(path).join(' › ');

/// [f]'s menu: open, save, share; and rename, move and delete where this device may. [here] is the folder the screen
/// shows (where Move's new folder is made).
void showFileMenu(BuildContext context, VoiceChannel c, SpaceFile f, {required FilesStore store, VoidCallback? onOpen, String? here}) async {
  final menu = await store.of(c).menu(f.id, folder: false, device: (
    open: onOpen != null, browser: store.browser, watch: WatchTogetherPlugin.onInCall(),
    reveal: FilePlatform.canReveal, save: FilePlatform.canSave, share: FilePlatform.canShare,
  ));
  if (!context.mounted || menu == null) return;
  final actions = menu.actions;
  final app = AppState.maybeOf(context);
  final torrents = app != null && torrentsEnabled(app) && !store.browser && actions.contains('link');
  showChoices(context, title: '${f.name}\n${fileSize(f.size)} · ${fileWho(f)} · ${listWhen(f.when)}', choices: [
    if (actions.contains('open') && onOpen != null) Choice('Open', Lucide.eye, onOpen),
    // From an account's own drive into a chat (GMFB-37): the file is sent there as any file picked on this device is.
    // Not in a browser, where a file that came down is held in the tab and is no path to send from.
    if (actions.contains('send')) Choice('Send to a chat', Lucide.send, () => sendFileToChat(context, c, f, store: store)),
    // In a call with Watch together on: the file played on everyone's device, in step (lib/plugins/watch_together.dart).
    if (actions.contains('watch'))
      Choice('Watch together in the call', Lucide.film, () {
        WatchTogether.instance.start(f, c);
        watchNow(context);
      }),
    // A link anyone can open in a browser, which runs out or is turned off (lib/files/ui/deal_room.dart).
    if (actions.contains('link')) Choice('Share as a link', Lucide.link, () => shareAsLink(context, c, [f], store: store, title: f.name)),
    if (store.canFetchFromMembers(c, f))
      Choice('Download from members', Lucide.download, () {
        showChoices(context, title: 'Ask members for encrypted parts first. Peers may see your IP address. The relay can see you join a temporary room.'.t, choices: [
          Choice('Download', Lucide.download, () => fileAction(context, c, f, store, (_) async {
            if (context.mounted) toast(context, 'File downloaded.'.t);
            return null;
          }, fromMembers: true), hint: 'Use the relay for missing parts.'),
        ]);
      }),
    if (store.sharingWithMembers(c, f))
      Choice('Stop sharing with members', Lucide.x, () {
        store.stopDirect(c, f);
        toast(context, 'Sharing stopped. Copies already saved stay on those devices.'.t);
      })
    else if (store.sharingDirect(c, f))
      Choice('Stop sharing with my devices', Lucide.x, () {
        store.stopDirect(c, f);
        toast(context, 'Sharing stopped. Copies already saved stay on your devices.'.t);
      })
    else if (store.canKeepDirect(c, f))
      Choice('Keep available on this device', Lucide.laptop, () => offerDirectFile(context, c, f, store),
        hint: 'Share encrypted parts with your other devices.'),
    if (!store.sharingDirect(c, f) && store.canKeepForMembers(c, f))
      Choice('Share with space members', Lucide.users, () => offerDirectFile(context, c, f, store, includeMembers: true),
        hint: 'Help friends and other members download this file over Iroh.'),
    if (torrents && core.torrentMetadataFile(f.name))
      Choice('Add torrent', Lucide.magnet, () => fileAction(context, c, f, store, (path) async {
        if (context.mounted && identical(store, FilesStore.instance)) {
          await openTorrents(context, torrentPath: path, space: c, folder: here);
        }
        return null;
      })),
    if (torrents)
      Choice('Create torrent', Lucide.magnet, () => fileAction(context, c, f, store, (path) async {
        if (context.mounted && identical(store, FilesStore.instance)) {
          await openTorrents(context, sourcePath: path, sourceName: f.name);
        }
        return null;
      })),
    if (actions.contains('reveal')) if (store.cached(f) case final String path) Choice('Reveal in folder', Lucide.folder, () => FilePlatform.reveal(path)),
    if (actions.contains('save')) Choice(saveFileLabel, LucideMore.download, () => fileAction(context, c, f, store, (path) => FilePlatform.save(path, f.name, f.mime), doneWords: true)),
    if (actions.contains('share')) Choice('Share', Lucide.share2, () => fileAction(context, c, f, store, (path) => FilePlatform.share(path, f.name, f.mime))),
    if (actions.contains('rename')) Choice('Rename', Lucide.pencil, () => askFileWords(context, title: 'Rename', save: 'Rename', initial: f.name, then: (n) => store.rename(c, f, n))),
    if (actions.contains('move')) Choice('Move to folder', Lucide.folderInput, () => _moveTo(context, c, f, store, menu, here: here)),
    if (actions.contains('delete'))
      Choice('Delete', Lucide.trash2, () {
        showChoices(context, title: Drive.isDrive(c) ? 'Delete ${f.name}? It goes from every device of your account.' : 'Delete ${f.name}? It goes for everyone in the space.', choices: [
          Choice('Delete', Lucide.trash2, () async {
            final ok = await store.delete(c, f);
            if (!ok && context.mounted) toast(context, 'Couldn\'t delete it.', tone: GlacierToastTone.danger);
          }, danger: true),
        ]);
      }, danger: true),
  ]);
}

String get saveFileLabel => FilePlatform.canShare ? 'Save' : 'Download';

/// Where [f] may go: the top, or any folder at any depth (each by its name, with where it is under it), or a new one in
/// the folder shown.
void _moveTo(BuildContext context, VoiceChannel c, SpaceFile f, FilesStore store, core.FilesMenu menu, {String? here}) {
  final into = core.filesCanNest(here) ? here : null;
  Future<void> move(String? destination) async {
    final current = store.of(c).files[f.id];
    final same = core.filesMoveCurrent(previous: f.folder, current: current?.folder, present: current != null);
    if (!same || current == null || !await store.move(c, current, destination)) {
      if (context.mounted) toast(context, "Couldn't move that file.", tone: GlacierToastTone.danger);
    }
  }

  showChoices(context, title: 'Move ${f.name} to', choices: [
    if (menu.top) Choice('The top of the space', Lucide.layoutGrid, () => move(null)),
    for (final d in menu.destinations) Choice(SpaceFile.folderName(d), Lucide.folder, () => move(d), hint: SpaceFile.folderParent(d) == null ? null : folderWhere(SpaceFile.folderParent(d)!)),
    Choice('New folder', Lucide.folderPlus, () => askFileWords(context, title: 'New folder', save: 'Create'.t, hint: into == null ? 'At the top of the space.' : 'In ${SpaceFile.folderName(into)}.', then: (name) async {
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
Future<void> fileAction(BuildContext context, VoiceChannel c, SpaceFile f, FilesStore store, Future<Object?> Function(String path) then, {bool doneWords = false, bool fromMembers = false}) async {
  final toastOf = GlacierToast.of(context);
  if (store.cached(f) == null) toastOf.toast(message: Text('Getting ${f.name}…'));
  try {
    final path = await (fromMembers ? store.fetchFromMembers(c, f) : store.fetch(c, f));
    final said = await then(path);
    if (doneWords && said is String) toastOf.toast(message: Text(said), tone: GlacierToastTone.success);
  } on FilesError catch (e) {
    if (core.filesActionError(e.status)) toastOf.toast(message: Text(e.message), tone: GlacierToastTone.danger);
  } catch (e) {
    toastOf.toast(message: Text('Couldn\'t: $e'), tone: GlacierToastTone.danger);
  }
}

/// Asks for a name in a small dialog, then gives it to [then]. [save] is what its button says.
void askFileWords(BuildContext context, {required String title, String save = 'Save', String initial = '', String? hint, required void Function(String words) then}) {
  unawaited(showPanel<void>(context, (_) => _WordsDialog(title: title, save: save, initial: initial, hint: hint, then: then)));
}

/// The dialog [askFileWords] opens: one field and one button. An empty answer is not taken.
class _WordsDialog extends StatefulWidget {
  const _WordsDialog({required this.title, required this.save, required this.initial, required this.then, this.hint});
  final String title, save;
  final String initial;
  final String? hint;
  final void Function(String words) then;

  @override
  State<_WordsDialog> createState() => _WordsDialogState();
}

class _WordsDialogState extends State<_WordsDialog> {
  late final _words = TextEditingController(text: widget.initial);

  @override
  void initState() {
    super.initState();
    // A file's name chosen up to its ending, so typing replaces the name and keeps the kind.
    _words.selection = TextSelection(baseOffset: 0, extentOffset: core.filesNameSelection(widget.initial));
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _done() {
    final words = core.filesNameSubmission(_words.text);
    // Pressed again while it closes, the same name is not given twice.
    if (words == null || ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context).pop();
    widget.then(words);
  }

  @override
  Widget build(BuildContext context) => FileDialog(
        title: widget.title,
        words: widget.hint,
        field: GlacierInput(controller: _words, ariaLabel: widget.title, autoFocus: true, autoCapitalize: TextCapitalization.sentences, size: GlacierFieldSize.md, onSubmitted: (_) => _done()),
        action: FilePill(key: const ValueKey('file-words-save'), label: widget.save, icon: Lucide.check, strong: true, onPressed: _done),
      );
}

/// A small dialog over the files (a sheet on a phone): what it is about, [words] under that, a [field] where something
/// is typed, and one button at its end.
class FileDialog extends StatelessWidget implements UsagePage {
  const FileDialog({super.key, required this.title, this.words, this.field, required this.action});
  final String title;
  final String? words;
  final Widget? field;
  final Widget action;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => Analytics.instance.named('files', title);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    final safe = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Align(
      alignment: panelAlignment(context),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(3), safe.top + t.space(3), t.space(3), (keyboard > 0 ? keyboard : safe.bottom) + t.space(3)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: t.lenOf('25rem')),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(bevel ? 0 : t.radius('xl')),
            child: ColoredBox(
              color: t.color('app-paper-2'),
              child: SingleChildScrollView(
                padding: EdgeInsets.all(t.space(4)),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(title.t, style: pageText(t, t.fontSize('lg'), weight: 'bold', color: t.color('app-ink'))),
                  if (words != null) ...[
                    SizedBox(height: t.space(1)),
                    Text(words!.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
                  ],
                  if (field != null) ...[SizedBox(height: t.space(3)), field!],
                  SizedBox(height: t.space(4)),
                  Align(alignment: AlignmentDirectional.centerEnd, child: action),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A button of the files' pages (Open, Save, Share, Try again): an icon and a word; the [strong] one is the main action.
class FilePill extends StatelessWidget {
  const FilePill({super.key, required this.label, required this.icon, required this.onPressed, this.strong = false});
  final String label;
  final LucideIcon icon;
  final VoidCallback onPressed;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (isBevelChrome(t)) return RetroButton(onPressed: onPressed, icon: icon, label: label.t, primary: strong);
    // The strong one in the screen's one strong fill, as Upload's (teal in Mist, not a near-black beside the accent).
    final (strongColour, onStrong) = strongFill(t);
    final fill = strong ? strongColour : t.color('app-paper-2');
    final ink = strong ? onStrong : t.color('app-ink');
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label.t,
      builder: (context, state) => Container(
        padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2) + 2),
        decoration: BoxDecoration(color: fill.withValues(alpha: state.buttonOpacity(.85)), borderRadius: BorderRadius.circular(t.radius('full'))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon(icon, size: 16, color: ink, wash: false),
          SizedBox(width: t.space(2)),
          Text(label.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
        ]),
      ),
    );
  }
}
