import 'dart:async';

import 'package:ghost_messaging/torrents/worker.dart';

const testMagnet = 'magnet:?xt=urn:btih:1234567890123456789012345678901234567890';

TorrentReply testJob({String id = 'one', String state = 'paused', List<String> paths = const [], List<String>? relativePaths, int done = 6}) => {
  'id': id, 'name': 'Notes', 'state': state, 'bytes': 12, 'done': done, 'uploaded': 2,
  'uploadLimit': 1048576, 'downloadLimit': 0,
  'relativePaths': relativePaths ?? [for (final path in paths) path.split(RegExp(r'[/\\]')).last],
  'staged': paths.isNotEmpty, 'paths': paths, 'seedSeconds': state == 'seeding' ? 3600 : 0,
};

class FixtureWorker implements TorrentWorker {
  final calls = <({String op, Map<String, Object?> args})>[];
  List<TorrentReply> jobs = [];
  bool closed = false;
  List<String> conflicts = [];
  int free = 24000;
  String? fail;
  Completer<TorrentReply>? held;
  Completer<void>? _reviewing;
  void deferReview() => _reviewing = Completer<void>();
  void finishReview() {
    _reviewing!.complete();
    _reviewing = null;
  }

  @override
  Future<TorrentReply> request(String operation, Map<String, Object?> fields) async {
    calls.add((op: operation, args: fields));
    if (closed) throw StateError('request after close');
    if (operation == 'inspect' && _reviewing != null) await _reviewing!.future;
    if (held != null) return held!.future;
    if (fail != null) throw TorrentFailure(fail!);
    switch (operation) {
      case 'inspect':
      case 'export':
        if (fields.containsKey('token')) {
          if (fields['consent'] == true) {
            jobs = [testJob(state: 'seeding')];
            return {'job': jobs.single, 'magnet': testMagnet};
          }
          return {'magnet': testMagnet};
        }
        return {
          'token': 'local-review',
          'name': 'Workshop',
          'magnet': testMagnet,
          'files': [
            {'index': 7, 'path': 'handout.txt', 'bytes': 12},
            {'index': 11, 'path': 'part-2/notes.txt', 'bytes': 18},
          ],
          'bytes': 30,
        };
      case 'preflight':
        final selected = fields['selected'] as List<int>;
        return {'free': free, 'bytes': (selected.contains(7) ? 12 : 0) + (selected.contains(11) ? 18 : 0), 'conflicts': conflicts};
      case 'start':
        jobs = [testJob(state: 'downloading')];
        return {'job': jobs.single};
      case 'jobs':
        return {'jobs': jobs};
      case 'pause':
      case 'resume':
      case 'retry':
        jobs = [testJob(state: operation == 'pause' ? 'paused' : 'downloading')];
        return {};
      case 'remove':
        jobs = [];
        return {};
      case 'discard':
      case 'cancelReview':
        return {};
      case 'relocate':
        jobs.single['destination'] = {'directory': fields['directory']};
        jobs.single['state'] = 'paused';
        return {};
    }
    throw StateError('unexpected command $operation');
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}
