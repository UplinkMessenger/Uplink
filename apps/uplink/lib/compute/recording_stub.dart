import 'dart:typed_data';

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
