// Codex, the second assistant (lib/claude/openai.dart): the requests sent to OpenAI, tool calls resumed after an
// interruption, and what each model costs. The agent that runs them is Claude's, lib/claude/claude_agent.dart.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/claude/assistant.dart';
import 'package:ghost_messaging/claude/claude_agent.dart';
import 'package:ghost_messaging/claude/claude_browser.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:ghost_messaging/claude/openai.dart';

const image = {
  'type': 'image',
  'source': {'type': 'base64', 'media_type': 'image/png', 'data': 'AA=='},
};
const pdf = {
  'type': 'document',
  'source': {'type': 'base64', 'media_type': 'application/pdf', 'data': 'AQ=='},
};
const setup = ClaudeDeskSetup(assistant: Assistant.codex, push: false);
const key = 'sk-proj-test-abcdefghijklmnopqrstuvw';

Map<String, Object> call(String id, String name, Map<String, Object?> input) => {
  'type': 'function_call',
  'call_id': id,
  'name': name,
  'arguments': jsonEncode(input),
};

class _Browser implements ClaudeBrowsing {
  String? action;
  @override
  Future<BrowserResult> call(String name, Map<String, Object?> input) async {
    action = name;
    return (content: [image], error: false);
  }

  @override
  Future<void> close() async {}
}

