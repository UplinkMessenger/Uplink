import 'package:ghost_messaging/inbox/inbox.dart';

/// A card from what a helper says of one.
InboxCard cardOf(Map<String, Object?> m) {
  String said(String key) => m[key] as String? ?? '';
  List<Map<String, Object?>> all(String key) => (m[key] as List? ?? const []).cast();
  return InboxCard(
    color: switch (m['color']) {
      final String hex => int.parse('FF${hex.substring(1)}', radix: 16),
      _ => null,
    },
    pretext: said('pretext'),
    author: said('author'),
    title: said('title'),
    link: m['link'] as String?,
    source: m['source'] as String?,
    images: [for (final i in all('images')) (url: i['url'] as String, alt: i['alt'] as String? ?? '')],
    text: said('text'),
    fields: [for (final f in all('fields')) InboxCardField(f['title'] as String, f['value'] as String, short: f['short'] == true)],
    footer: said('footer'),
    buttons: [for (final b in all('buttons')) (text: b['text'] as String, url: b['url'] as String)],
  );
}
