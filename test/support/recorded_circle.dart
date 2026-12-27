import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/circles/circles.dart';

/// An existing owner's signed update, usable on a disconnected test device.
Circle recordedCircle() {
  final vector = jsonDecode(File('native/core/vectors/circle_record_v1.json').readAsStringSync())['follows'];
  final record = CircleManifest.read(jsonEncode(vector['records']['owner next']))!;
  return Circle(seed: vector['seed'], owner: record.owner, manifest: record);
}
