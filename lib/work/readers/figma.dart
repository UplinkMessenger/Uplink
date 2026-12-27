/// Figma's files: a picture of the frame or the file, its project, and who changed it last.
/// https://developers.figma.com/docs/rest-api/.
library;

import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../l10n/words.dart';
import '../work_item.dart';
import '../work_link.dart';
import '../work_net.dart';
import '../work_reader.dart';

class FigmaReader extends WorkReader {
  const FigmaReader();

  @override
  WorkService get service => WorkService.figma;
  @override
  String get tokenPage => 'https://www.figma.com/settings';
  @override
  String get tokenStart => 'figd_…';
  @override
  String get tokenHelp => 'In Settings, open Security and make a personal access token that may read the current user, file content and file metadata.'.t;
  @override
  bool looksLikeToken(String s) => core.workToken('figma', s);

  @override
  WorkAsk ask(WorkSend send, String token) => WorkAsk(send, 'api.figma.com', {'X-Figma-Token': token});

  @override
  Future<WorkAccount> who(WorkAsk ask, String token) async {
    final Map<String, Object?> me;
    try {
      me = await ask.map('GET', '/v1/me');
    } on WorkError catch (e) {
      // It says "forbidden" of a wrong token too.
      throw e.trouble == WorkTrouble.hidden ? const WorkError(WorkTrouble.signedOut) : e;
    }
    return identity(token, me);
  }

  @override
  Future<WorkItem> read(WorkAsk ask, WorkAccount account, WorkLink link) async {
    final asked = await Future.wait([
      ask.map('GET', '/v1/files/${link.id}/meta'),
      // The frame the link is to, where it is to one. Figma makes few of these a minute: without, the file's own picture.
      link.part.isEmpty ? Future.value(const <String, Object?>{}) : ask.map('GET', '/v1/images/${link.id}', query: {'ids': link.part, 'format': 'png', 'scale': '1'}).catchError((_) => const <String, Object?>{}),
    ]);
    final f = workMap(asked[0]['file']);
    if (f.isEmpty) throw const WorkError(WorkTrouble.odd);
    final picture = core.workImage(jsonEncode(f), workUrl(workMap(asked[1]['images'])[link.part]));
    final by = workWords(workMap(f['last_touched_by'])['handle'], most: 60), folder = workWords(f['folder_name'], most: 60);
    return WorkItem(
      link: link,
      title: workWords(f['name'], most: 200),
      where: folder.isEmpty ? account.name : folder,
      note: by.isEmpty ? folder : 'changed by {name}'.tf({'name': by}),
      facts: [if (by.isNotEmpty) 'Changed by {name}'.tf({'name': by})],
      pictures: [if (picture != null) WorkPicture(picture.url, own: picture.own)],
      owner: by.isEmpty ? null : WorkPerson(by),
      at: workTime(f['last_touched_at']),
      needs: false,
      acts: [WorkAct('copy', label: 'Copy link', icon: Lucide.copy, does: WorkDoes.copy, url: link.url)],
    );
  }
}
