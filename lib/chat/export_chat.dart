/// Exporting a conversation (GMFB-36, from the Uplink gap review: importing and exporting conversations was in Warp's
/// backlog, #373): its messages as a Markdown file, saved where the person says (a phone's Save to, a Mac's save panel,
/// Downloads elsewhere).
///
/// Markdown because it is plain text any app opens, and what the sister app Ghost.md keeps notes in: a heading with the
/// conversation's name and when it was exported, a heading for each day, and each message as "**Name** 14:05" over its
/// words, with any pictures or files named under it. Pictures and files themselves stay in the app.
///
/// Or, asked for (the ticket's "choice of format" and "with attachments"): as JSON, for another program to read
/// ([chatJson]); and either with its pictures and files, in a zip that holds the export and a "files" folder beside it,
/// each file linked from where its message names it ([writeExportZip]). A file that can't be read, or that would take
/// the zip past [exportFilesMost], is named as before and not linked.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../platform_info.dart';

import '../voice/hangout.dart';

/// One message as an export writes it, whatever kind of conversation it came from.
typedef ExportLine = ({DateTime at, String who, String text, List<String> files, String? replyTo, bool edited});

/// Where a message's file was put beside the export, as the export links it ("files/plan.pdf"): asked by the message's
/// place in the lines given and the file's place in its files. Null: only named.
typedef ExportLinks = String? Function(int line, int file);

/// One picture or file an export with attachments takes: whose it is ([line], [file], as [ExportLinks] counts), what
/// it is called, its size where that is known before it is read (0 where not), and how it is read: its path on this
/// device (a String), its bytes (a Uint8List), or null where it can't be had.
typedef ExportFile = ({int line, int file, String name, int size, Future<Object?> Function() read});

/// The most an export's pictures and files may come to, in bytes: what is past it is named and not packed.
final _limits = core.exportPlan(messages: 0, files: 0, web: false, saves: false);
int get exportFilesMost => _limits.bytes;
int get exportMessageLimit => _limits.most;

String chatMarkdown(String title, List<ExportLine> lines, {DateTime? now, String? where, ExportLinks? links}) =>
    _document(title, lines, now, where, links, false);

String chatJson(String title, List<ExportLine> lines, {DateTime? now, String? where, ExportLinks? links}) =>
    _document(title, lines, now, where, links, true);

String _document(String title, List<ExportLine> lines, DateTime? now, String? where, ExportLinks? links, bool json) =>
    core.exportChat(title: title, now: (now ?? DateTime.now()).toIso8601String(), place: where, asJson: json, mutLines: [
      for (final (i, line) in lines.indexed)
        (
          time: line.at.microsecondsSinceEpoch,
          at: line.at.toIso8601String(),
          who: line.who,
          text: line.text,
          replyTo: line.replyTo,
          edited: line.edited,
          files: [for (final (k, file) in line.files.indexed) (name: file, path: links?.call(i, k))],
        ),
    ]);

/// A space's chat as export lines: the chat and its threads, a thread's replies under a quote of where they hang.
List<ExportLine> spaceLines(HangoutRoom room, {String Function(String id)? nameOf}) {
  final messages = room.messages;
  final lines = core.exportSpaceLines(room.me, [
    for (final m in messages)
      (
        author: m.from, name: m.name, text: m.text, poll: m.poll != null, sticker: m.sticker != null,
        thread: m.thread != null, replyName: m.reply?.name, replyText: m.reply?.text,
      ),
  ]);
  return [
    for (final (i, line) in lines.indexed)
      (
        at: DateTime.fromMillisecondsSinceEpoch(messages[i].at),
        who: line.who ?? nameOf?.call(messages[i].from) ?? 'Someone',
        text: line.text,
        files: [for (final f in messages[i].files) f.name],
        replyTo: line.replyTo,
        edited: messages[i].edited != null,
      ),
  ];
}

/// A file name made from [title] for the export: what a file system takes, and the day. [ending]: "md", "json", or
/// "zip" for one with its files.
String exportName(String title, {DateTime? now, String ending = 'md'}) =>
    core.exportName(title: title, day: (now ?? DateTime.now()).toIso8601String().split('T').first, ending: ending);

String exportFileName(String name, Set<String> taken) {
  final file = core.exportFile(name, taken.toList());
  taken.add(file.toLowerCase());
  return file;
}

/// Writes an export with its pictures and files as a zip named [name], to a file of the app's own to hand to Save:
/// each of [files] that can be read under "files/", then the export itself, called [textName], as [text] writes it
/// once told where each file went. Its path, how many files it holds, and how many it could only name (not to be
/// had, or past [most] bytes in all).
Future<({String path, int packed, int named})> writeExportZip(String name, String textName, List<ExportFile> files, String Function(ExportLinks links) text, {int? most}) async {
  final limit = most ?? exportFilesMost;
  final dir = await Directory.systemTemp.createTemp('ghost-export');
  final path = '${dir.path}${PlatformInfo.pathSeparator}$name';
  // Pictures, sound and video are packed already: stored as they are, which is quick.
  final zip = ZipFileEncoder()..create(path, level: ZipFileEncoder.store);
  final results = <core.ExportZipResult>[];
  final taken = <String>[];
  var total = 0;
  for (final f in files) {
    String? written;
    try {
      if (!core.exportFits(total: total, size: f.size, most: limit)) continue;
      final got = await f.read();
      final size = switch (got) { final String p => await File(p).length(), final Uint8List b => b.length, _ => -1 };
      final member = core.exportZipMember(total: total, size: size, most: limit, name: f.name, taken: taken);
      if (member == null) continue;
      taken.add(member.reserve);
      if (got is String) {
        await zip.addFile(File(got), member.path);
      } else {
        zip.addArchiveFile(ArchiveFile.bytes(member.path, got as Uint8List));
      }
      total = member.total;
      written = member.path;
    } catch (_) {
      // A failed read or write leaves only the attachment's name in the document.
    } finally {
      results.add((line: f.line, file: f.file, path: written));
    }
  }
  final report = core.exportZipReport(results);
  final went = {for (final link in report.links) (link.line, link.file): link.path};
  zip.addArchiveFile(ArchiveFile.string(textName, text((line, file) => went[(line, file)])));
  await zip.close();
  return (path: path, packed: report.packed, named: report.named);
}

/// Writes [markdown] to a file of the app's own to hand to Save: its path.
Future<String> writeExport(String markdown, String name) async {
  final dir = await Directory.systemTemp.createTemp('ghost-export');
  final f = File('${dir.path}${PlatformInfo.pathSeparator}$name');
  await f.writeAsString(markdown);
  return f.path;
}
