/// The model's file in a browser (lib/ai/qwen.dart): none is kept there, so the model is not offered.
library;

/// Whether files can be kept here: not in a browser.
const bool filesHere = false;

String? defaultFolder() => null;

Future<int?> sizeOf(String path) async => null;

Future<String?> selectedFile(String directory, {bool summaries = false}) async => null;

Future<void> selectFile(String directory, String name, {bool summaries = false}) async {}

Future<void> fetchInto(String url, String path, {int? most, required void Function(int got, int? whole) got, required bool Function() stop}) =>
    throw UnsupportedError('No model in a browser');

Future<String> partSha256(String path) => throw UnsupportedError('No model in a browser');

Future<void> keepPart(String path) => throw UnsupportedError('No model in a browser');

Future<void> deleteModel(String path) async {}

Future<bool> hasOllamaModel() async => false;
Future<String?> ollamaSummary(String system, String user, {int? threads}) async => null;
