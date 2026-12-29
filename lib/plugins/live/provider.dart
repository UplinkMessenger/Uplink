/// Contracts for trusted, compiled integrations. Portable packages select an
/// exact reviewed program. They cannot implement this API or access its data.
library;

enum LiveAccess { local, post, moderate }

enum PostResult { sent, duplicate, uncertain }

class LiveField {
  const LiveField(this.key, this.label, {this.secret = false, this.initial = '', this.optional = false});
  final String key, label, initial;
  final bool secret, optional;
}

class LiveAction {
  const LiveAction(this.id, this.label);
  final String id, label;
}

class LiveRow {
  const LiveRow(this.title, {this.detail = '', this.userText = false, this.actions = const []});
  final String title, detail;
  final bool userText;
  final List<LiveAction> actions;
}

class LiveView {
  const LiveView(this.status, {this.rows = const [], this.actions = const [], this.next = const Duration(seconds: 10)});
  final String status;
  final List<LiveRow> rows;
  final List<LiveAction> actions;
  final Duration next;
}

/// Only display safe, fixed text. Never include a server response or credential.
class LiveFailure implements Exception {
  const LiveFailure(this.message, {this.retry});
  final String message;
  final Duration? retry;
}

/// The host checks the origin, bounds the reply and rejects redirects.
typedef LiveResponse = ({int status, Map<String, String> headers, Map<String, dynamic> data});

abstract interface class LiveContext {
  String field(String key);
  String get clientId;
  bool get active;
  DateTime get now;
  Future<String> token({bool refresh = false});
  Future<LiveResponse> getJson(Uri url, {Map<String, String> headers = const {}});
  Future<PostResult> postOnce(String event, String text);
  void alert(String message);
}

abstract class LiveSession {
  Future<LiveView> poll(LiveContext host);
  Future<LiveView> act(LiveContext host, String action) => poll(host);
  Future<String?> command(LiveContext host, String text) async => null;
  Future<void> close() async {}
}

abstract class LiveProvider {
  const LiveProvider();
  String get id;
  String get name;
  String get publisher;
  String get version;
  String get reachTitle;
  String get reachDetail;
  String get programHash;
  String get instructions;
  String get commandHelp => '';
  LiveAccess get access;
  List<LiveField> get fields;
  Set<String> get hosts => const {};
  bool get desktopOnly => false;
  String? validate(Map<String, String> fields);
  LiveSession create();
}
