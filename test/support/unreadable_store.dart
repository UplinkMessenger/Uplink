import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What a device of its own keeps in [dir], its conversations not to be opened: a folder is in the place of their
/// database. No start is to be made on it.
class UnreadableStore {
  UnreadableStore(Directory dir) : _record = File('${dir.path}/standalone.json'), _identity = File('${dir.path}/identity.key') {
    Directory('${dir.path}/secret-chats.key').createSync(recursive: true);
    _record.writeAsStringSync(_kept);
    _identity.writeAsStringSync(_who);
  }

  static const _kept = '{"history":1,"prefs":{"me_username":"local"}}';
  static final _who = '1' * 64;
  final File _record, _identity;

  void expectUntouched() {
    expect(_record.readAsStringSync(), _kept);
    expect(_identity.readAsStringSync(), _who);
  }
}
