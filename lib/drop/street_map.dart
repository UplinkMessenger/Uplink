// The map in Share Location, and the one reading of where this device is. Only lib/drop/screen.dart shows it.
// Its tiles come from OpenStreetMap and are kept for seven days. No marker or account is ever in what it asks for.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import '../art/app_icon.dart';
import '../ui/common/common.dart';
import 'wire.dart';

Future<Pin?> locateOnce(Permit current) async {
  if (!current() || !await Geolocator.isLocationServiceEnabled()) return null;
  var p = await Geolocator.checkPermission();
  if (p == LocationPermission.denied && current()) {
    p = await Geolocator.requestPermission();
  }
  if (!current() ||
      !(p == LocationPermission.whileInUse || p == LocationPermission.always)) {
    return null;
  }
  final fix = await Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.high,
      timeLimit: Duration(seconds: 18),
    ),
  );
  final pin = Pin(fix.latitude, fix.longitude);
  return current() && pin.valid ? pin : null;
}

/// Requests only visible tiles. No account, marker, label or coordinates go
/// in the URL. The tile indices themselves indicate the viewed area.
class StreetClient extends http.BaseClient {
  StreetClient(this.allowed);
  final Permit allowed;
  final _client = http.Client();
  bool _closed = false;
  static const retention = Duration(days: 7);
  static DateTime? _lastSweep;
  static bool _due(String action, DateTime now, [DateTime? modified]) =>
      jsonDecode(core.dropTileDue(
        now: now.millisecondsSinceEpoch,
        modified: modified?.millisecondsSinceEpoch,
        lastSweep: _lastSweep?.millisecondsSinceEpoch,
      ))[action] == true;
  static Future<Directory> _cache() async {
    final dir = await Directory(
      '${(await getApplicationCacheDirectory()).path}/street-tiles',
    ).create(recursive: true);
    final now = DateTime.now();
    if (_due('sweep', now)) {
      _lastSweep = now;
      unawaited(_sweep(dir, now));
    }
    return dir;
  }

  static Future<void> _sweep(Directory dir, DateTime now) async {
    try {
      await for (final f in dir.list(followLinks: false)) {
        if (f is! File) continue;
        try {
          if (_due('remove', now, await f.lastModified())) {
            await f.delete();
          }
        } on FileSystemException {
          // The OS can evict a listed file while we are scanning. Other
          // expired tiles in the folder still need to be removed.
          continue;
        }
      }
    } on FileSystemException {
      /* Cache eviction is best effort. */
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final key = core.dropTile(
      url: request.url.toString(),
      method: request.method,
      allowed: !_closed && allowed(),
    );
    if (key == null) {
      throw http.ClientException('Map closed');
    }
    http.StreamedResponse png(List<int> data) {
      // Both disk and network reads may finish after the map was closed.
      if (_closed || !allowed()) throw http.ClientException('Map closed');
      return http.StreamedResponse(
        Stream.value(data),
        200,
        headers: {'content-type': 'image/png'},
      );
    }

    File? file;
    try {
      final dir = await _cache();
      file = File(
        '${dir.path}/$key',
      );
      if (await file.exists() &&
          _due('read', DateTime.now(), await file.lastModified())) {
        final data = await file.readAsBytes();
        if (data.isNotEmpty) return png(data);
      }
    } on FileSystemException {
      // Cache creation and reads are optional, as are the writes below.
    } on MissingPlatformDirectoryException {
      // The platform has no cache directory. Display the tile from memory.
    }
    if (_closed || !allowed()) throw http.ClientException('Map closed');
    request.followRedirects = false;
    request.headers['User-Agent'] =
        'UplinkMessenger/0.14.7 (+https://uplinkmessenger.com)';
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200 ||
        response.headers['content-type']?.startsWith('image/png') != true) {
      await response.stream.drain<void>();
      throw http.ClientException('Map unavailable');
    }
    final data = await response.stream.toBytes().timeout(
      const Duration(seconds: 12),
    );
    if (file != null &&
        !_closed &&
        allowed() &&
        !(response.headers['cache-control'] ?? '').toLowerCase().contains(
          'no-store',
        )) {
      try {
        await file.writeAsBytes(data, flush: true);
      } on FileSystemException {
        /* Still display this tile. */
      }
    }
    return png(data);
  }

