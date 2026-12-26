import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show Uint8List, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_notes/uplink_notes.dart' show MarkdownView;

import '../../account/account.dart' show Account;
import '../../art/app_icon.dart';
import '../../files/file_kinds.dart';
import '../../files/file_platform.dart';
import '../../files/file_sink.dart' show HeldFiles;
import '../../files/files_model.dart' show SpaceFile;
import '../../files/received_file.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../common/boned.dart';
import '../common/common.dart';

/// A read-only preview. Scripts and HTML are always displayed as source.
enum ChatTextKind {
  markdown,
  text,
  code;

  static ChatTextKind? of(String name, [String mime = '']) {
    final ending = FileKind.endingOf(name);
    final type = mime.split(';').first.trim().toLowerCase();
    if (const {'md', 'markdown', 'mdown', 'mkd'}.contains(ending) ||
        type == 'text/markdown' ||
        type == 'text/x-markdown') {
      return markdown;
    }
    if (const {'csv', 'tsv'}.contains(ending) || type == 'application/json') return code;
    // Preserve the contact and calendar actions for structured text attachments.
    if (const {'vcf', 'ics'}.contains(ending) ||
        type.contains('vcard') ||
        type.contains('calendar') ||
        type == 'text/directory') {
      return null;
    }
    return switch (FileKind.of(name, type)) {
      FileKind.text => text,
      FileKind.code => code,
      _ => null,
    };
  }
}

/// Read a bounded portion, preferring a paragraph or line break. A long
/// unbroken line may span pages, but a UTF-8 character must never do so.
Future<({String text, int? next})> readChatText(
  String path, {
  required int start,
  required int limit,
  bool held = false,
}) async {
  final Uint8List bytes;
  if (held) {
    final part = await HeldFiles.part(path, start, limit + 1);
    if (part == null) throw const FileSystemException();
    bytes = part;
  } else {
    final file = await File(path).open();
    try {
      await file.setPosition(start);
      bytes = await file.read(limit + 1);
    } finally {
      await file.close();
    }
  }
  if (bytes.contains(0)) throw const FormatException();
  if (bytes.length <= limit) return (text: utf8.decode(bytes), next: null);
  var end = limit;
  while (end > 0 && bytes[end] & 0xc0 == 0x80) {
    end--;
  }
  if (end == 0) throw const FormatException();
  final line = bytes.lastIndexOf(10, end - 1);
  if (line > limit ~/ 2) {
    end = line + 1;
    for (var i = line; i > limit ~/ 2; i--) {
      if (bytes[i] == 10 && bytes[i - 1] == 10) {
        end = i + 1;
        break;
      }
    }
  }
  return (text: utf8.decode(Uint8List.sublistView(bytes, 0, end)), next: start + end);
}

class ChatTextFile extends StatefulWidget {
  const ChatTextFile({
    super.key,
    required this.name,
    required this.kind,
    required this.resolve,
    this.local,
    this.mime,
    this.size = 0,
    this.received = true,
    this.held = false,
    this.onDevice = false,
  });

  final String name;
  final ChatTextKind kind;
  final Future<String?> Function() resolve;
  final String? local, mime;
  final int size;
  final bool received, held, onDevice;

  /// Lets go of the previews kept. For a network signed out of: once it is signed in again, perhaps as someone else, the
  /// same file ids may name other files.
  static void forgetPreviews() => _ChatTextFileState._kept = {};

  // Opening a chat must not start a large or unbounded download.
  bool get _canPreview => local != null || onDevice || (size > 0 && size <= 256 * 1024);

  @override
  State<ChatTextFile> createState() => _ChatTextFileState();
}

class _ChatTextFileState extends State<ChatTextFile> {
  /// The previews read last, so that a row scrolled away and back has its own in its first frame and nothing in the
  /// chat moves (as a link's card has, Embeds.now). Each is kept under its row's own key, which says whose file it is
  /// and which one, with its name and size, so two files of one name never share one. In memory alone, and for one
  /// account at a time.
  static const _mostKept = 64;
  static Map<(Key, String, int), String> _kept = {};
  static String? _keptFor;

