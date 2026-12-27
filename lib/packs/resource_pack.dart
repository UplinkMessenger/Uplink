import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../desktop/profile.dart' show DeskProfile;
import '../platform_info.dart';
import '../store_build.dart';

/// Resource packs for the look Runestone (lib/appearance/looks.dart).
///
/// The game the look is modelled on has a hub of packs its players draw for its interface: each a folder of small
/// pictures under fixed names (`chatbox/button.png`, `dialog/background.png`), one branch a pack of
/// github.com/melkypie/resource-packs, listed with the commit each stands at in `manifest.js` on its `github-actions`
/// branch. The look draws its windows, buttons, wells and chat parchment from a pack's own pictures where one is
/// here (lib/packs/pack_paint.dart), pixel for pixel, and from flat stone where none is.
///
/// A pack is its artist's own work, and behind most is the game's: none is in the app or its source. This device
/// fetches one from the hub, as the game's own client does: the archive of the commit the hub lists, kept whole in
/// the app's folder ([packsRoot]) and read as data (pictures and nothing else are taken from it; nothing in it is
/// run). Not in a browser, which speaks to its own address alone.
///
/// **The look has a usual pack** ([ResourcePacks.usual], Duckscape; Matt, 2026-11-27, of the look in flat stone on his
/// phone: "I see the runestone theme but I wanted it to use the duckscape look"). Until the person chooses another, or
/// plain stone, that is the pack chosen, and it is fetched by itself the first time Runestone is the look: as the app
/// starts in it, or as it is chosen. Nobody who never uses the look fetches anything, and Settings › Appearance ›
/// Textures says where it comes from, shows it arriving, and has plain stone a press away.
class PackEntry {
  const PackEntry({required this.id, required this.name, required this.author, required this.commit, this.tags = const []});

  /// The pack's branch in the hub ("pack-duckscape"): its name on disk and in the choice kept.
  final String id;
  final String name, author;

  /// The commit the hub lists it at: what is fetched, so a pack is what the hub's keepers passed and no later push.
  final String commit;
  final List<String> tags;

  /// One of the hub's list, or null where it is not a pack this can take (no branch or commit, or names with more in
  /// them than a branch's and a commit's letters, which go into an address and a file's name).
  static PackEntry? from(Object? j) => _parse(jsonEncode(j));

  static PackEntry? _parse(String text) {
    final e = core.resourceEntry(text);
    return e == null ? null : _entry(e);
  }

  static PackEntry _entry(core.ResourceEntry e) => PackEntry(id: e.id, name: e.name, author: e.author, commit: e.commit, tags: e.tags);
  core.ResourceEntry get _value => (id: id, name: name, author: author, commit: commit, tags: tags);
  String get _record => core.resourceRecord(_value);
  Map<String, Object?> toJson() => jsonDecode(_record) as Map<String, Object?>;
}

/// The colours a pack's pictures are, read off them, so what the look fills flat (a page behind its windows, a row)
/// is the colour of the picture beside it.
class PackColours {
  const PackColours({required this.window, required this.panel, required this.parchment, required this.band, required this.button, required this.line});

  /// A window's face (`dialog/background`), a well's (`side_panel_background`), the chatbox's parchment, the strip a
  /// heading stands on, a button's face, and the darkest line round a button.
  final ui.Color window, panel, parchment, band, button, line;
}

/// A pack read into memory: its pictures by their names without `.png` (`chatbox/button`), and its colours.
class ResourcePack {
  ResourcePack({required this.entry, required this.sprites, required this.colours, this.parchmentEdge = 6});
  final PackEntry entry;
  final Map<String, ui.Image> sprites;
  final PackColours colours;

  /// How many of its own pixels the chatbox's frame is across, measured off its picture: what is written on the
  /// parchment starts inside it.
  final int parchmentEdge;

  ui.Image? operator [](String name) => sprites[name];

  /// The pictures the look draws with, and no others are read from a pack.
  static final _limits = core.resourceLimits();
  static List<String> get wanted => _limits.wanted;
  static int get mostArchive => _limits.archive;
  static int get mostPicture => _limits.picture;
  static int get mostSide => _limits.side;

