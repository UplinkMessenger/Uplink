// The website is a repository of its own. `make website` puts it at website/, where Uplink leaves it out of git. The
// tests in test/site hold the app and the site together, and are skipped where it is not there.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Why a test that reads the website is skipped, or null where the website is there.
final String? withoutWebsite = File('website/public/index.html').existsSync() ? null : 'no website/ here: make website';

/// Every version of [path] in the main branch of the website's repository at [repo], newest first. The live site is one
/// of these, not always the newest: a change is live only once the site is deployed. A shallow clone has only its newest.
Future<List<({String commit, String date, Uint8List bytes})>> versionsOf(String path, {String repo = 'website'}) async {
  final log = await Process.run('git', ['-C', repo, 'log', '--format=%h %cs', 'origin/main', '--', path], stdoutEncoding: utf8);
  if (log.exitCode != 0) throw StateError("the website's history can't be read: ${log.stderr}");
  final versions = <({String commit, String date, Uint8List bytes})>[];
  for (final line in const LineSplitter().convert(log.stdout as String)) {
    final [commit, date] = line.split(' ');
    final file = await Process.run('git', ['-C', repo, 'show', '$commit:$path'], stdoutEncoding: null);
    // A commit that removed the file has no version of it.
    if (file.exitCode == 0) versions.add((commit: commit, date: date, bytes: Uint8List.fromList(file.stdout as List<int>)));
  }
  return versions;
}
