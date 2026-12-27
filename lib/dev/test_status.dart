/// The tests' last results, for Settings › E2E & Unit Tests in developer mode (lib/ui/settings/test_status_pane.dart). A phone
/// or a Mac can't run the tests, so what is shown is the last run of each suite: the unit tests (test/) and the live
/// end-to-end suite (test/live, on
/// Uplink's own relays and Monad's testnet), as tool/ci/test_status.dart wrote them.
///
/// CI publishes its newest on a branch of the glyph repository after each release and each day
/// (tool/ci/messaging-tests.yml and messaging-e2e.yml), and the app fetches them from there. Nothing is bundled with
/// the build.
///
/// What CI's file holds is read as anyone's: no bigger than [TestStatusStore.maxBytes], plain text, every field of the
/// shape the tool writes and within bounds, its words stripped of anything that isn't plain text, or none of it is
/// shown. Test names, file paths and areas are data, never translated.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';

import '../platform_info.dart';

/// What came of one test.
enum TestOutcome { passed, failed, skipped }

/// How many tests passed, failed and were skipped, and each one's outcome in the order they ran: what a bar draws.
class TestTally {
  TestTally(this.outcomes, this.passed, this.failed, this.skipped);

  final List<TestOutcome> outcomes;
  final int passed, failed, skipped;
  int get total => outcomes.length;
}

/// One test: its name (with its groups' names before it, as the runner gives it), what came of it, how long it took,
/// and a failing one's first error.
class TestCase {
  const TestCase(this.name, this.outcome, this.ms, [this.error]);
  final String name;
  final TestOutcome outcome;
  final int ms;
  final String? error;
}

/// One test file and its tests, in the order they ran.
class TestFile {
  TestFile(core.LogFile row)
      : path = row.path, area = row.area,
        tests = [for (final t in row.tests) TestCase(t.name, TestOutcome.values.byName(t.outcome), t.ms, t.error)] {
    tally = TestTally([for (final t in tests) t.outcome], row.passed, row.failed, row.skipped);
  }
  final String path, area;
  final List<TestCase> tests;
  late final TestTally tally;
  String get name => path.split('/').last;
}

class TestArea {
  TestArea(core.LogArea row, List<TestFile> all)
      : name = row.name, files = [for (final i in row.files) all[i]] {
    tally = TestTally([for (final file in files) ...file.tally.outcomes], row.passed, row.failed, row.skipped);
  }
  final String name;
  final List<TestFile> files;
  late final TestTally tally;
}

/// The core supplies both the source file order and the order of the bars.
class TestSuite {
  TestSuite(core.LogSuite row)
      : id = row.id, at = DateTime.parse(row.at).toLocal(), commit = row.commit,
        dirty = row.dirty, version = row.version, ms = row.ms, files = row.files.map(TestFile.new).toList() {
    areas = [for (final area in row.areas) TestArea(area, files)];
    tally = TestTally([for (final area in areas) ...area.tally.outcomes], row.passed, row.failed, row.skipped);
  }

  final String id, commit, version;
  final DateTime at;
  final bool dirty;
  final int ms;
  final List<TestFile> files;
  late final TestTally tally;
  late final List<TestArea> areas;
}

/// Both suites; either may not have been run yet.
class TestStatus {
  const TestStatus({this.e2e, this.unit});
  final TestSuite? e2e, unit;

  static const none = TestStatus();

  /// The file as tool/ci/test_status.dart writes it, every part of it as the tool writes it; a FormatException where any
  /// part isn't.
  static TestStatus read(String text) {
    final rows = core.developerResults(text);
    if (rows == null) throw const FormatException('Not a results file');
    final suites = {for (final row in rows) row.id: TestSuite(row)};
    return TestStatus(e2e: suites['e2e'], unit: suites['unit']);
  }
}

/// What asking CI for its newest results came to.
enum CiAnswer {
  /// Read: its suites are shown.
  read,

  /// No answer: no connection, or not the file.
  unreachable,

  /// An answer that isn't a results file, or is too big: none of it is shown.
  unreadable,
}