  static Map<(Key, String, int), String> _previews() {
    final account = Account.instance.address;
    if (account != _keptFor) {
      _keptFor = account;
      _kept = {};
    }
    return _kept;
  }

  Future<String?>? _fetch;
  late String? _known = _recall();
  Future<String?>? _preview;
  int _reads = 0;
  bool _busy = false;

  @override
  void didUpdateWidget(ChatTextFile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The same attachment can acquire a local copy after the first preview
    // failed. Ignore the resolve closure since callers recreate it on rebuild.
    if (oldWidget.local != widget.local || oldWidget.held != widget.held || oldWidget.name != widget.name) {
      _fetch = null;
      _preview = null;
      _known = null;
    } else if (oldWidget._canPreview != widget._canPreview) {
      _preview = null;
      _known = _recall();
    }
  }

  (Key, String, int)? get _id => switch (widget.key) {
    final key? when widget._canPreview => (key, widget.name, widget.size),
    _ => null,
  };

  String? _recall() {
    final id = _id, kept = _previews();
    final text = kept.remove(id);
    // The last asked for goes last, and the first is let go of first.
    if (id != null && text != null) kept[id] = text;
    return text;
  }

  Future<String?> _path() async {
    if (widget.local case final path?) return path;
    final fetch = _fetch ??= widget.resolve();
    String? result;
    try {
      result = await fetch;
      return result;
    } finally {
      if (result == null && _fetch == fetch) _fetch = null;
    }
  }

  Future<String?> _peek() async {
    if (!widget._canPreview) return null;
    // Those of the account it is read for: where another signs in meanwhile, it goes with them.
    final id = _id, kept = _previews(), read = ++_reads;
    await Future<void>.microtask(() {});
    if (!mounted) return null;
    final path = await _path();
    if (path == null || !mounted) return null;
    String text;
    try {
      final page = await readChatText(path, start: 0, limit: 4096, held: widget.held);
      text = page.text.split('\n').take(16).join('\n').trimRight();
    } on FormatException {
      // Not text, whatever its name says: nothing to show, now or the next time.
      text = '';
    }
    // Only the newest read is kept, where the file changed under an older one.
    if (id != null && read == _reads) {
      kept[id] = text;
      if (kept.length > _mostKept) kept.remove(kept.keys.first);
    }
    return text;
  }

