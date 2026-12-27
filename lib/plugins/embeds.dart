/// Smart embeds: a link in a message drawn as a card under it, its picture, its title and who made it, named by the
/// service it goes to.
///
/// YouTube, Spotify, SoundCloud, Vimeo, TikTok, X and Reddit say what a link is through their oEmbed addresses; any
/// other web address (Apple Music, a news story, a shop) through the Open Graph lines in its page. The service is
/// asked as the message is shown, with the link and nothing else; what it answers is kept while the app is open.
///
/// **Through the relay, never from this device**. Every page, oEmbed
/// answer and picture is fetched by the relay in use (services/relay/lib/peek.dart, `/peek`), so the site a link goes to sees
/// the relay's address and not the reader's. Fetched by the app itself, a link to a server of a stranger's own, posted
/// in a circle's space, told that stranger the network address of everyone who read it. A relay with no `/peek` (an
/// older one of someone's own), or one hosted in an app, gives no previews: nothing is ever fetched directly. Settings › Link previews can leave every other site unasked, or the plugin can be switched off.
/// A tap on the card opens the link.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';
import 'package:uplink_icons/svg_path.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../ui/common/common.dart' show MenuTarget, linkMenu;
import '../ui/common/boned.dart';
import '../ui/people/photo_stack.dart';
import '../ui/chat/skeleton.dart' show SkeletonPicture;
import '../art/app_icon.dart';
import '../kit/picture_decode.dart' show fittedPicture;
import '../kit/settings_type.dart';
import '../net/net.dart';
import '../net/relay_web.dart' show relayHttpAt;
import '../sms.dart';
import 'embed_marks.g.dart';

// Keep URI normalization and resolution with the platform's URI library.
// The core chooses which addresses are eligible and what to ask for next.
core.EmbedAddress _address(String url) {
  final uri = Uri.tryParse(url);
  List<String> segments;
  try {
    segments = uri?.pathSegments ?? const [];
  } on FormatException {
    segments = const [];
  }
  return (scheme: uri?.scheme ?? '', host: uri?.host ?? '', path: uri?.path ?? '', segments: segments);
}

core.EmbedLink _link(String url, {bool others = true}) => core.embedLink(_address(url), others);

/// The name, mark and colours used to draw a known service.
class EmbedService {
  const EmbedService(this.id, this.name, this.color, {this.square = false, this.video = false});
  final String id;
  final String name;
  final int color;

  /// The hosts its links are on, without `www.`.
  List<String> get hosts => core.embedHosts(id);

  /// Its oEmbed address for a link, or null where its page's Open Graph lines are read.
  Uri Function(String url)? get oembed => core.embedEndpoint(id, '') == null ? null : (url) => Uri.parse(core.embedEndpoint(id, url)!);

  /// Its pictures are square (album covers), not wide (a video's frame): [EmbedView] shows the middle of one, 1.6 to 1,
  /// a little taller than a video's frame, so a cover doesn't make the card as tall as it is wide.
  final bool square;

  /// What it links to plays: the picture wears a play mark.
  final bool video;

  /// The service [url] goes to, or null for any other site.
  static EmbedService? of(String url) => _styles[_link(url).service];
}

final _styles = {for (final service in embedServices) service.id: service};

const List<EmbedService> embedServices = [
  EmbedService('youtubemusic', 'YouTube Music', 0xFFFF0000, square: true, video: true),
  EmbedService('youtube', 'YouTube', 0xFFFF0000, video: true),
  EmbedService('spotify', 'Spotify', 0xFF1DB954, square: true),
  EmbedService('applemusic', 'Apple Music', 0xFFFA243C, square: true),
  EmbedService('applepodcasts', 'Apple Podcasts', 0xFF9933CC, square: true),
  EmbedService('soundcloud', 'SoundCloud', 0xFFFF5500, square: true),
  EmbedService('vimeo', 'Vimeo', 0xFF1AB7EA, video: true),
  EmbedService('tiktok', 'TikTok', 0xFF111111, video: true),
  EmbedService('x', 'X', 0xFF111111),
  EmbedService('reddit', 'Reddit', 0xFFFF4500),
  EmbedService('instagram', 'Instagram', 0xFFE4405F),
  EmbedService('twitch', 'Twitch', 0xFF9146FF, video: true),
  EmbedService('bandcamp', 'Bandcamp', 0xFF408294, square: true),
  EmbedService('pinterest', 'Pinterest', 0xFFBD081C),
  // Where GIFs are kept: a link to one
  // of their pictures is drawn as the picture, moving ([Embed.picture]).
  EmbedService('klipy', 'KLIPY', 0xFF6E56F8),
  EmbedService('tenor', 'Tenor', 0xFF5B6EF5),
  EmbedService('giphy', 'GIPHY', 0xFF111111),
];