  /// Reads [zip], a pack's archive as the hub serves one (every file under one folder named for the commit).
  /// Throws a [FormatException] where it is not one: no picture of [wanted] in it at all.
  static Future<ResourcePack> read(PackEntry entry, Uint8List zip) async {
    if (zip.length > mostArchive) throw const FormatException('The pack is larger than a pack should be.');
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zip);
    } catch (_) {
      throw const FormatException('The pack could not be opened.');
    }
    final sprites = <String, ui.Image>{};
    final pictures = core.resourceSprites([for (final file in archive.files) (file: file.isFile, name: file.name, size: file.size)]);
    for (final (:index, :name) in pictures) {
      final file = archive.files[index];
      try {
        final codec = await ui.instantiateImageCodec(file.content);
        final image = (await codec.getNextFrame()).image;
        if (image.width <= mostSide && image.height <= mostSide) sprites[name] = image;
      } catch (_) {
        // A picture that is not one is left out: that piece is drawn flat.
      }
    }
    if (sprites.length < _limits.minimumSprites) throw const FormatException('This is not a resource pack: none of its pictures are in it.');
    final frame = await _frameOf(sprites);
    if (frame != null) sprites['button/frame'] = frame;
    final picked = await _coloursOf(sprites);
    final edge = picked.edge;
    final colours = PackColours(
      window: ui.Color(picked.window), panel: ui.Color(picked.panel), parchment: ui.Color(picked.parchment),
      band: ui.Color(picked.band), button: ui.Color(picked.button), line: ui.Color(picked.line),
    );
    // The parchment inside the chatbox's frame, as a picture of its own: laid side by side over a well of any size,
    // where stretching the whole chatbox to it would draw the paper's grain out into streaks.
    final box = sprites['chatbox/background'];
    if (box != null && box.width > 2 * (edge + 3) + 16 && box.height > 2 * (edge + 3) + 16) {
      final inset = edge + 3.0;
      final recorder = ui.PictureRecorder();
      final w = box.width - 2 * inset, h = box.height - 2 * inset;
      ui.Canvas(recorder).drawImageRect(box, ui.Rect.fromLTWH(inset, inset, w, h), ui.Rect.fromLTWH(0, 0, w, h), ui.Paint()..filterQuality = ui.FilterQuality.none);
      sprites['chatbox/ground'] = await recorder.endRecording().toImage(w.round(), h.round());
    }
    return ResourcePack(entry: entry, sprites: sprites, colours: colours, parchmentEdge: edge);
  }

  /// The box the game draws from nine pieces (a corner each, an edge each, a middle), put together as one picture
  /// that is drawn as a nine-patch: corners 6 across, 12 between them. Null where the pack has not all nine.
  static Future<ui.Image?> _frameOf(Map<String, ui.Image> s) async {
    final tl = s['button/corner_top_left'], tr = s['button/corner_top_right'], bl = s['button/corner_bottom_left'], br = s['button/corner_bottom_right'];
    final top = s['button/edge_top'], bottom = s['button/edge_bottom'], left = s['button/edge_left'], right = s['button/edge_right'], middle = s['button/middle'];
    if ([tl, tr, bl, br, top, bottom, left, right, middle].contains(null)) return null;
    final c = tl!.width.toDouble(), m = middle!.width.toDouble();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.none;
    void put(ui.Image image, double x, double y, double w, double h) =>
        canvas.drawImageRect(image, ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()), ui.Rect.fromLTWH(x, y, w, h), paint);
    put(middle, c, c, m, m);
    put(top!, c, 0, m, c);
    put(bottom!, c, c + m, m, c);
    put(left!, 0, c, c, m);
    put(right!, c + m, c, c, m);
    put(tl, 0, 0, c, c);
    put(tr!, c + m, 0, c, c);
    put(bl!, 0, c + m, c, c);
    put(br!, c + m, c + m, c, c);
    final side = (2 * c + m).round();
    return recorder.endRecording().toImage(side, side);
  }

  static Future<core.ResourceColours> _coloursOf(Map<String, ui.Image> sprites) async {
    final samples = <core.ResourceSample>[];
    for (final name in _limits.samples) {
      final image = sprites[name];
      if (image == null) continue;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) continue;
      final sample = core.resourceSample(
        name: name, width: image.width, height: image.height,
        rgba: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      if (sample != null) samples.add(sample);
    }
    return core.resourceColours(samples);
  }

  /// The look's flat colours as this pack's pictures have them: rules laid over the stylesheets after Runestone's own
  /// (lib/appearance/accent.dart), so a page behind a window is the window's colour, a row in a well the well's, and what is
  /// written on the parchment reads on this pack's parchment, light or dark.
  String get css {
    String hex(ui.Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    ui.Color toward(ui.Color c, ui.Color to, double by) => ui.Color.lerp(c, to, by)!;
    const white = ui.Color(0xFFFFFFFF), black = ui.Color(0xFF000000);
    final panel = colours.panel, window = colours.window, paper = colours.parchment;
    final b = StringBuffer();
    b.writeln(":root:root:root:root:root[data-theme-preset='runestone'] {");
    b.writeln('  --glacier-gray-1: ${hex(panel)};');
    b.writeln('  --glacier-gray-2: ${hex(toward(panel, white, 0.02))};');
    b.writeln('  --glacier-gray-3: ${hex(toward(panel, white, 0.05))};');
    b.writeln('  --glacier-gray-4: ${hex(toward(panel, white, 0.14))};');
    b.writeln('  --glacier-gray-5: ${hex(toward(panel, white, 0.09))};');
    b.writeln('  --glacier-gray-6: ${hex(toward(panel, white, 0.22))};');
    b.writeln('  --app-chrome: ${hex(window)};');
    b.writeln('  --app-bevel-hi: ${hex(toward(window, white, 0.22))};');
    b.writeln('  --app-bevel-lo: ${hex(toward(window, white, 0.11))};');
    b.writeln('  --app-bevel-shadow: ${hex(toward(window, black, 0.45))};');
    b.writeln('  --app-bevel-dark: ${hex(colours.line)};');
    b.writeln('  --app-titlebar: ${hex(colours.band)};');
    b.writeln('  --app-titlebar-end: ${hex(colours.band)};');
    b.writeln('  --app-titlebar-inactive: ${hex(toward(colours.band, white, 0.04))};');
    b.writeln('  --app-highlight: ${hex(toward(window, white, 0.16))};');
    for (final glass in const ['glacier-glass-thin', 'glacier-glass-regular', 'glacier-glass-thick', 'glacier-surface-raised', 'glacier-segment-track']) {
      b.writeln('  --$glass: ${hex(window)};');
    }
    b.writeln('  --glacier-glass-border: ${hex(toward(window, white, 0.14))};');
    b.writeln('}');
    // The parchment: its own colour and shades of it. Where a pack's chatbox is dark its words are the look's light
    // ones again (white names, the game's pale blue), each over its shadow; where light, the stylesheet's dark inks.
    final light = paper.computeLuminance() > 0.3;
    final ink = light ? black : white;
    b.writeln("[data-theme-preset='runestone'] .parchment, [data-theme-preset='runestone'] .dialup-well {");
    b.writeln('  --app-paper: ${hex(paper)}; --glacier-bg: ${hex(paper)}; --app-gray-1: ${hex(paper)};');
    b.writeln('  --app-paper-2: ${hex(toward(paper, ink, 0.07))}; --glacier-surface: ${hex(toward(paper, ink, 0.07))}; --glacier-hover: ${hex(toward(paper, ink, 0.07))}; --app-raised: ${hex(toward(paper, ink, 0.07))};');
    b.writeln('  --app-paper-3: ${hex(toward(paper, ink, 0.13))}; --glacier-active: ${hex(toward(paper, ink, 0.13))};');
    b.writeln('  --glacier-surface-raised: ${hex(toward(paper, ink, 0.07))}; --glacier-surface-sunken: ${hex(toward(paper, ink, 0.03))};');
    b.writeln('  --app-rule: ${hex(toward(paper, ink, 0.28))}; --glacier-border: ${hex(toward(paper, ink, 0.28))}; --glacier-border-subtle: ${hex(toward(paper, ink, 0.2))};');
    b.writeln('  --app-bubble-theirs: ${hex(toward(paper, ink, 0.13))}; --app-bubble-rim: ${hex(toward(paper, ink, 0.28))};');
    if (!light) {
      b.writeln('  --app-ink: #FFFFFF; --app-ink-2: #D8D8D8; --app-ink-3: #B4B4B4; --app-ink-4: #8A8A8A;');
      b.writeln('  --app-gray-12: #FFFFFF; --app-gray-11: #D8D8D8; --app-gray-9: #B4B4B4; --app-gray-7: #8A8A8A;');
      b.writeln('  --glacier-text: #FFFFFF; --glacier-text-muted: #D8D8D8; --glacier-text-subtle: #B4B4B4; --glacier-text-disabled: #8A8A8A;');
      b.writeln('  --glacier-border-strong: #FFFFFF; --glacier-focus-ring: #FFFFFF; --glacier-text-shadow: 1px 1px 0 #000000;');
      b.writeln('  --app-name-mine: #FFFFFF; --app-name-theirs: #FFFFFF; --app-name-1: #00FFFF; --app-name-2: #FFFF00; --app-name-3: #00FF00; --app-name-4: #FF981F; --app-name-5: #FF80FF; --app-name-6: #80C0FF;');
      b.writeln('  --app-line-mine: #9090FF; --app-line-theirs: #FFFFFF;');
      b.writeln('  --app-danger: #FF6060; --app-unread: #00FF00; --app-chosen: #FFFFFF; --app-info: #00FFFF; --app-online: #00FF00; --app-warn: #FF981F; --app-pinned: #FF981F;');
    }
    b.writeln('}');
    // A field's ground is the parchment itself (the rule above gave every field's the shade a surface is).
    b.writeln("[data-theme-preset='runestone'] .dialup-well { --glacier-surface: ${hex(paper)}; }");
    return b.toString();
  }
}