/// CI's file at [url], no more than [limit] bytes of it: null where it couldn't be had, a FormatException where what
/// came isn't plain text or is too big. Through dart:io's HttpClient, so through the tunnel where the app hides this
/// device's address (lib/net/tunnel, whose HttpOverrides every HttpClient takes), and never on to anywhere else it
/// points (no redirect is followed).
Future<List<int>?> fetchCiResults(Uri url, int limit) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'Uplink';
  try {
    final request = await client.getUrl(url);
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != HttpStatus.ok) return null;
    final type = response.headers.contentType?.mimeType;
    if (type != 'text/plain' && type != 'application/json') throw const FormatException('Not plain text');
    if (response.contentLength > limit) throw const FormatException('Too big');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      bytes.add(chunk);
      if (bytes.length > limit) throw const FormatException('Too big');
    }
    return bytes.takeBytes();
  } on FormatException {
    rethrow;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// The results the page shows: CI's newest, asked for when the page first opens and again whenever it is told to.
class TestStatusStore extends ChangeNotifier {
  TestStatusStore._();
  static final instance = TestStatusStore._();

  /// Where CI publishes them: the results branch of the glyph repository, where Uplink's Linux builds and its tests run
  /// (tool/ci/messaging-tests.yml).
  static final ciUrl = Uri.parse('https://raw.githubusercontent.com/InfamousVague/glyph/test-status/test_status.json');

  /// The most of CI's file read: eight times the size of what the tool writes now.
  static const maxBytes = 4 << 20;

  /// Whether CI is asked at all. Not from a browser, whose page fetches only from the addresses its policy names
  /// (tool/lib/web_site.mjs): the page is not in Settings there.
  static bool get asksCi => !kIsWeb;

  /// How CI's file is fetched ([fetchCiResults]); under a test, not at all unless the test hands it a fetch of its own,
  /// so no test reaches the network by opening the page.
  @visibleForTesting
  static Future<List<int>?> Function(Uri url, int limit) fetch = fetchUnlessTesting;

  /// [fetchCiResults], where this is not a test.
  static Future<List<int>?> fetchUnlessTesting(Uri url, int limit) async => PlatformInfo.environment['FLUTTER_TEST'] == 'true' ? null : fetchCiResults(url, limit);

  /// CI's results; null until they have been read.
  TestStatus? get status => _ci;
  TestStatus? _ci;

  /// CI being asked now.
  bool get checking => _checking;
  bool _checking = false;

  /// When CI was last asked and what came of it; null before it has been.
  ({DateTime at, CiAnswer answer})? get lastCheck => _lastCheck;
  ({DateTime at, CiAnswer answer})? _lastCheck;

  /// Asks CI, where it hasn't been asked since the app started: the page's first opening.
  void checkOnce() {
    if (_lastCheck == null) unawaited(check());
  }

  /// Asks CI for its newest results. Where they can't be had, or aren't a results file, what was shown stays:
  /// CI's from an earlier asking, or nothing.
  Future<void> check() async {
    if (!asksCi || _checking) return;
    _checking = true;
    // Said after the frame that asked, never in the middle of drawing it.
    await Future<void>.value();
    notifyListeners();
    CiAnswer answer;
    try {
      final bytes = await fetch(ciUrl, maxBytes);
      answer = bytes == null ? CiAnswer.unreachable : _read(bytes);
    } on FormatException {
      answer = CiAnswer.unreadable;
    } catch (_) {
      answer = CiAnswer.unreachable;
    }
    _checking = false;
    _lastCheck = (at: DateTime.now(), answer: answer);
    notifyListeners();
  }

  /// CI's [bytes] read, as anyone's: too many, words that aren't UTF-8, or anything not of the tool's shape, and none of
  /// it is kept.
  CiAnswer _read(List<int> bytes) {
    try {
      if (bytes.length > maxBytes) return CiAnswer.unreadable;
      _ci = TestStatus.read(utf8.decode(bytes));
      return CiAnswer.read;
    } catch (_) {
      return CiAnswer.unreadable;
    }
  }

  /// [status] as if read before, and CI not yet asked (tests).
  @visibleForTesting
  void seed(TestStatus? status) {
    _ci = status;
    _lastCheck = null;
    _checking = false;
    notifyListeners();
  }
}