  @override
  void close() {
    _closed = true;
    _client.close();
  }
}

class StreetMap extends StatefulWidget {
  const StreetMap({
    super.key,
    required this.pin,
    required this.current,
    this.onPick,
  });
  final Pin? pin;
  final Permit current;
  final ValueChanged<Pin>? onPick;
  @override
  State<StreetMap> createState() => _StreetMapState();
}

class _StreetMapState extends State<StreetMap> {
  final map = MapController();
  bool error = false;
  late final provider = NetworkTileProvider(
    httpClient: StreetClient(() => mounted && widget.current()),
  );
  LatLng? get center => widget.pin == null
      ? null
      : LatLng(widget.pin!.lat.clamp(-85, 85).toDouble(), widget.pin!.lon);
  double get zoom => widget.pin == null
      ? 2
      : widget.pin!.area
      ? 13
      : 16;

  @override
  void didUpdateWidget(StreetMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (center != null && oldWidget.pin?.label != widget.pin?.label) {
      final was = oldWidget.pin;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            center == null ||
            widget.pin!.lat.abs() > 85 ||
            !widget.current()) {
          return;
        }
        map.move(
          center!,
          was == null ||
                  was.area != widget.pin?.area ||
                  (was.lat - widget.pin!.lat).abs() > .2 ||
                  (was.lon - widget.pin!.lon).abs() > .2
              ? zoom
              : map.camera.zoom,
        );
      });
    }
  }

  @override
  void dispose() {
    map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pin != null && widget.pin!.lat.abs() > 85) {
      return const Center(child: Text('Street maps stop at 85° latitude.'));
    }
    final point = center;
    const ink = Color(0xff14283b);
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        fit: StackFit.expand,
        children: [
          FlutterMap(
            mapController: map,
            options: MapOptions(
              initialCenter: point ?? const LatLng(20, 0),
              initialZoom: zoom,
              minZoom: 2,
              maxZoom: 19,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
              onTap: (_, where) {
                if (widget.current()) {
                  widget.onPick?.call(
                    Pin(where.latitude, ((where.longitude + 180) % 360) - 180),
                  );
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                tileProvider: provider,
                panBuffer: 0,
                maxNativeZoom: 19,
                userAgentPackageName: 'UplinkMessenger',
                errorTileCallback: (_, _, _) {
                  if (!error) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) setState(() => error = true);
                    });
                  }
                },
              ),
              if (point != null && widget.pin!.area)
                CircleLayer(
                  circles: [
                    CircleMarker(
                      point: point,
                      radius: 790,
                      useRadiusInMeter: true,
                      color: const Color(0x351a70eb),
                      borderColor: const Color(0xff1763dd),
                      borderStrokeWidth: 2,
                    ),
                  ],
                )
              else if (point != null)
                MarkerLayer(
                  markers: [
                    Marker(
                      point: point,
                      width: 38,
                      height: 42,
                      alignment: Alignment.topCenter,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          color: Color(0xff1161c7),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(blurRadius: 6, color: Color(0x44000000)),
                          ],
                        ),
                        child: Center(
                          child: AppIcon(
                            Lucide.mapPin,
                            size: 23,
                            color: Color(0xffffffff),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          Positioned(
            right: 8,
            top: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xffffffff),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  for (final plus in [true, false])
                    IconTap(
                      label: plus ? 'Zoom in' : 'Zoom out',
                      icon: plus ? Lucide.plus : Lucide.minus,
                      size: 17,
                      box: 36,
                      color: ink,
                      onPressed: () => map.move(
                        map.camera.center,
                        map.camera.zoom + (plus ? 1 : -1),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (error)
            const Positioned(
              left: 6,
              top: 6,
              child: ColoredBox(
                color: Color(0xeeffffff),
                child: Padding(
                  padding: EdgeInsets.all(5),
                  child: Text(
                    'Some tiles unavailable',
                    style: TextStyle(color: ink, fontSize: 12),
                  ),
                ),
              ),
            ),
          const Positioned(
            bottom: 0,
            right: 0,
            child: ColoredBox(
              color: Color(0xfaffffff),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                child: Text(
                  '© OpenStreetMap contributors',
                  style: TextStyle(color: ink, fontSize: 11),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