/// Whether [url] is itself a picture a chat can draw, by how its address ends: a GIF, a WebP, a PNG or a JPEG.
bool linksAPicture(String url) => _link(url).picture;

/// What a link is, as its service or its page says.
@immutable
class Embed {
  const Embed({required this.url, this.service, this.site, this.title, this.author, this.image, this.picture = false});

  /// The link is to a picture itself, or to a GIF's page: drawn as the picture alone, whole and moving, where a card
  /// would crop it under a title that says nothing.
  final bool picture;
  final String url;
  final EmbedService? service;

  /// The site's own name where it is not a known service ("The Verge").
  final String? site;
  final String? title;
  final String? author;
  final String? image;

  /// There is a title or a picture: without either a card would say nothing the link doesn't.
  bool get worthShowing => core.embedWorthShowing(title, image);

  /// Where it goes, in words: the service's name, the site's own, or its host.
  String get source => service?.name ?? site ?? _link(url).source;
}

/// An answer from a web address.
typedef Fetched = ({int status, String body});

/// How a page or an oEmbed answer is fetched: over the network in the app, stood in for in a test.
typedef EmbedFetch = Future<Fetched> Function(Uri url);

/// Asks the services and pages what links are, and keeps the answers while the app is open.
abstract final class Embeds {
  static EmbedFetch fetch = _http;

  /// The relay previews are fetched through: its hub's address (`wss://satellite.im/hub`). A test sets its own.
  static String Function() relayHub = () => Net.instance.hubUrl;

  /// Where the relay in use fetches [url] for a preview (services/relay/lib/peek.dart): `https://<relay>/peek?u=…`, or
  /// `/peek/picture` for a [picture]. Null where the relay is reached no way a page can be (one hosted in an app).
  static Uri? through(String url, {bool picture = false}) => relayHttpAt(relayHub(), core.embedRoute(picture), query: {'u': url});

  /// The address a preview's picture [url] is drawn from: through the relay; null where there is none to go through.
  static String? pictureAt(String url) => through(url, picture: true)?.toString();
  static final Map<String, Future<Embed?>> _kept = {};

  /// Forgets what was kept (a test).
  static void forget() {
    _kept.clear();
    _read.clear();
  }

  /// What [url] is, or null where nothing worth a card was said (or [others] is false and it is no known service).
  static Future<Embed?> of(String url, {bool others = true}) {
    final link = _link(url, others: others);
    if (!link.allowed) return Future.value(null);
    return _kept[url] ??= _find(url, link).catchError((_) => null).then((e) {
      _read[url] = e;
      return e;
    });
  }

  /// What has been answered, so a link shown again has its card in the first frame.
  static final Map<String, Embed?> _read = {};

  /// Whether [url] is being asked about, and what it is where it has been answered.
  static ({bool waiting, Embed? embed}) now(String url, {bool others = true}) {
    if (!_link(url, others: others).allowed) return (waiting: false, embed: null);
    return (waiting: !_read.containsKey(url), embed: _read[url]);
  }

  /// KLIPY's app key from the build, or one supplied by a test.
  static String klipyKey = const String.fromEnvironment('KLIPY_APP_KEY');

  /// The name of the GIF, sticker, clip or meme a link to one of KLIPY's pages is for: `klipy.com/gifs/baby-eats-lemon`
  /// is (gifs, baby-eats-lemon). Null for any other address.
  static core.EmbedItem? klipyItem(String url) => _link(url).item;

