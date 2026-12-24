// Tests tool/ci/quality/dart_processing.dart, which points out heavy work a pull request adds to the main thread. In
// the sample below, each line that should be reported ends in a tick. Uses no test package: run it with
// dart dart_processing_test.dart from this folder.
import 'dart_processing.dart';

void main() {
  const patch = '@@ -8,0 +9,3 @@\n@@ -20,4 +22,0 @@\n@@ -25 +24 @@';
  if (addedLines(patch).join(',') != '9,10,11,24')
    throw StateError('Wrong diff line numbers');
  // Each line of the sample that ends in a tick is one to report, but not where
  // it was there before.
  const code = """
class Sample {
  void build() {
    final words = 'compute(job, data)'; // jsonDecode(...)
    items..sort(); // \u2713
    onTap(() => jsonDecode(raw));
    Isolate.run<int>(job); // \u2713
    iso.Isolate.spawn(job, port); // \u2713
    compute(old, data); // was there before
    compute(job, data, debugLabel: 'job'); // \u2713
    total.compute(job, data);
    compute(job);
    rows.map((x) => json.decode(x)); // \u2713
    rows.where((x) => x.on).forEach((x) {
      utf8.decode(x); // \u2713
      sha256.convert(x); // \u2713
      painter.convert(x);
      button.onTap(() => json.encode(x));
    });
    reply.then((x) => json.decode(x));
  }
}
void read() {
  jsonDecode(tiny);
  json.decode(tiny);
  utf8.decode(tiny);
  for (final x in rows) { jsonEncode(x); } // \u2713
  final all = [for (final x in rows) base64Decode(x)]; // \u2713
  runAside(() => tiny);
  runAside(
    () => img.encodeJpg(image), // \u2713
  );
  img.decodeJpg(bytes); // \u2713
  img.copyCrop(image, x: 0, y: 0, width: 9, height: 9); // \u2713
  img.resize(image, width: 9); // \u2713
  heights.resize(count);
  layout.resize(slot, dx, dy, minimumWidth: 9);
  file.readAsBytes(); // \u2713
}
""";
  final lines = code.split('\n');
  final hits = review(code, {
    for (var n = 1; n <= lines.length; n++)
      if (!lines[n - 1].contains('was there before')) n,
  });
  final wanted = [
    for (var n = 1; n <= lines.length; n++)
      if (lines[n - 1].contains('\u2713')) n,
  ];
  if (hits.keys.join(',') != wanted.join(','))
    throw StateError('Wrong candidates $hits, not $wanted');
  if (review(code, {}).isNotEmpty) throw StateError('Existing lines flagged');
  // One that the file has of its own is no work in the background.
  const own = 'int compute(int a, int b) => a + b;\nfinal c = compute(1, 2);';
  if (review(own, {1, 2}).isNotEmpty) throw StateError('Its own compute flagged');
  if (property('a,=%\n:b').contains(RegExp('[,=\\n:]')))
    throw StateError('Invalid annotation path');
}
