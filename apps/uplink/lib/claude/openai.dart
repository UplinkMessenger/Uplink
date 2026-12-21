import 'dart:convert';

/// Stateless Responses API transport. Both the circle and the desktop use the
/// existing local task transcript, so interrupts, tool results and attachments
/// can follow the same path on either provider.
abstract final class OpenAI {
  static const api = 'https://api.openai.com/v1';
  static Map<String, String> headers(String key) => {'Authorization': 'Bearer $key', 'content-type': 'application/json'};

  // Standard USD per million tokens, including the default 30-minute cache
  // writes. See https://developers.openai.com/api/docs/pricing .
  static double cost(String model, Object? usage) {
    if (usage is! Map) return 0;
    final (rate, cachedRate, outputRate) = switch (model) {
      'gpt-6.3-astra' => (8.0, .40, 40.0),
      'gpt-6.2-sol' => (2.0, .10, 10.0),
      'gpt-6.1-terra' => (1.0, .05, 5.0),
      'gpt-6-luna' => (.10, .01, .50),
      _ when model.startsWith('gpt-5.4-mini') => (.75, .075, 4.50),
      _ when model.startsWith('gpt-5.4') => (2.50, .25, 15.0),
      _ => (5.0, .50, 30.0),
    };
    final input = usage['input_tokens'] as num? ?? 0;
    final output = usage['output_tokens'] as num? ?? 0;
    final details = usage['input_tokens_details'];
    // These counts are disjoint subsets of input. Do not charge a cached
    // token a second time at the ordinary input rate.
    final cached = details is Map ? (details['cached_tokens'] as num? ?? 0).clamp(0, input) : 0;
    final writes = details is Map && model.startsWith('gpt-6') ? (details['cache_write_tokens'] as num? ?? 0).clamp(0, input - cached) : 0;
    final inputCost = (input - cached + writes * .25) * rate + cached * cachedRate;
    final long = !model.startsWith('gpt-5.4-mini') && input > 272000;
    return (inputCost * (long ? 2 : 1) + output * outputRate * (long ? 1.5 : 1)) / 1e6;
  }

  static const _string = {'type': 'string'};
  static const _number = {'type': 'integer'};
  static const _target = {
    'type': 'object',
    'properties': {
      'type': {
        'enum': ['ref', 'coordinate'],
        'type': 'string',
      },
      'ref': _string,
      'x': _number,
      'y': _number,
    },
    'required': ['type'],
  };
  static const _actions = [
    'navigate',
    'new_tab',
    'list_tabs',
    'switch_tab',
    'close_tab',
    'read_page',
    'find',
    'get_page_text',
    'screenshot',
    'zoom',
    'left_click',
    'double_click',
    'triple_click',
    'right_click',
    'middle_click',
    'hover',
    'mouse_move',
    'left_mouse_down',
    'left_mouse_up',
    'left_click_drag',
    'scroll',
    'scroll_to',
    'type',
    'key',
    'hold_key',
    'wait',
    'form_input',
  ];

  static Map<String, Object?> _tool(Map<String, Object?> t) {
    Map<String, Object?> function(String name, String description, Map<String, Object?> properties, List<String> required) => {
      'type': 'function',
      'name': name,
      'description': description,
      'strict': false,
      'parameters': {'type': 'object', 'properties': properties, 'required': required, 'additionalProperties': false},
    };
    if (t['name'] == 'bash') {
      return function(
        'bash',
        'Run a command in the task shell. Its working directory persists between commands.',
        {
          'command': _string,
          'restart': {'type': 'boolean'},
        },
        ['command'],
      );
    }
    if (t['name'] == 'str_replace_based_edit_tool') {
      return function(
        'str_replace_based_edit_tool',
        'Edit within the code folder. Use view (optional line range), create with file_text, str_replace with unique old_str and new_str, or insert with insert_line and insert_text.',
        {
          'command': {
            'type': 'string',
            'enum': ['view', 'create', 'str_replace', 'insert'],
          },
          'path': _string,
          'file_text': _string,
          'old_str': _string,
          'new_str': _string,
          'insert_text': _string,
          'insert_line': _number,
          'view_range': {'type': 'array', 'items': _number},
        },
        ['command', 'path'],
      );
    }
    if (t['type'] == 'browser_toolset_20260801') {
      return function(
        'browser',
        'Control a fresh headless Chrome. Navigate with url. Use read_page or find with query for ref targets, or screenshot for coordinate targets. Use text for key or type.',
        {
          'action': {'type': 'string', 'enum': _actions},
          'url': _string,
          'query': _string,
          'text': _string,
          'target': _target,
          'from': _target,
          'tab_id': _string,
          'ref': _string,
          'depth': _number,
          'filter': _string,
          'duration': {'type': 'number'},
          'repeat': _number,
          'value': {
            'type': ['string', 'number', 'boolean'],
          },
          'scroll_amount': _number,
          'scroll_direction': _string,
          'modifiers': {'type': 'array', 'items': _string},
          'region': {'type': 'array', 'items': _number},
        },
        ['action'],
      );
    }
    return {
      'type': 'function',
      'name': t['name'],
      'parameters': t['input_schema'],
      'strict': false,
      'description': '${t['description']}'.replaceAll('Claude chat', 'Codex chat'),
    };
  }

