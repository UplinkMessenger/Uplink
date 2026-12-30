import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/wallet/username_list.dart';

void main() {
  const gift = '0x2222222222222222222222222222222222222222';

  test('plain lists preserve order and duplicates for the shared availability check', () {
    final rows = UsernameList.parse(' @Maya, luna\t nova \nMAYA\r\n\n');
    expect(rows.map((row) => row.name), ['@Maya', 'luna', 'nova', 'MAYA']);
    expect(rows.every((row) => row.recipient == null), isTrue);
    expect(UsernameList.format(rows), '@Maya\nluna\nnova\nMAYA');
  });

  test('CSV imports and pasted rows keep recipients paired across edits', () {
    final rows = UsernameList.parse('\uFEFF"Username", "Recipient"\r\n"@Maya", "$gift"\r\nluna,\r\nnova');
    final text = UsernameList.format(rows);
    expect(text, 'username,recipient\n@Maya,$gift\nluna,\nnova,');
    expect(UsernameList.parse(text).map((row) => (row.name, row.recipient)), [('@Maya', gift), ('luna', null), ('nova', null)]);
    expect(UsernameList.parse('maya, $gift').single.recipient, gift);
    expect(UsernameList.parse('username\nmaya', csv: true).single.name, 'maya');
    expect(UsernameList.parse('username').single.name, 'username');
    expect(UsernameList.parse('maya,invalid', csv: true).single.recipient, 'invalid');
  });

  test('malformed CSV and orphan addresses cannot turn into unrelated registrations', () {
    for (final text in ['', 'username,recipient', 'maya,"$gift', '"two names",', 'maya,luna,nova', ',$gift', gift, 'maya,$gift\n$gift', 'maya,\u202E$gift']) {
      expect(() => UsernameList.parse(text, csv: true), throwsFormatException, reason: text);
    }
    expect(() => UsernameList.parse('maya $gift'), throwsFormatException);
    expect(() => UsernameList.parse('maya\u0000luna'), throwsFormatException);
  });

  test('rejects overlong lists in full without clipping a name or recipient', () {
    final names = List.generate(32, (i) => 'name$i').join('\n');
    expect(UsernameList.parse(names), hasLength(32));
    expect(() => UsernameList.parse('$names\nandmore'), throwsFormatException);
    expect(() => UsernameList.parse('a' * 129), throwsFormatException);
    for (final padding in [' ' * UsernameList.maxBytes, '\u3000' * 3000]) {
      expect(() => UsernameList.parse('maya$padding'), throwsFormatException);
    }
  });
}
