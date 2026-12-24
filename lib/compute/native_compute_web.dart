import 'dart:typed_data';

import 'history_types.dart';
import 'thumbnails_types.dart';

export 'history_types.dart';
export 'native_missing.dart';
export 'thumbnails_types.dart';

// Return each operation's fallback value without running callbacks or opening files.
const useNativeCompute = false;

// History
HistoryRead? nativeHistoryPage(Uint8List bytes, int rawLength, int count, {required bool compressed, required int take, int? readAt}) => null;
HistoryRead? nativeHistoryUnread(HistoryRows rows, int readAt, int take) => null;
(T, int)? nativeRestore<T>(String path, T Function(Uint8List bytes) unpack) => null;
int? nativeEncodedUnits(Uint8List bytes) => null;
List<T>? nativeChronology<T>(List<T> rows, int Function(T) timestamp) => null;

// Images
Uint8List? nativeAssistantPicture(Uint8List bytes, int capacity) => null;
({Uint8List sharp, Uint8List small, Uint8List full})? nativeProfileImage(Uint8List bytes, int side) => null;

Uint8List? nativePictureJpeg(Uint8List rgba, int width, int height, List<int> qualities, {int? most}) => null;
({Uint8List? png})? nativeStickerCutout(Uint8List rgba, int width, int height) => null;
ThumbnailAttempt nativeThumbnail(int most, {Uint8List? bytes, String? path}) => platformThumbnail;

// Transfers
Uint8List? nativeFileChunk(Uint8List key, Uint8List nonce, Uint8List aad, Uint8List data, {required bool seal}) => null;
Uint8List? nativeFileDigest(int Function(Uint8List) read) => null;
List<Uint8List?>? nativePeerKeys(Uint8List scalar, List<Uint8List> peers) => null;

// Text
T? nativeRecap<T>(List<String> messages, List<int> budgets, T? Function(Uint16List, Uint32List) decode) => null;
Uint32List? nativeTopicSections(int count, int length, void Function(Uint32List) encode) => null;

// Recording
(List<double>, int)? nativePcmReadings(
  String path,
  int step, {
  int header = 0,
  ({String path, int rate, int channels, Uint8List Function(int length) prefix})? wav,
}) => null;

bool nativeMixPcm(
  List<String> inputs,
  String output, {
  List<List<({int sample, double gain})>>? gains,
  List<String>? extracted,
  int header = 0,
}) => false;
