import 'package:ghost_messaging/compute/search_factory.dart';

/// The search's Rust index, asked in the test's own isolate. The app gives a long list to a worker, which works in
/// real time: a widget test's clock is moved by hand, so the answer would still be on its way when the test looks.
/// The answer comes as a future here too, so a test goes through the same steps as the app.
///
/// `CommandPalette.debugSearchWorker = searchHere`, and null again after.
MessageWorker searchHere(SearchInput input) => _Here(input);

class _Here implements MessageWorker {
  _Here(SearchInput input) : _index = NativeSearch(input.snapshot, input.length) {
    _index.append(0, List.generate(input.length, input.row, growable: false));
  }
  final NativeSearch _index;

  @override
  Future<MessageReply?> find(MessageQuery query) async => _index.find(query);

  @override
  void cancel() {}

  @override
  void close() => _index.close();
}
