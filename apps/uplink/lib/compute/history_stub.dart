import 'dart:typed_data';

import 'history_types.dart';

HistoryRead? nativeHistoryPage(Uint8List bytes, int rawLength, int count, {required bool compressed, required int take, int? readAt}) =>
    null;
HistoryRead? nativeHistoryUnread(HistoryRows rows, int readAt, int take) => null;
