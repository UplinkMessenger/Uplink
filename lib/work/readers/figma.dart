/// Figma's files: a picture of the frame or the file, its project, and who changed it last.
/// https://developers.figma.com/docs/rest-api/.
library;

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
  WorkItem show(WorkAccount account, WorkLink link, core.WorkPlan card) {
    final design = card.design!;
    final picture = design.picture, by = design.author, folder = design.folder;
    return WorkItem(
      link: link,
      title: design.title,
      where: folder.isEmpty ? account.name : folder,
      note: by.isEmpty ? folder : 'changed by {name}'.tf({'name': by}),
      facts: [if (by.isNotEmpty) 'Changed by {name}'.tf({'name': by})],
      pictures: [if (picture != null) WorkPicture(picture.url, own: picture.own)],
      owner: by.isEmpty ? null : WorkPerson(by),
      at: workTime(card.at),
      needs: false,
      acts: [WorkAct('copy', label: 'Copy link', icon: Lucide.copy, does: WorkDoes.copy, url: link.url)],
    );
  }
}
