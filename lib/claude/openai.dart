import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;

/// Stateless Responses API transport. Both the circle and the desktop use the
/// existing local task transcript, so interrupts, tool results and attachments
/// can follow the same path on either provider.
abstract final class OpenAI {
  static const api = 'https://api.openai.com/v1';
  static Map<String, String> headers(String key) => {'Authorization': 'Bearer $key', 'content-type': 'application/json'};

  static double cost(String model, Object? usage) => core.assistantCost(who: core.Assistant.codex, model: model, usage: jsonEncode(usage));

  static Map<String, Object?> request({
    required String model,
    required String effort,
    required String system,
    required List<Map<String, Object?>> messages,
    required List<Map<String, Object?>> tools,
    int? maxTokens,
  }) =>
      jsonDecode(
            core.codexQuestion(
              model: model,
              effort: effort,
              system: system,
              messages: jsonEncode(messages),
              tools: jsonEncode(tools),
              most: maxTokens ?? core.assistantLimits().tokens,
            ),
          )
          as Map<String, Object?>;

  static Map<String, Object?> response(Map<String, Object?> json) {
    final reply = core.codexReply(jsonEncode(json));
    if (reply == null) throw const FormatException();
    return jsonDecode(reply) as Map<String, Object?>;
  }
}
