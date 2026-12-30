import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uplink_plugin_sdk/username_marketplace.dart';

import '../files/browser_files.dart';
import '../files/file_platform.dart';

/// Only input framing lives here. The checkout host checks every spelling,
/// duplicate and destination before asking the directory about a name.
abstract final class UsernameList {
  static const maxBytes = 8192;
  static List<UsernameBatchItem> parse(String text, {bool csv = false}) {
    if (text.length > maxBytes || utf8.encode(text).length > maxBytes || RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\u202a-\u202e\u2066-\u2069]').hasMatch(text)) {
      throw const FormatException();
    }
    String field(String raw) {
      var value = raw.trim();
      if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1).trim();
      }
      if (RegExp(r'["\s]').hasMatch(value) || value.length > 128) throw const FormatException();
      return value;
    }

    final lines = const LineSplitter().convert(text.replaceFirst(RegExp(r'^\uFEFF'), '')).where((s) => s.trim().isNotEmpty).toList();
    if (lines.isEmpty) throw const FormatException();
    final header = RegExp(r'^("username"|username)(\s*,\s*("recipient"|recipient))?$', caseSensitive: false).firstMatch(lines.first.trim());
    if (header != null && (header.group(2) != null || csv)) {
      lines.removeAt(0);
      csv = true;
    }
    // A pasted address always stays paired with its own row. Never count an
    // orphaned payment address as another username.
    csv = csv || lines.any((s) => s.contains(RegExp(r',\s*"?0[xX]')));
    final address = RegExp(r'^0[xX].{20,}$');
    final items = <UsernameBatchItem>[];
    for (final line in lines) {
      if (csv) {
        final fields = line.split(',').map(field).toList();
        if (fields.length > 2 || fields.first.isEmpty || address.hasMatch(fields.first)) throw const FormatException();
        items.add(UsernameBatchItem(fields.first, recipient: fields.length == 2 && fields.last.isNotEmpty ? fields.last : null));
      } else {
        for (final part in line.split(RegExp(r'[,\s]+')).where((p) => p.isNotEmpty)) {
          final name = field(part);
          if (name.isEmpty || address.hasMatch(name)) throw const FormatException();
          items.add(UsernameBatchItem(name));
        }
      }
      if (items.length > 32) throw const FormatException();
    }
    if (items.isEmpty) throw const FormatException();
    return items;
  }

  static String format(Iterable<UsernameBatchItem> items) {
    final csv = items.any((item) => item.recipient != null);
    return [if (csv) 'username,recipient', for (final row in items) csv ? '${row.name},${row.recipient ?? ''}' : row.name].join('\n');
  }

  static Future<String?> pick() async {
    String decode(String name, List<int> data) => format(parse(utf8.decode(data), csv: name.toLowerCase().endsWith('.csv')));
    if (kIsWeb) {
      final files = await BrowserFiles.pick();
      if (files.isEmpty) return null;
      final file = files.single;
      if (file.size > maxBytes) throw const FormatException();
      final bytes = await file.read(0, file.size);
      if (bytes.length != file.size) throw const FormatException();
      return decode(file.name, bytes);
    }
    final files = await FilePlatform.pick(most: 1);
    if (files.isEmpty) return null;
    final file = File(files.single.path);
    try {
      final stream = await file.open();
      try {
        final size = await stream.length();
        if (size > maxBytes) throw const FormatException();
        final bytes = await stream.read(maxBytes + 1);
        if (bytes.length != size) throw const FormatException();
        return decode(file.path, bytes);
      } finally {
        await stream.close();
      }
    } finally {
      if (files.single.owned) {
        try {
          await file.delete();
        } on FileSystemException {
          // Only the app's temporary picker copy can be removed here.
        }
      }
    }
  }
}
