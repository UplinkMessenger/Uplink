/// Who is asked what a link names: the person's own accounts, GitHub's plugin, or the Notion a circle set up for everyone
/// in it.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/widgets.dart';

import '../../app_state.dart';
import '../../github/github.dart';
import '../../notion/notion.dart';
import '../../platform_info.dart';
import '../../plugins/github.dart';
import '../../plugins/notion.dart';
import '../../plugins/registry.dart';
import '../../work/work.dart';
import '../../work/work_sync.dart';
import '../../work/work_from_notion.dart';
import '../../work/work_github.dart';
import '../../work/work_item.dart';
import '../../work/work_link.dart';
import '../../work/work_net.dart';
import '../../voice/voice.dart' show VoiceChannel;

abstract class WorkSource {
  const WorkSource();

  /// Tells whenever what was read may no longer stand: an account came or went, or something was changed from here.
  Listenable get changes;

  /// Another one each time that happens to who is signed in.
  Object get version;

  /// The accounts are known. Until they are, nobody is asked anything.
  bool get ready => true;
  Future<void> prepare() async {}

  /// Whether anyone there could open [link].
  bool reads(WorkLink link);

  /// What [link] last came to, for a card's first frame.
  WorkItem? shown(WorkLink link);

  /// What it is. Throws a [WorkError] where it can't be read.
  Future<WorkItem> read(WorkLink link, {bool fresh = false});
}

/// The person's own accounts (lib/work/work.dart).
class MyWork extends WorkSource {
  const MyWork(this.work);
  final Work work;

  @override
  Listenable get changes => work;
  @override
  Object get version => (work.version, work.loaded);
  @override
  bool get ready => work.loaded;
  @override
  Future<void> prepare() => work.load();
  @override
  bool reads(WorkLink link) => work.of(link.service).isNotEmpty;
  @override
  WorkItem? shown(WorkLink link) => work.shown(link);
  @override
  Future<WorkItem> read(WorkLink link, {bool fresh = false}) => work.item(link, fresh: fresh);

  @override
  bool operator ==(Object other) => other is MyWork && identical(other.work, work);
  @override
  int get hashCode => identityHashCode(work);
}

/// GitHub, read by its plugin (lib/github/github.dart): public things too, with nobody signed in.
class GitHubWork extends WorkSource {
  const GitHubWork(this.github);
  final GitHub github;

  @override
  Listenable get changes => github;
  @override
  Object get version => (github.version, github.active);
  @override
  bool reads(WorkLink link) => github.active && link.github != null;

  @override
  WorkItem? shown(WorkLink link) {
    final p = github.shown(link.github!);
    return p == null ? null : workOfGitHub(link, p);
  }

  @override
  Future<WorkItem> read(WorkLink link, {bool fresh = false}) async {
    if (fresh) github.forget(link.github!);
    try {
      return workOfGitHub(link, await github.preview(link.github!));
    } catch (e) {
      throw workGitHubError(e);
    }
  }

  @override
  bool operator ==(Object other) => other is GitHubWork && identical(other.github, github);
  @override
  int get hashCode => identityHashCode(github);
}

/// A circle's Notion: the person's own accounts first, which may change what they open, then the circle's token, which
/// reads for everyone in it.
class CircleWork extends WorkSource {
  const CircleWork(this.circle, this.mine);
  final Notion circle;
  final MyWork? mine;

  static NotionLink _link(WorkLink l) => NotionLink(id: l.id, url: l.source, board: l.kind == WorkKind.board);

  @override
  Listenable get changes => mine?.changes ?? const _Never();
  @override
  Object get version => mine?.version ?? 0;
  @override
  bool reads(WorkLink link) => link.service == WorkService.notion;

  @override
  WorkItem? shown(WorkLink link) {
    final own = mine?.shown(link);
    if (own != null) return own;
    final c = circle.kept(_link(link));
    return c == null ? null : workOfNotion(link, c);
  }

  @override
  Future<WorkItem> read(WorkLink link, {bool fresh = false}) async {
    final mine = this.mine;
    try {
      // The circle's token needs none of theirs: a vault that can't be read doesn't stand in its way.
      await mine?.prepare();
    } on WorkError catch (_) {}
    if (mine != null && core.workCircleSource(mine.reads(link), null) == 'mine') {
      try {
        return await mine.read(link, fresh: fresh);
      } on WorkError catch (e) {
        if (core.workCircleSource(true, e.trouble.name) == 'stop') rethrow;
        // None of theirs opens it: the circle's may.
      }
    }
    try {
      return workOfNotion(link, await circle.card(_link(link), fresh: fresh));
    } catch (e) {
      throw workNotionError(e);
    }
  }

  @override
  bool operator ==(Object other) => other is CircleWork && identical(other.circle, circle) && other.mine == mine;
  @override
  int get hashCode => Object.hash(identityHashCode(circle), mine);
}

/// The Notion of [space]'s circle, where the circle has it and [link] is Notion's (lib/plugins/notion.dart).
WorkSource? circleNotion(BuildContext context, VoiceChannel space, WorkLink link) {
  if (link.service != WorkService.notion) return null;
  final reader = NotionCircle.readerFor(space);
  return reader == null ? null : CircleWork(reader, MyWork(WorkHere.of(AppState.of(context))));
}

class _Never implements Listenable {
  const _Never();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

abstract final class WorkHere {
  static Work of(AppState app) => Work.forUser(WorkSync.address(app));

  static bool gitHub(AppState app, {PluginRegistry? registry}) {
    final r = registry ?? PluginRegistry.instance, plugin = r.plugins.whereType<GitHubPlugin>().firstOrNull;
    return plugin != null && r.isOn(plugin, AppStore(app));
  }

  /// Who would be asked about [link] here; null where there is nobody to ask, as in a browser, which none of the apps but
  /// GitHub answers.
  static String _reader(AppState app, WorkService service) =>
      core.workPageSource(service: service.name, web: PlatformInfo.isWeb, github: gitHub(app));

  static WorkSource? source(AppState app, WorkLink link) => switch (_reader(app, link.service)) {
    'github' => GitHubWork(GitHub.forUser(app.choice('acct_address', ''))),
    'mine' => MyWork(of(app)),
    _ => null,
  };

  static bool reads(AppState app, WorkService s) => switch (_reader(app, s)) {
    'github' => true,
    'mine' => of(app).of(s).isNotEmpty,
    _ => false,
  };
}
