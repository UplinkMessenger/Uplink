import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/keeper_views.dart';

void main() {
  test('identical keeper replies reuse the same immutable host map per relay', () {
    final views = KeeperViews();
    const text = '{"relay":"r","at":1,"by":"one"}';
    final first = views.read('r', text);
    final other = views.read('s', '{"relay":"s","at":2,"by":"one"}');
    expect(views.read('r', String.fromCharCodes(text.codeUnits)), same(first));
    expect(() => first['at'] = 0, throwsUnsupportedError);

    final newer = views.read('r', '{"relay":"r","at":3,"by":"one"}');
    expect(newer, isNot(same(first)));
    expect(newer['at'], 3);
    expect(first['at'], 1);
    final changed = views.read('r', '{"relay":"r","at":3,"by":"two"}');
    expect(changed, isNot(same(newer)));
    expect(changed['by'], 'two');
    expect(views.read('s', '{"relay":"s","at":2,"by":"one"}'), same(other));

    views.clear();
    expect(views.read('s', '{"relay":"s","at":2,"by":"one"}'), isNot(same(other)));
  });
}
