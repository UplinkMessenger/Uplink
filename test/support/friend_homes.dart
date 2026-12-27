import 'dart:convert';

import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/net/home_record.dart';
import 'package:uplink_core/uplink_core.dart';

/// Has the account of [core] be friends with those who live by [records], whom its relay is told of. Where a test runs
/// friends of its own (lib/friends/buddies.dart), it is they who say this.
Future<void> friendsLive(AppCore core, List<HomeRecord> records) => core.running.peopleBegin((id: '', key: ''), jsonEncode([for (final it in records) Buddy(username: it.a, id: it.a, key: base64Encode(it.k), home: it.toJson()).toJson()]));