  static Embed _card(String url, EmbedService? service, core.EmbedData data) => Embed(
        url: url,
        service: service,
        site: data.site,
        title: data.title,
        author: data.author,
        image: data.relative ? Uri.parse(url).resolve(data.image!).toString() : data.image,
        picture: data.picture,
      );

  static Future<Embed?> _find(String url, core.EmbedLink link) async {
    var step = core.embedStart(url: url, link: link, key: klipyKey);
    while (true) {
      if (step.request case final request?) {
        final got = await fetch(Uri.parse(request));
        step = core.embedRead(url: url, service: link.service, phase: step.phase, status: got.status, body: got.body);
      } else if (step.candidates.isNotEmpty) {
        final resolved = [for (final image in step.candidates) step.card?.relative == true ? Uri.parse(url).resolve(image).toString() : image];
        step = core.embedChoose(url: url, service: link.service, step: step, resolved: resolved, addresses: resolved.map(_address).toList());
      } else {
        final data = step.card;
        return data == null ? null : _card(url, _styles[link.service], data);
      }
    }
  }

  /// What [url] is most likely to be answered with, in words that say nothing: the parts its service gives, for the
  /// card drawn in bones. A site that isn't a service mostly has a picture, a title and a line.
  static Embed standIn(String url) {
    final link = _link(url);
    return Embed(
      url: url,
      service: _styles[link.service],
      site: boneWords(12),
      picture: link.expectPicture,
      title: boneWords(22),
      // Spotify names no one; a post and a Reddit thread have no picture.
      author: link.expectAuthor ? boneWords(14) : null,
      image: link.expectImage ? 'coming' : null,
    );
  }

  /// What a page says of itself: its Open Graph (or Twitter card) title, picture and site, else its `<title>`.
  static Embed fromPage(String url, String html, {EmbedService? service}) => _card(url, service, core.embedPage(html, service?.id));

  /// The app's own fetch: [url] asked of the relay ([through]), which follows its redirects; twenty seconds in all.
  /// Nothing where there is no relay to ask.
  static Future<Fetched> _http(Uri url) async {
    final via = through(url.toString());
    if (via == null) return (status: 0, body: '');
    final limits = core.embedLimits();
    final client = HttpClient()..connectionTimeout = Duration(seconds: limits.connect);
    try {
      final request = await client.getUrl(via).timeout(Duration(seconds: limits.read));
      request.followRedirects = limits.redirects;
      final response = await request.close().timeout(Duration(seconds: limits.response));
      // A page's head is near its top: no more than half a megabyte is read.
      final limit = limits.bytes;
      final bytes = <int>[];
      await for (final chunk in response.timeout(Duration(seconds: limits.read))) {
        final remaining = limit - bytes.length;
        if (chunk.length >= remaining) {
          bytes.addAll(chunk.take(remaining));
          break;
        }
        bytes.addAll(chunk);
      }
      return (status: response.statusCode, body: utf8.decode(bytes, allowMalformed: true));
    } finally {
      client.close(force: true);
    }
  }
}

/// The addresses linked in a message's words, each once and in the order written, by the words: every message near the
/// screen asks at each build of its conversation for the cards under it. Kept separately from the link scanner, which
/// the composer asks at every letter typed.
final _linked = <String, List<String>>{};

List<String> linksForCards(String text) {
  final had = _linked[text];
  if (had != null) return had;
  EmbedsPlugin.debugScans++;
  final result = core.embedLinks(text, _linked.length);
  final links = List<String>.unmodifiable(result.links);
  _linked[text] = links;
  for (var i = 0; i < result.discard; i++) {
    _linked.remove(_linked.keys.first);
  }
  return links;
}

class EmbedsPlugin extends UplinkPlugin {
  const EmbedsPlugin()
      : super(
          id: 'embeds',
          name: 'Link previews',
          home: FeatureHome.messages,
          shelf: PluginShelf.messages,
          onByDefault: true,
        );

  /// How many times a message's words have been searched for links for the cards under it (a test counts them).
  @visibleForTesting
  static int debugScans = 0;

