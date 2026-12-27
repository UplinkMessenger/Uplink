/// Where a relay hosted on this device says it is on relay maps: the city its time zone is named for, at that city's
/// place in the system's own table of zones (`zone1970.tab`, `zone.tab`), so a relay hosted at home stands near home
/// and never at the home itself.
/// Nothing is looked up anywhere and no location is asked for: a device whose zone isn't one of the table's (UTC), or
/// that has no table (Windows, Android), says no place, and its relay is listed under the map as before.
///
/// A place here is a city and where it is ([ZonePlace]); the relay's own kind (ghost_relay's RelayPlace) is made from it
/// by lib/relay_host/relay_host_io.dart, the one half that names the relay package.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:io';

import '../platform_info.dart';

/// A city, and its latitude and longitude.
typedef ZonePlace = ({String city, double lat, double lon});

/// The zone a link to the system's zone file names (`/var/db/timezone/zoneinfo/America/New_York`: `America/New_York`).
String? zoneOfLink(String target) => core.hostingZone(target);

ZonePlace? zonePlaceIn(String table, String zone) => core.hostingPlace(table, zone);

({double lat, double lon})? zoneCoordinates(String s) {
  final p = core.hostingCoordinates(s);
  return p == null ? null : (lat: p.lat, lon: p.lon);
}

/// This device's zone's place; null where it can't be had.
ZonePlace? thisDeviceZonePlace() {
  try {
    var zone = PlatformInfo.environment['TZ']?.replaceFirst(':', '');
    if (zone == null || !zone.contains('/')) {
      zone = null;
      final link = Link('/etc/localtime');
      if (link.existsSync()) zone = zoneOfLink(link.targetSync());
      final named = File('/etc/timezone');
      if (zone == null && named.existsSync()) zone = named.readAsStringSync().trim();
    }
    if (zone == null || zone.isEmpty) return null;
    for (final path in const ['/usr/share/zoneinfo/zone1970.tab', '/usr/share/zoneinfo/zone.tab']) {
      final f = File(path);
      if (!f.existsSync()) continue;
      final place = zonePlaceIn(f.readAsStringSync(), zone);
      if (place != null) return place;
    }
  } catch (_) {}
  return null;
}
