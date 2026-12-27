import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

/// An absent record is a first start. Other I/O errors must reach the caller
/// before it can replace a record that may be intact.
Future<Uint8List?> readRecordBytes(File file) async {
  try {
    return await file.readAsBytes();
  } on PathNotFoundException {
    return null;
  }
}

/// A record read successfully but found damaged. Reserve a fresh sibling even
/// if the clock went back or another copy already used this millisecond.
Future<void> putRecordAside(File file) async {
  var at = DateTime.now().millisecondsSinceEpoch;
  while (true) {
    final target = File(core.settingsUnreadableName(file.path, at++));
    try {
      await target.create(exclusive: true);
    } on PathExistsException {
      continue;
    }
    try {
      await file.rename(target.path);
    } catch (_) {
      // Remove only our unused reservation. A failed rename still stops this
      // start, so no defaults can be saved over the original.
      try {
        if (await file.exists() && await target.length() == 0) await target.delete();
      } on FileSystemException {
        // Keep the rename error.
      }
      rethrow;
    }
    return;
  }
}
