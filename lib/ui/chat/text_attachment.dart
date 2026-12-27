/// A file that came with a text and is not a picture, a video or a sound: a contact's card, a PDF, a calendar
/// invitation. It was drawn as its name in a pill that did nothing. Now a press reads it from the phone
/// ([Sms.part]) into a file of the app's own and offers what this device can do with it: open it in whichever app
/// reads its kind, save it, share it (lib/files/file_platform.dart).
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../appearance/backgrounds.dart' show lookCorner;
import '../../platform_info.dart';
import '../../files/file_platform.dart';
import '../../files/received_file.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../sms.dart';
import 'chat_text_file.dart';
import '../common/common.dart';
import 'received_file_ui.dart';

/// What a file of [type] is called where it has no name, and the ending its file goes by.
({String label, String ending}) textFileKind(String type) {
  final ending = core.chatTextSuffix(type);
  // Keep the English label for the fallback filename. Translate only when drawn.
  return (
    ending: ending,
    label: switch (ending) {
      'vcf' => 'Contact card',
      'ics' => 'Calendar invitation',
      'pdf' => 'PDF',
      'md' => 'Markdown',
      'txt' => 'Text file',
      'zip' => 'Zip file',
      'heic' || 'svg' => 'Picture',
      'doc' || 'docx' => 'Word document',
      'xls' || 'xlsx' => 'Spreadsheet',
      _ => 'File',
    },
  );
}

/// A safe leaf name for keeping a received attachment.
String textFileName(Attachment a) {
  final kind = textFileKind(a.type);
  return core.chatTextName(name: a.name, label: kind.label, ending: kind.ending);
}

class TextAttachmentPill extends StatefulWidget {
  const TextAttachmentPill({super.key, required this.attachment, required this.ground, required this.ink, this.read, this.folder});
  final Attachment attachment;
  final Color ground;
  final Color ink;

  /// Reads the file's bytes; the phone's own otherwise ([Sms.part]). Given by a test.
  final Future<Uint8List?> Function(int id)? read;

  /// Where its file is kept; the device's folder for passing files otherwise. Given by a test.
  final Directory? folder;

  @override
  State<TextAttachmentPill> createState() => _TextAttachmentPillState();
}

/// The file on this device, read from the phone the first time; null where it could not be had.
Future<String?> textAttachmentFile(Attachment attachment, {Directory? folder, Future<Uint8List?> Function(int id)? read}) async {
  try {
    if (Sms.browser) {
      final bytes = await (read ?? Sms.instance.part)(attachment.id);
      if (bytes == null || bytes.isEmpty) return null;
      return Uri.dataFromBytes(bytes, mimeType: 'application/octet-stream').toString();
    }
    final dir = Directory('${(folder ?? Directory.systemTemp).path}${PlatformInfo.pathSeparator}ghost-text-files${PlatformInfo.pathSeparator}${attachment.id}');
    final file = File('${dir.path}${PlatformInfo.pathSeparator}${textFileName(attachment)}');
    if (await file.exists() && await file.length() > 0) return file.path;
    final bytes = await (read ?? Sms.instance.part)(attachment.id);
    if (bytes == null || bytes.isEmpty) return null;
    await dir.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    await markFromInternet(file.path);
    return file.path;
  } catch (_) {
    return null;
  }
}

class _TextAttachmentPillState extends State<TextAttachmentPill> {
  bool _busy = false;

  Attachment get _a => widget.attachment;

  Future<void> _with(Future<void> Function(String path, String name) then) async {
    if (_busy) return;
    setState(() => _busy = true);
    final path = await textAttachmentFile(_a, folder: widget.folder, read: widget.read);
    if (!mounted) return;
    setState(() => _busy = false);
    if (path == null) return toast(context, 'That file could not be read from the phone.', tone: GlacierToastTone.danger);
    await then(path, textFileName(_a));
  }

  void _press() {
    final name = textFileName(_a);
    final opens = FilePlatform.canOpen && !FilePlatform.runsCode(name);
    showChoices(context, title: name, choices: [
      if (opens) Choice('Open', Lucide.externalLink, () => _with((path, name) => openReceivedFile(context, path, name)), hint: 'In the app that reads it'),
      if (FilePlatform.canSave)
        Choice('Save', Lucide.download, () => _with((path, name) async {
              try {
                final said = await FilePlatform.save(path, name, _a.type);
                if (said != null && mounted) toast(context, said);
              } catch (_) {
                if (mounted) toast(context, 'Couldn\'t save the file', tone: GlacierToastTone.danger);
              }
            })),
      if (FilePlatform.canShare) Choice('Share', Lucide.share2, () => _with((path, name) => FilePlatform.share(path, name, _a.type))),
      ?MessageMenuScope.more(context),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final kind = textFileKind(_a.type);
    final name = textFileName(_a);
    final text = Sms.browser ? null : ChatTextKind.of(name, _a.type);
    if (text != null) {
      return MenuTarget(
        open: _press,
        child: ChatTextFile(
          key: ValueKey('text-file-${_a.id}'), name: name, mime: _a.type, kind: text, onDevice: true,
          resolve: () => textAttachmentFile(_a, folder: widget.folder, read: widget.read),
        ),
      );
    }
    final label = kind.label.t;
    final named = (_a.name ?? '').trim();
    final ink = widget.ink;
    return GlacierPressable(
      key: ValueKey('text-file-${_a.id}'),
      onPressed: _press,
      onLongPress: _press,
      semanticLabel: '${named.isEmpty ? label : named}. Open, save or share',
      builder: (context, state) => Container(
        margin: EdgeInsets.only(bottom: t.space(1)),
        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
        decoration: BoxDecoration(color: widget.ground, borderRadius: BorderRadius.circular(lookCorner(t, '1rem', most: 1))),
        child: Opacity(
          opacity: state.buttonOpacity(.7),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox.square(dimension: 22, child: Center(child: _busy ? const GhostSpinner(size: 16) : AppIcon(kind.ending == 'vcf' ? Lucide.contactRound : Lucide.file, size: 20, color: ink, wash: false))),
            SizedBox(width: t.space(2)),
            Flexible(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(named.isEmpty ? label : named, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
                if (named.isNotEmpty && kind.label != 'File') Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: ink.withValues(alpha: 0.7))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
