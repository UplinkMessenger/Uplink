import 'dart:typed_data';

import '../aside.dart';

import '../platform_info.dart';
import 'p256_check.dart';

/// One signature to check: the key it should be (33 bytes), what was signed, and the signature (r then s).
typedef SealJob = ({Uint8List key, Uint8List bytes, Uint8List sig});

/// Whether each of [jobs] holds (lib/voice/space_seals.dart). A few are checked here; more on an isolate of their own
/// ([runAside]), so that a room's month handed over at once (a thousand messages, a few milliseconds each) never holds
/// up the screen. In a test (`flutter test` says FLUTTER_TEST), all here, so that what a test waits on is done when its
/// microtasks are.
Future<List<bool>> checkSeals(List<SealJob> jobs) async {
  if (jobs.length < _asideFrom || _inTest) return [for (final j in jobs) P256.verify(j.key, j.bytes, j.sig)];
  try {
    return await runAside(() => [for (final j in jobs) P256.verify(j.key, j.bytes, j.sig)]);
  } catch (_) {
    return [for (final j in jobs) P256.verify(j.key, j.bytes, j.sig)];
  }
}

/// How many go to an isolate of their own: fewer are quicker checked than an isolate is started.
const _asideFrom = 8;

final bool _inTest = PlatformInfo.environment['FLUTTER_TEST'] == 'true';