  @override
  String get description => 'A link to YouTube, Spotify and the like, or any web page, is shown as a card with its picture and title.';

  @override
  LucideIcon get icon => Lucide.link;

  // Its card and page on the Plugins page.
  @override
  String get tagline => 'A link in a message shown as a card, with its picture and title.';

  @override
  List<String> get adds => const ['A card under a message with a link: its picture, its title and who made it'];

  @override
  List<PluginReach> get reaches => const [PluginReach(Lucide.globe, 'The site a link goes to', 'Asked what the link is by your relay, given the link and nothing else, so the site never sees your network address. What it answers is kept while the app is open.')];

  @override
  PluginSettingsPage? get settingsPage => PluginSettingsPage(
        // Magenta, its own: it wore red with the Spam filter, and on the Plugins page the two tiles read as one.
        hue: 'magenta',
        intro: 'Links in messages shown as cards, with their picture and title.',
        summary: (prefs) => prefs.flag('others') ? 'Every link' : 'Known services only',
      );

  @override
  List<PluginSetting> get settings => [
        const PluginSetting.toggle(
          key: 'others',
          label: 'Previews for every site',
          hint: 'Off, only links to YouTube, Spotify, SoundCloud, Vimeo, TikTok, X, Reddit and the like get a card.',
          icon: Lucide.link,
        ),
        const PluginSetting.note(
          label: 'How a preview is made',
          hint: 'As a message with a link is shown, your relay asks the site what the link is and fetches its picture, giving it the link and nothing else. The site sees the relay\'s address, never yours. What it answers is kept while the app is open.',
          icon: Lucide.lock,
        ),
      ];
}

/// The card under a message for a link: the service's or the site's picture, the title, who made it, and where it
/// goes. Its shape in bones until the site has answered, and nothing where it said nothing worth a card.
class EmbedCard extends StatefulWidget {
  const EmbedCard({super.key, required this.url, this.others = true});
  final String url;
  final bool others;

  @override
  State<EmbedCard> createState() => _EmbedCardState();
}

class _EmbedCardState extends State<EmbedCard> {
  Future<Embed?>? _embed;

  @override
  void didUpdateWidget(EmbedCard old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url || old.others != widget.others) _embed = null;
  }

  @override
  Widget build(BuildContext context) {
    if (Boned.within(context)) return EmbedView(waiting: true, embed: Embeds.standIn(widget.url));
    return FutureBuilder<Embed?>(
      key: ValueKey((widget.url, widget.others)),
      future: _embed ??= Embeds.of(widget.url, others: widget.others),
      builder: (context, snap) {
        final now = Embeds.now(widget.url, others: widget.others);
        final e = now.embed ?? snap.data;
        if (e != null) return EmbedView(embed: e);
        if (!now.waiting || snap.connectionState == ConnectionState.done) return const SizedBox.shrink();
        // Being asked about: its card in bones, the service's own where the link says which that is, so the chat stays
        // where it is when the answer comes.
        return Boned(
          key: const ValueKey('embed-waiting'),
          child: EmbedView(
            waiting: true,
            embed: Embeds.standIn(widget.url),
          ),
        );
      },
    );
  }
}

/// A picture's place in a card in bones: square at its corners, which the card rounds.
class _PicturePlace extends StatelessWidget {
  const _PicturePlace();

  @override
  Widget build(BuildContext context) => const BoneWhole(child: DecoratedBox(decoration: BoxDecoration(color: Color(0xFF808080)), child: SizedBox.expand()));
}

/// An [Embed], drawn.
class EmbedView extends StatelessWidget {
  const EmbedView({super.key, required this.embed, this.waiting = false});
  final Embed embed;

