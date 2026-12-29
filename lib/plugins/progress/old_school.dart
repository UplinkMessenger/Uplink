import 'provider.dart';

/// The provider owns all game-specific interpretation. This code can run with
/// no Flutter binding, Uplink identity, bot token or access to messages.
class OldSchoolHiscores implements ProgressProvider {
  const OldSchoolHiscores({this.fetch = publicStats});
  final Future<Map<String, dynamic>?> Function(Uri) fetch;
  @override
  String get id => 'oldschoolrunescape';
  @override
  String get name => 'Old School RuneScape';
  @override
  String get service => 'Jagex Hiscores';
  @override
  String get publisher => 'matt';
  @override
  String get version => '1.2.1';
  @override
  String get programHash => '1d9a84db43e5e8b98bd6b76418104e50fc584688e9760d9614f15948f17f2f25';

  @override
  String? key(String name) {
    if (!RegExp(r'^[a-zA-Z0-9 _-]{1,12}$').hasMatch(name) || !RegExp('[a-zA-Z0-9]').hasMatch(name)) return null;
    return name.toLowerCase().replaceAll(RegExp('[-_ ]+'), ' ').trim();
  }

  static Uri _uri(String path, String parameter, String player) =>
      Uri.https('secure.runescape.com', '/m=hiscore_oldschool/$path', {parameter: player});

  @override
  Future<Reading?> read(String name) async {
    final expected = key(name);
    if (expected == null) throw const FormatException();
    final data = await fetch(_uri('index_lite.json', 'player', name));
    if (data == null) return null;
    if (data['name'] != null && key(data['name'] as String) != expected) throw const FormatException();
    final levels = <String, int>{}, xp = <String, int>{}, activities = <String, int>{};
    int? total;
    for (final item in data['skills'] as List) {
      if (item case {'name': final String skill, 'level': final int level, 'xp': final int score}) {
        if (skill == 'Overall') {
          if (level > 0 && level < 10000) total = level;
          continue;
        }
        if (level < 1 || level > 99 || score < 0 || score > 200000000 || !RegExp(r'^[A-Za-z][A-Za-z ]{0,31}$').hasMatch(skill)) {
          continue;
        }
        if (levels.containsKey(skill)) throw const FormatException();
        levels[skill] = level;
        xp[skill] = score;
      }
    }
    for (final item in data['activities'] as List) {
      if (item case {'name': final String title, 'score': final int score} when score > 0 && title.length <= 64) {
        activities[title] = score;
      }
    }
    if (levels.isEmpty || levels.length > 48) throw const FormatException();
    return (levels: levels, xp: xp, total: total, activities: activities);
  }

  static String _number(int n) => n.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

  @override
  Map<String, Object> card(String name, Reading current, List<Gain> gains, DateTime checked) {
    final sorted = [...gains]..sort((a, b) => b.to.compareTo(a.to));
    final top = sorted.first;
    final one = sorted.length == 1;
    final amount = sorted.fold<int>(0, (n, g) => n + g.to - g.from);
    final url = _uri('hiscorepersonal', 'user1', name).toString();
    final xp = current.xp[top.skill]!;
    return {
      'k': 'osrs.level',
      'ti': one || top.to == 99 ? '$name reached ${top.to} ${top.skill}' : '$name gained $amount levels',
      'c': top.to == 99 ? '#f3c451' : '#64ce9d',
      'u': url,
      'ds': one && top.to == 92
          ? 'Up from level ${top.from} · Halfway to 99 by XP'
          : [
              for (final g in sorted.take(7)) '${g.skill}  ·  ${g.from} to ${g.to}',
              if (sorted.length > 7) 'And ${sorted.length - 7} more',
            ].join('\n'),
      'fl': [
        if (one) ...[
          {'n': 'Skill XP', 'v': _number(xp)},
          if (xp < 13034431 && top.to < 99) {'n': 'XP to 99', 'v': _number(13034431 - xp)},
        ] else
          {'n': 'Skills up', 'v': '${sorted.length}'},
        if (current.total case final total?) {'n': 'Total level', 'v': _number(total)},
      ],
      'ac': [
        {'l': 'View Hiscores', 'u': url},
      ],
      'ft': 'Old School RuneScape · Checked ${checked.toUtc().toIso8601String().substring(11, 16)} UTC',
    };
  }
}
