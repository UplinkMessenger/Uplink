/// In a browser (space_history.dart): no files; a space's messages stay in the app's choices.
class SpaceHistory {
  SpaceHistory._();
  static final instance = SpaceHistory._();

  /// Whether a space's messages go to files here: never in a browser.
  bool get on => false;

  Future<void> ready() async {}

  List<Object?>? rows(String room) => null;

  Future<void> readAhead<M>(List<M> Function(List<Object?> rows) decode) async {}

  List<M>? ahead<M>(String room) => null;

  void dropAhead() {}

  String? read(String room) => null;

  void write(String room, String json) {}

  void writeLater(String room, String Function() make, {int rows = 0}) {}

  void writeChanges(String room, Map<String, Object Function()?> changes, String Function() make, {int rows = 0, bool now = false}) {}

  Future<void> checkpoint(String room) async {}

  Future<void> putAway() async {}

  Future<void> flush() async {}
}