  static Map<String, Object?> _part(Map b) {
    final source = b['source'];
    if (source is Map && source['type'] == 'base64') {
      final data = 'data:${source['media_type']};base64,${source['data']}';
      if (b['type'] == 'image') return {'type': 'input_image', 'image_url': data};
      if (b['type'] == 'document') return {'type': 'input_file', 'filename': 'attachment.pdf', 'file_data': data};
    }
    return {'type': 'input_text', 'text': b['text'] ?? jsonEncode(b)};
  }

  // A quit between saving a call and running it must not replay a command.
  static Iterable<Object> _interrupted(Set<String> pending) sync* {
    for (final id in pending) {
      yield {'type': 'function_call_output', 'call_id': id, 'output': 'Interrupted. Check the current state before continuing.'};
    }
    pending.clear();
  }

  static Iterable<Object> _input(List<Map<String, Object?>> messages) sync* {
    final pending = <String>{};
    for (final message in messages) {
      final blocks = message['content'];
      if (blocks is String) {
        if (message['role'] == 'user') {
          yield* _interrupted(pending);
        }
        yield message;
        continue;
      }
      if (blocks is! List) continue;
      final parts = <Map<String, Object?>>[];
      for (final b in blocks.whereType<Map>()) {
        if (b['type'] == 'openai_item') {
          yield b['item'] as Map;
        } else if (b['type'] == 'tool_use') {
          pending.add(b['id'] as String);
          yield {'type': 'function_call', 'call_id': b['id'], 'name': b['toolset_name'] == 'browser' ? 'browser' : b['name'], 'arguments': b['arguments']};
        } else if (b['type'] == 'tool_result') {
          final output = b['content'];
          pending.remove(b['tool_use_id']);
          yield {'type': 'function_call_output', 'call_id': b['tool_use_id'], 'output': output is List ? output.whereType<Map>().map(_part).toList() : output};
        } else if (message['role'] == 'user') {
          parts.add(_part(b));
        }
      }
      if (parts.isNotEmpty) {
        yield* _interrupted(pending);
        yield {'role': 'user', 'content': parts};
      }
    }
  }

  static Map<String, Object?> request({
    required String model,
    required String effort,
    required String system,
    required List<Map<String, Object?>> messages,
    required List<Map<String, Object?>> tools,
    int maxTokens = 16000,
  }) => {
    'model': model,
    'instructions': system,
    'store': false,
    'truncation': 'auto',
    'reasoning': {'effort': effort},
    'include': ['reasoning.encrypted_content'],
    'max_output_tokens': maxTokens,
    'input': _input(messages).toList(),
    if (tools.isNotEmpty) 'tools': tools.map(_tool).toList(),
  };

  /// Keep original messages (including phase) and encrypted reasoning for
  /// replay. Only text blocks go to chat. Call IDs, not item IDs, pair results.
  static Map<String, Object?> response(Map<String, Object?> json) {
    final content = <Map<String, Object?>>[];
    var reason = 'end_turn';
    if (json['output'] is! List || json['status'] == 'failed' || json['error'] != null) throw const FormatException();
    for (final item in (json['output'] as List).whereType<Map>()) {
      switch (item['type']) {
        case 'function_call':
          if (json['status'] == 'incomplete' || (item['status'] != null && item['status'] != 'completed')) continue;
          final args = (jsonDecode(item['arguments'] as String) as Map).cast<String, Object?>();
          final browser = item['name'] == 'browser';
          content.add({
            'type': 'tool_use',
            'id': item['call_id'] as String,
            'input': args,
            'arguments': item['arguments'],
            'name': browser ? args.remove('action') : item['name'],
            if (browser) 'toolset_name': 'browser',
          });
          if (reason != 'refusal') reason = 'tool_use';
        case 'reasoning':
          if (item['encrypted_content'] != null) content.add({'type': 'openai_item', 'item': item});
        case 'message':
          content.add({'type': 'openai_item', 'item': item});
          for (final part in (item['content'] as List).whereType<Map>()) {
            if (part['type'] == 'output_text') content.add({'type': 'text', 'text': part['text']});
            if (part['type'] == 'refusal') reason = 'refusal';
          }
      }
    }
    if (json['status'] == 'incomplete') {
      final details = json['incomplete_details'];
      reason = details is Map && details['reason'] == 'max_output_tokens' ? 'max_tokens' : 'refusal';
    }
    if (reason == 'end_turn' && !content.any((b) => b['type'] == 'text')) throw const FormatException();
    return {'content': content, 'stop_reason': reason, 'usage': json['usage'], 'model': json['model']};
  }
}
