import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/workspace_layout.dart';
import 'package:uplink_core/uplink_core.dart';

/// A workspace's channels arranged in Uplink (lib/inbox/workspace_layout.dart): the service's order with the person's
/// changes over it, for Discord's categories and Slack's sections alike.
void main() {
  PlacedChannel channel(String id, String name, {String group = '', String groupName = '', int groupPosition = -1, int position = 0}) =>
      (id: id, group: group, groupName: groupName, groupPosition: groupPosition, position: position, name: name, voice: false);

  // A Discord server: general and news in no category; Clubs (place 0) with sci-fi and books; Games (place 1) with chess.
  final discord = [
    channel('news', 'news', position: 0),
    channel('general', 'general', position: 1),
    channel('books', 'books', group: 'clubs', groupName: 'Clubs', groupPosition: 0, position: 2),
    channel('scifi', 'sci-fi', group: 'clubs', groupName: 'Clubs', groupPosition: 0, position: 1),
    channel('chess', 'chess', group: 'games', groupName: 'Games', groupPosition: 1, position: 0),
  ];
  // Slack: all in no group, by name.
  final slack = [channel('C3', 'random'), channel('C1', 'General'), channel('C2', 'design')];

  String shape(List<ChannelGroup> l) => l.map((g) => '${g.id.startsWith('own:') ? g.name : g.id}[${g.channels.join(',')}]').join(' ');

  test('nothing changed is the service\'s own order: no group first, categories in place, Slack by name', () {
    expect(shape(WorkspaceLayout().arrange(discord)), '[news,general] clubs[scifi,books] games[chess]');
    expect(WorkspaceLayout().arrange(discord)[1].name, 'Clubs');
    expect(shape(WorkspaceLayout().arrange(slack)), '[C2,C1,C3]');
  });

  test('a channel moved within its group, into another, and a group moved', () {
    final l = WorkspaceLayout();
    l.move(l.arrange(discord), 'books', 'clubs', before: 'scifi');
    expect(shape(l.arrange(discord)), '[news,general] clubs[books,scifi] games[chess]');
    l.move(l.arrange(discord), 'general', 'games');
    expect(shape(l.arrange(discord)), '[news] clubs[books,scifi] games[chess,general]');
    l.moveGroup(l.arrange(discord), 'games', 0);
    expect(shape(l.arrange(discord)), 'games[chess,general] [news] clubs[books,scifi]');
  });

  test('what the service adds later comes in where it puts it; a category gone sends its channels home', () {
    final l = WorkspaceLayout();
    l.moveGroup(l.arrange(discord), 'clubs', 2);
    l.move(l.arrange(discord), 'chess', 'clubs', before: 'scifi');
    final more = [
      ...discord,
      channel('go', 'go', group: 'games', groupName: 'Games', groupPosition: 1, position: 1),
      channel('art', 'art', group: 'arts', groupName: 'Arts', groupPosition: 5, position: 0),
      channel('poetry', 'poetry', group: 'clubs', groupName: 'Clubs', groupPosition: 0, position: 0),
    ];
    expect(shape(l.arrange(more)), '[news,general] games[go] clubs[chess,scifi,books,poetry] arts[art]');
    // Games deleted in Discord: chess stays where it was put, being in Clubs now.
    expect(shape(l.arrange([for (final i in more) if (i.group != 'games' || i.id == 'chess') i])), '[news,general] clubs[chess,scifi,books,poetry] arts[art]');
  });

  test('sections of one\'s own (Slack\'s): made, filled, renamed, taken away', () {
    final l = WorkspaceLayout();
    final id = l.addGroup(l.arrange(slack), 'Work');
    // Empty, it is still drawn, to drop into.
    expect(shape(l.arrange(slack)), '[C2,C1,C3] Work[]');
    l.move(l.arrange(slack), 'C3', id);
    l.move(l.arrange(slack), 'C2', id, before: 'C3');
    expect(shape(l.arrange(slack)), '[C1] Work[C2,C3]');
    expect(l.arrange(slack).last.own, isTrue);
    l.moveGroup(l.arrange(slack), id, 0);
    l.renameGroup(id, 'Day job');
    expect(shape(l.arrange(slack)), 'Day job[C2,C3] [C1]');
    l.removeGroup(id);
    expect(l.arrange(slack).single.id, '');
    expect(l.arrange(slack).single.channels.toSet(), {'C1', 'C2', 'C3'});
  });

  test('a move in one column of rows: a heading takes its channels, a channel takes the heading above it', () {
    final l = WorkspaceLayout();
    // Rows: 0 [] 1 news 2 general 3 clubs 4 scifi 5 books 6 games 7 chess
    l.reorderRows(l.arrange(discord), 7, 4); // chess under Clubs, before sci-fi
    expect(shape(l.arrange(discord)), '[news,general] clubs[chess,scifi,books]');
    // Rows: 0 [] 1 news 2 general 3 clubs 4 chess 5 scifi 6 books — Clubs to the top.
    l.reorderRows(l.arrange(discord), 3, 0);
    expect(shape(l.arrange(discord)), 'clubs[chess,scifi,books] [news,general]');
    // general to the end of Clubs (rows: 0 clubs 1 chess 2 scifi 3 books 4 [] 5 news 6 general).
    l.reorderRows(l.arrange(discord), 6, 4);
    expect(shape(l.arrange(discord)), 'clubs[chess,scifi,books,general] [news]');
  });

  test('kept as JSON and read back; what cannot be read is no change', () {
    final l = WorkspaceLayout();
    final id = l.addGroup(l.arrange(slack), 'Work');
    l.move(l.arrange(slack), 'C1', id);
    final back = WorkspaceLayout(l.kept);
    expect(shape(back.arrange(slack)), shape(l.arrange(slack)));
    for (final kept in ['nonsense', '"nonsense"', '{"groups": 3, "placed": {"a": 1}}']) {
      expect(shape(WorkspaceLayout(kept).arrange(slack)), '[C2,C1,C3]');
    }
    l.reset();
    expect(l.isEmpty, isTrue);
  });
}