/// This device's packs folder: on Android the app's own files, on a computer or an iPhone the folder everything else
/// of the app's is kept in (lib/plugins/pack/installed.dart's `pluginsRoot` beside it). Under flutter test, a fresh
/// folder in the system's temp, never the installed app's.
Directory packsRoot() {
  if (PlatformInfo.environment.containsKey('FLUTTER_TEST')) return Directory.systemTemp.createTempSync('ghost-packs-');
  if (PlatformInfo.isAndroid) return Directory('${Directory.systemTemp.parent.path}/files/resource-packs');
  return DeskProfile.current.subdirNative('resource-packs');
}

/// The packs on this device, the one in use, and the hub they come from.
class ResourcePacks extends ChangeNotifier {
  ResourcePacks({Directory? root, HttpClient Function()? http, String? listUrl, String Function(PackEntry e)? archiveUrl})
      : _root = root,
        _listUrl = listUrl,
        _http = http ?? HttpClient.new,
        _archiveUrl = archiveUrl ?? archiveOf;

  /// Where the hub's list and a pack's archive are asked for: the hub's own, unless a test stands in for it.
  final String? _listUrl;
  String get listUrl => _listUrl ?? hubList;
  final String Function(PackEntry e) _archiveUrl;

  static ResourcePacks instance = ResourcePacks();

