import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/progress/old_school.dart';
import 'package:ghost_messaging/plugins/progress/tracker.dart';

const target = (circle: 'circle', space: 'space', label: 'Fellowship / Progress');

class DestinationStub implements Delivery {
  @override
  String? account = 'owner';
  @override
  List<Destination> get options => [target];
  bool authorized = true, fail = false;
  int grants = 0;
  final cards = <Map<String, Object>>[];
  @override
  Future<Grant> grant(Destination destination) async {
    grants++;
    return (circle: destination.circle, space: destination.space, agent: 'bot', owner: account!);
  }

  @override
  bool allowed(Grant grant) => account == grant.owner && authorized && grant.space == target.space;
  @override
  Future<bool> send(Grant grant, Map<String, Object> card, bool Function() active) async {
    expect(allowed(grant) && active(), isTrue);
    if (fail) return false;
    cards.add(card);
    return true;
  }

  @override
  Future<void> revoke(Grant grant) async {
    authorized = false;
  }
}

Map<String, dynamic> sample(int level, {int mining = 45, int xp = 6517253}) => {
  'skills': [
    {'name': 'Overall', 'level': 1790 + level, 'xp': 100000000},
    {'name': 'Fishing', 'level': level, 'xp': xp, 'rank': -1},
    {'name': 'Mining', 'level': mining, 'xp': 70000},
  ],
  'activities': [
    {'name': 'Zulrah', 'score': 12},
  ],
};

class Loop {
  final delivery = DestinationStub();
  DateTime now = DateTime.utc(2026, 12, 28, 10);
  int calls = 0;
  bool on = true;
  String? saved;
  Future<Map<String, dynamic>?> Function(Uri) fetch = (uri) async => sample(91);
  late ProgressTracker job = create();
  ProgressTracker create() => ProgressTracker(
    provider: OldSchoolHiscores(
      fetch: (uri) {
        calls++;
        expect(uri.origin, 'https://secure.runescape.com');
        expect(uri.path, '/m=hiscore_oldschool/index_lite.json');
        expect(uri.queryParameters.keys, ['player']);
        return fetch(uri);
      },
    ),
    delivery: delivery,
    enabled: () => on,
    read: () async => saved,
    write: (v) async {
      saved = v;
    },
    changed: () {},
    clock: () => now,
  );
  Future<void> advance([int minutes = 5]) async {
    now = now.add(Duration(minutes: minutes));
    await job.tick();
  }
}
