// Link previews under a message (lib/plugins/embeds.dart): known services, other pages, pictures and GIFs. Pages are
// asked for through the relay, so a site never sees this device's address.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryMouseButton, PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/registry.dart';

import '../support/list_harness.dart';

class _Relay extends Fake implements HttpClient {
  _Relay(this.request);
  final _Request request;
  Uri? url;
  bool closed = false;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    this.url = url;
    return request;
  }

  @override
  void close({bool force = false}) => closed = true;
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.chunks);
  final Stream<List<int>> chunks;

  @override
  bool followRedirects = true;

  @override
  Future<HttpClientResponse> close() async => _Response(chunks);
}

class _Response extends Fake implements HttpClientResponse {
  _Response(this.chunks);
  final Stream<List<int>> chunks;

  @override
  int get statusCode => 200;

  @override
  Stream<List<int>> timeout(Duration timeLimit, {void Function(EventSink<List<int>> sink)? onTimeout}) => chunks.timeout(timeLimit, onTimeout: onTimeout);
}

/// Smart embeds (lib/plugins/embeds.dart).
void main() {
  final relayFetch = Embeds.fetch;
  final oldHub = Embeds.relayHub;
  late List<Uri> asked;
  setUp(() {
    asked = [];
    Embeds.forget();
    Embeds.fetch = (url) async {
      asked.add(url);
      if (url.host == 'www.youtube.com' && url.path == '/oembed') {
        return (status: 200, body: jsonEncode({'title': 'Never Gonna Give You Up', 'author_name': 'Rick Astley', 'thumbnail_url': 'https://i.ytimg.com/vi/x/hq.jpg'}));
      }
      if (url.host == 'open.spotify.com' && url.path == '/oembed') {
        return (status: 200, body: jsonEncode({'title': 'Blinding Lights', 'thumbnail_url': 'https://i.scdn.co/image/abc'}));
      }
      if (url.host == 'publish.twitter.com') {
        return (status: 200, body: jsonEncode({'author_name': 'Uplink', 'html': '<blockquote><p lang="en">Hello &amp; welcome</p>&mdash; Uplink</blockquote>'}));
      }
      if (url.host == 'music.apple.com' || url.host == 'news.example') {
        return (
          status: 200,
          body: '<html><head><title>Fallback</title><meta property="og:title" content="Midnights &amp; more"><meta property="og:site_name" content="Apple Music">'
              '<meta property="og:image" content="/art.jpg"></head></html>'
        );
      }
      return (status: 404, body: '');
    };
  });

  test('service aliases and endpoints keep the full original address', () {
    const url = 'https://youtu.be/watch?v=a&list=two#chapter';
    final youtube = EmbedService.of(url)!;
    expect(youtube.hosts, ['youtube.com', 'youtu.be']);
    final request = youtube.oembed!(url);
    expect(request.host, 'www.youtube.com');
    expect(request.path, '/oembed');
    expect(request.queryParameters, {'url': url, 'format': 'json'});
    expect(EmbedService.of('https://music.apple.com/us/album/x')!.oembed, isNull);
    expect(Embeds.klipyItem('https://klipy.com/gifs/%FF'), isNull, reason: 'a malformed UTF-8 slug cannot identify a picture');
  });

  test('a page resolves a relative picture against the nested page before drawing it', () async {
    Embeds.fetch = (_) async => (status: 200, body: '<meta property="og:image" content="../images/cover.png">');
    final card = await Embeds.of('https://books.example/read/novel/chapter');
    expect(card?.image, 'https://books.example/read/images/cover.png');
  });

  test('a link is known by its service, else it is any site', () {
    expect(EmbedService.of('https://www.youtube.com/watch?v=dQw4w9WgXcQ')?.id, 'youtube');
    expect(EmbedService.of('https://youtu.be/dQw4w9WgXcQ')?.id, 'youtube');
    expect(EmbedService.of('https://music.youtube.com/watch?v=1')?.id, 'youtubemusic');
    expect(EmbedService.of('https://open.spotify.com/track/0VjIjW4GlUZAMYd2vXMi3b')?.id, 'spotify');
    expect(EmbedService.of('https://music.apple.com/us/album/x/1')?.id, 'applemusic');
    expect(EmbedService.of('https://m.tiktok.com/@a/video/1')?.id, 'tiktok');
    expect(EmbedService.of('https://twitter.com/a/status/1')?.id, 'x');
    expect(EmbedService.of('https://news.example/story'), isNull);
  });

  test('YouTube and Spotify say what a link is by oEmbed; X by its post\'s words', () async {
    final yt = (await Embeds.of('https://youtu.be/dQw4w9WgXcQ'))!;
    expect(yt.title, 'Never Gonna Give You Up');
    expect(yt.author, 'Rick Astley');
    expect(yt.image, 'https://i.ytimg.com/vi/x/hq.jpg');
    expect(yt.source, 'YouTube');
    expect(asked.single.queryParameters['url'], 'https://youtu.be/dQw4w9WgXcQ');
    expect((await Embeds.of('https://open.spotify.com/track/1'))!.title, 'Blinding Lights');
    expect((await Embeds.of('https://x.com/ghost/status/1'))!.title, 'Hello & welcome');
    // Asked once: kept while the app is open.
    await Embeds.of('https://youtu.be/dQw4w9WgXcQ');
    expect(asked.where((u) => u.host == 'www.youtube.com'), hasLength(1));
  });

  test('any other page by its Open Graph lines; nothing asked of it where only known services are wanted', () async {
    final apple = (await Embeds.of('https://music.apple.com/us/album/midnights/1'))!;
    expect(apple.title, 'Midnights & more');
    expect(apple.image, 'https://music.apple.com/art.jpg', reason: 'a picture given from the site\'s root');
    expect(apple.source, 'Apple Music');
    expect((await Embeds.of('https://news.example/story'))!.site, 'Apple Music');
    asked.clear();
    expect(await Embeds.of('https://other.example/page', others: false), isNull);
    expect(asked, isEmpty);
    expect(await Embeds.of('https://gone.example/404'), isNull, reason: 'a site that did not answer gets no card');
  });

  testWidgets('the card: the service\'s name, the title, who made it', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const Center(child: EmbedCard(url: 'https://youtu.be/dQw4w9WgXcQ')), AppState());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(find.text('YouTube'), findsOneWidget);
    expect(find.text('Never Gonna Give You Up'), findsOneWidget);
    expect(find.text('Rick Astley'), findsOneWidget);
    expect(shippedPlugins.whereType<EmbedsPlugin>(), hasLength(1));
  });

  for (final picture in [true, false]) {
    testWidgets('the context menu copies the original ${picture ? "picture" : "page"} URL', (tester) async {
      final url = picture ? 'https://klipy.com/gifs/baby-eats-lemon' : 'https://news.example/story';
      final media = Embed(
        url: url,
        image: picture ? 'https://static.klipy.com/ii/a/md.webp' : null,
        service: EmbedService.of(url),
        picture: picture,
        title: picture ? null : 'An article',
      );
      final sheet = await loadSheet(tester);
      Embeds.relayHub = () => 'wss://relay.invalid/hub';
      addTearDown(() => Embeds.relayHub = oldHub);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await pumpScreen(tester, sheet, Center(child: EmbedView(embed: media)), AppState());
      await tester.tap(find.text(picture ? 'Powered by KLIPY' : 'An article'), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await settle(tester);
      expect(find.text('Open link'), findsOneWidget);
      expect(copied, isNull);
      await tester.tap(find.text('Copy link address'));
      await settle(tester);
      expect(copied, url);
    });
  }

  group('GIFs and pictures', () {
    test('a link that is a picture is the picture, with nothing asked of any page', () async {
      const gif = 'https://static2.klipy.com/ii/d7aec6f6f171607374b2065c836f92f4/e3/ae/6HDt3HVy.gif';
      final e = (await Embeds.of(gif, others: false))!;
      expect(e.picture, isTrue);
      expect(e.image, gif);
      expect(e.service?.id, 'klipy');
      expect(asked, isEmpty);
      expect(linksAPicture('https://media.tenor.com/abc/cat.GIF'), isTrue);
      expect(linksAPicture('https://example.com/photo.webp?size=2'), isTrue);
      expect(linksAPicture('http://example.com/photo.gif'), isFalse, reason: 'not https');
      expect(linksAPicture('https://example.com/gifs/a-page'), isFalse);
      expect(linksAPicture('https://example.com/clip.mp4'), isFalse);
      expect(EmbedService.of('https://tenor.com/view/x-123')?.id, 'tenor');
      expect(EmbedService.of('https://media.giphy.com/media/x/giphy.gif')?.id, 'giphy');
    });

    test('a picture on a site that is no known service only where other sites are asked', () async {
      expect(await Embeds.of('https://example.com/cat.gif', others: false), isNull);
      expect((await Embeds.of('https://example.com/cat.gif'))!.picture, isTrue);
    });

    test('a GIF\'s page is its GIF, the moving one of the pictures it names; a page that refuses is nothing', () async {
      Embeds.fetch = (url) async {
        asked.add(url);
        if (url.host == 'klipy.com' && url.path == '/gifs/baby-eats-lemon') {
          return (
            status: 200,
            body: '<head><meta property="og:title" content="KLIPY: Baby Eats Lemon GIF"/>'
                '<meta property="og:image" content="https://static2.klipy.com/ii/d7/e3/ae/HKEJ1BsV.webp"/>'
                '<meta property="og:image" content="https://static2.klipy.com/ii/d7/e3/ae/6HDt3HVy.gif"/></head>'
          );
        }
        return (status: 403, body: 'no');
      };
      final e = (await Embeds.of('https://klipy.com/gifs/baby-eats-lemon', others: false))!;
      expect(e.picture, isTrue);
      expect(e.image, 'https://static2.klipy.com/ii/d7/e3/ae/6HDt3HVy.gif');
      expect(await Embeds.of('https://klipy.com/gifs/refused', others: false), isNull);
    });

    test('a link to one of KLIPY\'s pages is asked of KLIPY\'s API by its name, where this build has a key', () async {
      addTearDown(() => Embeds.klipyKey = '');
      expect(Embeds.klipyItem('https://klipy.com/gifs/baby-eats-lemon'), (kind: 'gifs', slug: 'baby-eats-lemon'));
      expect(Embeds.klipyItem('https://www.klipy.com/stickers/wave-2')?.kind, 'stickers');
      expect(Embeds.klipyItem('https://klipy.com/gifs'), isNull);
      expect(Embeds.klipyItem('https://klipy.com/developers/keys'), isNull);
      expect(Embeds.klipyItem('https://evil.example/gifs/baby-eats-lemon'), isNull);
      Embeds.fetch = (url) async {
        asked.add(url);
        if (url.host == 'api.klipy.com' && url.path == '/api/v1/test-key/gifs/items' && url.queryParameters['slugs'] == 'baby-eats-lemon') {
          return (status: 200, body: jsonEncode({
            'result': true,
            'data': {
              'data': [
                {
                  'slug': 'baby-eats-lemon',
                  'title': 'Baby Eats Lemon',
                  'file': {
                    'hd': {'gif': {'url': 'https://static.klipy.com/ii/a/hd.gif'}, 'webp': {'url': 'https://static.klipy.com/ii/a/hd.webp'}},
                    'md': {'gif': {'url': 'https://static.klipy.com/ii/a/md.gif'}, 'webp': {'url': 'https://static.klipy.com/ii/a/md.webp'}},
                  },
                },
              ],
            },
          }));
        }
        return (status: 403, body: 'no');
      };
      // No key in this build: the page is asked, refuses, and there is no preview.
      Embeds.klipyKey = '';
      expect(await Embeds.of('https://klipy.com/gifs/baby-eats-lemon', others: false), isNull);
      expect(asked.any((u) => u.host == 'api.klipy.com'), isFalse);
      Embeds.forget();
      Embeds.klipyKey = 'test-key';
      final e = (await Embeds.of('https://klipy.com/gifs/baby-eats-lemon', others: false))!;
      expect(e.picture, isTrue);
      expect(e.image, 'https://static.klipy.com/ii/a/md.webp', reason: 'the middle size, as WebP');
      expect(e.title, 'Baby Eats Lemon');
      expect(e.url, 'https://klipy.com/gifs/baby-eats-lemon', reason: 'a press still opens the page');
    });
  });

  group('through the relay, never from this device', () {
    tearDown(() => Embeds.relayHub = oldHub);

    for (final extra in [0, 64]) {
      test('a response ending $extra bytes past the preview limit stops at exactly 512 KiB', () async {
        const limit = 512 * 1024;
        var readTail = false;
        Stream<List<int>> chunks() async* {
          yield utf8.encode('start');
          yield List<int>.filled(limit - 5 + extra, 32);
          readTail = true;
          yield utf8.encode('not part of the preview');
        }
        Embeds.relayHub = () => 'wss://relay.invalid/app/hub';
        final relay = _Relay(_Request(chunks()));
        final page = Uri.parse('https://news.example/story');
        final result = await HttpOverrides.runZoned(() => relayFetch(page), createHttpClient: (_) => relay);
        expect(relay.url, Embeds.through(page.toString()));
        expect(relay.request.followRedirects, isFalse);
        expect(result.status, 200);
        expect(result.body, startsWith('start'));
        expect(result.body.length, limit);
        expect(readTail, isFalse);
        expect(relay.closed, isTrue);
      });
    }

    test('pages and pictures are asked of the relay in use, at /peek', () {
      Embeds.relayHub = () => 'wss://gogho.st/hub';
      expect(Embeds.through('https://evil.example/a?b=1').toString(), 'https://gogho.st/peek?u=https%3A%2F%2Fevil.example%2Fa%3Fb%3D1');
      expect(Embeds.pictureAt('https://evil.example/x.gif'), 'https://gogho.st/peek/picture?u=https%3A%2F%2Fevil.example%2Fx.gif');
      // A relay of one's own, on a path and a port of its own, or on this network.
      Embeds.relayHub = () => 'wss://relay.example:8443/uplink/hub';
      expect(Embeds.through('https://a.example/').toString(), 'https://relay.example:8443/uplink/peek?u=https%3A%2F%2Fa.example%2F');
      Embeds.relayHub = () => 'ws://192.168.1.4:7787/hub';
      expect(Embeds.through('https://a.example/').toString(), 'http://192.168.1.4:7787/peek?u=https%3A%2F%2Fa.example%2F');
    });

    test('a relay a page can\'t reach gives no preview, and nothing is fetched directly', () {
      Embeds.relayHub = () => 'ghost-relay://someone?n=abc';
      expect(Embeds.through('https://a.example/'), isNull);
      expect(Embeds.pictureAt('https://a.example/x.png'), isNull);
    });
  });
}