  /// The choice the pack in use is kept under, by its id; plain stone where empty, and [usual] where nothing was ever
  /// chosen ([chosen]).
  static String get pref => ResourcePack._limits.preference;

  /// The pack Runestone is drawn with unless another is chosen: its branch in the hub, and its name for a row in
  /// Settings before the hub has been asked.
  static String get usual => ResourcePack._limits.usual;
  static const usualName = 'Duckscape';

  /// The pack [app] has chosen, by its id: [usual] until something is chosen, empty for plain stone.
  static String chosen(AppState app) => app.choice(pref, usual);

  /// What [entry] is called where the app names it: the hub's own name for it, and [usualName] for the usual pack,
  /// which the app has named before the hub was ever asked (the hub writes it "duckscape").
  static String nameOf(PackEntry entry) => entry.id == usual ? usualName : entry.name;

  /// The hub: its list, and a pack's archive at the commit the list names.
  static String get hubList => ResourcePack._limits.hub;
  static String archiveOf(PackEntry e) => core.resourceLinks(e.id, e.commit).archive;
  static String pageOf(PackEntry e) => core.resourceLinks(e.id, e.commit).page;

  /// Whether this device can have packs: everywhere but a browser, which may speak to its own address alone.
  /// Never in the App Store build either (lib/store_build.dart): the packs are drawn from the game's own pictures, which
  /// App Review reads as someone else's work in the app (5.2.1). The look is drawn in plain stone there.
  static bool get here => core.resourceHere(PlatformInfo.isWeb, StoreBuild.on);