  Future<void> _open({bool download = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final source = widget;
      final resolved = await _path();
      if (!mounted || source.name != widget.name || source.held != widget.held) return;
      final path = widget.local ?? resolved;
      if (path == null) return toast(context, 'File unavailable'.t);
      final file = widget;
      if (download) {
        await _download(context, file, path);
      } else {
        await push<void>(context, (_) => _ChatTextPage(file: file, path: path));
      }
    } catch (_) {
      if (mounted) toast(context, 'Could not read this file'.t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final f = widget;
    final ink = t.color('app-ink-2');
    final name = SpaceFile.cleanName(f.name);
    final code = f.kind == ChatTextKind.code;
    return Container(
      width: t.lenOf('30rem'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(t.radius('md')),
        border: Border.all(color: t.color('app-rule')),
        color: t.color('glacier-bg'),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!Boned.within(context))
            FutureBuilder<String?>(
              future: _known != null ? null : _preview ??= _peek(),
              builder: (context, snapshot) {
                final read = snapshot.connectionState == ConnectionState.done, style = pageText(t, t.fontSize('sm'), mono: code, height: 1.45, color: ink);
                // The words' room while they are read: as many lines as a file this long may have, five at most.
                if (_known == null && !read && f._canPreview) {
                  final lines = f.size == 0 ? 5 : (f.size / 32).ceil().clamp(1, 5);
                  return Boned(
                    label: null,
                    child: Padding(
                      padding: EdgeInsets.all(t.space(3)),
                      child: Text([for (var i = 0; i < lines; i++) boneWords(28, i)].join('\n'), maxLines: lines, overflow: TextOverflow.ellipsis, style: style),
                    ),
                  );
                }
                final text = _known ?? (read ? snapshot.data : null);
                if (text == null || text.isEmpty) return const SizedBox.shrink();
                return GlacierPressable(
                  semanticLabel: 'Open $name',
                  onPressed: _open,
                  builder: (context, state) => Container(
                    padding: EdgeInsets.all(t.space(3)),
                    child: f.kind == ChatTextKind.markdown
                        ? MarkdownView(markdown: text, lines: 5.2)
                        : Text(
                            text,
                            maxLines: 5,
                            overflow: TextOverflow.ellipsis,
                            style: style,
                          ),
                  ),
                );
              },
            ),
          ColoredBox(
            color: t.color('app-paper-2'),
            child: Row(
              children: [
                Expanded(
                  child: GlacierPressable(
                    semanticLabel: 'Open $name',
                    onPressed: _open,
                    builder: (context, state) => Padding(
                      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                      child: Row(
                        children: [
                          AppIcon(code ? Lucide.fileCode : Lucide.fileText, size: 19, color: ink),
                          SizedBox(width: t.space(2)),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink')),
                                ),
                                if (f.size > 0)
                                  Text(fileSize(f.size), style: pageText(t, t.fontSize('xs'), color: ink)),
                              ],
                            ),
                          ),
                          if (_busy) const GhostSpinner(size: 14) else AppIcon(Lucide.maximize, size: 15, color: ink),
                        ],
                      ),
                    ),
                  ),
                ),
                if (FilePlatform.canSave)
                  IconTap(icon: Lucide.download, size: 18, label: 'Download', onPressed: () => _open(download: true)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _download(BuildContext context, ChatTextFile file, String path) async {
  final name = SpaceFile.cleanName(file.name);
  try {
    if (file.received && !kIsWeb && !file.held) await markFromInternet(path);
    final result = await FilePlatform.save(path, name, file.mime ?? FileKind.mimeOf(name));
    if (context.mounted && result != null) toast(context, result);
  } catch (_) {
    if (context.mounted) toast(context, "Couldn't save the file".t);
  }
}

class _ChatTextPage extends StatefulWidget {
  const _ChatTextPage({required this.file, required this.path});
  final ChatTextFile file;
  final String path;

  @override
  State<_ChatTextPage> createState() => _ChatTextPageState();
}

class _ChatTextPageState extends State<_ChatTextPage> {
  final _parts = <String>[];
  int? _next = 0;
  bool _loading = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || _next == null) return;
    _loading = true;
    try {
      final page = await readChatText(widget.path, start: _next!, limit: 64 * 1024, held: widget.file.held);
      _parts.add(page.text);
      _next = page.next;
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final f = widget.file;
    final name = SpaceFile.cleanName(f.name);
    return GhostPage(
      title: name,
      actions: [
        if (FilePlatform.canSave)
          IconTap(icon: Lucide.download, label: 'Download', onPressed: () => _download(context, f, widget.path)),
        if (FilePlatform.canShare)
          IconTap(
            icon: Lucide.share2,
            label: 'Share',
            onPressed: () async {
              try {
                await FilePlatform.share(widget.path, name, f.mime ?? FileKind.mimeOf(name));
              } catch (_) {
                if (context.mounted) toast(context, "Couldn't share the file".t);
              }
            },
          ),
      ],
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: t.lenOf('60rem')),
          child: ListView.builder(
            padding: EdgeInsets.all(t.space(5)),
            itemCount: _parts.length + 1,
            itemBuilder: (context, i) {
              if (i == _parts.length) {
                if (_failed) return Text('Could not read this file'.t, style: pageText(t, t.fontSize('sm')));
                if (_next == null) return const SizedBox.shrink();
                // The next page is read only when scrolled into view.
                if (!_loading) _more();
                return const Center(child: GhostSpinner());
              }
              final text = _parts[i];
              if (f.kind == ChatTextKind.markdown) {
                return Semantics(
                  label: text,
                  child: MarkdownView(markdown: text, peek: false),
                );
              }
              final code = f.kind == ChatTextKind.code;
              final words = Text(text, style: pageText(t, t.fontSize('md'), mono: code, height: 1.5));
              return code ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: words) : words;
            },
          ),
        ),
      ),
    );
  }
}
