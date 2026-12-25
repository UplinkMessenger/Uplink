/// Actions shared by the file list and preview. The caller supplies the
/// optional Open action so the menu never has to import either screen.
library;

import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../plugins/watch_together.dart';
import '../../ui/common/common.dart';
import '../../voice/channels.dart';
import '../../voice/voice.dart';
import '../../voice/watch_together.dart';
import '../drive.dart';
import '../file_platform.dart';
import '../files_store.dart';
import 'deal_room.dart';
import 'send_to_chat.dart';

/// Who added a file, in words: "You", their name, or someone.
String fileWho(SpaceFile f) {
  final me = Voice.instance.me;
  if (me != null && f.by == me) return 'You';
  if (f.byName.isNotEmpty) return f.byName;
  return Voice.instance.nameOf(f.by);
}

/// A folder's path in words, from the top down: "Trip › Day 2".
String folderWhere(String path) => SpaceFile.folderNames(path).join(' › ');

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
    // A link anyone can open in a browser, which runs out or is turned off (lib/files/ui/deal_room.dart).
    Choice('Share as a link', Lucide.link, () => shareAsLink(context, c, [f], store: store, title: f.name)),
    if (FilePlatform.canReveal) if (store.cached(f) case final String path) Choice('Reveal in folder', Lucide.folder, () => FilePlatform.reveal(path)),
    if (FilePlatform.canSave) Choice(saveFileLabel, LucideMore.download, () => fileAction(context, c, f, store, (path) => FilePlatform.save(path, f.name, f.mime), doneWords: true)),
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

String get saveFileLabel => FilePlatform.canShare ? 'Save' : 'Download';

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