  Directory? _root;
  final HttpClient Function() _http;
  Directory get root => _root ??= packsRoot();

  /// The pack read into memory, drawn with while the look is Runestone; null where none is chosen or it is not read
  /// yet (the look is flat stone until it is).
  ResourcePack? current;

  /// The pack being fetched for the look by itself ([fetch]), by its id, and the one whose fetching last failed: what
  /// Settings › Appearance › Textures says of the pack chosen while it is not on this device.
  String? get fetching => _state.fetching;
  String? get failed => _state.failed;

  AppState? _app;
  core.ResourceState _state = (pictures: false, fetching: null, failed: null);
  /// Tell the core what completed before applying its next effects. A download
  /// may finish after a different pack was selected or the look changed.
  Future<void> _run(AppState app, String event, {String id = '', ResourcePack? pack}) async {
    final choice = chosen(app);
    final next = core.resourceStep(
      state: _state, event: event, here: here, pictures: app.look.pictures,
      chosen: choice, current: current?.entry.id, id: id,
    );
    _state = next.state;
    for (final job in next.jobs) {
      switch (job) {
        case core.ResourceJob.watch:
          if (!identical(_app, app)) {
            _app?.removeListener(_looked);
            _app = app..addListener(_looked);
          }
        case core.ResourceJob.read:
          await _run(app, 'read');
        case core.ResourceJob.plain:
          current = null;
        case core.ResourceJob.open:
          await _open(app, choice);
        case core.ResourceJob.fetch:
          unawaited(fetch(app, id));
        case core.ResourceJob.download:
          await _download(app, id);
        case core.ResourceJob.draw:
          current = pack;
        case core.ResourceJob.select:
          app.set(pref, id);
        case core.ResourceJob.clear:
          await use(app, '');
        case core.ResourceJob.notify:
          notifyListeners();
        case core.ResourceJob.changed:
          app.changed();
      }
    }
  }

  /// The pack whose pictures [app]'s look draws with now, and whose colours are laid over its stylesheet.
  ResourcePack? usedBy(AppState app) => app.look.pictures ? current : null;

  File _file(String name) => File('${root.path}${PlatformInfo.pathSeparator}$name');

