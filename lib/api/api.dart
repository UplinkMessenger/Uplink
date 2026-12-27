/// Uplink's API.
///
/// One registry of methods, each named `group.verb` (`conversations.list`), with its parameters, what it answers and
/// an example, and the code that does it. The same methods are called three ways, all off until turned on in
/// Settings › API: from that page's own test area; over HTTP from the phone itself (lib/api/server.dart: USB with
/// `adb forward`, or the Wi-Fi where allowed), with a token; and from anywhere through the relay server
/// (lib/api/remote.dart), sealed end to end with a key the relay never has. tool/ghost-api.mjs is a client for both.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../agents/agents.dart' show LocalAgentRecord;

/// One parameter of a method.
@immutable
class ApiParam {
  const ApiParam(this.name, this.type, this.doc, {this.required = false, this.example});

  final String name;

  /// string, int, bool, list, object.
  final String type;
  final String doc;
  final bool required;
  final Object? example;

  Map<String, Object?> toJson() => {'name': name, 'type': type, 'doc': doc, 'required': required, if (example != null) 'example': example};
}

/// A method of the API.
@immutable
class ApiMethod {
  const ApiMethod({required this.name, required this.summary, this.params = const [], this.returns = 'null', this.danger = false, this.example, required this.run});

  /// `group.verb`.
  final String name;
  final String summary;
  final List<ApiParam> params;

  /// What it answers, in words or as a shape.
  final String returns;

  /// It changes or removes something that cannot be put back by asking again (deletes, sends): Settings asks first.
  final bool danger;

  /// Parameters to try it with.
  final Map<String, Object?>? example;

  /// Does it: given the call's parameters, already checked against [params], gives its answer or throws.
  final Future<Object?> Function(Map<String, Object?> p) run;

  /// The part of [name] before the dot: what the methods are grouped by.
  String get group => name.contains('.') ? name.substring(0, name.indexOf('.')) : name;

  Map<String, Object?> toJson() => {
        'name': name,
        'group': group,
        'summary': summary,
        'params': [for (final p in params) p.toJson()],
        'returns': returns,
        'danger': danger,
        if (example != null) 'example': example,
      };
}

final _known = {for (final item in (jsonDecode(core.apiMethods(false)) as List).cast<Map<String, dynamic>>()) item['name'] as String: item};

/// The device supplies only its operation. The parameter list and examples belong to the public API in Rust.
ApiMethod apiMethod(String name, {required Future<Object?> Function(Map<String, Object?>) run}) {
  final spec = _known[name]!;
  return ApiMethod(
    name: name,
    summary: spec['summary'] as String,
    returns: spec['returns'] as String,
    danger: spec['danger'] as bool,
    example: spec['example'] as Map<String, Object?>?,
    params: [
      for (final p in (spec['params'] as List).cast<Map<String, dynamic>>())
        ApiParam(p['name'] as String, p['type'] as String, p['doc'] as String, required: p['required'] as bool, example: p['example']),
    ],
    run: run,
  );
}

/// A call refused: the method does not exist, a parameter is missing or of the wrong kind, or what it asked failed.
class ApiError implements Exception {
  const ApiError(this.code, this.message);

  /// not_found, bad_params, failed, unauthorized.
  final String code;
  final String message;

  Map<String, Object?> toJson() => {'code': code, 'message': message};

  @override
  String toString() => '$code: $message';
}

/// One call, for the log in Settings › API.
@immutable
class ApiCall {
  const ApiCall({required this.method, required this.via, required this.at, required this.ok, required this.ms, this.error});
  final String method;

  /// here (Settings' test area), http, relay.
  final String via;
  final DateTime at;
  final bool ok;
  final int ms;
  final String? error;
}

/// The registry: every method by its name, a call made with its parameters checked, and the log of the last calls.
class Api {
  Api._() {
    for (final name in const ['api.ping', 'api.describe']) {
      register(apiMethod(name, run: (p) => call(name, p)));
    }
  }
  late final _local = AppCore().running
    ..apiLog().listen((items) {
      calls.value = [for (final it in items) ApiCall(method: it.method, via: it.via, at: DateTime.fromMillisecondsSinceEpoch(it.at), ok: it.ok, ms: it.ms, error: it.error)];
    });
  String? _registered;
  String get _registry => _registered ??= jsonEncode([for (final m in methods) m.toJson()]);
  static final Api instance = Api._();