  /// Its answer hasn't come: the picture's place, with no picture asked for.
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final e = embed;
    final s = e.service;
    final width = e.picture ? PhotoStack.maxAcross(context) : (MediaQuery.sizeOf(context).width * 0.72).clamp(220.0, 320.0);
    final radius = BorderRadius.circular(t.radius('lg'));
    // A direct picture or GIF can use the same room as an attached photo. A press opens its link.
    if (e.picture && waiting) {
      return SizedBox(width: width * 0.6, height: width * 0.45, child: ClipRRect(borderRadius: radius, child: const _PicturePlace()));
    }
    if (e.picture && (e.image ?? '').isNotEmpty) {
      return Semantics(
        link: true,
        image: true,
        label: '${s?.name ?? 'Picture'}: ${e.url}',
        child: MenuTarget(
          open: () => linkMenu(context, e.url),
          child: GlacierPressable(
            onPressed: () => Sms.instance.openLink(e.url),
            builder: (context, state) => AnimatedOpacity(
              duration: const Duration(milliseconds: 90),
              opacity: state.pressed ? 0.8 : 1,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
               ConstrainedBox(
                key: const ValueKey('embed-picture'),
                constraints: BoxConstraints(maxWidth: width, maxHeight: PhotoStack.maxHeight(context)),
                child: ClipRRect(
                  borderRadius: radius,
                  child: Image(
                    image: fittedPicture(
                      NetworkImage(Embeds.pictureAt(e.image!) ?? ''),
                      (width * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 2048),
                      PhotoStack.decodeHeight(context, Size.infinite),
                    ),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    // Its place while it comes, and nothing at all where it does not.
                    frameBuilder: SkeletonPicture.sized(width * 0.6, width * 0.45),
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
               ),
               // Whose it is, where a GIF service's own page was the link (KLIPY asks that its name be shown).
               if (s != null && !linksAPicture(e.url))
                 Padding(
                   padding: EdgeInsetsDirectional.only(top: 3, start: 2),
                   child: Text(s.id == 'klipy' ? 'Powered by KLIPY' : s.name, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                 ),
              ]),
            ),
          ),
        ),
      );
    }
    final mark = s == null ? null : embedMarks[s.id];
    final brand = s == null ? t.color('app-ink-2') : Color(s.color);
    final image = (e.image ?? '').isEmpty
        ? null
        : Stack(alignment: Alignment.center, children: [
            AspectRatio(
              aspectRatio: s?.square == true ? 1.6 : 16 / 9,
              child: waiting
                  ? const _PicturePlace()
                  : Image.network(Embeds.pictureAt(e.image!) ?? '', fit: BoxFit.cover, width: width, cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).ceil(), frameBuilder: SkeletonPicture.frame, errorBuilder: (_, _, _) => ColoredBox(color: t.color('app-paper-3'))),
            ),
            if (s?.video == true)
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(color: Color(0x99000000), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: const AppIcon(Lucide.play, size: 20, color: Color(0xFFFFFFFF)),
              ),
          ]);
    return Semantics(
      link: true,
      label: '${e.source}: ${e.title ?? e.url}',
      child: MenuTarget(
        open: () => linkMenu(context, e.url),
        child: GlacierPressable(
          onPressed: () => Sms.instance.openLink(e.url),
          builder: (context, state) => AnimatedOpacity(
            duration: const Duration(milliseconds: 90),
            opacity: state.pressed ? 0.8 : 1,
            child: ClipRRect(
              borderRadius: radius,
              child: Container(
                width: width,
                decoration: BoxDecoration(color: t.color('app-paper-2'), border: Border.all(color: t.color('app-rule')), borderRadius: radius),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                  ?image,
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2) + 2, t.space(3), t.space(3)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Row(children: [
                        if (mark != null) ...[CustomPaint(size: const Size.square(13), painter: _MarkPainter(mark, brand)), SizedBox(width: t.space(1) + 2)],
                        Flexible(
                          child: Text(e.source, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: mark != null ? brand : t.color('app-ink-3'))),
                        ),
                      ]),
                      if (e.title != null) ...[
                        SizedBox(height: t.space(1)),
                        Text(e.title!, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink'), height: 1.3)),
                      ],
                      if (e.author != null) ...[
                        SizedBox(height: 2),
                        Text(e.author!, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'), height: 1.3)),
                      ],
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A service's mark, an SVG path on a 24 by 24 grid, drawn in one colour at the size given.
class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.mark, this.color);
  final String mark;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(svgPath(mark), Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.mark != mark || old.color != color;
}