void main() {
  for (final (id, input, cached, output) in [
    ('gpt-6.3-astra', 8.0, .40, 40.0),
    ('gpt-6.2-sol', 2.0, .10, 10.0),
    ('gpt-6.1-terra', 1.0, .05, 5.0),
    ('gpt-6-luna', .10, .01, .50),
  ]) {
    test('Codex restores and sends $id and charges its own token rates', () async {
      final restored = ClaudeDeskSetup.fromJson(setup.copyWith(model: id).toJson(), assistant: Assistant.codex);
      expect(restored.model, id);
      expect(Assistant.claude.models, isNot(contains(id)));
      final agent = ClaudeAgent(
        setup: setup,
        key: key,
        root: '/project',
        shell: FakeClaudeShell((_) => throw StateError('unexpected shell')),
        send: (_, _, _, body) async {
          expect(jsonDecode(body!)['model'], id);
          return (status: 200, body: jsonEncode({
            'usage': {
              'input_tokens': 100000,
              'input_tokens_details': {'cached_tokens': 40000, 'cache_write_tokens': 20000},
              'output_tokens': 10000,
            },
            'output': [
              {'type': 'message', 'content': [{'type': 'output_text', 'text': 'Done'}]},
            ],
          }));
        },
      );
      final result = await agent.work([
        {'role': 'user', 'content': 'Check'},
      ], model: id, system: '', stopped: () => false);
      expect(result.text, 'Done');
      expect(result.cost, closeTo(input * .065 + cached * .04 + output * .01, 1e-9));
      expect(OpenAI.cost(id, {'input_tokens': 300000, 'output_tokens': 1000}), closeTo(input * .6 + output * .0015, 1e-9));
    });
  }

  test('Codex sends multimodal inputs, pairs tool results and preserves reasoning and message phase', () async {
    final requests = <Map>[];
    final sent = <(String, Uri, Map<String, String>)>[];
    final commands = <String>[], progress = <String>[];
    final browser = _Browser();
    final agent = ClaudeAgent(
      setup: setup,
      key: key,
      root: '/project',
      browser: browser,
      shell: FakeClaudeShell((cmd) async {
        commands.add(cmd);
        return (code: 0, out: 'clean');
      }),
      send: (method, url, headers, body) async {
        sent.add((method, url, headers));
        requests.add(jsonDecode(body!) as Map);
        return (
          status: 200,
          body: jsonEncode({
            'usage': {
              'input_tokens': 1000,
              'input_tokens_details': {'cached_tokens': 500},
              'output_tokens': 100,
            },
            'output': requests.length == 1
                ? [
                    {'type': 'reasoning', 'encrypted_content': 'encrypted', 'summary': []},
                    {
                      'type': 'message',
                      'role': 'assistant',
                      'phase': 'commentary',
                      'content': [
                        {'type': 'output_text', 'text': 'Checking now.'},
                      ],
                    },
                    call('a', 'bash', {'command': 'git status'}),
                    call('b', 'bash', {'command': 'git push'}),
                    call('c', 'browser', {'action': 'screenshot'}),
                  ]
                : [
                    {
                      'type': 'message',
                      'role': 'assistant',
                      'phase': 'final_answer',
                      'content': [
                        {'type': 'output_text', 'text': 'All done.'},
                      ],
                    },
                  ],
          }),
        );
      },
    );
    final messages = <Map<String, Object?>>[
      {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': 'Please check.'},
          image,
          pdf,
        ],
      },
    ];
    final result = await agent.work(messages, system: 'Local task', stopped: () => false, said: progress.add, effort: 'xhigh');
    expect(result.text, 'All done.');
    expect(result.cost, closeTo(.0115, 1e-9));
    expect(commands, ['git status']);
    expect(browser.action, 'screenshot');
    expect(progress, ['Checking now.']);
    expect(sent, hasLength(2));
    for (final (method, uri, headers) in sent) {
      expect(method, 'POST');
      expect('$uri', 'https://api.openai.com/v1/responses');
      expect(headers['Authorization'], 'Bearer $key');
      expect(headers.containsKey('x-api-key'), isFalse);
    }
    final request = requests.first;
    expect(request['model'], 'gpt-5.5');
    expect(request['reasoning'], {'effort': 'xhigh'});
    expect(request['store'], isFalse);
    expect(request['instructions'], 'Local task');
    expect((request['tools'] as List).map((t) => t['name']), ['bash', 'str_replace_based_edit_tool', 'browser', 'send_files']);
    final parts = request['input'].single['content'] as List;
    expect(parts[1]['image_url'], 'data:image/png;base64,AA==');
    expect(parts[2]['file_data'], 'data:application/pdf;base64,AQ==');
    final next = requests.last['input'] as List;
    expect(next[1]['encrypted_content'], 'encrypted');
    expect(next[2]['phase'], 'commentary');
    expect(next[5]['name'], 'browser');
    expect(jsonDecode(next[5]['arguments']), {'action': 'screenshot'});
    final results = next.where((i) => i['type'] == 'function_call_output').toList();
    expect(results.map((r) => r['call_id']), ['a', 'b', 'c']);
    expect(results[0]['output'], 'clean');
    expect(results[1]['output'], contains('Settings › Codex'));
    expect(results[2]['output'].single['type'], 'input_image');
  });

  test('an interrupted call is closed on resume without another shell command', () {
    final answer = OpenAI.response({
      'output': [
        call('one', 'bash', {'command': 'git status'}),
      ],
    });
    final request = OpenAI.request(
      model: 'gpt-5.4',
      effort: 'high',
      system: '',
      tools: [],
      messages: [
        {'role': 'user', 'content': 'Check'},
        {'role': 'assistant', 'content': answer['content']},
        {'role': 'user', 'content': 'Resume'},
      ],
    );
    final input = request['input'] as List;
    expect(input[2]['call_id'], 'one');
    expect(input[2]['output'], contains('Interrupted'));
    expect(input.last['content'], 'Resume');
  });

  test('refusal, truncated response and exhausted budget never run pending tools', () async {
    final commands = <String>[];
    final pending = call('one', 'bash', {'command': 'git status'});
    for (final response in [
      {
        'output': [
          {
            'type': 'message',
            'content': [
              {'type': 'refusal', 'refusal': 'Declined'},
            ],
          },
          pending,
        ],
      },
      {
        'status': 'incomplete',
        'incomplete_details': {'reason': 'max_output_tokens'},
        'output': [pending],
      },
      {
        'usage': {'input_tokens': 2000},
        'output': [pending],
      },
    ]) {
      final agent = ClaudeAgent(
        setup: setup.copyWith(budget: .005),
        key: key,
        root: '/project',
        maxRounds: 2,
        send: (_, _, _, _) async => (status: 200, body: jsonEncode(response)),
        shell: FakeClaudeShell((cmd) async {
          commands.add(cmd);
          return (code: 0, out: '');
        }),
      );
      final result = await agent.work(
        [
          {'role': 'user', 'content': 'Check'},
        ],
        system: '',
        stopped: () => false,
      );
      expect(result.refused || result.overBudget, isTrue);
    }
    expect(commands, isEmpty);
  });

  test('separate credentials, model lists, cache pricing and sanitized errors', () async {
    expect(Assistant.codex.accepts('sk-ant-abcdefghijklmnopqrstuvwxyz'), isFalse);
    expect(Assistant.claude.accepts(key), isFalse);
    expect(Assistant.codex.accepts(key), isTrue);
    final restored = ClaudeDeskSetup.fromJson({'model': 'opus', 'effort': 'max'}, assistant: Assistant.codex);
    expect([restored.model, restored.effort], ['gpt-5.5', 'high']);
    expect(OpenAI.cost('gpt-5.4-mini', {'input_tokens': 1000000}), .75);
    expect(OpenAI.cost('gpt-5.4', {'input_tokens': 300000, 'output_tokens': 1000}), 1.5225);
    for (final (status, error) in [(401, 'refused'), (429, 'out of credit'), (400, '400')]) {
      final agent = ClaudeAgent(
        setup: setup,
        key: key,
        root: '/project',
        send: (_, _, _, _) async => (status: status, body: 'insufficient_quota $key'),
        shell: FakeClaudeShell((_) => throw StateError('unexpected shell')),
      );
      final result = await agent.work(
        [
          {'role': 'user', 'content': 'Hello'},
        ],
        system: '',
        stopped: () => false,
      );
      expect(result.error, isTrue);
      expect(result.text, contains(error));
      expect(result.text, isNot(contains(key)));
    }
  });
}
