import 'dart_processing.dart';

void main() {
  const patch = '@@ -8,0 +9,3 @@\n@@ -20,4 +22,0 @@\n@@ -25 +24 @@';
  if (addedLines(patch).join(',') != '9,10,11,24')
    throw StateError('Wrong diff line numbers');
  const code = """
class Sample {
  void build() {
    final words = 'runAside(job)'; // compute(...)
    items..sort();
    onTap(() => jsonDecode(raw));
    Isolate.run<int>(job);
    img.encodeJpg(image);
    compute(old, data);
  }
}
void read() {
  jsonDecode(tiny);
  for (final x in rows) { jsonEncode(x); }
  final all = [for (final x in rows) base64Decode(x)];
  runAside(
    job,
  );
}
""";
  final hits = review(code, {
    for (int n = 1; n <= 18; n++)
      if (n != 8) n,
  });
  if (hits.keys.join(',') != '4,6,7,13,14,15')
    throw StateError('Wrong candidates $hits');
  if (review(code, {}).isNotEmpty) throw StateError('Existing lines flagged');
  if (property('a,=%\n:b').contains(RegExp('[,=\\n:]')))
    throw StateError('Invalid annotation path');
}