  /// The format of what the API says, raised when a method's answer changes shape.
  static const version = 1;

  final Map<String, ApiMethod> _methods = {};

  /// The last calls, newest first: what Settings › API shows.
  final ValueNotifier<List<ApiCall>> calls = ValueNotifier(const []);

  /// Adds a method. Two of one name is a mistake, caught by an assert.
  void register(ApiMethod m) {
    assert(!_methods.containsKey(m.name), 'two methods called ${m.name}');
    _methods[m.name] = m;
    _registered = null;
  }

  void registerAll(Iterable<ApiMethod> ms) => ms.forEach(register);

  /// Every method, in order of name; and the one called [name].
  List<ApiMethod> get methods => _methods.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  ApiMethod? method(String name) => _methods[name];

  /// The groups, in the order their first method was registered.
  List<String> get groups => {for (final m in _methods.values) m.group}.toList();

  /// Methods an agent-scoped bearer token (`agt_…`) is permitted to call.
  static final agentAllowedMethods = core.apiAllowed().toSet();

  /// Reserved internal parameter key carrying an authenticated [LocalAgentRecord].
  /// Always stripped from untrusted client params before dispatch.
  static const authenticatedAgentParam = '__uplink_authenticated_agent__';

  Map<String, Object?> describe({bool agentOnly = false}) => jsonDecodeObject(core.apiDescribe(_registry, agentOnly));

  Future<Object?> call(String name, Map<String, Object?> params, {String via = 'here', LocalAgentRecord? agent}) async {
    final result = await answer({'method': name, 'params': params}, via: via, agent: agent);
    if (result['error'] case final Map error) throw ApiError(error['code'] as String, error['message'] as String);
    return result['result'];
  }

  Future<Map<String, Object?>> answer(Map<String, Object?> request, {required String via, LocalAgentRecord? agent}) async {
    final result = await route('POST', '/api', jsonEncode(jsonSafe(request)), via: via, agent: agent);
    return jsonDecodeObject(result.answer!);
  }

  /// A common entry for Settings, HTTP and an authenticated socket. Only a checked call can reach the host.
  Future<core.ApiRoute> route(String verb, String path, String body, {required String via, LocalAgentRecord? agent}) async {
    final job = await _local.apiStart(verb: verb, path: path, body: body, registry: _registry, agent: agent != null, via: via);
    final request = job.request;
    if (request.answer != null) return request;
    String raw;
    try {
      final args = jsonDecodeObject(request.params);
      if (agent != null) args[authenticatedAgentParam] = agent;
      final value = await _methods[request.method]!.run(args);
      raw = jsonEncode(jsonSafe(value));
    } on ApiError catch (e) {
      return _local.apiFinish(number: job.number, raw: '', code: e.code, message: e.message);
    } catch (e) {
      return _local.apiFinish(number: job.number, raw: '', code: 'failed', message: core.apiHostError('$e'));
    }
    return _local.apiFinish(number: job.number, raw: raw, message: '');
  }
}

/// [v] made something jsonEncode takes: dates as ISO strings, sets as lists, anything else unknown as its words.
Object? jsonSafe(Object? v) {
  if (v == null || v is String || v is num || v is bool) return v;
  if (v is DateTime) return v.toIso8601String();
  if (v is Map) return {for (final e in v.entries) '${e.key}': jsonSafe(e.value)};
  if (v is Iterable) return [for (final x in v) jsonSafe(x)];
  return '$v';
}

/// [v] as indented JSON, for the screen.
String prettyJson(Object? v) => const JsonEncoder.withIndent('  ').convert(jsonSafe(v));

/// [text] read as a JSON object; throws where it is not one.
Map<String, Object?> jsonDecodeObject(String text) {
  final v = jsonDecode(text);
  if (v is! Map) throw const FormatException('not a JSON object');
  return v.cast<String, Object?>();
}
