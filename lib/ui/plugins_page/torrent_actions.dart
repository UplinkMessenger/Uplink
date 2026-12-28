/// Reuse the same choice in personal, space and linked message menus. Only
/// offer it where copying this particular message is permitted.
library;

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../common/common.dart';
import 'torrents.dart';

Choice? torrentMessageChoice(BuildContext context, String visible) {
  final app = AppState.maybeOf(context);
  if (app == null || !torrentsEnabled(app)) return null;
  final magnet = core.torrentInMessage(visible);
  if (magnet == null) return null;
  return Choice('Add torrent', Lucide.magnet, () => openTorrents(context, magnet: magnet));
}
