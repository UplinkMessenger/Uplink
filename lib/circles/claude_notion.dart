/// Claude's Notion tools in a circle.
///
/// Where the circle has Notion on with a token (lib/plugins/notion.dart), the answering device gives Claude tools that
/// read Notion with that token: search what the integration was shared, read a page, and, where the circle's admins
/// named a feedback board (Circle settings › Plugins › Claude › Feedback board), list its requests and file a new one.
/// Claude reads only what the integration was shared in Notion, as every member's device already can; a request it
/// files says who asked, by name and Uplink id, as the Reporter line the board's bounties are paid by.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:convert';

import '../notion/notion.dart';

/// Claude's tools over one Notion integration, for one question.
class ClaudeNotionTools {
  ClaudeNotionTools(this.notion, {this.author = 'Claude', this.board, required this.asker, required this.askerId, required this.circle});
  final Notion notion;

  /// The feedback board's database id; null where the circle named none.
  final String? board;

  /// Who asked the question, and their id on the hub: what a filed request says of its reporter.
  final String asker, askerId;
  final String circle;

  /// The most a tool's answer says.
  final String author;
  static const most = 12000;

  late final _tools = jsonDecode(core.circleBoardTools(board != null)) as Map;
  List<Map<String, Object?>> get definitions => (_tools['definitions'] as List).cast<Map<String, Object?>>();
  String get guide => _tools['guide'] as String;

  static String? idOf(String text) => core.circleBoardId(text, NotionLink.of(text.trim())?.id);

  Future<String> run(String name, Map<String, dynamic> input) async {
    final question = (tool: name, input: jsonEncode(input), board: board, page: NotionLink.of('${input['page'] ?? ''}')?.id,
        asker: asker, askerId: askerId, author: author, circle: circle);
    String? first, second;
    try {
      while (true) {
        final step = core.circleBoardTurn(question: question, first: first, second: second);
        if (step.answer case final words?) return words;
        final body = step.body == null ? null : jsonDecode(step.body!) as Map<String, Object?>;
        final response = jsonEncode(await notion.request(step.method, step.path, body: body));
        if (first == null) {
          first = response;
        } else {
          second = response;
        }
      }
    } on NotionError catch (e) {
      return 'Notion: ${e.words}';
    }
  }
}
