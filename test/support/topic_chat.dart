import 'package:ghost_messaging/ui/chat/chat_rail.dart';

/// A group's chat that moves from a new game to Maya's dog to being broke and back to the game (the example the
/// topics were asked for with, 2026-12-13), oldest first: (who, words).
const topicTalk = [
  // The game: 12.
  ('maya', 'did anyone try the new game Starfall yet'),
  ('sam', 'yes the game is huge, the boss fight in level two is brutal'),
  ('lee', 'I am stuck on that boss too'),
  ('me', 'the game soundtrack is amazing though'),
  ('maya', 'which level has the ice boss'),
  ('sam', 'level four, the game gets harder there'),
  ('lee', 'co-op game night on friday?'),
  ('me', 'game night yes, I will host the boss rush'),
  ('maya', 'bring the controllers for the game'),
  ('sam', 'my controller drifts, I need another for the game'),
  ('lee', 'the patch fixed the level four boss bug'),
  ('me', 'nice, that game patch was overdue'),
  // The dog: 10.
  ('maya', 'unrelated but my dog ate a whole sock today'),
  ('sam', 'oh no is the dog ok'),
  ('maya', 'the vet says the dog will be fine'),
  ('lee', 'our puppy did that with a dog toy once'),
  ('me', 'poor dog, what breed is he'),
  ('maya', 'a beagle, the dog eats everything'),
  ('sam', 'beagle dogs are like that, my puppy too'),
  ('lee', 'send dog pictures'),
  ('maya', 'dog picture incoming, he is wearing the cone'),
  ('me', 'that dog in the cone is the best'),
  // Being broke: 10.
  ('sam', 'anyway I am so broke this month'),
  ('lee', 'same, rent took everything, totally broke'),
  ('me', 'broke club, twelve dollars until payday'),
  ('maya', 'payday cannot come soon enough, rent hurts'),
  ('sam', 'eating rice until payday, so broke'),
  ('lee', 'we should make a budget for rent'),
  ('me', 'budget yes, I am too broke for takeout'),
  ('maya', 'broke but happy, mostly broke'),
  ('sam', 'the money is gone and the rent is due'),
  ('lee', 'money stress is the worst'),
  // The game again: 8.
  ('me', 'ok back to the game, who is playing tonight'),
  ('maya', 'me, the game servers are up'),
  ('sam', 'I will join the game after dinner'),
  ('lee', 'level five boss in the game?'),
  ('me', 'game on, level five boss at nine'),
  ('maya', 'game invite sent'),
  ('sam', 'got the game invite'),
  ('lee', 'see you in the game'),
];

/// Where each topic begins in [topicTalk], from the oldest.
const topicStarts = [0, 12, 22, 32];

const _names = {'maya': 'Maya Chen', 'sam': 'Sam Okafor', 'lee': 'Lee Park', 'me': 'You'};

/// [topicTalk] as a chat's marks, newest first, a minute apart, the newest at [now].
List<RailMark> topicMarks(int now) => [
      for (var i = topicTalk.length - 1; i >= 0; i--)
        RailMark(
          id: 'msg-$i',
          at: now - (topicTalk.length - 1 - i) * 60 * 1000,
          who: topicTalk[i].$1,
          mine: topicTalk[i].$1 == 'me',
          name: _names[topicTalk[i].$1]!,
          text: topicTalk[i].$2,
        ),
    ];

/// The device's model as a test has it: names a piece by the words it says most of, the game the second time as
/// "Game" (which is the same topic as "New game").
String? nameTopic(String lines, List<String> earlier) {
  int count(List<String> words) => words.fold(0, (n, w) => n + RegExp('\\b$w', caseSensitive: false).allMatches(lines).length);
  final scores = {
    'game': count(['game', 'boss', 'level']),
    'dog': count(['dog', 'puppy', 'beagle', 'vet', 'cone']),
    'broke': count(['broke', 'rent', 'payday', 'budget', 'money']),
  };
  final best = scores.entries.reduce((a, b) => b.value > a.value ? b : a);
  if (best.value == 0) return null;
  return switch (best.key) {
    'game' => earlier.isEmpty ? 'New game' : 'Game',
    'dog' => "Maya's dog",
    _ => 'Being broke',
  };
}