  /// The packs kept on this device, by name.
  List<PackEntry> installed() {
    if (!here) return const [];
    try {
      if (!root.existsSync()) return const [];
      final files = root.listSync().whereType<File>().toList();
      final records = <String>[];
      for (final i in core.resourceMetadata([for (final f in files) f.path])) {
        try {
          records.add(files[i].readAsStringSync());
        } catch (_) {}
      }
      return core.resourceInstalled(records, [for (final f in files) f.uri.pathSegments.last]).map(PackEntry._entry).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Reads the pack [app] chose, as the app starts and whenever the choice changes; tells [app] once it is drawn with.
  /// One that is not on this device is fetched for the look ([fetch]), which this does not wait for: the look is flat
  /// stone until it is here. From here on [app]'s look is followed, so the same is done as Runestone is chosen.
  Future<void> start(AppState app) => _run(app, 'start');

  void _looked() {
    final app = _app;
    if (app != null) unawaited(_run(app, 'look'));
  }

  Future<void> _open(AppState app, String id) async {
    ResourcePack? pack;
    try {
      final files = core.resourcePair(id);
      final entry = PackEntry._parse(await _file(files.metadata).readAsString());
      if (entry != null) pack = await ResourcePack.read(entry, await _file(files.archive).readAsBytes());
    } catch (_) {
      // Never fetched, gone from the disk, or not a pack any more.
    }
    await _run(app, pack == null ? 'missing' : 'loaded', id: id, pack: pack);
  }

  /// Fetches the pack [id] for the look by itself: the hub's list, for the commit it stands at, then its archive,
  /// kept as [install] keeps one. One at a time. Where it can't be fetched (no connection, the hub away, no such
  /// pack) nothing throws: [failed] says so, the look stays flat stone, and it is tried again as the app next starts
  /// in the look, as the look is next chosen, or from Settings.
  Future<void> fetch(AppState app, String id) => _run(app, 'fetch', id: id);

  Future<void> _download(AppState app, String id) async {
    ResourcePack? pack;
    try {
      final entry = core.resourceFind([for (final e in await hub()) e._value], id);
      if (entry == null) throw const FormatException('The hub has no pack by that name.');
      pack = await _keep(PackEntry._entry(entry));
    } catch (_) {
      // Report the failure to the same state machine as a completed download.
    }
    await _run(app, pack == null ? 'failed' : 'downloaded', id: id, pack: pack);
  }

  /// The hub's packs, by name. Throws where the hub can't be reached or its list is not one.
  Future<List<PackEntry>> hub() async {
    final list = core.resourceHub(await _get(listUrl, most: ResourcePack._limits.manifest));
    if (list == null) throw const FormatException('The list of packs was not a list.');
    return list.map(PackEntry._entry).toList();
  }

  /// Fetches [entry] from the hub, keeps it, and makes it the pack [app] draws with. Throws where it can't be fetched
  /// or is not a pack; what was in use stays in use then.
  Future<void> install(AppState app, PackEntry entry) async {
    final pack = await _keep(entry);
    await _run(app, 'installed', id: entry.id, pack: pack);
  }

  /// [entry]'s archive from the hub, read and, being a pack, kept on this device: the archive whole and what it is.
  Future<ResourcePack> _keep(PackEntry entry) async {
    final zip = await _get(_archiveUrl(entry), most: ResourcePack.mostArchive);
    final pack = await ResourcePack.read(entry, zip);
    root.createSync(recursive: true);
    for (final member in core.resourceChanges(entry.id)) {
      final file = _file(member.filename);
      if (member.archive) {
        await file.writeAsBytes(zip, flush: true);
      } else {
        await file.writeAsString(entry._record, flush: true);
      }
    }
    return pack;
  }

  /// Draws with the pack [id], or with none where it is empty (plain stone, which then stays until another is
  /// chosen). One of those kept here is read; one that is not here is fetched ([fetch]).
  Future<void> use(AppState app, String id) => _run(app, 'use', id: id);

  /// Takes the pack [id] off this device; the look is flat stone again where it was the one in use.
  Future<void> remove(AppState app, String id) async {
    for (final member in core.resourceChanges(id)) {
      final f = _file(member.filename);
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    // Plain stone, said outright: the usual pack taken off is not fetched again behind the person's back.
    await _run(app, 'remove', id: id);
  }

  Future<Uint8List> _get(String url, {required int most}) async {
    final client = _http();
    try {
      final request = await client.getUrl(Uri.parse(url)).timeout(Duration(seconds: ResourcePack._limits.connect));
      final response = await request.close().timeout(Duration(seconds: ResourcePack._limits.wait));
      if (response.statusCode != ResourcePack._limits.status) throw HttpException('The hub answered ${response.statusCode}.', uri: Uri.parse(url));
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(Duration(seconds: ResourcePack._limits.wait))) {
        bytes.add(chunk);
        if (bytes.length > most) throw const FormatException('The hub sent more than a pack should be.');
      }
      return bytes.takeBytes();
    } finally {
      client.close(force: true);
    }
  }
}
